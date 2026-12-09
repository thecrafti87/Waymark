local ADDON, ns = ...

-- XpSources (0.24.0): woher kommt die erhaltene Erfahrung? Quests, Kills, Entdecken, Sonstiges.
-- Gemessen wird nur der Zuwachs von UnitXP/UnitXPMax (über Compat, geheime Werte gelten als "nicht lesbar").
-- Im Kampf liest GoalHub nichts: Der Zuwachs wird erst nach PLAYER_REGEN_ENABLED gelesen. Was in einem Kampf dazukam, zählt als Kill.
-- Gezählt wird je Charakter in GoalHubDB.chars[...].xpSources (insgesamt, seit "since") und im Speicher (diese Sitzung).

local Compat = ns.Compat

local XpSources = {}
ns.XpSources = XpSources

local KINDS = { "quests", "kills", "discover", "other" }
XpSources.KINDS = KINDS

local READ_DELAY = 0.5 -- Wartezeit nach PLAYER_XP_UPDATE, damit QUEST_TURNED_IN (Reihenfolge unbekannt) sicher vorher da ist
local QUEST_WINDOW = 3 -- Sekunden, in denen ein Zuwachs nach einer Questabgabe zur Quest gehört
local ZONE_WINDOW = 10 -- Sekunden, in denen ein Zuwachs nach einem Gebietswechsel als "Entdecken" gilt

local session = { quests = 0, kills = 0, discover = 0, other = 0 }
local last -- { xp, xpMax, level }: der zuletzt gelesene Stand (nil, bis es eine Grundlage gibt)
local combatSeen = false -- seit dem letzten Lesen gab es einen Kampf
local questAt, questXp -- Zeit der letzten Questabgabe und deren EXP (wenn das Ereignis sie nennt)
local zoneAt -- Zeit des letzten Gebietswechsels

local function now()
  if type(GetTime) == "function" then
    local ok, t = pcall(GetTime)
    if ok and type(t) == "number" then
      return t
    end
  end
  return 0
end

local function number(value)
  if value == nil or Compat.isSecret(value) or type(value) ~= "number" then
    return nil
  end
  return value
end

-- Der gespeicherte Satz des Charakters (oder nil, solange es keinen gibt)
local function record()
  local rec = ns.Snapshot and ns.Snapshot.myRecord and ns.Snapshot.myRecord()
  if not rec then
    return nil
  end
  local data = rec.xpSources
  if type(data) ~= "table" then
    data = { quests = 0, kills = 0, discover = 0, other = 0, since = (type(time) == "function") and time() or 0 }
    rec.xpSources = data
  end
  return data
end

local function add(kind, amount)
  if amount <= 0 then
    return
  end
  session[kind] = session[kind] + amount
  local data = record()
  if data then
    data[kind] = (tonumber(data[kind]) or 0) + amount
  end
end

-- Aktueller Stand oder nil (nie im Kampf, nie bei geheimen oder fehlenden Werten)
local function readState()
  if ns.inCombat() then
    return nil
  end
  local xp, xpMax = Compat.experience()
  local level = Compat.playerLevel()
  xp, xpMax, level = number(xp), number(xpMax), number(level)
  if not xp or not xpMax or not level or xpMax <= 0 then
    return nil
  end
  return { xp = xp, xpMax = xpMax, level = level }
end

-- Zuwachs zwischen dem alten und dem neuen Stand. Stufenaufstieg: Rest der alten Stufe plus die neuen EP.
-- Annahme, im Spiel prüfen: bei mehreren Stufen auf einmal fehlen die Zwischenstufen (kommt beim Leveln praktisch nicht vor).
local function gainBetween(old, new)
  if new.level == old.level then
    return new.xp - old.xp
  elseif new.level > old.level then
    return math.max(0, old.xpMax - old.xp) + new.xp
  end
  return 0 -- Stufe gesunken (Zurücksetzen, Stufenboost): keine Erfahrung
end

-- Teilt einen Zuwachs auf Quests, Kills, Entdecken und Sonstiges auf (siehe Kopf der Datei)
local function classify(gain)
  local t = now()
  if questAt and t - questAt <= QUEST_WINDOW then
    local part = gain
    if questXp and questXp > 0 and questXp < gain then
      part = questXp -- der Rest gehört nicht zur Quest und wird unten einsortiert
    end
    add("quests", part)
    gain = gain - part
    questAt, questXp = nil, nil
  end
  if gain <= 0 then
    return
  end
  if combatSeen then
    add("kills", gain)
  elseif zoneAt and t - zoneAt <= ZONE_WINDOW then
    add("discover", gain)
  else
    add("other", gain)
  end
end

-- Liest den Stand und verbucht den Zuwachs. Gibt true zurück, wenn etwas gelesen wurde.
function XpSources.read()
  local state = readState()
  if not state then
    return false
  end
  local old = last
  last = state
  if old then
    local gain = gainBetween(old, state)
    if gain > 0 then
      classify(gain)
    end
  end
  combatSeen = false
  -- Anzeige im Buch nachziehen (die Seite prüft selbst, ob sie offen ist und ob Kampf ist)
  if ns.CharacterPage and ns.CharacterPage.refresh then
    ns.safe("xpsources:refresh", ns.CharacterPage.refresh)
  end
  return true
