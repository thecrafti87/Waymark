local ADDON, ns = ...

-- Schlachtfeld-Ruf (0.27.0): "noch ca. 42 AVs bis Ehrfürchtig". Für jedes Schlachtfeld mit eigener Ruf-Fraktion rechnet GoalHub aus, wie viele
-- Matches (beim Alteractal: AVs) bis zu einer Ruf-Stufe noch nötig sind. Die Zahl steht dort, wo sonst die Restzeit steht (Goals/Eta.lua).
--
-- Messen: Ein Lauf beginnt beim Betreten irgendeines Schlachtfelds (Compat.inInstance() liefert true, "pvp") und endet beim Verlassen.
-- Beim Betreten merkt GoalHub den Ruf aller eigenen Schlachtfeld-Fraktionen, beim Verlassen zählt der Lauf für das Schlachtfeld, dessen Ruf
-- gestiegen ist (bei mehreren: das mit dem größten Zuwachs). Jede dieser Fraktionen steigt nur im eigenen Schlachtfeld, darum braucht es
-- keine Karten-Nummer: Wer wo war, zeigt der Ruf selbst. Ein Zuwachs von 0 oder weniger wird verworfen. Wer beim Beginn schon Ehrfürchtig ist,
-- wird bei dieser Fraktion nicht gemessen. Ruf aus abgegebenen Marken außerhalb des Schlachtfelds zählt nie mit.
-- Gespeichert wird je Charakter: rec.bg = { runs = { [Fraktionsnummer] = { { gain =, at = }, ... höchstens die letzten 10 } },
-- open = { values = { [Fraktionsnummer] = Ruf }, at = Zeit } }. "open" übersteht /reload und Verbindungsabbruch.
-- Marken (0.30.0): Hat der Charakter eine Abgabe von Marken (Gegenstände gegen Ruf, Goals/RepGains.lua misst sie, sobald dieselbe Abgabe zweimal
-- außerhalb eines Schlachtfelds gemacht wurde), rechnet GoalHub zusätzlich, was mit den Marken IN DEN TASCHEN übrig bleibt (info.marks). Nur für den
-- eingeloggten Charakter; künftige Marken aus weiteren Matches zählen nicht. Es gibt keinen festen Richtwert für Marken: nur Gemessenes.
-- Im Kampf liest GoalHub nichts. Ein Lauf, dessen Abschluss nicht lesbar ist, wird bis zu 5 mal im Abstand von 3 Sekunden neu versucht.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local Battlegrounds = {}
ns.Battlegrounds = Battlegrounds

local MAX_STANDING = 8 -- Ehrfürchtig
local MAX_RUNS = 10 -- so viele Läufe je Schlachtfeld bleiben für den Schnitt
local FEW_RUNS = 3 -- ab so vielen eigenen Läufen ist die Zahl keine Schätzung mehr
local LEAVE_DELAY = 3 -- Sekunden nach dem Verlassen bis zum Abschluss
local START_DELAY = 2 -- beim Start des Spiels ist der Charaktersatz erst nach etwa 2 Sekunden da (siehe XpSources)
local RETRY_DELAY = 3
local MAX_RETRIES = 5
local MAX_AGE = 6 * 3600 -- ein offener Lauf, der älter ist, wird verworfen

