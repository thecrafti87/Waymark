local ADDON, ns = ...

-- Engine der Ziele (0.2.0): verwaltet die gewählten Ziele und wertet sie aus dem gespeicherten Bestand aus.
--
-- Ein Ziel (gespeichert in GoalHubDB.goals): { id, char = "Name-Realm" | "*", param, target, from }
-- Eine Definition (ns.Goals.register): { id, order, titleKey, explainKey, scope = "char"|"account",
--   options = function(ctx) -> Liste { label, goal } wählbarer Ausprägungen,
--   evaluate = function(goal, ctx) -> Ergebnis,
--   wantedQuests = optionale Liste von Quest-Nummern (oder Funktion, die sie liefert) }
-- Ergebnis: { title, progress = 0..1, done, summary, steps = { Schritt }, note = Schlüssel, unavailable = Schlüssel }
-- Schritt: { key, title, done, detail, hint, kind = "quest"|"dungeon"|"craft"|"gather"|"travel"|"buy"|"sell"|"level"|"other",
--   estMinutes = Zahl oder nil, benefit = 0..100, later = true bei Folgeschritten einer Kette,
--   info = true bei reinen Hinweisen, blocked = Text bei gesperrten Schritten (eine Voraussetzung fehlt: nie "dran", nie im Plan),
--   manual = true bei Schritten, die der Spieler von Hand abhakt (Goals.tickStep),
--   auto = true bei Schritten, die GoalHub selbst prüft und die sich trotzdem von Hand abhaken lassen (Anleitung), ticked = Haken von Hand,
--   autoDone = die Prüfung ist erfüllt (dann lässt sich der Schritt nicht öffnen), group = alle offenen Schritte einer Gruppe sind "dran" }
-- Ausgewertet wird im Kern aus gespeicherten Daten. Ausnahmen, immer nur außerhalb des Kampfes: Titel und Gegenstandsdetails
-- (Compat.questTitle, Compat.itemDetails), Zauber (Compat.spellKnown) und die Startwerte beim Anlegen werden live gelesen.
-- Im Kampf wird nichts neu berechnet.
--
-- 0.6.0 "Meine Ziele": Ein Ziel hat zusätzlich uid, span = "long" | "today", day (nur "today"), base (Startwert bei "today"),
-- text, note, favorite, created, doneAt, milestones (siehe docs/Aufbau-0.6.0.md, A2). Eine Definition kann zusätzlich haben:
--   category    Kachel in der Eingabe: "gold", "reputation", "profession", "level", "items", "quests", "spell", "honor", "raid", "free"
--   spans       { long = true, today = true }: welche Zeiträume die Art kann (ohne Angabe nur "long")
--   icon        Pfad eines Spiel-Symbols (Annahme, im Spiel prüfen)
--   onlyCurrent wahr: das Ziel gilt nur für den aktuellen Charakter
--   noTarget    wahr: die Art hat keinen Zielwert (Häkchen)
--   needsText   wahr: ein Text des Spielers ist Pflicht (eigene Ziele)
--   range       function(fields, span) -> kleinster, größter Zielwert (ganze Zahlen; Geld in Kupfer)
--   validate    function(fields, ctx, span) -> nil oder Fehler-Schlüssel (prüft param, Fraktion, Beruf ...)
--   capture     function(draft, ctx) -> Startwert oder nil (für "today"; nil = lässt sich gerade nicht messen)
--   init        function(goal, fields, ctx) -> nil oder Fehler-Schlüssel (setzt Anfangswerte wie gained, count, from)
--   fields      function(ctx, span) -> Liste { key, kind, default, min, max, values, suggestions } für die Eingabe (Teil B)
--   current     function(goal, ctx) -> Zahl oder nil, Info-Tabelle (Live-Stand für die Eingabe)
--   offer       function(ctx, span) -> true oder false, Grund-Schlüssel (kann die Art gerade angeboten werden?)
-- Ergebnis zusätzlich: valueText (Zahl rechts am Balken), detail (kleine graue Zeile), current, target.
-- Haken (ns.addHook): "goalDone"(goal, result) einmal je Ziel, "goalMilestone"(goal, result, pct) bei 25, 50 und 75 Prozent von Heute-Zielen.

local Compat = ns.Compat
local L = ns.L

local Goals = { defs = {}, order = {}, listeners = {} }
ns.Goals = Goals

local MAX_HISTORY = 200
local MAX_CARRY = 50
local MAX_TEXT = 120
local STALE_SECONDS = 7 * 24 * 3600 -- Daten anderer Charaktere, die älter sind, gelten als veraltet
local KINDS = { quest = true, dungeon = true, craft = true, gather = true, travel = true, buy = true, sell = true, level = true, other = true }

local cache = nil

local function clamp01(value)
  if type(value) ~= "number" or value ~= value then
    return 0
  end
  if value < 0 then
    return 0
  end
  if value > 1 then
    return 1
  end
  return value
end
Goals.clamp01 = clamp01

local function sortOrder()
  table.sort(Goals.order, function(a, b)
    local da, db = Goals.defs[a], Goals.defs[b]
    if (da.order or 0) ~= (db.order or 0) then
      return (da.order or 0) < (db.order or 0)
    end
    return a < b
  end)
end

function Goals.register(def)
  if type(def) ~= "table" or not def.id then
    return
  end
  if not Goals.defs[def.id] then
    table.insert(Goals.order, def.id)
  end
  Goals.defs[def.id] = def
  sortOrder()
  cache = nil
end

function Goals.addListener(fn)
  table.insert(Goals.listeners, fn)
end

-- Verwirft das Ergebnis (der Bestand, die Sprache oder die Auswahl der Ziele hat sich geändert)
function Goals.invalidate()
  cache = nil
  for _, fn in ipairs(Goals.listeners) do
    ns.safe("goals:listener", fn)
  end
end

---------------------------------------------------------------------------
-- Gespeicherte Auswahl
---------------------------------------------------------------------------

local function nowTime()
  return (type(time) == "function") and time() or 0
end

local uidSerial = 0

-- Neue Kennung "g<Zeit>-<Zähler>"; kommt sie schon vor (z. B. aus einer früheren Sitzung), zählt der Zähler weiter
local function newUid()
  local used = {}
  for _, list in ipairs({ ns.db and ns.db.goals or {}, ns.db and ns.db.carryOver or {} }) do
    for _, goal in ipairs(list) do
      if type(goal) == "table" and goal.uid then
        used[goal.uid] = true
      end
    end
  end
  local uid
  repeat
    uidSerial = uidSerial + 1
    uid = "g" .. nowTime() .. "-" .. uidSerial
  until not used[uid]
  return uid