end

local function requestRead()
  ns.schedule("xpsources", READ_DELAY, function()
    XpSources.read() -- im Kampf liest es nichts; nach dem Kampf kommt der Zuwachs über PLAYER_REGEN_ENABLED
  end)
end

local handlers = {}

-- Annahme, im Spiel prüfen: PLAYER_XP_UPDATE kommt bei jedem EP-Zuwachs (auch Entdecken und Quests), PLAYER_LEVEL_UP bei Stufenaufstieg
handlers.PLAYER_XP_UPDATE = requestRead
handlers.PLAYER_LEVEL_UP = requestRead

-- Annahme, im Spiel prüfen: QUEST_TURNED_IN(questID, experience, money). Fehlt das EP-Argument oder ist es geheim, zählt der ganze Zuwachs kurz danach.
function handlers.QUEST_TURNED_IN(_, experience)
  questAt = now()
  questXp = number(experience)
  requestRead()
end

function handlers.PLAYER_REGEN_DISABLED()
  combatSeen = true
end

-- Nach dem Kampf: jetzt darf gelesen werden. Alles, was im Kampf dazukam, ist Kill-EP.
function handlers.PLAYER_REGEN_ENABLED()
  combatSeen = true
  ns.schedule("xpsources", READ_DELAY, function()
    XpSources.read()
  end)
end

-- Annahme, im Spiel prüfen: ZONE_CHANGED_NEW_AREA / ZONE_CHANGED kommen beim Betreten eines neuen Gebiets (dann gibt es Entdecken-EP)
local function zoneChanged()
  zoneAt = now()
end
handlers.ZONE_CHANGED_NEW_AREA = zoneChanged
handlers.ZONE_CHANGED = zoneChanged
handlers.ZONE_CHANGED_INDOORS = zoneChanged

-- Grundlage beim Einloggen (kein eigenes Ladeereignis: PLAYER_ENTERING_WORLD hat nur eine Anmeldestelle): Zuwachs vor dem Einloggen zählt nicht
ns.addHook("init", function()
  ns.schedule("xpsources", 2, function()
    XpSources.read()
  end)
end)

-- Summen: which = "total" oder "session". Liefert { quests, kills, discover, other, sum, since }
function XpSources.totals(which)
  local src = session
  if which ~= "session" then
    src = record() or { quests = 0, kills = 0, discover = 0, other = 0 }
  end
  local out = { sum = 0, since = src.since }
  for _, kind in ipairs(KINDS) do
    out[kind] = tonumber(src[kind]) or 0
    out.sum = out.sum + out[kind]
  end
  return out
end

-- Anteile in ganzen Prozent (größter Rest-Ausgleich, damit die Summe 100 ergibt); nil ohne Daten
function XpSources.percents(totals)
  if not totals or totals.sum <= 0 then
    return nil
  end
  local out, used = {}, 0
  local rests = {}
  for index, kind in ipairs(KINDS) do
    local exact = totals[kind] / totals.sum * 100
    out[kind] = math.floor(exact)
    used = used + out[kind]
    rests[index] = { kind = kind, rest = exact - out[kind], index = index }
  end
  table.sort(rests, function(a, b)
    if a.rest ~= b.rest then
      return a.rest > b.rest
    end
    return a.index < b.index
  end)
  local left = 100 - used
  local i = 1
  while left > 0 and rests[i] do
    if totals[rests[i].kind] > 0 then
      out[rests[i].kind] = out[rests[i].kind] + 1
      left = left - 1
    end
    i = i + 1
    if i > #rests then
      break
    end
  end
  return out
end

-- Für die Diagnose: eine Zeile mit den Summen
function XpSources.summary()
  local total, now_ = XpSources.totals("total"), XpSources.totals("session")
  return string.format("total q=%d k=%d d=%d o=%d | session q=%d k=%d d=%d o=%d", total.quests, total.kills, total.discover, total.other, now_.quests, now_.kills, now_.discover, now_.other)
end

local function start()
  if type(CreateFrame) ~= "function" then
    return
  end
  local ok, frame = pcall(CreateFrame, "Frame")
  if not ok or type(frame) ~= "table" then
    return
  end
  XpSources.frame = frame
  frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if handler then
      ns.safe("xpsources:" .. event, handler, ...)
    end
  end)
  local status = (ns.Snapshot and ns.Snapshot.eventStatus) or {}
  local names = {}
  for event in pairs(handlers) do
    names[#names + 1] = event
  end
  table.sort(names)
  for _, event in ipairs(names) do
    local registered = pcall(frame.RegisterEvent, frame, event) and true or false
    if status[event] == nil or registered then
      status[event] = registered
    end
  end
end

start()
