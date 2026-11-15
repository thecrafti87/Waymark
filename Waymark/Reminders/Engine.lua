local ADDON, ns = ...

-- Erinnerungen (0.5.0): Dinge, die verfallen oder wieder bereit sind, über alle eigenen Charaktere.
-- Quellen (Reminders/*.lua) melden sich mit ns.Reminders.register an. Diese Datei verwaltet die Liste, das Wegklicken
-- ("Erledigt" nur für diesen Fall) und den Kurzbericht beim Einloggen.
-- Erinnerungen LESEN nur: sie verändern nichts im Spiel (darum braucht es hier nicht die Schicht ns.Act).
--
-- Ein Eintrag der Liste: { key, text, char, due = Zeit oder nil, urgent = bool, kind, minutes, benefit, forMe = bool,
--   source = Quellenkennung, count = Anzahl (z. B. Briefe), name = Name (z. B. Abklingzeit) }

local Compat = ns.Compat
local L = ns.L

local Reminders = { sources = {}, order = {}, listeners = {}, summaryDone = false }
ns.Reminders = Reminders

local cache = nil
local KEEP_DISMISSED_SECONDS = 60 * 86400

-- Ist die Quelle eingeschaltet? Vorgabe: an.
function Reminders.enabled(name)
  local set = ns.db and ns.db.settings.reminders
  if type(set) ~= "table" then
    return true
  end
  return set[name] ~= false
end

-- Meldet eine Quelle an: { id, setting = Schalter, order, run = function(ctx) -> Liste von Einträgen }
function Reminders.register(def)
  if type(def) ~= "table" or not def.id then
    return
  end
  if not Reminders.sources[def.id] then
    table.insert(Reminders.order, def.id)
  end
  Reminders.sources[def.id] = def
  table.sort(Reminders.order, function(a, b)
    local oa, ob = Reminders.sources[a].order or 0, Reminders.sources[b].order or 0
    if oa ~= ob then
      return oa < ob
    end
    return a < b
  end)
  cache = nil
end

function Reminders.addListener(fn)
  table.insert(Reminders.listeners, fn)
end

-- Die Liste ist veraltet (neue Daten, Schalter gewechselt, weggeklickt)
function Reminders.invalidate()
  cache = nil
  if ns.Planner then
    ns.Planner.invalidate() -- der Planer nimmt Erinnerungen als Kandidaten auf
  end
  for _, fn in ipairs(Reminders.listeners) do
    ns.safe("reminders:listener", fn)
  end
end

-- Ein kleines eigenes Hilfsstück für Quellen mit Ereignissen (ein Frame, nur die gerade nötigen Ereignisse)
function Reminders.newEventFrame(label, handlers)
  local ok, frame = pcall(CreateFrame, "Frame")
  if not ok or type(frame) ~= "table" then
    return nil
  end
  frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if handler then
      ns.safe(label .. ":" .. event, handler, ...)
    end
  end)
  return frame
end

function Reminders.setEvents(frame, events, wanted)
  if not frame then
    return
  end
  for _, event in ipairs(events) do
    if wanted then
      pcall(frame.RegisterEvent, frame, event) -- Annahme, im Spiel prüfen: nicht jedes Ereignis gibt es in Forever
    else
      pcall(frame.UnregisterEvent, frame, event)
    end
  end
end

---------------------------------------------------------------------------
-- Die Liste
---------------------------------------------------------------------------

-- Sortiert: dringende zuerst, dann nach Fälligkeit (ohne Datum zuletzt), dann nach Text
local function better(a, b)
  if a.urgent ~= b.urgent then
    return a.urgent
  end
  local da, db = a.due or math.huge, b.due or math.huge
  if da ~= db then
    return da < db
  end
  return a.text < b.text
end

-- Die Erinnerungen: sortiert, ohne Weggeklicktes. Liest nichts aus dem Spiel (die Quellen arbeiten mit gemerkten Daten),
-- darum geht das auch im Kampf.
function Reminders.list()
  if cache then
    return cache
  end
  local out = {}
  if not ns.db then
    return out
  end
  local me = ns.charKey()
  local ctx = { now = time(), me = me, chars = ns.db.chars }
  for _, id in ipairs(Reminders.order) do
    local source = Reminders.sources[id]
    if Reminders.enabled(source.setting or id) then
      local ok, items = ns.safe("reminders:" .. id, source.run, ctx)
      if ok and type(items) == "table" then
        for _, item in ipairs(items) do
          if type(item) == "table" and item.key and item.text and not ns.db.dismissed[item.key] then
            item.source = id
            item.forMe = (item.char == me)
            item.urgent = item.urgent == true
            out[#out + 1] = item
          end
        end
      end
    end
  end
  table.sort(out, better)
  cache = out
  return out
end

-- "Erledigt" für diesen Fall: der Schlüssel enthält das Fälligkeitsdatum, die nächste Erinnerung hat einen neuen Schlüssel
function Reminders.dismiss(key)
  if ns.db and type(key) == "string" then
    ns.db.dismissed[key] = time()
    Reminders.invalidate()
  end
end

-- Alte Weggeklickte räumen auf
ns.addHook("init", function()
  local now = time()
  for key, stamp in pairs(ns.db.dismissed) do
    if type(stamp) ~= "number" or now - stamp > KEEP_DISMISSED_SECONDS then
      ns.db.dismissed[key] = nil
    end
  end
end)

-- Ein Schalter hat gewechselt (Hub): Quellen melden ihre Ereignisse neu an
local switchListeners = {}

function Reminders.onSwitch(fn)
  table.insert(switchListeners, fn)
end

function Reminders.setEnabled(name, on)
  if not ns.db then
    return
  end
  if type(ns.db.settings.reminders) ~= "table" then
    ns.db.settings.reminders = {}
  end
  ns.db.settings.reminders[name] = on and true or false
  for _, fn in ipairs(switchListeners) do
    ns.safe("reminders:switch", fn, name, on and true or false)
  end
  Reminders.invalidate()
end

---------------------------------------------------------------------------
-- Kurzbericht beim Einloggen
---------------------------------------------------------------------------

-- Baut die Chat-Zeile (oder nil, wenn es nichts zu sagen gibt)
function Reminders.summaryText()
  local parts = {}
  local finds = ns.Treasures and ns.Treasures.find() or {}
  local treasures = 0
  for _, find in ipairs(finds) do
    if find.action ~= "shopping" then
      treasures = treasures + 1
    end
  end
  if treasures > 0 then
    parts[#parts + 1] = (treasures == 1) and L.sumTreasureOne or string.format(L.sumTreasures, treasures)
  end
  local letters, ready, other = 0, {}, 0
  for _, item in ipairs(Reminders.list()) do
    if item.source == "mail" then
      letters = letters + (item.count or 1)
    elseif item.source == "cooldowns" and item.name then
      ready[#ready + 1] = item.name
    elseif item.urgent or item.source == "upkeep" then
      other = other + 1
    end
  end
  if letters > 0 then
    parts[#parts + 1] = (letters == 1) and L.sumMailOne or string.format(L.sumMails, letters)
  end
  for i = 1, math.min(#ready, 2) do
    parts[#parts + 1] = string.format(L.sumReady, ready[i])
  end
  if #ready > 2 then
    parts[#parts + 1] = string.format(L.sumReadyMore, #ready - 2)
  end
  if other > 0 then
    parts[#parts + 1] = L.sumUpkeep
  end
  if #parts == 0 then
    return nil
  end
  return string.format(L.sumLine, table.concat(parts, ", "))
end

-- Einmal je Sitzung, nur wenn es etwas gibt, abschaltbar. Im Kampf wird verschoben.
function Reminders.showSummary()
  if Reminders.summaryDone or not Reminders.enabled("loginSummary") then
    return
  end
  if ns.inCombat() then
    ns.afterCombat(Reminders.showSummary)
    return
  end
  Reminders.summaryDone = true
  local text = Reminders.summaryText()
  if text then
    ns.print(text)
  end
end

local SUMMARY_DELAY = 5

local engineHandlers = {}

function engineHandlers.PLAYER_ENTERING_WORLD()
  if Reminders.summaryScheduled then
    return
  end
  Reminders.summaryScheduled = true
  ns.after(SUMMARY_DELAY, Reminders.showSummary)
end

local engineFrame

ns.addHook("init", function()
  engineFrame = Reminders.newEventFrame("reminders", engineHandlers)
  Reminders.setEvents(engineFrame, { "PLAYER_ENTERING_WORLD" }, true)
end)

-- Neue Bestandsdaten ändern die Liste
ns.Treasures.addListener(function()
  cache = nil
end)