end

-- Entfernt beschädigte Einträge (keine Tabelle oder ohne id), damit nichts davon ins Fenster dringt
local function cleanup(list)
  for index = #list, 1, -1 do
    local goal = list[index]
    if type(goal) ~= "table" or type(goal.id) ~= "string" then
      table.remove(list, index)
    end
  end
end

-- Alte Ziele (0.5.0) bekommen eine uid und den Zeitraum "long". Ziele ohne uid gelten als alt: Ist ein solches Ziel beim ersten
-- Auswerten schon erreicht, wird das still vermerkt (kein Toast für etwas, das längst erreicht war).
local function migrate(list)
  for _, goal in ipairs(list) do
    if goal.uid == nil then
      goal.uid = newUid()
      goal.migrated = true
    end
    if goal.span ~= "long" and goal.span ~= "today" then
      goal.span = "long"
    end
    if goal.doneAt and goal.announced == nil then
      goal.announced = true -- schon erreicht und gemeldet (Stand vor der Trennung von doneAt und announced)
    end
  end
end

local function stored()
  if not ns.db then
    return nil
  end
  if type(ns.db.goals) ~= "table" then
    ns.db.goals = {}
  end
  cleanup(ns.db.goals)
  migrate(ns.db.goals)
  return ns.db.goals
end

local function carryList()
  if not ns.db then
    return nil
  end
  if type(ns.db.carryOver) ~= "table" then
    ns.db.carryOver = {}
  end
  cleanup(ns.db.carryOver)
  return ns.db.carryOver
end

local function historyList()
  if not ns.db then
    return nil
  end
  if type(ns.db.history) ~= "table" then
    ns.db.history = {}
  end
  return ns.db.history
end

-- Ein erreichtes Ziel im Verlauf vermerken (höchstens 200, die ältesten fallen heraus)
local function addHistory(goal, title)
  local history = historyList()
  if not history then
    return
  end
  -- 0.11.1-f: je Ziel und Tag höchstens ein Eintrag "erreicht" (pendelt der Wert um den Zielwert, steht es nicht mehrfach da)
  local day = goal.day or ns.dayKey()
  for _, old in ipairs(history) do
    if old.uid == goal.uid and old.day == day then
      return
    end
  end
  history[#history + 1] = {
    uid = goal.uid, id = goal.id, span = goal.span, title = title, day = goal.day or ns.dayKey(), doneAt = goal.doneAt,
  }
  while #history > MAX_HISTORY do
    table.remove(history, 1)
  end
end

-- Was ein Ziel eindeutig macht (ohne Zielwert: dasselbe Ziel gibt es nur einmal)
function Goals.identity(goal)
  return tostring(goal.id) .. "|" .. tostring(goal.char) .. "|" .. tostring(goal.param)
end

