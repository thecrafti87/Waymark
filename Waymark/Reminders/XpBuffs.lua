local ADDON, ns = ...

-- Erinnerung "EXP-Buffs" (0.7.1): Bis zur höchsten Stufe (60) zeigt Waymark, welche Erfahrungs-Boni gerade fehlen: Essen mit EXP-Bonus,
-- Schlafsack und Erholung (Ausgeruht). Nur der aktuelle Charakter, nur außerhalb des Kampfes, nur unter Stufe 60.
-- Geprüft beim Einloggen, nach Kampfende, bei Aura-Änderungen des Spielers, Stufenaufstieg, Rast, Taschenänderung und
-- einmal je Minute (leise, nur außerhalb des Kampfes, für "läuft bald ab"). Alles entprellt.
-- Zeigt sich als Abschnitt "EXP-Buffs" oben in der Leiste "Meine Ziele" (GoalBar.lua), als Erinnerung im Planer und als kurze Meldung
-- (Toast.note), wenn Essen oder Schlafsack ablaufen. Waymark ändert dabei nichts im Spiel.

local Compat = ns.Compat
local L = ns.L
local Reminders = ns.Reminders

local XpBuffs = { state = nil, lastCheck = nil, level = nil, maxLevel = nil }
ns.XpBuffs = XpBuffs

-- Annahme aus Recherche 2026-11-20, im Spiel prüfen: alle Nummern, Werte und Dauern dieser Datei
local FOOD_AURA = 1243969 -- Essen mit EXP-Bonus ("Well Fed"): +5 % Erfahrung für getötete Gegner, etwa 15 Minuten, weg beim Tod
local BAG_AURA = 429959 -- Buff des Schlafsacks ("Well-Rested") mit 1 bis 3 Stapeln: +1 % je Stapel, 1 bis 2 Stunden, bleibt beim Tod
local BAG_ITEM = 211527 -- der Gegenstand "Cozy Sleeping Bag"; man bekommt ihn über eine Questreihe ab Stufe 14
local BAG_QUEST_LEVEL = 14
local BAG_MAX_STACKS = 3
local TENT_LEATHER = 20 -- Lagerzelt: Lederverarbeitung 20, am Lagerfeuer, füllt die Erholung auf 5 % einer Stufe auf
local TENT_REST_LIMIT = 5 -- Prozent einer Stufe
local FALLBACK_LEVEL = 60 -- höchste Stufe, wenn das Spiel keine nennt (und nie mehr als 60)
local SOON_SECONDS = 120 -- "läuft bald ab": noch 2 Minuten oder weniger
local TICK_SECONDS = 60 -- leiser Zeitgeber
local MIN_GAP = 5 -- Sekunden zwischen zwei Prüfungen nach Ereignissen
local REST_ICON = "Interface\\Icons\\Spell_Nature_Sleep" -- Annahme, im Spiel prüfen: dieses Symbol gibt es
local FALLBACK_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
-- Lederverarbeitung erkennt Waymark an der Nummer der Fertigkeit (SkillLine 165, sprachunabhängig; Annahme, im Spiel prüfen, dass die
-- Berufsdaten die Nummer liefern). Liefert das Spiel keine Nummer, bleibt der Namensvergleich als Rückfall:
-- Annahme, im Spiel prüfen: so heißt der Beruf Lederverarbeitung in der Sprache des Spiels (Waymark merkt nur die Namen)
local LEATHER_SKILL_LINE = 165
local LEATHER_NAMES = {
  ["leatherworking"] = true, ["lederverarbeitung"] = true, ["travail du cuir"] = true, ["peletería"] = true,
  ["conciatura"] = true, ["couraria"] = true, ["кожевничество"] = true,
}

local EVENTS = { "PLAYER_REGEN_ENABLED", "UNIT_AURA", "PLAYER_LEVEL_UP", "PLAYER_UPDATE_RESTING", "BAG_UPDATE_DELAYED", "PLAYER_DEAD" }

---------------------------------------------------------------------------
-- Zeitangaben
---------------------------------------------------------------------------

-- "12 min", "1 h 5 min", "unter 1 min"
local function timeText(seconds)
  if type(seconds) ~= "number" or seconds < 60 then
    return L.xpTimeUnder
  end
  local minutes = math.floor(seconds / 60)
  if minutes < 60 then
    return string.format(L.xpTimeMinutes, minutes)
  end
  return string.format(L.xpTimeHours, math.floor(minutes / 60), minutes % 60)