-- Die Schlachtfelder. factions = Fraktionsnummer je Seite; default = Richtwert für den Ruf je Match, solange es keinen eigenen Lauf gibt.
-- Alles grobe Richtwerte, keine amtlichen Werte (Stand Dez. 2026), vorsichtig niedrig gewählt:
--   av:  Spielerberichte zu WoW Forever nennen etwa 800 bis 1.100 Ruf je Schlacht.
--   wsg: 35 Ruf je Flaggenabgabe des eigenen Teams, also 105 bei einem Sieg, 0 bis 70 bei einer Niederlage (Spielerseiten).
--   ab:  keine Zahlen aus Forever gefunden, geschätzt nach den Classic-Werten (10 Ruf je 200 Ressourcen, höchstens etwa 100 je Sieg).
--   di:  (Darkspear-Inseln, neu in Forever) kein belegter Wert: ohne eigenes Match gibt es keine Matchzahl, nur die fehlenden Rufpunkte.
local BG = {
  { key = "av", nameKey = "bgNameAv", factions = { Horde = 729, Alliance = 730 }, default = 900 },
  { key = "wsg", nameKey = "bgNameWsg", factions = { Horde = 889, Alliance = 890 }, default = 70 },
  { key = "ab", nameKey = "bgNameAb", factions = { Horde = 510, Alliance = 509 }, default = 80 },
  { key = "di", nameKey = "bgNameDi", factions = { Horde = 2798, Alliance = 2799 }, default = nil },
}
Battlegrounds.LIST = BG

-- Die Gegenstandsnummern der Schlachtfeld-Marken (Classic-Werte: Warsong, Arathi, Alterac). Annahme, im Spiel prüfen: In Forever sind es dieselben Nummern.
-- Gegenstände, die nicht dazugehören, heißen in den Texten "Abgaben" statt "Marken".
local MARK_IDS = { [20558] = true, [20559] = true, [20560] = true }

local BY_FACTION = {}
for _, bg in ipairs(BG) do
  BY_FACTION[bg.factions.Horde] = bg
  BY_FACTION[bg.factions.Alliance] = bg
end

-- Das Schlachtfeld zu einer Fraktionsnummer, sonst nil
function Battlegrounds.byFaction(id)
  return type(id) == "number" and BY_FACTION[id] or nil
end

function Battlegrounds.name(bg)
  return L[bg.nameKey]
end

-- Der Name eines Schlachtfelds nach seinem Schlüssel ("av", "wsg", "ab", "di")
function Battlegrounds.nameOf(key)
  for _, bg in ipairs(BG) do
    if bg.key == key then
      return L[bg.nameKey]
    end
  end
  return ""
end

local function now()
  return (type(time) == "function") and time() or 0
end

local function isNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function myRec()
  return ns.Snapshot and ns.Snapshot.myRecord and ns.Snapshot.myRecord() or nil
end