local function buildContext()
  local db = ns.db or { chars = {}, settings = {} }
  local myKey = ns.charKey()
  local ctx = {
    db = db,
    chars = db.chars,
    myKey = myKey,
    me = myKey and db.chars[myKey] or nil,
    now = (type(time) == "function") and time() or 0,
    others = {},
  }
  for key, rec in pairs(db.chars) do
    if key ~= myKey then
      ctx.others[#ctx.others + 1] = { key = key, rec = rec }
    end
  end
  table.sort(ctx.others, function(a, b)
    return a.key < b.key
  end)
  -- Kann der aktuelle Charakter diesem Charakter Gold schicken (gleicher Realm und gleiche Fraktion)?
  -- Annahme, im Spiel prüfen: Post geht nur innerhalb desselben Realms und derselben Fraktion.
  function ctx.reachable(rec)
    local me = ctx.me
    return type(me) == "table" and type(rec) == "table" and rec ~= me
      and type(me.realm) == "string" and me.realm == rec.realm
      and type(me.faction) == "string" and me.faction == rec.faction
  end
  -- Die Funde aus "Schätze" (nur für den aktuellen Charakter gültig), einmal je Auswertung
  local finds
  function ctx.finds()
    if not finds then
      finds = ns.Treasures and ns.Treasures.find() or {}
    end
    return finds
  end
  return ctx
end
Goals.buildContext = buildContext

-- Wann zuletzt Daten dieses Charakters gelesen wurden (jüngster Abschnitt), oder nil
local function lastSeen(rec)
  local newest
  for _, stamp in pairs(rec.seen or {}) do
    if type(stamp) == "number" and (not newest or stamp > newest) then
      newest = stamp
    end
  end
  return newest
end

---------------------------------------------------------------------------
-- Auswerten
---------------------------------------------------------------------------

local function normalizeStep(step, index)
  local out = {}
  for key, value in pairs(step) do
    out[key] = value
  end
  out.key = out.key or ("step" .. index)
  out.title = out.title or ""
  out.done = out.done == true
  if not KINDS[out.kind] then
    out.kind = "other"
  end
  out.benefit = math.floor(clamp01((tonumber(out.benefit) or 0) / 100) * 100 + 0.5)
  if type(out.blocked) ~= "string" or out.blocked == "" then
    out.blocked = nil -- 0.12.0: gesperrt ist ein Schritt nur mit einem Text, der sagt, was fehlt
  end
  out.manual = (out.manual == true) or nil
  if type(out.estMinutes) ~= "number" or out.estMinutes ~= out.estMinutes or out.estMinutes < 0 then
    out.estMinutes = nil
  end
  return out
end

local function normalizeResult(def, result)
  local out = {
    title = result.title or L[def.titleKey],
    progress = clamp01(result.progress),
    done = result.done == true,
    summary = result.summary,
    note = result.note,
    unavailable = result.unavailable,
    valueText = result.valueText,
    detail = result.detail,
    current = result.current,
    target = result.target,
    steps = {},
  }
  for index, step in ipairs(type(result.steps) == "table" and result.steps or {}) do
    out.steps[#out.steps + 1] = normalizeStep(step, index)
  end
  return out
end

-- Eine Art, die nicht mehr (oder noch nicht) registriert ist, etwa weil das Ziel aus einer neueren Fassung stammt:
-- Das Ziel bleibt gespeichert und steht als "gerade nicht möglich" da.
local UNKNOWN_DEF = {
  id = "?", titleKey = "goalUnknownTitle", explainKey = "goalUnknownExplain", spans = { long = true, today = true },
  evaluate = function()
    return { progress = 0, unavailable = "reasonGoalUnknown" }
  end,
}

-- Hält fest, was beim Auswerten passiert ist: erreicht (einmal je Ziel), Schwellen 25/50/75 bei Heute-Zielen.
-- Die Haken laufen erst, wenn die Liste fertig ist (events).
local function track(entry, events)
  local goal, result = entry.goal, entry.result
  if result.unavailable then
    return
  end
  if goal.span == "today" and goal.day ~= ns.dayKey() then
    return -- abgelaufen: der Tageswechsel entscheidet nach dem letzten Stand von seinem eigenen Tag
  end
  local migrated = goal.migrated
  goal.migrated = nil
  -- Letzter gemessener Stand: der Tageswechsel entscheidet danach, nicht nach Werten, die erst nach 6 Uhr gelesen wurden
  goal.lastDone = result.done and true or false
  goal.lastDay = ns.dayKey()
  if result.done then
    -- doneAt gilt nur, solange das Ziel erreicht ist; announced sorgt dafür, dass goalDone nur einmal kommt
    goal.doneAt = goal.doneAt or nowTime()
    if not goal.announced then
      goal.announced = true
      goal.announcedAt = nowTime()
      if not migrated then
        addHistory(goal, result.title)
        events[#events + 1] = { "goalDone", goal, result }
      end
    end
    if goal.span == "today" then
      goal.milestones = goal.milestones or {}
      for _, pct in ipairs({ 25, 50, 75 }) do
        goal.milestones[pct] = true -- beim Erreichen keine Zwischenmeldung mehr
      end
    end
    return
  end
  goal.doneAt = nil
  -- Nicht mehr erreicht: beim nächsten Erreichen kommt die Meldung wieder (Reset, Gold ausgegeben, Zielwert angehoben), aber erst, wenn der Fortschritt
  -- deutlich zurückgefallen ist (unter 90 Prozent) und die letzte Meldung mindestens 10 Minuten her ist (0.11.1-f: pendelt der Wert um das Ziel, kommt
  -- die Meldung nicht mehrfach)
  if goal.announced and (result.progress or 0) < 0.9 and nowTime() - (goal.announcedAt or 0) >= 600 then
    goal.announced = nil
    goal.announcedAt = nil
  end
  if goal.span == "today" then
    goal.milestones = goal.milestones or {}
    local best
    for _, pct in ipairs({ 25, 50, 75 }) do
      if result.progress * 100 >= pct and not goal.milestones[pct] then
        goal.milestones[pct] = true
        best = pct -- springt der Balken über mehrere Schwellen, kommt nur die höchste als Meldung
      end
    end
    if best then
      events[#events + 1] = { "goalMilestone", goal, result, best }
    end
  end
end

local SPAN_RANK = { today = 1, long = 2 }

-- Die gewählten Ziele mit Ergebnis: Liste von
-- { index, goal, def, char, charName, result, stale, lastSeen, uid, span, favorite, note }.
-- Sortiert: Heute vor Langfristig, darin Favoriten zuerst, sonst die gespeicherte Reihenfolge (index ist die Nummer in der Speicherung).
-- Wirft ein Ziel einen Fehler, bekommt nur dieses Ziel das Ergebnis "gerade nicht möglich".
function Goals.list()
  if cache then
    return cache
  end
  if ns.inCombat() then
    return {}
  end
  local out = {}
  local list = stored()
  if not list then
    return out
  end
  local ctx = buildContext()
  local events = {}
  for index, goal in ipairs(list) do
    local def = Goals.defs[goal.id] or UNKNOWN_DEF
    local rec = (goal.char == "*") and true or ctx.chars[goal.char]
    -- Ziele vergessener Charaktere werden übersprungen
    if rec then
      local ok, raw = ns.safe("goal:" .. tostring(goal.id), def.evaluate, goal, ctx)
      local result
      if ok and type(raw) == "table" then
        result = normalizeResult(def, raw)
      else
        result = normalizeResult(def, { progress = 0, unavailable = "reasonGoalFailed" })
      end
      local entry = {
        index = index, goal = goal, def = def, char = goal.char, result = result,
        uid = goal.uid, span = goal.span, favorite = goal.favorite == true, note = goal.note,
      }
      if goal.char ~= "*" then
        entry.charName = rec.name or goal.char
        entry.lastSeen = lastSeen(rec)
        if goal.char ~= ctx.myKey and entry.lastSeen and ctx.now - entry.lastSeen > STALE_SECONDS then
          entry.stale = true
        end
      end
      track(entry, events)
      if ns.Eta then
        ns.safe("eta:sample", ns.Eta.sample, entry) -- 0.13.0: der Stand für die Restzeit (höchstens alle 9 Minuten Spielzeit ein Messpunkt)
      end
      out[#out + 1] = entry
    end
  end
  table.sort(out, function(a, b)
    local ra, rb = SPAN_RANK[a.span] or 2, SPAN_RANK[b.span] or 2
    if ra ~= rb then
      return ra < rb
    end
    if a.favorite ~= b.favorite then
      return a.favorite
    end
    return a.index < b.index
  end)
  cache = out
  for _, event in ipairs(events) do
    ns.runHooks(event[1], unpack(event, 2))
  end
  return out
end

-- Das Gold des Kontos: der aktuelle Charakter plus alle erreichbaren (gleicher Realm, gleiche Fraktion).
-- Liefert { sum, other (Gold der übrigen Charaktere), known }.
function Goals.accountGold(ctx)
  ctx = ctx or buildContext()
  local sum, other, known = 0, 0, false
  for key, rec in pairs(ctx.chars) do
    if type(rec) == "table" and type(rec.money) == "number" then
      if key == ctx.myKey or ctx.reachable(rec) then
        sum = sum + rec.money
        known = true
      else
        other = other + rec.money
      end
    end
  end
  return { sum = sum, other = other, known = known }
end

-- Alle offenen Schritte aller Ziele als flache Liste (für den Abendplaner in 0.3.0):
-- { goal = Eintrag aus list(), step = Schritt, kind, benefit, estMinutes, title, hint }
-- Folgeschritte einer Kette (later) und gesperrte Schritte (blocked) sind nicht dabei: nur der nächste Schritt ist dran.
function Goals.openSteps()
  local out = {}
  for _, entry in ipairs(Goals.list()) do
    for _, step in ipairs(entry.result.steps) do
      if not step.done and not step.later and not step.blocked and not step.info then
        out[#out + 1] = {
          goal = entry, step = step, kind = step.kind, benefit = step.benefit,
          estMinutes = step.estMinutes, title = step.title, hint = step.hint,
        }
      end
    end
  end
  return out
end

---------------------------------------------------------------------------
-- Auswahl ändern
---------------------------------------------------------------------------

-- Alle wählbaren Ziele: Liste { id, titleKey, explainKey, options = { { label, goal } } }.
-- Schon gewählte Ziele (gleiche id, Charakter und Ausprägung) werden nicht noch einmal angeboten.
function Goals.available(ctx)
  ctx = ctx or buildContext()
  local taken = {}
  for _, goal in ipairs(stored() or {}) do
    if goal.span ~= "today" then
      taken[Goals.identity(goal)] = true -- ein Heute-Ziel verdrängt kein langfristiges Ziel derselben Art
    end
  end
  local out = {}
  for _, id in ipairs(Goals.order) do
    local def = Goals.defs[id]
    local ok, options = ns.safe("goal:options:" .. id, function()
      return def.options(ctx)
    end)
    if ok and type(options) == "table" then
      local free = {}
      for _, option in ipairs(options) do
        if type(option) == "table" and type(option.goal) == "table" and not taken[Goals.identity(option.goal)] then
          free[#free + 1] = option
        end
      end
      if #free > 0 then
        out[#out + 1] = { id = id, titleKey = def.titleKey, explainKey = def.explainKey, options = free }
      end
    end
  end
  return out
end

-- Fügt ein Ziel hinzu. false, wenn es das schon gibt, die Definition fehlt oder der Charakter unbekannt ist.
function Goals.add(goal)
  local list = stored()
  if not list or type(goal) ~= "table" or not Goals.defs[goal.id] then
    return false
  end
  if goal.char ~= "*" and not (ns.db and ns.db.chars[goal.char]) then
    return false
  end
  for _, existing in ipairs(list) do
    if Goals.identity(existing) == Goals.identity(goal) and existing.span ~= "today" then
      return false
    end
  end
  list[#list + 1] = { id = goal.id, char = goal.char, param = goal.param, target = goal.target, from = goal.from,
    uid = newUid(), span = "long", created = nowTime() }
  Goals.invalidate()
  return true
end

-- Entfernt das Ziel mit dieser Identität (siehe identity). false, wenn es nicht mehr da ist.
function Goals.removeByIdentity(identity)
  local list = stored()
  if not list then
    return false
  end
  for index, goal in ipairs(list) do
    if Goals.identity(goal) == identity then
      table.remove(list, index)
      Goals.invalidate()
      return true
    end
  end
  return false
end

function Goals.remove(index)
  local list = stored()
  if not list or not list[index] then
    return false
  end
  table.remove(list, index)
  Goals.invalidate()
  return true
end

-- direction: -1 oder "up" = nach oben, 1 oder "down" = nach unten
function Goals.move(index, direction)
  local list = stored()
  if not list or not list[index] then
    return false
  end
  local step = (direction == -1 or direction == "up") and -1 or 1
  local target = index + step
  if not list[target] then
    return false
  end
  list[index], list[target] = list[target], list[index]
  Goals.invalidate()
  return true
end

-- Ein Charakter wurde vergessen: seine Ziele verschwinden
function Goals.forgetChar(key)
  local list = stored()
  if not list then
    return
  end
  for index = #list, 1, -1 do
    if list[index].char == key then
      table.remove(list, index)
    end
  end
  local carry = carryList()
  for index = #(carry or {}), 1, -1 do
    if carry[index].char == key then
      table.remove(carry, index)
    end
  end
  Goals.invalidate()
end

-- Quest-Nummern, nach denen irgendein Ziel fragt (Snapshot merkt für genau diese, ob sie erledigt sind)
function Goals.wantedQuests()
  local seen, out = {}, {}
  for _, id in ipairs(Goals.order) do
    local wanted = Goals.defs[id].wantedQuests
    if type(wanted) == "function" then
      local ok, value = pcall(wanted)
      wanted = ok and value or nil
    end
    for _, questID in ipairs(type(wanted) == "table" and wanted or {}) do
      if type(questID) == "number" and not seen[questID] then
        seen[questID] = true
        out[#out + 1] = questID
      end
    end
  end
  table.sort(out)
  return out
end

-- Der einmalige Startvorschlag: "Raidbereit" für den aktuellen Charakter. Liefert true, wenn er angelegt wurde.
-- Danach legt GoalHub nie wieder von selbst ein Ziel an.
function Goals.seedIfNeeded()
  if not ns.db or ns.db.settings.goalsSeeded then
    return false
  end
  -- 0.15.1: das Vorführen nur ansieht, es legt nichts an (der Vorschlag kommt beim nächsten normalen Öffnen)
  if ns.Showcase and ns.Showcase.isRunning() then
    return false
  end
  local list = stored()
  local key = ns.charKey()
  if not list or not key or not ns.db.chars[key] then
    return false
  end
  ns.db.settings.goalsSeeded = true
  if #list > 0 then
    return false
  end
  return Goals.add({ id = "raidready", char = key })
end

-- Entprellte Neuberechnung (z. B. wenn das Spiel eine Quest nachgeliefert hat)
function Goals.scheduleInvalidate()
  ns.schedule("goals", 0.5, function()
    Goals.invalidate()
  end)
end

---------------------------------------------------------------------------
-- Eigene Ziele anlegen, ändern, abgelaufene behandeln (0.6.0)
---------------------------------------------------------------------------

-- Text des Spielers prüfen: höchstens 120 Zeichen, keine Steuerzeichen, kein "|" außer in Links und Farbcodes.
-- Liefert den bereinigten Text oder nil und einen Fehler-Schlüssel.
local MAX_STORED_TEXT = 400

-- Ein vollständiger Link: |cAARRGGBB|Hart:...|h[Anzeigetext]|h|r
local LINK_PATTERN = "|c%x%x%x%x%x%x%x%x|H[^|]*|h%[[^|%]]*%]|h|r"

local function charCount(text)
  local _, count = string.gsub(text, "[^\128-\191]", "")
  return count
end

-- Text des Spielers prüfen. Steuerzeichen sind ein Fehler. Das Zeichen "|" bleibt nur in vollständigen Links erhalten, sonst wird es
-- entfernt. Die Grenze von 120 Zeichen gilt für den sichtbaren Text (ein Link zählt mit seinem Anzeigetext), gespeichert werden höchstens
-- 400 Zeichen. Liefert den bereinigten Text oder nil und einen Fehler-Schlüssel.
local function cleanText(value, what)
  local errText = (what == "note") and "goalErrNote" or "goalErrText"
  local errLong = (what == "note") and "goalErrNoteLong" or "goalErrTextLong"
  if type(value) ~= "string" then
    return nil, errText
  end
  if string.find(value, "[%z\1-\31\127]") then
    return nil, errText
  end
  -- Links herausnehmen, übrige "|" entfernen, Links wieder einsetzen
  local pieces, visible, position = {}, {}, 1
  while true do
    local first, last = string.find(value, LINK_PATTERN, position)
    local plain = string.sub(value, position, (first or 0) - 1)
    if not first then
      plain = string.sub(value, position)
    end
    plain = string.gsub(plain, "|", "")
    pieces[#pieces + 1] = plain
    visible[#visible + 1] = plain
    if not first then
      break
    end
    local link = string.sub(value, first, last)
    pieces[#pieces + 1] = link
    visible[#visible + 1] = string.match(link, "|h(%[[^|%]]*%])|h|r")
    position = last + 1
  end
  local text = table.concat(pieces)
  local shown = table.concat(visible)
  text = string.gsub(string.gsub(text, "^%s+", ""), "%s+$", "")
  shown = string.gsub(string.gsub(shown, "^%s+", ""), "%s+$", "")
  if charCount(shown) > MAX_TEXT or charCount(text) > MAX_STORED_TEXT then
    return nil, errLong
  end
  return text
end
Goals.cleanText = cleanText

-- Der Fehlertext zu einem Fehler-Schlüssel (Locale). Bei "goalErrMin" nennt er den kleinsten erlaubten Wert, wenn er bekannt ist
-- (min; money = der Wert ist Kupfer und wird als Geld gezeigt). Unbekannte Schlüssel ergeben den allgemeinen Auswahl-Fehler.
function Goals.errorText(err, min, money)
  if err == "goalErrMin" and type(min) == "number" then
    return string.format(L.goalErrMinAt, money and ns.formatMoney(min) or ns.formatNumber(min))
  end
  return L[err] or L.goalErrParam
end

-- Zahlen prüfen: Zahl, ganz, nicht kleiner als min, nicht größer als max. Liefert true oder false und einen Fehler-Schlüssel.
local function checkNumber(value, min, max)
  if type(value) ~= "number" or value ~= value then
    return false, "goalErrNumber"
  end
  if value == math.huge or value == -math.huge then
    return false, "goalErrMax"
  end
  if value ~= math.floor(value) then
    return false, "goalErrWhole"
  end
  if value < min then
    return false, "goalErrMin"
  end
  if value > max then
    return false, "goalErrMax"
  end
  return true
end

local function spansOf(def)
  return def.spans or { long = true }
end

local function rangeOf(def, fields, span)
  if type(def.range) == "function" then
    local ok, lo, hi = pcall(def.range, fields, span)
    if ok and type(lo) == "number" and type(hi) == "number" then
      return lo, hi
    end
  end
  return 1, 1000000
end

-- Kleinster und größter erlaubter Zielwert eines gespeicherten Ziels (für die Rückfrage "Zielwert ändern"), oder nil
function Goals.targetRange(uid)
  local goal = Goals.byUid(uid)
  local def = goal and Goals.defs[goal.id]
  if not def or def.noTarget then
    return nil
  end
  return rangeOf(def, goal, goal.span)
end

-- Kann diese Art mit diesem Zeitraum gerade angeboten werden? true oder false und ein Grund-Schlüssel (Locale).
function Goals.offer(id, span, ctx)
  if ns.inCombat() then
    return false, "goalErrCombat"
  end
  local def = Goals.defs[id]
  if not def then
    return false, "reasonGoalUnknown"
  end
  if span and not spansOf(def)[span] then
    return false, "goalErrSpan"
  end
  if type(def.offer) ~= "function" then
    return true
  end
  local ok, result = ns.safe("goal:offer:" .. id, function()
    local yes, reason = def.offer(ctx or buildContext(), span)
    return { yes, reason }
  end)
  if not ok or type(result) ~= "table" then
    return false, "reasonGoalFailed"
  end
  return result[1] == true, result[2]
end

-- Die Eingabefelder einer Art für Teil B (siehe fields in der Definition); eine leere Liste, wenn die Art sie nicht beschreibt
function Goals.fields(id, span, ctx)
  if ns.inCombat() then
    return {}
  end
  local def = Goals.defs[id]
  if not def or type(def.fields) ~= "function" then
    return {}
  end
  local ok, result = ns.safe("goal:fields:" .. id, def.fields, ctx or buildContext(), span)
  return (ok and type(result) == "table") and result or {}
end

-- Der Live-Stand für die Eingabe: Zahl (oder nil) und eine Info-Tabelle (oder nil). goal darf ein Entwurf sein ({ id, char, param ... }).
function Goals.current(goal, ctx)
  if ns.inCombat() then
    return nil
  end
  local def = type(goal) == "table" and Goals.defs[goal.id] or nil
  if not def or type(def.current) ~= "function" then
    return nil
  end
  local ok, result = ns.safe("goal:current:" .. goal.id, function()
    local value, info = def.current(goal, ctx or buildContext())
    return { value, info }
  end)
  if not ok or type(result) ~= "table" then
    return nil
  end
  return result[1], result[2]
end

-- Legt ein Ziel aus den Eingaben an: { id, span, char, param, target, mode, text, title, note }. Mit dryRun = true wird alles geprüft, aber nichts gespeichert.
-- Prüft alles und gibt das Ziel zurück oder nil und einen Fehler-Schlüssel (Texte dazu stehen in Locale.lua, goalErr...).
function Goals.create(fields)
  local list = stored()
  if not list or type(fields) ~= "table" then
    return nil, "goalErrKind"
  end
  if ns.inCombat() then
    return nil, "goalErrCombat" -- im Kampf liest GoalHub nichts, und zum Anlegen muss es Startwerte lesen
  end
  local def = Goals.defs[fields.id]
  if not def then
    return nil, "goalErrKind"
  end
  local span = fields.span or "long"
  if (span ~= "long" and span ~= "today") or not spansOf(def)[span] then
    return nil, "goalErrSpan"
  end
  local ctx = buildContext()
  local char = fields.char
  if char == nil then
    char = ctx.myKey
  end
  if def.onlyCurrent and char ~= ctx.myKey then
    return nil, "goalErrChar"
  end
  if char == "*" then
    if def.scope ~= "account" then
      return nil, "goalErrChar"
    end
  elseif type(char) ~= "string" or not ctx.chars[char] then
    return nil, "goalErrChar"
  end
  local okOffer, reason = Goals.offer(def.id, span, ctx)
  if not okOffer then
    return nil, reason or "goalErrKind"
  end
  local draft = {
    id = def.id, span = span, char = char, param = fields.param, target = fields.target, mode = fields.mode,
  }
  -- Zielwert
  local target
  if not def.noTarget then
    local lo, hi = rangeOf(def, draft, span)
    local valid, err = checkNumber(fields.target, lo, hi)
    if not valid then
      return nil, err
    end
    target = fields.target
  end
  -- Texte des Spielers
  local text, title, note
  if def.needsText and fields.text == nil then
    return nil, "goalErrTextEmpty"
  end
  if fields.text ~= nil then
    local clean, err = cleanText(fields.text, "text")
    if not clean then
      return nil, err
    end
    text = clean
  end
  if def.needsText and (text == nil or text == "") then
    return nil, "goalErrTextEmpty"
  end
  if fields.title ~= nil then
    local clean, err = cleanText(fields.title, "text")
    if not clean then
      return nil, err
    end
    title = clean
  end
  if fields.note ~= nil and fields.note ~= "" then
    local clean, err = cleanText(fields.note, "note")
    if not clean then
      return nil, err
    end
    note = clean
  end
  if type(def.validate) == "function" then
    local ok, err = ns.safe("goal:validate:" .. def.id, def.validate, draft, ctx, span)
    if not ok then
      return nil, "goalErrParam"
    end
    if err then
      return nil, err
    end
  end
  local goal = {
    id = def.id, uid = newUid(), char = char, span = span, param = fields.param, target = target, mode = fields.mode,
    text = text or title, note = note, created = nowTime(),
  }
  if span == "today" then
    goal.day = ns.dayKey()
    goal.milestones = {}
  end
  -- Startwert (bei Heute-Zielen Pflicht: ohne lesbaren Wert lässt sich kein Zuwachs messen)
  if type(def.capture) == "function" then
    local ok, base = ns.safe("goal:capture:" .. def.id, def.capture, goal, ctx)
    if ok and type(base) == "number" then
      goal.base = base
    elseif span == "today" and def.needsBase ~= false then
      return nil, "goalErrNoValue"
    end
  end
  if type(def.init) == "function" then
    local ok, err = ns.safe("goal:init:" .. def.id, def.init, goal, fields, ctx)
    if not ok then
      return nil, "goalErrParam"
    end
    if err then
      return nil, err
    end
  end
  -- Genau dasselbe Ziel gibt es nicht doppelt (zwei Ziele derselben Art mit verschiedenen Zielwerten schon)
  for _, existing in ipairs(list) do
    if Goals.identity(existing) == Goals.identity(goal) and existing.span == goal.span and existing.target == goal.target
      and existing.text == goal.text and existing.mode == goal.mode and existing.day == goal.day then
      return nil, "goalErrDuplicate"
    end
  end
  if fields.dryRun == true then
    return goal -- 0.15.0: nur prüfen (Vorschau beim Einlesen geteilter Ziele): das Ziel wird nicht gespeichert
  end
  list[#list + 1] = goal
  if ns.Snapshot and def.wantedQuests then
    ns.Snapshot.request("quests") -- neue Quest-Nummern gleich merken lassen
  end
  Goals.invalidate()
  return goal
end

-- Das gespeicherte Ziel mit dieser uid und seine Nummer in der Speicherung, oder nil
function Goals.byUid(uid)
  for index, goal in ipairs(stored() or {}) do
    if goal.uid == uid then
      return goal, index
    end
  end
  return nil
end

-- Entfernt das Ziel mit dieser uid. false, wenn es nicht (mehr) da ist.
function Goals.removeUid(uid)
  local goal, index = Goals.byUid(uid)
  if not goal then
    return false
  end
  table.remove(stored(), index)
  Goals.invalidate()
  return true
end

local MAX_COUNT = 100000

-- Ändert ein Ziel: note (Text, "" löscht), favorite (ja/nein), count (nur eigener Zähler), checked (nur eigenes Häkchen),
-- target (Zielwert, mit denselben Grenzen wie beim Anlegen). Liefert true oder false und einen Fehler-Schlüssel.
function Goals.update(uid, changes)
  local goal = Goals.byUid(uid)
  if not goal or type(changes) ~= "table" then
    return false, "goalErrKind"
  end
  local def = Goals.defs[goal.id]
  local staged = {}
  if changes.note ~= nil then
    if changes.note == "" then
      staged.note = false
    else
      local clean, err = cleanText(changes.note, "note")
      if not clean then
        return false, err
      end
      staged.note = clean
    end
  end
  if changes.favorite ~= nil then
    staged.favorite = changes.favorite == true
  end
  if changes.count ~= nil then
    if goal.id ~= "counter" then
      return false, "goalErrKind"
    end
    local valid, err = checkNumber(changes.count, 0, MAX_COUNT)
    if not valid then
      return false, err
    end
    staged.count = changes.count
  end
  if changes.checked ~= nil then
    if goal.id ~= "check" then
      return false, "goalErrKind"
    end
    staged.checked = changes.checked == true
  end
  if changes.loot ~= nil then
    if goal.id ~= "goldfarm" then
      return false, "goalErrKind"
    end
    staged.loot = changes.loot == true
  end
  if changes.target ~= nil then
    if not def or def.noTarget then
      return false, "goalErrKind"
    end
    local lo, hi = rangeOf(def, goal, goal.span)
    local valid, err = checkNumber(changes.target, lo, hi)
    if not valid then
      return false, err
    end
    staged.target = changes.target
  end
  goal.lastDone = nil -- nach einer Änderung entscheidet der Tageswechsel nach dem Stand von jetzt
  if staged.note ~= nil then
    goal.note = staged.note or nil
  end
  if staged.favorite ~= nil then
    goal.favorite = staged.favorite or nil
  end
  if staged.count ~= nil then
    goal.count = staged.count
  end
  if staged.checked ~= nil then
    goal.checked = staged.checked
  end
  if staged.loot ~= nil then
    -- 0.9.0: "Beute zählt mit ihrem Wert" beim Ziel "Gold farmen". Beim Einschalten zählt nur Beute ab jetzt (Stand merken).
    if staged.loot and goal.mode ~= "loot" and ns.Farm and ns.Farm.lootBaseline then
      goal.lootBase = ns.Farm.lootBaseline()
    elseif not staged.loot then
      goal.lootBase = nil
    end
    goal.mode = staged.loot and "loot" or nil
  end
  if staged.target ~= nil then
    if goal.target ~= staged.target then
      goal.announced = nil -- neuer Zielwert: wird er erreicht, meldet sich das Ziel neu
      goal.doneAt = nil
      goal.eta = nil -- 0.13.0: der Verlauf der Restzeit beginnt neu
    end
    goal.target = staged.target
    if goal.span == "today" then
      goal.milestones = {} -- mit neuem Zielwert gelten die Schwellen neu
    end
  end
  Goals.invalidate()
  return true
end

-- Zähler um delta erhöhen oder senken (nie unter 0, nie über 100.000). Liefert true oder false und einen Fehler-Schlüssel.
function Goals.adjustCount(uid, delta)
  local goal = Goals.byUid(uid)
  if not goal or goal.id ~= "counter" or type(delta) ~= "number" or delta ~= delta then
    return false, "goalErrKind"
  end
  local value = math.max(0, math.min(MAX_COUNT, math.floor((goal.count or 0) + delta)))
  return Goals.update(uid, { count = value })
end

---------------------------------------------------------------------------
-- Tageswechsel: abgelaufene Heute-Ziele
---------------------------------------------------------------------------

-- Misst die offenen Heute-Ziele einmal frisch (auch wenn Leiste und Meldungen aus sind und niemand die Liste liest): Der Tageswechsel
-- entscheidet nach dem zuletzt gemessenen Stand ("lastDone"). Läuft jede Minute vor dem Tageswechsel und vor dem Logout.
-- Verwirft den Zwischenspeicher, ohne die Oberfläche zu benachrichtigen. Im Kampf passiert nichts. Liefert true, wenn gemessen wurde.
function Goals.measure()
  if ns.inCombat() or not ns.db then
    return false
  end
  local list = stored()
  if not list then
    return false
  end
  local today = ns.dayKey()
  local open = false
  for _, goal in ipairs(list) do
    if goal.span == "today" and goal.day == today then
      open = true
      break
    end
  end
  if not open then
    return false
  end
  cache = nil
  Goals.list()
  return true
end

-- Liest alle Ziele einmal frisch (0.13.0): So entstehen die Messpunkte der Restzeit (Goals/Eta.lua) auch, wenn kein Fenster offen ist.
-- Verwirft den Zwischenspeicher, ohne die Oberfläche zu benachrichtigen. Im Kampf passiert nichts. Liefert true, wenn gemessen wurde.
function Goals.measureAll()
  if ns.inCombat() or not ns.db then
    return false
  end
  cache = nil
  Goals.list()
  return true
end

-- Wendet den Tageswechsel an (Tag beginnt um 6 Uhr, siehe ns.dayKey): Abgelaufene, erreichte Heute-Ziele verschwinden still
-- (sie bleiben im Verlauf), abgelaufene, offene kommen in GoalHubDB.carryOver ("Gestern offen"). Langfristige Ziele laufen nie ab.
-- Im Kampf passiert nichts. Liefert die Zahl der behandelten Ziele.
function Goals.rollover()
  if ns.inCombat() or not ns.db then
    return 0
  end
  local list = stored()
  if not list then
    return 0
  end
  local today = ns.dayKey()
  local expired = {}
  for index, goal in ipairs(list) do
    if goal.span == "today" and goal.day ~= today then
      expired[#expired + 1] = index
    end
  end
  if #expired == 0 then
    return 0
  end
  local ctx = buildContext()
  local carry = carryList()
  local pending = {}
  for position = #expired, 1, -1 do
    local index = expired[position]
    local goal = list[index]
    local def = Goals.defs[goal.id]
    local done, title
    if def and not def.manual and goal.lastDay == goal.day and goal.lastDone ~= nil then
      -- Es zählt der zuletzt am eigenen Tag gemessene Stand, nicht, was nach 6 Uhr im Spiel steht
      done = goal.lastDone
    else
      -- Von Hand geführte Ziele (und Ziele, die am eigenen Tag nie gemessen wurden): der Stand jetzt
      local rec = (goal.char == "*") and true or ctx.chars[goal.char]
      done = false
      if def and rec then
        local ok, raw = ns.safe("goal:" .. tostring(goal.id), def.evaluate, goal, ctx)
        if ok and type(raw) == "table" and raw.done == true and not raw.unavailable then
          done = true
        end
      end
    end
    if done and not goal.announced then
      goal.announced = true
      goal.doneAt = goal.doneAt or nowTime()
      title = goal.text or (def and L[def.titleKey]) or tostring(goal.id)
      local rec = (goal.char == "*") and true or ctx.chars[goal.char] -- kontoweite Ziele ("*") haben keinen Charakter, der Titel kommt trotzdem aus der Art
      if def and rec then
        local ok, raw = ns.safe("goal:" .. tostring(goal.id), def.evaluate, goal, ctx)
        if ok and type(raw) == "table" then
          title = normalizeResult(def, raw).title
        end
      end
      addHistory(goal, title)
    end
    table.remove(list, index)
    if not done and carry then
      goal.milestones, goal.doneAt, goal.announced, goal.lastDone, goal.lastDay = nil, nil, nil, nil, nil
      goal.eta = nil -- 0.13.0: der Verlauf der Restzeit gilt nicht für einen neuen Tag
      table.insert(pending, 1, goal) -- die Schleife läuft rückwärts: so bleibt die Reihenfolge, in der sie angelegt wurden
    end
  end
  for _, goal in ipairs(pending) do
    carry[#carry + 1] = goal
  end
  while carry and #carry > MAX_CARRY do
    table.remove(carry, 1)
  end
  Goals.invalidate()
  return #expired
end

-- "Gestern offen": die abgelaufenen, offenen Heute-Ziele (Liste der gespeicherten Ziele, älteste zuerst)
function Goals.carryOver()
  return carryList() or {}
end

-- "Gestern offen" für die Oberfläche (Teil B): je Ziel { uid, goal, title, summary, valueText, progress }. Der Titel kommt aus der
-- Art (Nutzertexte bleiben, wie sie sind); wirft die Art einen Fehler oder lässt sich nichts lesen, steht ein neutraler Titel da.
-- Im Kampf liefert die Funktion eine leere Liste (es wird nichts gelesen).
function Goals.carryEntries()
  local out = {}
  if ns.inCombat() or not ns.db then
    return out
  end
  local carry = carryList()
  if not carry or #carry == 0 then
    return out
  end
  local ctx = buildContext()
  for _, goal in ipairs(carry) do
    local def = Goals.defs[goal.id] or UNKNOWN_DEF
    local rec = (goal.char == "*") and true or ctx.chars[goal.char]
    local result
    if rec then
      local ok, raw = ns.safe("goal:" .. tostring(goal.id), def.evaluate, goal, ctx)
      if ok and type(raw) == "table" then
        result = normalizeResult(def, raw)
      end
    end
    result = result or normalizeResult(def, { progress = 0, unavailable = "reasonGoalFailed" })
    out[#out + 1] = {
      uid = goal.uid, goal = goal, title = result.title or "", summary = result.summary, valueText = result.valueText,
      progress = result.progress, unavailable = result.unavailable,
    }
  end
  return out
end

-- Nimmt ein Ziel aus "Gestern offen" wieder auf: ein neues Heute-Ziel mit demselben Zielwert und neuen Startwerten.
-- Liefert das neue Ziel oder nil und einen Fehler-Schlüssel (dann bleibt das alte stehen).
function Goals.resume(uid)
  local carry = carryList()
  for index, old in ipairs(carry or {}) do
    if old.uid == uid then
      local free = (old.id == "counter" or old.id == "check")
      local goal, err = Goals.create({
        id = old.id, span = "today", char = old.char, param = old.param, target = old.target, mode = old.mode,
        text = free and old.text or nil, title = (not free) and old.text or nil, note = old.note,
      })
      if goal then
        goal.favorite = old.favorite
        table.remove(carry, index)
        Goals.invalidate()
      end
      return goal, err
    end
  end
  return nil, "goalErrKind"
end

-- Alle aus "Gestern offen" wieder aufnehmen. Liefert die Zahl der aufgenommenen Ziele und die Zahl der Ziele, die nicht gingen.
-- Ging etwas nicht (zum Beispiel im Kampf), steht eine Zeile im Chat; die nicht aufgenommenen Ziele bleiben unter "Gestern offen".
function Goals.resumeAll()
  local uids = {}
  for _, old in ipairs(carryList() or {}) do
    uids[#uids + 1] = old.uid
  end
  local count, failed, firstErr = 0, 0, nil
  for _, uid in ipairs(uids) do
    local goal, err = Goals.resume(uid)
    if goal then
      count = count + 1
    else
      failed = failed + 1
      firstErr = firstErr or err
    end
  end
  if failed > 0 then
    ns.print(string.format(L.resumeAllFailed, failed, #uids, L[firstErr or "goalErrParam"] or L.goalErrParam))
  end
  return count, failed
end

-- "Weg damit": ein Ziel aus "Gestern offen" verwerfen
function Goals.dismissCarry(uid)
  local carry = carryList()
  for index, old in ipairs(carry or {}) do
    if old.uid == uid then
      table.remove(carry, index)
      Goals.invalidate()
      return true
    end
  end
  return false
end

-- Der Verlauf der erreichten Ziele (älteste zuerst, höchstens 200)
function Goals.history()
  return historyList() or {}
end

---------------------------------------------------------------------------
-- Hilfen für die Arten
---------------------------------------------------------------------------

-- Zuwachs bei Heute-Zielen: nie negativ (fällt der Wert unter den Startwert, zählt 0)
function Goals.gain(goal, value)
  local base = type(goal.base) == "number" and goal.base or value
  return math.max(0, value - base)
end

-- "2.100 / 3.000"
function Goals.numberText(current, target)
  return ns.formatNumber(current) .. " / " .. ns.formatNumber(target)
end

-- Anzahl eines Gegenstands bei einem Charakter: Summe über Taschen, Bank und Post aus dem Bestand.
-- Liefert die Summe und { bags, bank, mail, bankKnown, bagsKnown }.
function Goals.countItem(rec, itemID)
  local info = { bags = 0, bank = 0, mail = 0, bankKnown = type(rec.bank) == "table", bagsKnown = type(rec.bags) == "table" }
  for _, container in ipairs({ "bags", "bank", "mail" }) do
    for _, item in ipairs(type(rec[container]) == "table" and rec[container] or {}) do
      if type(item) == "table" and item.id == itemID then
        info[container] = info[container] + (tonumber(item.count) or 1)
      end
    end
  end
  -- 0.12.0 (Fassung 2): der Schlüsselbund (rec.keyring) zählt als Tasche
  for _, item in ipairs(type(rec.keyring) == "table" and rec.keyring or {}) do
    if type(item) == "table" and item.id == itemID then
      info.bags = info.bags + (tonumber(item.count) or 1)
    end
  end
  return info.bags + info.bank + info.mail, info
end

-- Beschädigte Einträge fliegen beim Laden raus, alte Ziele bekommen uid und Zeitraum
ns.addHook("init", function()
  stored()
  carryList()
end)

-- Der Tageswechsel wird beim Einloggen geprüft und danach einmal je Minute (nie im Kampf). Fehlt ein Zeitgeber,
-- führt ns.schedule sofort aus: dann sorgt "ticking" dafür, dass es bei einem Lauf bleibt.
local ticking = false

local function tick()
  if ticking then
    return
  end
  ticking = true
  -- Geschützt: ein Fehler im Tageswechsel darf weder den Zeitgeber noch "ticking" festhalten
  ns.safe("goalsMeasure", Goals.measure) -- erst messen, dann wechseln: sonst fehlt der Stand des alten Tages
  ns.safe("goalsRollover", Goals.rollover)
  ns.safe("goalsRolloverSchedule", ns.schedule, "goalsRollover", 60, tick)
  ticking = false
end

ns.addHook("enterWorld", function(start)
  if start then
    tick()
  end
end)

-- Die Auswertung hängt am Bestand der Schätze: ändert er sich, ändern sich auch die Ziele
if ns.Treasures then
  ns.Treasures.addListener(Goals.invalidate)
end
ns.addHook("language", Goals.invalidate)