end

-- Verbleibende Sekunden einer Aura (aus ihrer Ablaufzeit und der Uhr) oder nil. Liest nichts aus dem Spiel außer der Uhr.
local function remainingOf(aura)
  if type(aura) == "table" and aura.expires then
    return math.max(0, aura.expires - GetTime())
  end
  return nil
end

---------------------------------------------------------------------------
-- Lesen (nie im Kampf)
---------------------------------------------------------------------------

local function highestLevel()
  local api = Compat.maxLevel()
  if api and api > 0 then
    return math.min(FALLBACK_LEVEL, api)
  end
  return FALLBACK_LEVEL
end

-- Hat der Charakter Lederverarbeitung ab 20? Aus den Berufsdaten, die Waymark schon liest (kein eigener Zugriff aufs Spiel).
local function leatherSkilled(rec)
  for _, profession in ipairs(type(rec) == "table" and type(rec.professions) == "table" and rec.professions or {}) do
    local name = type(profession) == "table" and type(profession.name) == "string" and string.lower(profession.name) or nil
    -- Nummer der Fertigkeit, der Name gilt immer als Rückfall (auch wenn eine Nummer kommt)
    local isLeather = (type(profession) == "table" and tonumber(profession.id) == LEATHER_SKILL_LINE) or (name ~= nil and LEATHER_NAMES[name] == true)
    if isLeather and (tonumber(profession.rank) or 0) >= TENT_LEATHER then
      return true
    end
  end
  return false
end

-- Anzahl der Schlafsäcke in den Taschen: zuerst das Spiel, sonst die gemerkten Taschen. nil = unbekannt.
local function sleepingBags(rec)
  local count = Compat.itemCount(BAG_ITEM)
  if count then
    return count
  end
  if type(rec) == "table" and type(rec.bags) == "table" then
    local sum = 0
    for _, entry in ipairs(rec.bags) do
      if type(entry) == "table" and entry.id == BAG_ITEM then
        sum = sum + (tonumber(entry.count) or 1)
      end
    end
    return sum
  end
  return nil
end

---------------------------------------------------------------------------
-- Meldung, wenn ein Buff abläuft (je Buff höchstens einmal je Ablauf)
---------------------------------------------------------------------------

local tracks = { food = { wasActive = false, notified = false }, bag = { wasActive = false, notified = false } }

local function resetTracks()
  for _, track in pairs(tracks) do
    track.wasActive, track.notified = false, false
  end
end

-- Beim Tod geht nur das Essen verloren; der Schlafsack-Buff bleibt (laut Recherche, im Spiel prüfen),
-- seine Meldung darf deshalb nicht ein zweites Mal kommen
local function resetFoodTrack()
  tracks.food.wasActive, tracks.food.notified = false, false
end

-- Merkt den Zustand eines Buffs und liefert "soon" (+ Restsekunden) oder "gone", wenn jetzt gemeldet werden soll.
-- aura: Tabelle (aktiv), false (lesbar nicht da) oder nil (unbekannt: nichts ändert sich).
local function follow(name, aura)
  if aura == nil then
    return nil
  end
  local track = tracks[name]
  local kind, left
  if aura then
    left = remainingOf(aura)
    if left and left <= SOON_SECONDS then
      if not track.notified then
        track.notified = true
        kind = "soon"
      end
    else
      track.notified = false -- frisch oder erneuert: ein neuer Ablauf beginnt
    end
    track.wasActive = true
  else
    if track.wasActive and not track.notified then
      kind = "gone"
    end
    track.wasActive, track.notified = false, false
  end
  return kind, left
end

local MESSAGES = {
  food = { soon = "xpMsgFoodSoon", gone = "xpMsgFoodGone" },
  bag = { soon = "xpMsgBagSoon", gone = "xpMsgBagGone" },
}

local function announce(name, kind, left)
  if not kind or not ns.Toast or not ns.Toast.note then
    return
  end
  local key = MESSAGES[name][kind]
  if kind == "soon" then
    ns.Toast.note(string.format(L[key], timeText(left)))
  else
    ns.Toast.note(string.format(L[key]))
  end
end