-- Die Fraktionsnummern der eigenen Seite; ist die Seite nicht bekannt, alle
local function ownIds(rec)
  local side = type(rec) == "table" and rec.faction or nil
  local out = {}
  for _, bg in ipairs(BG) do
    if side == "Horde" or side == "Alliance" then
      out[#out + 1] = bg.factions[side]
    else
      out[#out + 1] = bg.factions.Horde
      out[#out + 1] = bg.factions.Alliance
    end
  end
  return out
end

-- Die Fraktionsnummer dieses Schlachtfelds für die Seite des Charakters (nil, wenn die Seite nicht bekannt ist)
local function ownId(bg, rec)
  local side = type(rec) == "table" and rec.faction or nil
  return (side == "Horde" or side == "Alliance") and bg.factions[side] or nil
end

---------------------------------------------------------------------------
-- Gespeicherte Läufe
---------------------------------------------------------------------------

-- Läufe einer Fraktion: nur gültige Einträge (gain > 0), höchstens die letzten 10. Beschädigte Daten ergeben eine leere Liste, nie einen Fehler.
local function runsOf(rec, factionID)
  local bg = type(rec) == "table" and rec.bg or nil
  local all = type(bg) == "table" and bg.runs or nil
  local list = type(all) == "table" and all[factionID] or nil
  local out = {}
  if type(list) ~= "table" then
    return out
  end
  for _, run in ipairs(list) do
    if type(run) == "table" and isNumber(run.gain) and run.gain > 0 then
      out[#out + 1] = run.gain
    end
  end
  while #out > MAX_RUNS do
    table.remove(out, 1)
  end
  return out
end

-- Durchschnittlicher Ruf je Match (gerundet) und die Zahl der Läufe, auf der er beruht. Ohne eigene Läufe der Richtwert (kann nil sein) und 0.
function Battlegrounds.average(rec, factionID)
  local bg = BY_FACTION[factionID]
  local gains = runsOf(rec, factionID)
  if #gains == 0 then
    return bg and bg.default or nil, 0
  end
  local sum = 0
  for _, gain in ipairs(gains) do
    sum = sum + gain
  end
  return math.max(1, math.floor(sum / #gains + 0.5)), #gains
end

-- Der offene Lauf: { values, at } oder nil (beschädigt oder zu alt: wird dabei verworfen, wenn geschrieben werden darf)
local function openRun(rec)
  local bg = type(rec) == "table" and rec.bg or nil
  local open = type(bg) == "table" and bg.open or nil
  if open == nil then
    return nil
  end
  local valid = type(open) == "table" and type(open.values) == "table" and isNumber(open.at) and now() - open.at <= MAX_AGE
  if not valid then
    if not ns.dbReadOnly then
      bg.open = nil
    end
    return nil
  end
  return open
end

-- Die Datenablage des Charakters; legt sie an (nur wenn geschrieben werden darf) und repariert beschädigte Teile
local function store(rec)
  if type(rec) ~= "table" or ns.dbReadOnly then
    return nil
  end
  if type(rec.bg) ~= "table" then
    rec.bg = {}
  end
  if type(rec.bg.runs) ~= "table" then
    rec.bg.runs = {}
  end
  return rec.bg
end

local function addRun(rec, factionID, gain)
  local data = store(rec)
  if not data then
    return false
  end
  if type(data.runs[factionID]) ~= "table" then
    data.runs[factionID] = {}
  end
  local list = data.runs[factionID]
  list[#list + 1] = { gain = gain, at = now() }
  while #list > MAX_RUNS do
    table.remove(list, 1)
  end
  return true
end

---------------------------------------------------------------------------
-- Rechnung
---------------------------------------------------------------------------

-- Was die Marken in den Taschen bringen (nur für den eingeloggten Charakter). Je gemessener Abgabe: mögliche Runden = der kleinste Wert aus Taschenbestand
-- geteilt durch die Menge je Runde über alle Gegenstände, höchstens so viele, wie bis zum Ziel nötig sind. Es zählt die Abgabe mit dem meisten Ruf, nie
-- mehrere zusammen (sie können dieselben Marken brauchen). Liefert info.marks (oder nil), ob es überhaupt eine gemessene Abgabe gibt, und bei zu
-- wenig Marken die zuletzt gemessene Abgabe mit Taschenbestand (für den Tooltip). Eine nicht lesbare Anzahl lässt diese Abgabe aus.
local function marksOf(rec, factionID, missing, avg)
  local RepGains = ns.RepGains
  local list = RepGains and RepGains.turnins and RepGains.turnins(rec, factionID) or {}
  if #list == 0 then
    return nil, false, nil
  end
  if ns.inCombat() then
    return nil, true, nil
  end
  local best, shortOf
  for _, turn in ipairs(list) do
    local rounds, rows, readable = nil, {}, true
    for _, item in ipairs(turn.items) do
      local have = Compat.itemCount(item.id)
      if not isNumber(have) then
        readable = false
        break
      end
      local possible = math.floor(have / item.count)
      rounds = rounds and math.min(rounds, possible) or possible
      rows[#rows + 1] = { id = item.id, name = RepGains.itemLabel(item), count = item.count, have = have }
    end
    if readable and rounds then
      shortOf = shortOf or { title = turn.title, gain = turn.gain, items = rows }
      rounds = math.min(rounds, math.max(1, math.ceil(missing / turn.gain - 1e-9)))
      local rep = rounds * turn.gain
      if rounds > 0 and (best == nil or rep > best.rep) then
        local known = true
        for _, row in ipairs(rows) do
          if not MARK_IDS[row.id] then
            known = false
          end
        end
        best = { rounds = rounds, gain = turn.gain, rep = rep, items = rows, title = turn.title, known = known }
      end
    end
  end
  if not best then
    return nil, true, shortOf
  end
  best.rest = math.max(0, missing - best.rep)
  best.enough = best.rest == 0
  if avg and best.rest > 0 then
    best.count = math.max(1, math.ceil(best.rest / avg))
  end
  return best, true, nil
end

-- Wie viele Matches noch fehlen. faction = die Fraktion aus dem Bestand (mit value, max, standing), missing = fehlende Rufpunkte,
-- target = Ziel-Stufe oder nil (Ziele "heute" und in Punkten). Ohne Richtwert und ohne eigenes Match steht keine Zahl da (count = nil).
-- useBags: der eingeloggte Charakter (nur dann sind die Marken in den Taschen bekannt und werden eingerechnet).
local function buildInfo(rec, factionID, faction, missing, target, useBags)
  local bg = BY_FACTION[factionID]
  if not bg or not isNumber(missing) or missing <= 0 then
    return nil
  end
  local avg, runs = Battlegrounds.average(rec, factionID)
  local info = {
    source = "bg", bg = bg.key, faction = factionID, missing = missing, avg = avg, runs = runs, target = target,
    estimate = runs < FEW_RUNS, nowText = Goals.repStandingText and type(faction) == "table" and Goals.repStandingText(faction) or nil,
    useBags = useBags == true,
  }
  if avg then
    info.count = math.max(1, math.ceil(missing / avg))
  end
  if useBags then
    info.marks, info.marksMeasured, info.marksShort = marksOf(rec, factionID, missing, avg)
  end
  return info
end

-- Für Goals/Eta.lua: die Schätzung zu einem Ruf-Ziel, oder nil (anderes Ziel, kein Schlachtfeld, nicht lesbar: dann läuft Eta wie bisher).
-- Die Rechnung, wie viel Ruf fehlt, steht in Goals.repGoalState (Goals/Reputation.lua) und gilt auch für den Ruf-Rechner (Goals/RepGains.lua).
function Battlegrounds.forGoal(goal, result)
  if type(goal) ~= "table" or not BY_FACTION[goal.param] then
    return nil
  end
  local rec, faction, missing, target = Goals.repGoalState(goal, result)
  if not rec then
    return nil
  end
  return buildInfo(rec, goal.param, faction, missing, target, goal.char == ns.charKey())
end

-- Die Rechnung bis Ehrfürchtig für eine Fraktion der eigenen Seite (für /gh av und die Zeile nach dem Match)
local function untilExalted(rec, factionID, faction)
  local missing = Goals.repMissing and Goals.repMissing(faction, MAX_STANDING) or nil
  if not isNumber(missing) or missing <= 0 then
    return nil
  end
  return buildInfo(rec, factionID, faction, missing, MAX_STANDING, true)
end

---------------------------------------------------------------------------
-- Messen
---------------------------------------------------------------------------

-- Ist der Spieler in einem Schlachtfeld? true, false oder nil (das Spiel sagt es nicht)
local function insideBattleground()
  local inside, kind = Compat.inInstance()
  if inside == nil then
    return nil
  end
  return inside == true and kind == "pvp"
end

-- Der Ruf aller eigenen Schlachtfeld-Fraktionen jetzt: { [Nummer] = Ruf } für alle, die nicht schon Ehrfürchtig sind. Dazu die Zahl der lesbaren
-- Fraktionen (0: nichts lesbar, ein neuer Versuch lohnt). useStored: nicht lesbare Werte durch die gespeicherten aus rec.reputations ersetzen (nur beim Beginn).
-- forOpening: Fraktionen, die schon Ehrfürchtig sind, werden nicht gemessen (beim Abschluss zählen sie mit: man kann im Lauf Ehrfürchtig werden).
local function readValues(rec, useStored, forOpening)
  local values, readable = {}, 0
  for _, id in ipairs(ownIds(rec)) do
    local faction = Compat.faction(id)
    local value, standing
    if type(faction) == "table" and isNumber(faction.value) and isNumber(faction.standing) then
      value, standing = faction.value, faction.standing
    elseif useStored and type(rec.reputations) == "table" then
      for _, entry in ipairs(rec.reputations) do
        if type(entry) == "table" and entry.factionID == id and isNumber(entry.value) and isNumber(entry.standing) then
          value, standing = entry.value, entry.standing
          break
        end
      end
    end
    if value then
      readable = readable + 1
      if not forOpening or standing < MAX_STANDING then
        values[id] = value
      end
    end
  end
  return values, readable
end

local retries = 0 -- Fehlversuche des laufenden Abgleichs
local switching -- der offene Lauf, der beim direkten Wechsel Schlachtfeld -> Schlachtfeld abgeschlossen werden muss, obwohl man im Schlachtfeld ist
local sync
local openKnown = false -- gibt es einen offenen Lauf? (gemerkt, damit ein bloßer Ladebildschirm nichts lesen muss)

local function retryLater()
  retries = retries + 1
  if retries > MAX_RETRIES then
    return false
  end
  ns.schedule("bgSync", RETRY_DELAY, sync)
  return true
end

local function report(rec, factionID, gain)
  local bg = BY_FACTION[factionID]
  local faction = Compat.faction(factionID)
  local standing = (type(faction) == "table" and Goals.repStandingText and Goals.repStandingText(faction)) or "?"
  local info = (type(faction) == "table") and untilExalted(rec, factionID, faction) or nil
  local short = info and ns.Eta and ns.Eta.shortText(info) or nil
  if short then
    ns.print(string.format(L.bgRunDoneLeft, Battlegrounds.name(bg), ns.formatNumber(gain), standing, short))
  else
    ns.print(string.format(L.bgRunDone, Battlegrounds.name(bg), ns.formatNumber(gain), standing))
  end
  -- 0.30.0: nach einem gemessenen Match einmal fragen, ob GoalHub das Ruf-Ziel anlegen soll (Goals/RepOffer.lua); stört die Messung nie
  if ns.RepOffer then
    ns.safe("repoffer:match", ns.RepOffer.consider, factionID, "match")
  end
end

-- Gleicht den gespeicherten Lauf mit der Wirklichkeit ab. Ohne Gedächtnis: alles wird aus dem Speicher, dem Ort und dem Ruf neu beurteilt,
-- darum kann ein verspäteter Aufruf nie einen inzwischen neu begonnenen Lauf abschließen (der ist dann "im Schlachtfeld" und nicht wechselnd).
local function syncBody()
  if ns.dbReadOnly then
    return
  end
  local rec = myRec()
  if type(rec) ~= "table" then
    return
  end
  local inside = insideBattleground()
  if inside == nil then
    return
  end
  local open = openRun(rec)
  if switching ~= nil and switching ~= open then
    switching = nil
  end
  local mustClose = open ~= nil and (inside == false or switching == open)
  local mustOpen = inside and (open == nil or mustClose)
  if not mustClose and not mustOpen then
    retries = 0
    return
  end
  if ns.inCombat() then
    ns.afterCombat(sync)
    return
  end
  local values, readable = readValues(rec, false)
  if mustClose then
    if readable == 0 then
      if not retryLater() then
        local data = store(rec)
        if data then
          data.open = nil -- nach den Versuchen verwerfen
        end
        switching = nil
        retries = 0
        if mustOpen then
          return sync()
        end
      end
      return
    end
    -- Der Lauf zählt für das Schlachtfeld mit dem größten Zuwachs
    local bestId, bestGain
    for id, before in pairs(open.values) do
      local after = values[id]
      if isNumber(before) and isNumber(after) and after - before > 0 and (bestGain == nil or after - before > bestGain) then
        bestId, bestGain = id, after - before
      end
    end
    local data = store(rec)
    data.open = nil
    switching = nil
    if bestId and BY_FACTION[bestId] and addRun(rec, bestId, bestGain) then
      Goals.invalidate()
      report(rec, bestId, bestGain)
    end
    retries = 0
  end
  if mustOpen then
    local start, startReadable = readValues(rec, true, true)
    if startReadable == 0 then
      retryLater()
      return
    end
    retries = 0
    local data = store(rec)
    if next(start) ~= nil then
      data.open = { values = start, at = now() }
    end
  end
end

function sync()
  syncBody()
  local rec = (not ns.dbReadOnly) and myRec() or nil
  openKnown = type(rec) == "table" and openRun(rec) ~= nil
end

Battlegrounds.sync = sync

-- Annahme, im Spiel prüfen: PLAYER_ENTERING_WORLD kommt auch bei jedem Betreten und Verlassen eines Schlachtfelds (start = false)
ns.addHook("enterWorld", function(start)
  if ns.dbReadOnly then
    return
  end
  retries = 0
  if start then
    ns.schedule("bgSync", START_DELAY, sync) -- der Charaktersatz ist erst nach etwa 2 Sekunden da
    return
  end
  -- Ein bloßer Ladebildschirm liest nur den Ort (ob man in einem Schlachtfeld ist), sonst nichts
  local inside = insideBattleground()
  if inside == true then
    local rec = myRec()
    local open = rec and openRun(rec) or nil
    if open then
      switching = open -- direkter Wechsel: der alte Lauf wird zuerst abgeschlossen
    end
    sync()
  elseif inside == false and openKnown then
    ns.schedule("bgSync", LEAVE_DELAY, sync)
  end
end)

---------------------------------------------------------------------------
-- Anzeige
---------------------------------------------------------------------------

-- /gh av: je Schlachtfeld der eigenen Seite eine Zeile (Ruf jetzt, was bis Ehrfürchtig fehlt). Die ganze Rechnung steht im Tooltip am Ziel.
-- Der Tipp, ein Ziel anzulegen, kommt höchstens einmal und nur, wenn es für keines der Schlachtfelder ein Ziel gibt.
function Battlegrounds.command()
  if ns.inCombat() then
    ns.print(L.bgCombat)
    return
  end
  local rec = myRec()
  if type(rec) ~= "table" then
    return
  end
  local hasGoal, hintName = false, nil
  for _, goal in ipairs(ns.db and type(ns.db.goals) == "table" and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "reputation" and goal.char == ns.charKey() and BY_FACTION[goal.param] then
      hasGoal = true
    end
  end
  for _, bg in ipairs(BG) do
    local id = ownId(bg, rec)
    local faction = id and Compat.faction(id) or nil
    local name = Battlegrounds.name(bg)
    if not faction or not isNumber(faction.standing) then
      ns.print(string.format(L.bgUnknown, name))
    elseif faction.standing >= MAX_STANDING then
      ns.print(string.format(L.bgDone, faction.name or name))
    else
      local info = untilExalted(rec, id, faction)
      if not info then
        ns.print(string.format(L.bgUnknown, name))
      else
        ns.print(string.format("%s: %s · %s", name, info.nowText or "?", ns.Eta.shortText(info) or "?"))
        hintName = hintName or faction.name or name
      end
    end
  end
  if hintName and not hasGoal then
    ns.print(string.format(L.bgHintGoal, hintName))
  end
end

-- Für die Diagnose: eine Zeile (Läufe, Schnitt, offen ja/nein)
function Battlegrounds.summary()
  local rec = myRec()
  local parts = {}
  for _, bg in ipairs(BG) do
    local id = ownId(bg, rec)
    if id then
      local avg, runs = Battlegrounds.average(rec, id)
      parts[#parts + 1] = string.format("%s runs=%d avg=%s", bg.key, runs, tostring(avg))
    end
  end
  local open = rec and openRun(rec) or nil
  local count = 0
  if open then
    for _ in pairs(open.values) do
      count = count + 1
    end
  end
  parts[#parts + 1] = open and string.format("open=yes values=%d", count) or "open=no"
  return table.concat(parts, " | ")
end
