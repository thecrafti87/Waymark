local ADDON, ns = ...

-- Ruf-Rechner (0.28.0): Wie 0.27.0 bei den Schlachtfeldern zeigt ein Ruf-Ziel bei jeder ANDEREN Fraktion direkt am Ziel, wie viele Gegner und/oder wie viele
-- Gegenstände einer wiederholbaren Abgabe noch fehlen: "noch ca. 120 Gegner bis Respektvoll", "noch 15× Federn bis Ehrfürchtig". Die Zahl steht dort, wo sonst
-- die Restzeit steht (Goals/Eta.lua, Quelle "rep"). Schlachtfeld-Fraktionen bleiben bei Goals/Battlegrounds.lua.
--
-- 1. Gegner messen. Im Kampf wird nur GEZÄHLT, wie oft CHAT_MSG_COMBAT_FACTION kommt; die Argumente des Ereignisses werden nie angefasst, nichts wird gelesen.
--    Nach dem Kampf (kurze Verzögerung; ein Treffer, der erst nach dem Kampfende gemeldet wird, gehört noch dazu) liest GoalHub den Ruf und vergleicht ihn mit
--    dem Stand davor. Annahme, im Spiel prüfen: Das Spiel schreibt je Gegner und je betroffener Fraktion eine Zeile. Gegnerzahl = Ereignisse / Zahl der
--    Fraktionen, deren Ruf sich verändert hat (Zunahme oder Abnahme). Ist das keine ganze Zahl oder 0, wird der Kampf verworfen, nie geraten. Kommt in der Zeit
--    eine Questabgabe dazu, zählt der Zuwachs nicht als Kill. Im Schlachtfeld wird nicht gemessen. Eine Fraktion, die im Kampf über eine Stufe steigt, zählt zur Stufe davor.
-- 2. Abgaben messen. Beim Fenster des Questgebers (QUEST_PROGRESS, QUEST_COMPLETE; nur außerhalb des Kampfs) merkt GoalHub Quest, Titel, verlangte Gegenstände
--    und den Ruf; nach QUEST_TURNED_IN wird der Zuwachs bestimmt. Erst wenn dieselbe Quest mindestens 2-mal abgegeben wurde, gilt sie als wiederholbar und wird
--    angezeigt, einmalige Quests kommen nie in die Rechnung. Es zählt der Ruf der letzten Abgabe (Rufboni ändern sich), nie ein Schnitt mit anderen Quests. Zwei
--    Abgaben vor einem Lesen sind nicht eindeutig: dann zählt nur die Zahl der Abgaben hoch, der Ruf wird nicht geraten.
-- 0.30.0: Auch Schlachtfeld-Marken werden so gemessen (Goals/Battlegrounds.lua rechnet sie ein), aber NUR, wenn die Abgabe außerhalb eines Schlachtfelds war
--    (am Kampfmeister in der Stadt): Im Schlachtfeld wird der Ruf der Schlachtfeld-Fraktionen weder gespeichert noch verändert, ist der Ort nicht lesbar, ebenso nicht.
--    Gegner werden bei Schlachtfeld-Fraktionen weiter nicht gemessen.
-- Gespeichert wird je Charakter: rec.repGains = { kills = { [Fraktion] = { { gain, n, standing, at }, ... höchstens 20 } },
--   turnins = { [Fraktion] = { [Questnummer] = { title, items = { { id, count, name } }, gain, times, at } } } höchstens 12 Quests je Fraktion }.
-- Gemessenes geht vor dem festen Richtwert des Katalogs (Data/Factions.lua, Feld guide). Beschädigte Daten ergeben nie einen Fehler; ns.dbReadOnly wird beachtet.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local RepGains = {}
ns.RepGains = RepGains

local MAX_KILLS = 20 -- so viele Einträge je Fraktion bleiben für den Schnitt
local MAX_QUESTS = 12 -- so viele Quests je Fraktion bleiben gemerkt (die ältesten fallen weg, einmalige zuerst)
local SURE_KILLS = 10 -- ab so vielen gemessenen Gegnern ist die Zahl keine Schätzung mehr
local MIN_TURNINS = 2 -- so oft muss dieselbe Quest abgegeben sein, damit sie als wiederholbar gilt
local KILL_DELAY = 1.5 -- Sekunden nach dem Kampfende bis zum Lesen
local TURN_DELAY = 1 -- Sekunden nach der Abgabe bis zum Lesen
local BASE_DELAY = 1 -- Sekunden bis zum Auffrischen des Stands
local START_DELAY = 2 -- beim Start des Spiels ist der Charaktersatz erst nach etwa 2 Sekunden da (siehe XpSources)
local DIALOG_AGE = 600 -- ein Fenster-Merker, der älter ist (Sekunden), wird verworfen
local MAX_DIALOGS = 8
local MAX_ITEMS = 6