---------------------------------------------------------------------------
-- Zustand
---------------------------------------------------------------------------

local lastReminderSignature, lastViewSignature

local function flagText(value)
  if value == nil then
    return "?"
  end
  return value and "1" or "0"
end

-- Eine Aura als Zeichen: "?" unbekannt, "0" fehlt, "1" aktiv
local function auraFlag(aura)
  if aura == nil then
    return "?"
  end
  return aura and "1" or "0"
end

-- Unterschrift dessen, was die Erinnerungen ändert (nur dann wird die Liste neu gerechnet)
local function reminderSignature(state)
  if not state then
    return "none"
  end
  return table.concat({ auraFlag(state.food), state.bagShown and auraFlag(state.bag) or "-", flagText(state.bagHave), flagText(state.tent) }, "|")
end

-- Unterschrift dessen, was die Leiste zeigt (auch Stapel, Restminuten und Erholung)
local function viewSignature(state)
  if not state then
    return "none"
  end
  local parts = { reminderSignature(state) }
  for _, aura in ipairs({ state.food or false, state.bag or false }) do
    parts[#parts + 1] = aura and (tostring(aura.stacks) .. ":" .. tostring(math.floor((remainingOf(aura) or -60) / 60))) or "-"
  end
  parts[#parts + 1] = state.restedPct and tostring(math.floor(state.restedPct)) or "?"
  return table.concat(parts, "|")
end

local function publish()
  local state = XpBuffs.state
  local reminderSig, viewSig = reminderSignature(state), viewSignature(state)
  if reminderSig ~= lastReminderSignature then
    lastReminderSignature = reminderSig
    Reminders.invalidate()
  end
  if viewSig ~= lastViewSignature then
    lastViewSignature = viewSig
    if ns.GoalBar then
      ns.GoalBar.scheduleRefresh()
    end
  end
end

local function clearState()
  XpBuffs.state = nil
  resetTracks()
  publish()
end

-- Liest den Zustand des aktuellen Charakters. Im Kampf wird nichts gelesen.
function XpBuffs.check()
  if not Reminders.enabled("xpbuffs") then
    return
  end
  if ns.inCombat() then
    return
  end
  local key = ns.charKey()
  if not key then
    return
  end
  XpBuffs.lastCheck = GetTime()
  local level = Compat.playerLevel()
  local maxLevel = highestLevel()
  XpBuffs.level, XpBuffs.maxLevel = level, maxLevel
  if not level or level >= maxLevel then
    clearState() -- ab der höchsten Stufe verschwindet alles
    return
  end
  local okDead, dead = Compat.try("UnitIsDeadOrGhost", "player")
  if okDead and dead == true then
    resetFoodTrack() -- tot: das Essen ist weg, aber das ist keine Meldung wert
    if XpBuffs.state and XpBuffs.state.char == key and XpBuffs.state.food then
      XpBuffs.state.food = false -- die Leiste soll nicht weiter "noch X min" zeigen
      publish()
    end
    return
  end
  local rec = ns.db and ns.db.chars[key]
  local state = { char = key, level = level, maxLevel = maxLevel }
  state.food = Compat.playerAura(FOOD_AURA)
  state.bagShown = level >= BAG_QUEST_LEVEL
  if state.bagShown then
    state.bag = Compat.playerAura(BAG_AURA)
    local count = sleepingBags(rec)
    if count ~= nil then
      state.bagHave = count > 0
    end
  end
  local rested = Compat.restedXP()
  local _, xpMax = Compat.experience()
  if rested and xpMax and xpMax > 0 then
    state.restedPct = rested / xpMax * 100
  elseif rested == 0 then
    state.restedPct = 0
  end
  state.tent = leatherSkilled(rec) and state.restedPct ~= nil and state.restedPct < TENT_REST_LIMIT or false
  XpBuffs.state = state
  local foodKind, foodLeft = follow("food", state.food)
  local bagKind, bagLeft
  if state.bagShown then
    bagKind, bagLeft = follow("bag", state.bag) -- unter Stufe 14 gibt es keinen Schlafsack-Buff
  end
  publish()
  announce("food", foodKind, foodLeft)
  announce("bag", bagKind, bagLeft)
end

---------------------------------------------------------------------------
-- Die Zeilen der Leiste
---------------------------------------------------------------------------

local icons = {}

local function icon(id)
  if icons[id] then
    return icons[id]
  end
  local found
  if id == "food" then
    found = Compat.spellIcon(FOOD_AURA)
  elseif id == "bag" then
    found = Compat.itemIcon(BAG_ITEM) or Compat.spellIcon(BAG_AURA)
  else
    found = REST_ICON
  end
  if found then
    icons[id] = found
    return found
  end
  return FALLBACK_ICON
end

-- Die Zeilen des Abschnitts "EXP-Buffs": { id, name, text, detail, role, active, explain }. role: "doneText" (aktiv), "hint" (fehlt oder läuft bald ab).
-- Liefert nil, wenn nichts zu zeigen ist (Schalter aus, Stufe 60, nichts bekannt). Liest nichts aus dem Spiel außer den Symbolen.
function XpBuffs.rows()
  local state = XpBuffs.state
  if not state or not Reminders.enabled("xpbuffs") then
    return nil
  end
  local rows = {}
  if state.food ~= nil then
    local row = { id = "food", name = L.xpNameFood, explain = string.format(L.xpTipFood), icon = icon("food") }
    if state.food then
      local left = remainingOf(state.food)
      row.active = true
      row.text = left and string.format(L.xpFoodOn, timeText(left)) or string.format(L.xpFoodOnNoTime)
      row.role = (left and left <= SOON_SECONDS) and "hint" or "doneText"
    else
      row.text, row.role = L.xpFoodOff, "hint"
    end
    rows[#rows + 1] = row
  end
  if state.bagShown and state.bag ~= nil then
    local row = { id = "bag", name = L.xpNameBag, explain = string.format(L.xpTipBag), icon = icon("bag") }
    if state.bag then
      local left = remainingOf(state.bag)
      local stacks = math.min(state.bag.stacks or 1, BAG_MAX_STACKS)
      row.active = true
      row.text = left and string.format(L.xpBagOn, stacks, timeText(left)) or string.format(L.xpBagOnNoTime, stacks)
      row.role = (left and left <= SOON_SECONDS) and "hint" or "doneText"
      if stacks < BAG_MAX_STACKS then
        row.detail = string.format(L.xpBagMore)
      end
    else
      row.role = "hint"
      row.text = (state.bagHave == false) and L.xpBagMissing or L.xpBagUse
    end
    rows[#rows + 1] = row
  end
  if state.restedPct ~= nil then
    local row = { id = "rested", name = L.xpNameRested, explain = string.format(L.xpTipRested), icon = icon("rested") }
    if state.restedPct > 0 then
      row.active = true
      row.text, row.role = string.format(L.xpRestOn, math.floor(state.restedPct + 0.5)), "doneText"
    else
      row.text, row.role = L.xpRestOff, "hint"
    end
    if state.tent then
      row.detail = L.xpTentHint
    end
    rows[#rows + 1] = row
  end
  if #rows == 0 then
    return nil
  end
  local active = 0
  for _, row in ipairs(rows) do
    if row.active then
      active = active + 1
    end
  end
  return rows, active
end

---------------------------------------------------------------------------
-- Erinnerungen (Planer)
---------------------------------------------------------------------------

local function run(ctx)
  local state = XpBuffs.state
  if not state or state.char ~= ctx.me then
    return {}
  end
  local out = {}
  local day = ns.dayKey(ctx.now) -- gilt für den Tag (beginnt um 6 Uhr Ortszeit, wie bei den Zielen): die nächste Erinnerung erscheint morgen wieder
  if state.food == false then
    out[#out + 1] = {
      key = "xpbuffs:food:" .. ctx.me .. ":" .. day, text = string.format(L.remindXpFood),
      char = ctx.me, kind = "other", minutes = 1, benefit = 70,
    }
  end
  if state.bagShown and state.bag == false then
    if state.bagHave == false then
      -- ohne Schlafsack gibt es nur den Hinweis auf die Questreihe (kein Planer-Kandidat: sie dauert länger als ein Handgriff)
      out[#out + 1] = {
        key = "xpbuffs:bagmissing:" .. ctx.me .. ":" .. day, text = string.format(L.remindXpBagMissing), char = ctx.me,
      }
    else
      out[#out + 1] = {
        key = "xpbuffs:bag:" .. ctx.me .. ":" .. day, text = string.format(L.remindXpBag),
        char = ctx.me, kind = "other", minutes = 1, benefit = 70,
      }
    end
  end
  if state.tent then
    out[#out + 1] = {
      key = "xpbuffs:tent:" .. ctx.me .. ":" .. day, text = string.format(L.remindXpTent),
      char = ctx.me, kind = "other", minutes = 2, benefit = 50,
    }
  end
  return out
end

Reminders.register({ id = "xpbuffs", setting = "xpbuffs", order = 35, run = run })

---------------------------------------------------------------------------
-- Ereignisse
---------------------------------------------------------------------------

local handlers = {}

-- Lohnt sich eine Prüfung? Ab der höchsten Stufe nicht (die Stufe kennt Waymark von der letzten Prüfung; ohne Prüfung gilt: ja).
local function relevant()
  if not Reminders.enabled("xpbuffs") then
    return false
  end
  return not (XpBuffs.level and XpBuffs.maxLevel and XpBuffs.level >= XpBuffs.maxLevel)
end

-- Eine entprellte Prüfung: höchstens eine anstehend, höchstens alle paar Sekunden, nie im Kampf (dann kommt sie nach Kampfende)
local function request(force)
  if not (force or relevant()) then
    return
  end
  local gap = XpBuffs.lastCheck and (GetTime() - XpBuffs.lastCheck) or MIN_GAP
  ns.schedule("xpbuffs", math.max(2, MIN_GAP - gap), function()
    if ns.inCombat() then
      return -- im Kampf wird nichts gelesen; nach Kampfende kommt PLAYER_REGEN_ENABLED
    end
    XpBuffs.check()
  end)
end

function handlers.PLAYER_REGEN_ENABLED()
  request()
end

function handlers.UNIT_AURA(unit)
  if ns.inCombat() then
    return -- im Kampf wird nichts gelesen, auch nichts aus dem Ereignis
  end
  if Compat.str(unit) == "player" then
    request()
  end
end

function handlers.PLAYER_LEVEL_UP()
  request(true) -- auch ab der höchsten Stufe: dort räumt die Prüfung auf
end

function handlers.PLAYER_UPDATE_RESTING()
  request()
end

function handlers.BAG_UPDATE_DELAYED()
  request() -- der Schlafsack kann in die Taschen gekommen oder daraus verschwunden sein
end

function handlers.PLAYER_DEAD()
  resetFoodTrack() -- Essen geht beim Tod verloren: das soll keine Meldung ergeben
end

-- Der leise Zeitgeber: einmal je Minute außerhalb des Kampfes (für "läuft bald ab" und die Restzeit in der Leiste)
local chain = 0

local function tick(id)
  if id ~= chain or not relevant() then
    return
  end
  if not ns.inCombat() then
    XpBuffs.check()
  end
  ns.after(TICK_SECONDS, function()
    tick(id)
  end)
end

local function startTicks()
  chain = chain + 1
  local id = chain
  ns.after(TICK_SECONDS, function()
    tick(id)
  end)
end

local loginWaiting = false

ns.addHook("enterWorld", function(start)
  if not start or loginWaiting or not Reminders.enabled("xpbuffs") then
    return -- Ladebildschirme lesen nichts; mehrere Starts hintereinander ergeben eine einzige Prüfung
  end
  loginWaiting = true
  ns.after(3, function()
    loginWaiting = false
    XpBuffs.check()
    startTicks()
  end)
end)

local frame

local function applySwitch()
  local wanted = Reminders.enabled("xpbuffs")
  if wanted and not frame then
    frame = Reminders.newEventFrame("xpbuffs", handlers)
  end
  Reminders.setEvents(frame, EVENTS, wanted)
  XpBuffs.registered = wanted and frame ~= nil
  if wanted then
    request(true)
    startTicks()
  else
    chain = chain + 1 -- der Zeitgeber läuft ins Leere
    clearState()
  end
end

Reminders.onSwitch(function(name)
  if name == "xpbuffs" then
    applySwitch()
  end
end)

ns.addHook("init", function()
  local wanted = Reminders.enabled("xpbuffs")
  if wanted and not frame then
    frame = Reminders.newEventFrame("xpbuffs", handlers)
  end
  Reminders.setEvents(frame, EVENTS, wanted)
  XpBuffs.registered = wanted and frame ~= nil
end)
