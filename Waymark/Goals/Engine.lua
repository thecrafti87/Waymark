local ADDON, ns = ...

-- Engine der Ziele (0.2.0): verwaltet die gewählten Ziele und wertet sie aus dem gespeicherten Bestand aus.
--
-- Ein Ziel (gespeichert in WaymarkDB.goals): { id, char = "Name-Realm" | "*", param, target, from }
-- Eine Definition (ns.Goals.register): { id, order, titleKey, explainKey, scope = "char"|"account",
--   options = function(ctx) -> Liste { label, goal } wählbarer Ausprägungen,
--   evaluate = function(goal, ctx) -> Ergebnis,
--   wantedQuests = optionale Liste von Quest-Nummern (oder Funktion, die sie liefert) }
-- Ergebnis: { title, progress = 0..1, done, summary, steps = { Schritt }, note = Schlüssel, unavailable = Schlüssel }
-- Schritt: { key, title, done, detail, hint, kind = "quest"|"dungeon"|"craft"|"gather"|"travel"|"buy"|"sell"|"level"|"other",
--   estMinutes = Zahl oder nil, benefit = 0..100, later = true bei Folgeschritten einer Kette }
-- Ausgewertet wird nur aus gespeicherten Daten, nie aus dem Spiel; im Kampf wird nichts neu berechnet.

local Compat = ns.Compat
local L = ns.L

local Goals = { defs = {}, order = {}, listeners = {} }
ns.Goals = Goals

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

-- Entfernt beschädigte Einträge (keine Tabelle oder ohne id), damit nichts davon ins Fenster dringt
local function cleanup(list)
  for index = #list, 1, -1 do
    local goal = list[index]
    if type(goal) ~= "table" or type(goal.id) ~= "string" then
      table.remove(list, index)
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
  return ns.db.goals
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
    steps = {},
  }
  for index, step in ipairs(type(result.steps) == "table" and result.steps or {}) do
    out.steps[#out.steps + 1] = normalizeStep(step, index)
  end
  return out
end

-- Die gewählten Ziele mit Ergebnis: Liste von
-- { index, goal, def, char, charName, result, stale, lastSeen } (in der Reihenfolge der Auswahl).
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
  for index, goal in ipairs(list) do
    local def = Goals.defs[goal.id]
    local rec = (goal.char == "*") and true or ctx.chars[goal.char]
    -- Ziele einer neueren Fassung (unbekannte id) und Ziele vergessener Charaktere werden übersprungen
    if def and rec then
      local ok, raw = ns.safe("goal:" .. tostring(goal.id), def.evaluate, goal, ctx)
      local result
      if ok and type(raw) == "table" then
        result = normalizeResult(def, raw)
      else
        result = normalizeResult(def, { progress = 0, unavailable = "reasonGoalFailed" })
      end
      local entry = { index = index, goal = goal, def = def, char = goal.char, result = result }
      if goal.char ~= "*" then
        entry.charName = rec.name or goal.char
        entry.lastSeen = lastSeen(rec)
        if goal.char ~= ctx.myKey and entry.lastSeen and ctx.now - entry.lastSeen > STALE_SECONDS then
          entry.stale = true
        end
      end
      out[#out + 1] = entry
    end
  end
  cache = out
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
-- Folgeschritte einer Kette (later) sind nicht dabei: nur der nächste Schritt ist dran.
function Goals.openSteps()
  local out = {}
  for _, entry in ipairs(Goals.list()) do
    for _, step in ipairs(entry.result.steps) do
      if not step.done and not step.later then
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
    taken[Goals.identity(goal)] = true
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
    if Goals.identity(existing) == Goals.identity(goal) then
      return false
    end
  end
  list[#list + 1] = { id = goal.id, char = goal.char, param = goal.param, target = goal.target, from = goal.from }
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
-- Danach legt Waymark nie wieder von selbst ein Ziel an.
function Goals.seedIfNeeded()
  if not ns.db or ns.db.settings.goalsSeeded then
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
local invalidateWaiting = false
function Goals.scheduleInvalidate()
  if invalidateWaiting then
    return
  end
  invalidateWaiting = true
  local scheduled = ns.after(0.5, function()
    invalidateWaiting = false
    Goals.invalidate()
  end)
  if not scheduled then
    invalidateWaiting = false
    Goals.invalidate()
  end
end

-- Beschädigte Einträge fliegen beim Laden raus
ns.addHook("init", function()
  stored()
end)

-- Die Auswertung hängt am Bestand der Schätze: ändert er sich, ändern sich auch die Ziele
if ns.Treasures then
  ns.Treasures.addListener(Goals.invalidate)
end
ns.addHook("language", Goals.invalidate)