local function stamp()
  return (type(time) == "function") and time() or 0
end

local function clock()
  if type(GetTime) == "function" then
    local ok, t = pcall(GetTime)
    if ok and type(t) == "number" then
      return t
    end
  end
  return 0
end

local function isNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function myRec()
  return ns.Snapshot and ns.Snapshot.myRecord and ns.Snapshot.myRecord() or nil
end

local function isBattleground(factionID)
  return ns.Battlegrounds ~= nil and ns.Battlegrounds.byFaction(factionID) ~= nil
end

---------------------------------------------------------------------------
-- Gespeicherte Daten
---------------------------------------------------------------------------

-- Die Datenablage des Charakters; legt sie an (nur wenn geschrieben werden darf) und repariert beschädigte Teile
local function store(rec)
  if type(rec) ~= "table" or ns.dbReadOnly then
    return nil
  end
  if type(rec.repGains) ~= "table" then
    rec.repGains = {}
  end
  local data = rec.repGains
  if type(data.kills) ~= "table" then
    data.kills = {}
  end
  if type(data.turnins) ~= "table" then
    data.turnins = {}
  end
  return data
end

-- Die gültigen Gegner-Einträge einer Fraktion (neueste zuletzt, höchstens 20). Beschädigte Daten ergeben eine leere Liste.
local function killsOf(rec, factionID)
  local data = type(rec) == "table" and rec.repGains or nil
  local all = type(data) == "table" and data.kills or nil
  local list = type(all) == "table" and all[factionID] or nil
  local out = {}
  if type(list) ~= "table" then
    return out
  end
  for _, entry in ipairs(list) do
    if type(entry) == "table" and isNumber(entry.gain) and entry.gain > 0 and isNumber(entry.n) and entry.n >= 1
      and (entry.standing == nil or isNumber(entry.standing)) then
      out[#out + 1] = { gain = entry.gain, n = entry.n, standing = entry.standing, at = isNumber(entry.at) and entry.at or 0 }
    end
  end
  while #out > MAX_KILLS do
    table.remove(out, 1)
  end
  return out
end

-- Die gültigen Gegenstände eines Eintrags: { { id, count, name } }
local function cleanItems(items)
  local out = {}
  if type(items) ~= "table" then
    return out
  end
  for _, item in ipairs(items) do
    if type(item) == "table" and isNumber(item.id) and isNumber(item.count) and item.count > 0 then
      out[#out + 1] = { id = item.id, count = item.count, name = type(item.name) == "string" and item.name or nil }
    end
    if #out >= MAX_ITEMS then
      break
    end
  end
  return out
end

-- Die wiederholbaren Abgaben einer Fraktion (mindestens 2-mal abgegeben, Ruf über 0, mit Gegenständen), die zuletzt abgegebene zuerst
local function turninsOf(rec, factionID)
  local data = type(rec) == "table" and rec.repGains or nil
  local all = type(data) == "table" and data.turnins or nil
  local quests = type(all) == "table" and all[factionID] or nil
  local out = {}
  if type(quests) ~= "table" then
    return out
  end
  for questID, entry in pairs(quests) do
    if type(entry) == "table" and isNumber(entry.gain) and entry.gain > 0 and isNumber(entry.times) and entry.times >= MIN_TURNINS then
      local items = cleanItems(entry.items)
      if #items > 0 then
        out[#out + 1] = {
          questID = questID, title = type(entry.title) == "string" and entry.title or nil, items = items,
          gain = entry.gain, times = entry.times, at = isNumber(entry.at) and entry.at or 0,
        }
      end
    end
  end
  table.sort(out, function(a, b)
    if a.at ~= b.at then
      return a.at > b.at
    end
    return tostring(a.questID) < tostring(b.questID)
  end)
  return out
end

-- Für Goals/Battlegrounds.lua (0.30.0): die wiederholbaren, gemessenen Abgaben einer Fraktion, die zuletzt abgegebene zuerst
function RepGains.turnins(rec, factionID)
  return turninsOf(rec, factionID)
end

local function addKill(rec, factionID, gain, n, standing)
  local data = store(rec)
  if not data then
    return false
  end
  if type(data.kills[factionID]) ~= "table" then
    data.kills[factionID] = {}
  end
  local list = data.kills[factionID]
  list[#list + 1] = { gain = gain, n = n, standing = standing, at = stamp() }
  while #list > MAX_KILLS do
    table.remove(list, 1)
  end
  return true
end

-- Wirft bei mehr als 12 Quests die älteste weg, am liebsten eine einmalige (times unter 2)
local function trimQuests(quests)
  local count = 0
  for _ in pairs(quests) do
    count = count + 1
  end
  while count > MAX_QUESTS do
    local worstKey, worstOnce, worstAt
    for key, entry in pairs(quests) do
      local once = type(entry) ~= "table" or not isNumber(entry.times) or entry.times < MIN_TURNINS
      local at = type(entry) == "table" and isNumber(entry.at) and entry.at or 0
      if worstKey == nil or (once and not worstOnce) or (once == worstOnce and at < worstAt) then
        worstKey, worstOnce, worstAt = key, once, at
      end
    end
    quests[worstKey] = nil
    count = count - 1
  end
end

-- Eine eindeutig bestimmte Abgabe: Ruf, Gegenstände, Titel und Zahl der Abgaben nachtragen
local function addTurnin(rec, factionID, questID, title, items, gain)
  local data = store(rec)
  if not data then
    return false
  end
  if type(data.turnins[factionID]) ~= "table" then
    data.turnins[factionID] = {}
  end
  local quests = data.turnins[factionID]
  local old = quests[questID]
  local times = (type(old) == "table" and isNumber(old.times) and old.times or 0) + 1
  quests[questID] = { title = title, items = cleanItems(items), gain = gain, times = times, at = stamp() }
  trimQuests(quests)
  return true
end

-- Eine Quest wurde abgegeben, ohne dass der Ruf eindeutig zuzuordnen ist: nur die Zahl der Abgaben steigt (bei jeder Fraktion, die die Quest schon kennt)
local function bumpTimes(rec, questID, bgAllowed)
  local data = store(rec)
  if not data then
    return
  end
  for factionID, quests in pairs(data.turnins) do
    local entry = type(quests) == "table" and quests[questID] or nil
    if type(entry) == "table" and (bgAllowed or not isBattleground(factionID)) then
      entry.times = (isNumber(entry.times) and entry.times or 0) + 1
    end
  end
end

-- Eine eindeutig bestimmte Abgabe: rose = { [Fraktion] = Zuwachs }. Hat eine Fraktion diese Quest schon, ist diesmal aber nicht gestiegen
-- (zum Beispiel ihre Obergrenze erreicht), zählt die Abgabe mit 0 Ruf: so bleibt kein veralteter Wert stehen.
-- bgAllowed (0.30.0): die Abgabe war sicher außerhalb eines Schlachtfelds. Sonst bleiben die Schlachtfeld-Fraktionen unberührt (nichts gespeichert, nichts auf 0).
local function recordTurn(rec, pending, rose, bgAllowed)
  local data = store(rec)
  if not data then
    return
  end
  for factionID, quests in pairs(data.turnins) do
    local entry = type(quests) == "table" and quests[pending.questID] or nil
    if type(entry) == "table" and rose[factionID] == nil and (bgAllowed or not isBattleground(factionID)) then
      entry.gain = 0
      entry.times = (isNumber(entry.times) and entry.times or 0) + 1
      entry.at = stamp()
    end
  end
  for factionID, gain in pairs(rose) do
    if bgAllowed or not isBattleground(factionID) then
      addTurnin(rec, factionID, pending.questID, pending.title, pending.items, gain)
    end
  end
end

---------------------------------------------------------------------------
-- Messen
---------------------------------------------------------------------------

-- Der Ruf jetzt: { [Nummer] = { value, standing } } oder nil (im Kampf, nicht lesbar). value ist im Spiel absolut über alle Stufen.
local function readReps()
  if ns.inCombat() then
    return nil
  end
  local list = Compat.reputations()
  if type(list) ~= "table" then
    return nil
  end
  local out, count = {}, 0
  for _, faction in ipairs(list) do
    if type(faction) == "table" and isNumber(faction.factionID) and isNumber(faction.value) and isNumber(faction.standing) then
      out[faction.factionID] = { value = faction.value, standing = faction.standing }
      count = count + 1
    end
  end
  if count == 0 then
    return nil
  end
  return out
end

-- Ist der Spieler SICHER außerhalb eines Schlachtfelds? (0.30.0) true nur, wenn das Spiel den Ort nennt und er kein Schlachtfeld ist; unbekannt ist false.
-- Annahme, im Spiel prüfen: Marken gibt man am Kampfmeister in einer Stadt ab, dort liefert IsInInstance() false. Nie im Kampf aufrufen.
local function outsideBattleground()
  local inside, kind = Compat.inInstance()
  if inside == nil then
    return false
  end
  if inside == false then
    return true
  end
  return type(kind) == "string" and kind ~= "pvp"
end

local win -- das Messfenster eines Kampfs: { events, ended, turnedIn, dirty }
local base -- der letzte gelesene Stand ({ [Nummer] = { value, standing } }); nil, solange es keinen gibt
local dialogs = {} -- offene oder zuletzt gesehene Fenster von Questgebern: [Questnummer oder Titel] = { questID, title, items, base, at }
local pendingTurns = {} -- Abgaben, deren Ruf noch nicht gelesen ist (outside = sicher außerhalb eines Schlachtfelds beim Ereignis)
local lastCurrencies -- die Zahl der Währungen im zuletzt gesehenen Fenster eines Questgebers (nur für die Diagnose), nil = noch keins gesehen

local function invalidate()
  if Goals.invalidate then
    Goals.invalidate()
  end
end

local refreshBase

local function scheduleBase(delay)
  ns.schedule("repGainsBase", delay or BASE_DELAY, function()
    refreshBase()
  end)
end

-- Frischt den Stand auf, wenn nichts auf ein Lesen wartet (sonst würde ein Zuwachs verschluckt)
function refreshBase()
  if ns.inCombat() or win ~= nil or #pendingTurns > 0 then
    return
  end
  local cur = readReps()
  if cur then
    base = cur
  end
end

-- Bewertet einen Kampf: vorher, nachher, Zahl der Ereignisse. Liefert die Zahl der gespeicherten Einträge (0: nichts gemessen).
local function evaluateKill(rec, w, before, after)
  local changed, rising = 0, {}
  for id, now in pairs(after) do
    local was = before[id]
    if was == nil then
      return 0 -- eine Fraktion, die es vorher nicht gab: der Zuwachs ist nicht zu bestimmen
    end
    local delta = now.value - was.value
    if delta ~= 0 then
      changed = changed + 1
      if delta > 0 and not isBattleground(id) then
        rising[#rising + 1] = { id = id, gain = delta, standing = was.standing }
      end
    end
  end
  if changed == 0 or w.events <= 0 then
    return 0
  end
  local n = w.events / changed
  if n ~= math.floor(n) or n < 1 then
    return 0 -- passt nicht auf: nicht raten
  end
  local saved = 0
  for _, row in ipairs(rising) do
    if addKill(rec, row.id, row.gain, n, row.standing) then
      saved = saved + 1
    end
  end
  return saved
end

local function finishKill()
  if not win or not win.ended or ns.inCombat() then
    return
  end
  local w = win
  if w.events == 0 and not w.dirty and not w.turnedIn then
    win = nil -- ein Kampf ohne Ruf: nichts zu lesen
    return
  end
  local cur = readReps()
  win = nil
  if not cur then
    base = nil
    scheduleBase(START_DELAY)
    return
  end
  local before = base
  base = cur
  if w.turnedIn or not before or ns.dbReadOnly then
    return
  end
  local inside, kind = Compat.inInstance()
  if inside == true and kind == "pvp" then
    return -- im Schlachtfeld wird nicht gemessen
  end
  local rec = myRec()
  if type(rec) == "table" and evaluateKill(rec, w, before, cur) > 0 then
    invalidate()
    if ns.RepOffer then
      ns.safe("repoffer:kills", ns.RepOffer.consider, nil, "kills") -- 0.30.0: Ruf-Ziel vorschlagen (Goals/RepOffer.lua)
    end
  end
end

local function finishTurns()
  if #pendingTurns == 0 then
    return
  end
  if ns.inCombat() then
    ns.afterCombat(function()
      ns.schedule("repGainsTurn", 0.5, finishTurns)
    end)
    return
  end
  local list = pendingTurns
  pendingTurns = {}
  local cur = readReps()
  if not cur then
    base = nil
    scheduleBase(START_DELAY)
    return
  end
  local rec = (not ns.dbReadOnly) and myRec() or nil
  if type(rec) == "table" then
    local outside = outsideBattleground() -- beim Lesen, dazu beim Ereignis (pending.outside): beides muss stimmen
    if #list == 1 then
      local pending = list[1]
      local before = pending.base or base
      local bgAllowed = outside and pending.outside == true
      if before then
        local rose = {}
        for id, now in pairs(cur) do
          local was = before[id]
          if was and now.value > was.value and (bgAllowed or not isBattleground(id)) then
            rose[id] = now.value - was.value
          end
        end
        recordTurn(rec, pending, rose, bgAllowed)
      end
    else
      for _, pending in ipairs(list) do
        bumpTimes(rec, pending.questID, outside and pending.outside == true) -- nicht eindeutig: der Ruf wird nicht geraten
      end
    end
    invalidate()
    if ns.RepOffer then
      ns.safe("repoffer:turn", ns.RepOffer.consider, nil, "turn") -- 0.30.0: Ruf-Ziel vorschlagen (Goals/RepOffer.lua)
    end
  end
  if win == nil then
    base = cur
  end
end

-- Das Fenster eines Questgebers ist offen (QUEST_PROGRESS zeigt die verlangten Gegenstände, QUEST_COMPLETE meist nur noch die Belohnung)
local function onDialog()
  if ns.inCombat() or ns.dbReadOnly then
    return
  end
  local info = Compat.questWindow()
  if type(info) ~= "table" then
    return
  end
  lastCurrencies = isNumber(info.currencies) and info.currencies or nil -- nur für die Diagnose (0.30.0)
  local key = info.questID or info.title
  if key == nil then
    return
  end
  local old = dialogs[key]
  local items = info.items
  if #items == 0 and old then
    items = old.items -- das zweite Fenster derselben Quest nennt die Gegenstände nicht mehr
  end
  local idle = win == nil and #pendingTurns == 0
  local at
  if idle then
    at = readReps() -- der Stand vor der Abgabe
    if at then
      base = at
    end
  end
  dialogs[key] = { questID = info.questID, title = info.title or (old and old.title), items = items, base = at or (old and old.base) or base, at = clock() }
  -- Alte Merker aufräumen
  local count = 0
  for k, d in pairs(dialogs) do
    if type(d) ~= "table" or clock() - d.at > DIALOG_AGE then
      dialogs[k] = nil
    else
      count = count + 1
    end
  end
  while count > MAX_DIALOGS do
    local oldestKey, oldestAt
    for k, d in pairs(dialogs) do
      if oldestKey == nil or d.at < oldestAt then
        oldestKey, oldestAt = k, d.at
      end
    end
    dialogs[oldestKey] = nil
    count = count - 1
  end
end

local handlers = {}

-- Annahme, im Spiel prüfen: PLAYER_REGEN_DISABLED und PLAYER_REGEN_ENABLED rahmen jeden Kampf ein
function handlers.PLAYER_REGEN_DISABLED()
  win = win or { events = 0 }
  win.ended = false
end

function handlers.PLAYER_REGEN_ENABLED()
  if not win then
    return
  end
  win.ended = true
  ns.schedule("repGainsKill", KILL_DELAY, finishKill)
end

-- Annahme, im Spiel prüfen: CHAT_MSG_COMBAT_FACTION kommt je Rufzeile im Chat ("Dein Ruf bei ... hat sich verbessert"), auch im Kampf. Es wird nur
-- gezählt: das Ereignis hat Argumente, GoalHub fasst sie nie an.
function handlers.CHAT_MSG_COMBAT_FACTION()
  if ns.inCombat() then
    win = win or { events = 0, ended = false }
    win.events = win.events + 1
  elseif win and win.ended then
    win.events = win.events + 1 -- der letzte Treffer wird oft erst nach dem Kampfende gemeldet
  end
end

-- Der Ruf hat sich geändert: im Kampf nur vermerken, sonst den Stand auffrischen
function handlers.UPDATE_FACTION()
  if win then
    win.dirty = true
    return
  end
  if ns.inCombat() or #pendingTurns > 0 then
    return
  end
  scheduleBase()
end

handlers.QUEST_PROGRESS = onDialog
handlers.QUEST_COMPLETE = onDialog

-- Annahme, im Spiel prüfen: QUEST_TURNED_IN(questID, experience, money)
function handlers.QUEST_TURNED_IN(questID)
  if win then
    win.turnedIn = true -- der Ruf in diesem Fenster gehört zur Quest, nicht zu Gegnern
  end
  local id = Compat.num(questID)
  if not id or ns.inCombat() or ns.dbReadOnly then
    return
  end
  local found = dialogs[id]
  if not found then
    local title = Compat.questTitle(id)
    if title then
      found = dialogs[title]
      dialogs[title] = nil
    end
  end
  dialogs[id] = nil
  pendingTurns[#pendingTurns + 1] = {
    questID = id, title = (found and found.title) or Compat.questTitle(id), items = found and found.items or {}, base = found and found.base or nil,
    outside = outsideBattleground(),
  }
  ns.schedule("repGainsTurn", TURN_DELAY, finishTurns)
end

-- Wie nach /reload: das Gedächtnis im Speicher ist leer (nur für den Probelauf; die gespeicherten Daten bleiben)
function RepGains.forgetMemory()
  win, base, dialogs, pendingTurns, lastCurrencies = nil, nil, {}, {}, nil
end

ns.addHook("enterWorld", function(start)
  if start and not ns.dbReadOnly then
    scheduleBase(START_DELAY)
  end
end)

---------------------------------------------------------------------------
-- Rechnung
---------------------------------------------------------------------------

-- Ruf je Gegner: Summe Ruf / Summe Gegner. Nur Einträge der aktuellen Stufe; gibt es keine, die der zuletzt gemessenen Stufe (dann immer eine Schätzung).
-- Liefert Schnitt, Zahl der Gegner, ob es die aktuelle Stufe war, und die Zeit des letzten Eintrags (oder nil ohne Messung).
local function killAverage(rec, factionID, standing)
  local list = killsOf(rec, factionID)
  if #list == 0 then
    return nil
  end
  local function sum(want)
    local gain, n = 0, 0
    for _, entry in ipairs(list) do
      if entry.standing == want then
        gain, n = gain + entry.gain, n + entry.n
      end
    end
    return gain, n
  end
  local gain, n = sum(standing)
  local same = n > 0
  if not same then
    gain, n = sum(list[#list].standing)
  end
  if n <= 0 then
    return nil
  end
  return gain / n, n, same, list[#list].at
end

local function itemName(item)
  if type(item.name) == "string" and item.name ~= "" then
    return item.name
  end
  local details = Compat.itemDetails(item.id)
  if type(details) == "table" and type(details.name) == "string" then
    return details.name
  end
  return string.format(L.repItemUnknown, item.id)
end

-- Anzeigename eines Gegenstands { id, name } (für Goals/Battlegrounds.lua)
function RepGains.itemLabel(item)
  return itemName(item)
end

-- Eine Abgabe-Route: wie viele Runden bis zum Ziel, was dafür nötig ist, was in den Taschen liegt. haveKnown = die Taschen sind lesbar (nur beim eingeloggten Charakter).
local function buildRoute(items, gain, missing, useBags, title)
  local route = { items = {}, gain = gain, title = title, rounds = math.max(1, math.ceil(missing / gain - 1e-9)), enough = true, haveKnown = true }
  local worst
  for _, item in ipairs(items) do
    local need = route.rounds * item.count
    local have = useBags and Compat.itemCount(item.id) or nil
    local row = { id = item.id, name = itemName(item), need = need, have = have, short = need }
    if have then
      row.short = math.max(0, need - have)
    else
      route.haveKnown = false
    end
    if row.short > 0 then
      route.enough = false
    end
    if not worst or row.short > worst.short then
      worst = row
    end
    route.items[#route.items + 1] = row
  end
  if not route.haveKnown then
    route.enough = false
  end
  route.worst = worst
  return route
end

-- Für Goals/Eta.lua: die Rechnung zu einem Ruf-Ziel, oder nil (anderes Ziel, Schlachtfeld, nicht lesbar, noch nichts gemessen: dann läuft Eta wie bisher).
-- info = { source = "rep", missing, target, nowText, last = "kills"|"turn", kills = { count, avg, n, estimate, other, capped, untilStanding },
--   turn = { routes, best, rounds, enough, estimate, measured }, capStanding, capDone, hasCap }
function RepGains.forGoal(goal, result)
  if type(goal) ~= "table" or goal.id ~= "reputation" or isBattleground(goal.param) then
    return nil
  end
  local rec, faction, missing, target = Goals.repGoalState(goal, result)
  if not rec or type(faction) ~= "table" or not isNumber(missing) or missing <= 0 then
    return nil
  end
  local entry = ns.Factions and type(goal.param) == "number" and ns.Factions.byId[goal.param] or nil
  local info = {
    source = "rep", faction = goal.param, name = faction.name, missing = missing, target = target, standing = faction.standing,
    nowText = Goals.repStandingText and Goals.repStandingText(faction) or nil,
    hasCap = entry ~= nil and isNumber(entry.killCap),
  }

  -- Gegner, bis zur Obergrenze des Katalogs
  local killMissing, capped = missing, false
  if info.hasCap and isNumber(faction.standing) then
    if faction.standing >= entry.killCap then
      killMissing = 0
      info.capDone = entry.killCap
    else
      local toCap = Goals.repMissing(faction, entry.killCap)
      if isNumber(toCap) and toCap < missing then
        killMissing, capped = toCap, true
        info.capStanding = entry.killCap
      end
    end
  end
  local avg, n, same, killAt = killAverage(rec, goal.param, faction.standing)
  if avg and killMissing > 0 then
    info.kills = {
      count = math.max(1, math.ceil(killMissing / avg - 1e-9)), avg = avg, n = n, other = not same, capped = capped,
      estimate = (n < SURE_KILLS) or not same, untilStanding = capped and entry.killCap or target,
    }
  end

  -- Abgaben: gemessen, sonst der feste Richtwert des Katalogs
  local useBags = goal.char == ns.charKey()
  local measured = turninsOf(rec, goal.param)[1]
  local turnAt
  local routes = {}
  local estimate = false
  if measured then
    routes[1] = buildRoute(measured.items, measured.gain, missing, useBags, measured.title)
    turnAt = measured.at
  elseif entry and type(entry.guide) == "table" and isNumber(entry.guide.gain) and entry.guide.gain > 0 and type(entry.guide.routes) == "table" then
    estimate = true
    for _, route in ipairs(entry.guide.routes) do
      local items = cleanItems(route.items)
      if #items > 0 then
        routes[#routes + 1] = buildRoute(items, entry.guide.gain, missing, useBags, nil)
      end
    end
  end
  if #routes > 0 then
    local best = routes[1]
    for _, route in ipairs(routes) do
      if (route.enough and not best.enough) or (route.enough == best.enough and route.worst.short < best.worst.short) then
        best = route
      end
    end
    info.turn = { routes = routes, best = best, rounds = best.rounds, enough = best.enough, estimate = estimate, measured = not estimate }
  end

  if not info.kills and not info.turn then
    return nil
  end
  -- Welche Art zuerst steht: die zuletzt gemessene (ein fester Richtwert zählt nie als zuletzt)
  if info.kills and info.turn then
    info.last = (turnAt and turnAt > (killAt or 0)) and "turn" or "kills"
  else
    info.last = info.kills and "kills" or "turn"
  end
  return info
end

---------------------------------------------------------------------------
-- Texte
---------------------------------------------------------------------------

-- Zahl mit höchstens einer Nachkommastelle, in der Schreibweise der Sprache ("5,5" / "5.5")
local function decimalText(value)
  local text = string.format("%.1f", value)
  text = string.gsub(text, "%.0$", "")
  return (string.gsub(text, "%.", L.decimalSeparator))
end

local function standingLabel(number)
  return Goals.standingName(number)
end

local function killShort(info, compact)
  local k = info.kills
  local one = k.count == 1
  local text
  if compact or not k.untilStanding then
    text = one and L.repKillCompactOne or string.format(L.repKillCompact, k.count)
  else
    text = one and string.format(L.repKillShortOne, standingLabel(k.untilStanding)) or string.format(L.repKillShort, k.count, standingLabel(k.untilStanding))
  end
  if k.estimate then
    text = text .. " " .. (compact and L.bgEstimateCompact or L.bgEstimate)
  end
  return text
end

local function turnShort(info, compact)
  local t = info.turn
  local text
  local withTarget = not compact and info.target ~= nil
  if t.enough then
    local one = t.rounds == 1
    if withTarget then
      text = one and string.format(L.repEnoughShortOne, standingLabel(info.target)) or string.format(L.repEnoughShort, t.rounds, standingLabel(info.target))
    else
      text = one and L.repEnoughCompactOne or string.format(L.repEnoughCompact, t.rounds)
    end
  else
    local row = t.best.worst
    if withTarget then
      text = string.format(L.repItemShort, row.short, row.name, standingLabel(info.target))
    else
      text = string.format(L.repItemCompact, row.short, row.name)
    end
  end
  if t.estimate then
    text = text .. " " .. (compact and L.bgEstimateCompact or L.bgEstimate)
  end
  return text
end

-- Die kurze Zeile für Leiste und Fensterzeile: bei beiden Wegen die zuletzt gemessene Art. compact: ohne "bis <Stufe>"
function RepGains.shortText(info, compact)
  if type(info) ~= "table" then
    return nil
  end
  if info.last == "turn" and info.turn then
    return turnShort(info, compact)
  end
  if info.kills then
    return killShort(info, compact)
  end
  if info.turn then
    return turnShort(info, compact)
  end
  return nil
end

-- Die Zeilen für den Tooltip: Kurzzeile, Ruf jetzt, fehlender Ruf, beide Wege mit Grundlage, Hinweis zur Obergrenze der Gegner
function RepGains.tipLines(info)
  local lines = { RepGains.shortText(info) }
  lines[#lines + 1] = string.format(L.bgTipNow, info.nowText or "?", ns.formatNumber(info.missing))
  local k = info.kills
  if k then
    lines[#lines + 1] = k.count == 1 and L.repTipWayKillsOne or string.format(L.repTipWayKills, k.count)
    lines[#lines + 1] = k.n == 1 and string.format(L.repTipKillAvgOne, decimalText(k.avg)) or string.format(L.repTipKillAvg, decimalText(k.avg), k.n)
    if k.other then
      lines[#lines + 1] = L.repTipKillOtherStage
    elseif k.n < SURE_KILLS then
      lines[#lines + 1] = k.n == 1 and L.repTipKillFewOne or string.format(L.repTipKillFew, k.n)
    end
  end
  if info.capDone then
    lines[#lines + 1] = string.format(L.repTipKillCapDone, standingLabel(info.capDone))
  elseif info.capStanding then
    lines[#lines + 1] = string.format(L.repTipKillCap, standingLabel(info.capStanding))
  elseif k and not info.hasCap then
    lines[#lines + 1] = L.repTipKillMaybeCap
  end
  local t = info.turn
  if t then
    if t.enough then
      lines[#lines + 1] = t.rounds == 1 and L.repTipWayEnoughOne or string.format(L.repTipWayEnough, t.rounds)
    else
      local row = t.best.worst
      lines[#lines + 1] = string.format(L.repTipWayTurn, row.short, row.name)
    end
    local gain = ns.formatNumber(t.best.gain)
    lines[#lines + 1] = t.rounds == 1 and string.format(L.repTipRoundsOne, gain) or string.format(L.repTipRounds, t.rounds, gain)
    for _, route in ipairs(t.routes) do
      for _, row in ipairs(route.items) do
        if row.have ~= nil then
          lines[#lines + 1] = string.format(L.repTipItem, row.name, row.need, row.have, row.short)
        else
          lines[#lines + 1] = string.format(L.repTipItemNoBag, row.name, row.need)
        end
      end
    end
    if t.estimate then
      lines[#lines + 1] = string.format(L.repTipTurnGuide, ns.formatNumber(t.best.gain))
    elseif t.best.title then
      lines[#lines + 1] = string.format(L.repTipTurnMeasured, t.best.title, gain)
    end
  end
  if not k and not info.capDone then
    lines[#lines + 1] = L.repTipNoKills
  end
  return lines
end

---------------------------------------------------------------------------
-- Anzeige
---------------------------------------------------------------------------

-- /goalhub ruf: je Ruf-Ziel des Charakters eine kurze Zeile (Name: Stufe · Kurztext). Die ganze Rechnung steht im Tooltip am Ziel.
function RepGains.command()
  if ns.inCombat() then
    ns.print(L.bgCombat)
    return
  end
  local mine = ns.charKey()
  local shown = 0
  for _, entry in ipairs(Goals.list()) do
    local goal = entry.goal
    if type(goal) == "table" and goal.id == "reputation" and goal.char == mine and not entry.result.unavailable then
      local _, faction = Goals.repGoalState(goal, entry.result)
      local name = (type(faction) == "table" and faction.name) or entry.result.title or "?"
      local standing = (type(faction) == "table" and Goals.repStandingText and Goals.repStandingText(faction)) or "?"
      local text
      if entry.result.done then
        text = L.repCmdDone
      else
        local ok, info = ns.safe("rep:command", ns.Eta.forEntry, entry)
        text = ok and info and ns.Eta.shortText(info) or L.repCmdNoNumber
      end
      ns.print(string.format("%s: %s · %s", name, standing, text))
      shown = shown + 1
    end
  end
  if shown == 0 then
    ns.print(L.repCmdNoGoal)
  end
end

-- Für die Diagnose: eine Zeile (Fraktionen mit Gegner-Einträgen, wiederholbare Abgaben, Gedächtnis im Speicher)
function RepGains.summary()
  local rec = myRec()
  local data = type(rec) == "table" and type(rec.repGains) == "table" and rec.repGains or nil
  local killFactions, killEntries, questFactions, quests, repeatable = 0, 0, 0, 0, 0
  if data and type(data.kills) == "table" then
    for id in pairs(data.kills) do
      local list = killsOf(rec, id)
      if #list > 0 then
        killFactions, killEntries = killFactions + 1, killEntries + #list
      end
    end
  end
  if data and type(data.turnins) == "table" then
    for id, list in pairs(data.turnins) do
      if type(list) == "table" then
        local any = false
        for _ in pairs(list) do
          quests = quests + 1
          any = true
        end
        if any then
          questFactions = questFactions + 1
        end
        repeatable = repeatable + #turninsOf(rec, id)
      end
    end
  end
  -- 0.30.0: gemessene Schlachtfeld-Abgaben (wiederholbar) und die Zahl der Währungen im letzten Fenster ("?" = noch keins gesehen oder nicht lesbar)
  local bgTurnins = 0
  if data and type(data.turnins) == "table" then
    for id in pairs(data.turnins) do
      if isBattleground(id) then
        bgTurnins = bgTurnins + #turninsOf(rec, id)
      end
    end
  end
  return string.format("kills factions=%d entries=%d | turnins factions=%d quests=%d repeatable=%d | window=%s pending=%d base=%s | currencies=%s bgturnins=%d",
    killFactions, killEntries, questFactions, quests, repeatable, win and "yes" or "no", #pendingTurns, base and "yes" or "no",
    lastCurrencies ~= nil and tostring(lastCurrencies) or "?", bgTurnins)
end

---------------------------------------------------------------------------
-- Ereignisse
---------------------------------------------------------------------------

local function start()
  if type(CreateFrame) ~= "function" then
    return
  end
  local ok, frame = pcall(CreateFrame, "Frame")
  if not ok or type(frame) ~= "table" then
    return
  end
  RepGains.frame = frame
  -- Die Argumente der Ereignisse werden nur an die Behandler durchgereicht, die sie brauchen (QUEST_TURNED_IN); CHAT_MSG_COMBAT_FACTION bekommt keine.
  frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if not handler then
      return
    end
    if event == "QUEST_TURNED_IN" then
      ns.safe("repgains:" .. event, handler, ...)
    else
      ns.safe("repgains:" .. event, handler)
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
