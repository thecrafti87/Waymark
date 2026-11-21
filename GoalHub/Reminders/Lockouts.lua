local ADDON, ns = ...

-- Raid-IDs (0.5.0): keine Erinnerung, sondern eine Anzeige im Reiter "Stand" je Charakter:
-- "Diese Woche erledigt: X (frei ab Mittwoch)". Gelesen wird nach dem Einloggen (RequestRaidInfo, höchstens einmal je Sitzung,
-- geschützt, nie im Kampf) und bei UPDATE_INSTANCE_INFO (entprellt). Abgelaufene Einträge fallen weg.

local Compat = ns.Compat
local L = ns.L
local Reminders = ns.Reminders

local Lockouts = { requested = false, waiting = false }
ns.Lockouts = Lockouts

local EVENTS = { "UPDATE_INSTANCE_INFO" }
local DEBOUNCE = 1
local REQUEST_DELAY = 6
local DAY_KEYS = { "daySun", "dayMon", "dayTue", "dayWed", "dayThu", "dayFri", "daySat" }

-- Gibt es mindestens ein Raid-Ziel? Dann werden Raid-IDs und Raid-Namen immer gelesen: Der Schalter "Raid-IDs" steuert nur die Anzeige.
local function hasRaidGoal()
  for _, goal in ipairs(type(ns.db) == "table" and type(ns.db.goals) == "table" and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "raid" then
      return true
    end
  end
  return false
end

-- 0.11.1: Öffnet jemand im Ziel-Assistenten die Zielart "Raid", obwohl die Anzeige "Raid-IDs" aus ist und es noch kein Raid-Ziel gibt, wird
-- einmal gelesen (Lockouts.probe): bis die Antwort da ist und gelesen wurde, gilt der Bedarf; danach fällt er wieder weg.
local probing = false

local function needed()
  return Reminders.enabled("lockouts") or hasRaidGoal() or probing
end
Lockouts.needed = needed

local applySwitch -- unten definiert

-- Liest die gespeicherten Instanzen (nur außerhalb des Kampfes) und merkt sie beim aktuellen Charakter
function Lockouts.read()
  if not needed() then
    return
  end
  if ns.inCombat() then
    ns.afterCombat(Lockouts.read)
    return
  end
  local key = ns.charKey()
  local rec = key and ns.db and ns.db.chars[key]
  if type(rec) ~= "table" then
    return
  end
  local okCount, count = Compat.try("GetNumSavedInstances")
  count = okCount and Compat.num(count) or nil
  if not count then
    return
  end
  local out = {}
  local now = time()
  for i = 1, math.min(count, 40) do
    -- (info[1] ist das "geklappt" von try.) Annahme, im Spiel prüfen: Name, ID, verbleibende Sekunden, Schwierigkeit,
    -- gesperrt, verlängert, Kennung, Raid ja/nein
    local info = Compat.pack(Compat.try("GetSavedInstanceInfo", i))
    local name, reset, locked, raid = Compat.str(info[2]), Compat.num(info[4]), Compat.knownFlag(info[6]), Compat.knownFlag(info[9])
    -- Annahme, im Spiel prüfen: info[12] = Zahl der Bosse, info[13] = besiegte Bosse (ohne die Zahlen gilt "im Raid gewesen")
    local bosses, defeated = Compat.num(info[12]), Compat.num(info[13])
    if name and reset and reset > 0 and locked ~= false then
      local entry = { name = name, resetAt = now + reset, raid = raid == true }
      if bosses and defeated and bosses > 0 and defeated >= 0 then
        entry.bosses, entry.defeated = math.floor(bosses), math.min(math.floor(defeated), math.floor(bosses))
      end
      out[#out + 1] = entry
    end
    -- 0.6.0: Raid-Namen merken (Ziel "Raid" bietet sie an)
    if name and raid == true and type(ns.db.raidNames) == "table" then
      ns.db.raidNames[name] = true
    end
  end
  rec.lockouts = out
  Reminders.invalidate()
  if ns.Goals then
    ns.Goals.scheduleInvalidate() -- das Ziel "Raid" hängt an den Raid-IDs
  end
  if probing then
    probing = false -- die einmalige Abfrage für den Ziel-Assistenten ist durch
    applySwitch()
  end
  local wizard = ns.GoalWizard
  if wizard and wizard.onRaidNames then
    ns.safe("lockouts:wizard", wizard.onRaidNames) -- die Raid-Namen sind da (oder weiterhin leer): der Assistent zeigt es
  end
end

local function readLater()
  ns.schedule("lockouts", DEBOUNCE, Lockouts.read)
end

-- Fragt das Spiel nach den Raid-IDs: höchstens einmal je Sitzung, nie im Kampf
function Lockouts.request()
  if Lockouts.requested or not needed() then
    return
  end
  if ns.inCombat() then
    ns.afterCombat(Lockouts.request)
    return
  end
  Lockouts.requested = true
  Compat.try("RequestRaidInfo") -- Annahme, im Spiel prüfen: die Antwort kommt als UPDATE_INSTANCE_INFO
end

local handlers = {}

local requestScheduled = false

ns.addHook("enterWorld", function(start)
  if not start or requestScheduled or Lockouts.requested or not needed() then
    return
  end
  requestScheduled = true
  ns.after(REQUEST_DELAY, function()
    requestScheduled = false
    Lockouts.request()
  end)
end)

function handlers.UPDATE_INSTANCE_INFO()
  readLater()
end

local frame

function applySwitch()
  local wanted = needed()
  if wanted and not frame then
    frame = Reminders.newEventFrame("lockouts", handlers)
  end
  if Lockouts.registered ~= (wanted and frame ~= nil) then
    Reminders.setEvents(frame, EVENTS, wanted)
  end
  Lockouts.registered = wanted and frame ~= nil
end

Reminders.onSwitch(function(name)
  if name == "lockouts" then
    applySwitch()
  end
end)

ns.addHook("init", applySwitch)

-- 0.11.1: Der Ziel-Assistent lässt die Raid-IDs einmal lesen (nie im Kampf: dann wartet die Abfrage das Kampfende ab). Liefert true, wenn eine
-- Abfrage gestartet wurde; false, wenn schon gelesen wird, die Daten ohnehin laufend gelesen werden oder die letzte Abfrage keine 20 Sekunden her ist.
local PROBE_GAP = 20
function Lockouts.probe()
  local now = time()
  if probing or needed() or (Lockouts.probedAt and now - Lockouts.probedAt < PROBE_GAP) then
    return false
  end
  Lockouts.probedAt = now
  probing = true
  applySwitch()
  local function ask()
    local ok = Compat.try("RequestRaidInfo") -- Annahme, im Spiel prüfen: die Antwort kommt als UPDATE_INSTANCE_INFO
    if not ok then
      probing = false
      applySwitch()
    end
  end
  if ns.inCombat() then
    ns.afterCombat(ask)
  else
    ask()
  end
  return true
end

-- Wird ein Raid-Ziel angelegt oder entfernt, ändert sich, ob gelesen werden muss (der Schalter "Raid-IDs" gilt nur für die Anzeige)
if ns.Goals then
  ns.Goals.addListener(function()
    applySwitch()
    if hasRaidGoal() and not Lockouts.requested and not requestScheduled and ns.db then
      ns.after(1, Lockouts.request)
    end
  end)
end

-- Die Zeile fürs Fenster: "Diese Woche erledigt: X (frei ab Mittwoch), Y (frei ab Donnerstag)" oder nil
function Lockouts.line(rec)
  if not Reminders.enabled("lockouts") or type(rec) ~= "table" then
    return nil
  end
  local now = time()
  local parts = {}
  for _, entry in ipairs(rec.lockouts or {}) do
    if type(entry) == "table" and type(entry.resetAt) == "number" and entry.resetAt > now and type(entry.name) == "string" then
      local ok, stamp = pcall(date, "*t", entry.resetAt)
      local day = ok and type(stamp) == "table" and DAY_KEYS[stamp.wday] or nil
      parts[#parts + 1] = day and string.format(L.lockoutFree, entry.name, L[day]) or entry.name
    end
  end
  if #parts == 0 then
    return nil
  end
  return string.format(L.lockoutLine, table.concat(parts, ", "))
end

-- Die Raid-IDs und Abklingzeiten laufen mit Reminders.list() nicht zusammen: die Liste der Abklingzeiten fürs Fenster
function Lockouts.cooldownLine(rec)
  if not Reminders.enabled("cooldowns") or type(rec) ~= "table" then
    return nil
  end
  local now = time()
  local parts = {}
  for _, entry in ipairs(rec.cooldowns or {}) do
    if type(entry) == "table" and type(entry.name) == "string" and type(entry.readyAt) == "number" then
      if entry.readyAt <= now then
        parts[#parts + 1] = string.format(L.cooldownReady, entry.name)
      else
        parts[#parts + 1] = string.format(L.cooldownIn, entry.name, ns.Planner.minutesText((entry.readyAt - now) / 60))
      end
    end
  end
  if #parts == 0 then
    return nil
  end
  return string.format(L.cooldownLine, table.concat(parts, ", "))
end
