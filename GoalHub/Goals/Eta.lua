local ADDON, ns = ...

-- "Wie lange noch?" (0.13.0): Jedes Ziel mit Zahlenfortschritt zeigt, wie viel SPIELZEIT es bei deinem Tempo noch etwa braucht.
-- Das Tempo kommt aus drei Quellen, in dieser Reihenfolge:
--   1. Gold-Ziele (gold, goldfarm): Gold pro Stunde aus deinen eigenen Farm-Sitzungen (Farm.statsAll); dazu, wenn die Rangliste der
--      Gegnertypen einen Typ mit genug Daten hat, "an deinem besten Platz".
--   2. Gegenstands-Ziele (items): Stück pro Stunde aus den Farm-Sitzungen, in denen der Gegenstand gefallen ist (mindestens 3 Funde in 2
--      Sitzungen); dazu "oder kaufen", wenn ein Auktionspreis bekannt ist (Compat.auctionPrice).
--      Die Farm-Sitzungen gehören dem eingeloggten Charakter: sie zählen nur für sein Ziel oder ein Konto-Ziel ("*").
--   3. Alles andere mit Zahlen (Ruf, Beruf, Stufe, Ehre, Zähler) und alles, wofür die Farm-Sitzungen nicht reichen: der eigene Verlauf
--      des Ziels. goal.eta = { { Online-Sekunden, Wert }, ... }, höchstens 20 Messpunkte, ein neuer frühestens alle 9 Minuten Spielzeit
--      (20 Punkte reichen so etwa 3 Stunden zurück). Der Wert ist result.current. Fällt er (Gold ausgegeben, Tageswechsel), beginnt der Verlauf neu.
-- Die Zeitachse ist die Online-Zeit des Charakters (bei Konto-Zielen aller Charaktere): ein Zähler, den dieses Modul selbst führt
-- (ns.db.online[Charakter] = Sekunden, jede Minute fortgeschrieben, nie größer als 2 Minuten je Schritt), kein Spiel-Zähler.
-- Nur außerhalb des Kampfes: Die Ziele werden im Kampf gar nicht ausgewertet (Goals.list), darum entsteht dort auch kein Messpunkt.
-- 0.27.0: Ruf-Ziele bei einem Schlachtfeld-Ruf (Alteractal, Warsongschlucht, Arathibecken, Darkspear-Inseln) zählen stattdessen die Matches
--   bis zur Ziel-Stufe (Goals/Battlegrounds.lua): info = { source = "bg", count (kann fehlen), missing, avg, runs, estimate, target }. Sie hat keine "hours".
-- 0.28.0: Ruf-Ziele bei allen anderen Fraktionen zählen, sobald GoalHub etwas gemessen hat, Gegner und/oder Gegenstände einer wiederholbaren Abgabe
--   (Goals/RepGains.lua): info = { source = "rep", missing, target, kills, turn, last, ... }, ebenfalls ohne "hours". Ohne Messung bleibt es bei der Zeitschätzung
--   (info.repHint = true: der Tooltip sagt dann, wann GoalHub die Zahl kennt).
-- Eine Schätzung braucht mindestens 15 Minuten Daten und einen echten Zuwachs; sonst gibt es keine Zahl (nur den Hinweis im Tooltip).

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local Eta = { state = { last = nil, nextRound = nil, ticking = false } }
ns.Eta = Eta

local MAX_SAMPLES = 20
local SAMPLE_GAP = 540 -- Sekunden Spielzeit zwischen zwei Messpunkten
local MIN_SPAN = 900 -- mindestens so viel Spielzeit (15 Minuten) für eine Schätzung aus dem eigenen Verlauf
local FARM_MIN_SECONDS = 900 -- und so viel Farm-Zeit
local TICK_SECONDS = 60
local MAX_GAP = 120 -- ein Zeitsprung (Ruhezustand) zählt nie mehr als so viele Sekunden als Spielzeit
local MAX_EVENINGS = 40
local MIN_HOURS, MAX_HOURS, DEFAULT_HOURS = 1, 6, 2
Eta.MIN_HOURS, Eta.MAX_HOURS, Eta.DEFAULT_HOURS, Eta.MAX_EVENINGS = MIN_HOURS, MAX_HOURS, DEFAULT_HOURS, MAX_EVENINGS

-- Welche Ziel-Arten eine Zahl haben, die wächst
local ELIGIBLE = { gold = true, goldfarm = true, items = true, reputation = true, profession = true, level = true, honor = true, counter = true }

local function clock()
  return (type(GetTime) == "function") and GetTime() or 0
end

local function isNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Was am Ergebnis wächst: Zahl und Zielzahl (result.current / result.target), sonst der Anteil (progress, 0 bis 1; so läuft zum Beispiel
-- ein Ruf-Ziel nach Stufe). Liefert den Wert und das, was noch fehlt, oder nil.
-- Stufen-Ziele (nicht "heute"): Stufe plus Erfahrungsanteil der laufenden Stufe aus dem Bestand (rec.xp / rec.xpMax, vom Snapshot gemerkt, auch bei anderen
-- Charakteren); fehlt der Anteil, zählen ganze Stufen. Es wird nichts live gelesen, also auch nichts im Kampf.
local function levelFraction(goal)
  local rec = ns.db and ns.db.chars and ns.db.chars[goal.char]
  if type(rec) ~= "table" or not (isNumber(rec.xp) and isNumber(rec.xpMax)) or rec.xpMax <= 0 then
    return 0
  end
  return math.max(0, math.min(0.999, rec.xp / rec.xpMax))
end

local function measureOf(result, goal)
  if isNumber(result.current) and isNumber(result.target) then
    local current = result.current
    if goal and goal.id == "level" and goal.span ~= "today" and current < result.target then
      current = current + levelFraction(goal)
    end
    return current, result.target - current, true
  end
  if isNumber(result.progress) then
    return result.progress, 1 - result.progress, false
  end
  return nil
end

---------------------------------------------------------------------------
-- Einstellungen (in settings.goals, siehe Core.lua)
---------------------------------------------------------------------------

local function goalSettings()
  local set = ns.db and ns.db.settings
  return type(set) == "table" and type(set.goals) == "table" and set.goals or {}
end

function Eta.enabled()
  return goalSettings().eta ~= false
end

function Eta.eveningHours()
  local value = goalSettings().eveningHours
  if not isNumber(value) then
    return DEFAULT_HOURS
  end
  return math.max(MIN_HOURS, math.min(MAX_HOURS, math.floor(value + 0.5)))
end

---------------------------------------------------------------------------
-- Online-Zeit
---------------------------------------------------------------------------

-- Schreibt die Zeit seit dem letzten Schritt fort (Ruhezustand: nie mehr als MAX_GAP Sekunden)
function Eta.tick()
  local state = Eta.state
  local now = clock()
  if ns.db and not ns.dbReadOnly then
    local key = ns.charKey()
    if key and state.last then
      local dt = math.min(MAX_GAP, now - state.last)
      if dt > 0 then
        if type(ns.db.online) ~= "table" then
          ns.db.online = {}
        end
        ns.db.online[key] = (tonumber(ns.db.online[key]) or 0) + dt
      end
    end
  end
  state.last = now
end

-- Online-Sekunden eines Charakters ("*": aller Charaktere); die Zeit seit dem letzten Schritt kommt dazu
function Eta.online(key)
  local stored = ns.db and ns.db.online
  local sum = 0
  if type(stored) == "table" then
    if key == "*" then
      for _, seconds in pairs(stored) do
        sum = sum + (tonumber(seconds) or 0)
      end
    else
      sum = tonumber(stored[key]) or 0
    end
  end
  local last = Eta.state.last
  if last and (key == "*" or key == ns.charKey()) then
    sum = sum + math.max(0, math.min(MAX_GAP, clock() - last))
  end
  return sum
end

---------------------------------------------------------------------------
-- Messpunkte
---------------------------------------------------------------------------

local function validPoint(point)
  return type(point) == "table" and isNumber(point[1]) and isNumber(point[2])
end

-- Merkt den Stand eines Ziels (aufgerufen von Goals.list für jedes ausgewertete Ziel; höchstens alle 9 Minuten Spielzeit ein neuer Punkt)
function Eta.sample(entry)
  if not Eta.enabled() or ns.dbReadOnly or ns.inCombat() then
    return
  end
  local goal, result = entry.goal, entry.result
  if not ELIGIBLE[goal.id] or result.unavailable or result.done then
    return
  end
  local value = measureOf(result, goal)
  if not value then
    return
  end
  if goal.char ~= "*" and goal.char ~= ns.charKey() then
    return -- der Stand anderer Charaktere ist nur der letzte gelesene: er gibt keinen Messpunkt
  end
  local at = Eta.online(goal.char)
  local list = goal.eta
  local last = type(list) == "table" and list[#list] or nil
  if last ~= nil and not validPoint(last) then
    goal.eta, list, last = nil, nil, nil -- beschädigter Verlauf: von vorn
  end
  if last then
    if value < last[2] or at < last[1] then
      goal.eta = { { at, value } } -- Wert gefallen (Gold ausgegeben, neuer Tag) oder die Zeit läuft zurück: neuer Verlauf
      return
    end
    if at - last[1] < SAMPLE_GAP then
      return
    end
  end
  if type(list) ~= "table" then
    list = {}
    goal.eta = list
  end
  list[#list + 1] = { at, value }
  while #list > MAX_SAMPLES do
    table.remove(list, 1)
  end
end

---------------------------------------------------------------------------
-- Schätzung
---------------------------------------------------------------------------

local cache = setmetatable({}, { __mode = "k" }) -- Eintrag der Liste -> Schätzung (bis die Liste neu gebaut wird)

local function farmSessions()
  local out = {}
  if not ns.Farm then
    return out
  end
  for _, s in ipairs(ns.Farm.list()) do
    local seconds = ns.Farm.seconds(s)
    if seconds >= 60 then
      out[#out + 1] = { s = s, seconds = seconds }
    end
  end
  return out
end

-- Quelle 1: Gold pro Stunde aus den Farm-Sitzungen
local function goldInfo(remaining)
  if not ns.Farm then
    return nil
  end
  local ok, stats = ns.safe("eta:farmAll", ns.Farm.statsAll)
  if not ok or type(stats) ~= "table" or not isNumber(stats.perHour) or stats.perHour <= 0 or (stats.seconds or 0) < FARM_MIN_SECONDS then
    return nil
  end
  local info = { source = "farm", hours = remaining / stats.perHour, sessions = #farmSessions(), rate = stats.perHour }
  -- Zusätzlich: der beste Gegnertyp (nur einer mit genug Daten; die Sondergruppen zählen nicht)
  local okRank, ranking = ns.safe("eta:ranking", ns.Farm.creatureRanking)
  if okRank and type(ranking) == "table" then
    for _, row in ipairs(ranking) do
      if not row.special and row.enough and isNumber(row.perHour) and row.perHour > 0 then
        info.best = { label = row.key, hours = remaining / row.perHour, rate = row.perHour }
        break
      end
    end
  end
  return info
end

-- Quelle 2: Stück pro Stunde, in den Sitzungen, in denen der Gegenstand gefallen ist
local function itemInfo(itemID, remaining)
  if not ns.Farm or type(itemID) ~= "number" then
    return nil
  end
  local count, seconds, sessions = 0, 0, 0
  for _, row in ipairs(farmSessions()) do
    local s = row.s
    local got = 0
    local entry = type(s.loot) == "table" and s.loot[itemID] or nil
    if type(entry) == "table" then
      got = got + (tonumber(entry.count) or 0)
    end
    local other = type(s.other) == "table" and type(s.other.ids) == "table" and s.other.ids[itemID] or nil
    if type(other) == "table" then
      got = got + (tonumber(other.n) or 0)
    end
    if got > 0 then
      count, seconds, sessions = count + got, seconds + row.seconds, sessions + 1
    end
  end
  if count < 3 or sessions < 2 or seconds < FARM_MIN_SECONDS then
    return nil -- ein Tempo aus einem oder zwei Funden wäre Zufall: mindestens 3 Funde in 2 Sitzungen
  end
  local perHour = count / (seconds / 3600)
  return { source = "items", hours = remaining / perHour, sessions = sessions, rate = perHour }
end

-- Quelle 3: der eigene Verlauf des Ziels
local function progressInfo(goal, value, remaining)
  local list = goal.eta
  if type(list) ~= "table" or not validPoint(list[1]) then
    return nil
  end
  local first = list[1]
  local span = Eta.online(goal.char) - first[1]
  local gain = value - first[2]
  if span < MIN_SPAN or gain <= 0 then
    return nil
  end
  return { source = "progress", hours = remaining / (gain / span) / 3600, span = span / 3600 }
end

-- Die Schätzung für einen Eintrag von Goals.list. Liefert nil (kein Ziel mit Zahlen, erreicht, nicht möglich, Restzeit aus, Kampf),
-- { nodata = true, buy = Kupfer oder nil } (zu wenig Daten) oder { source, hours, ... }:
--   source = "farm" | "items" | "progress"; hours = Spielstunden; sessions, rate (Kupfer oder Stück je Stunde), span (Stunden des Verlaufs);
--   best = { label, hours, rate } (nur Gold); buy = Kupfer (nur Gegenstände mit bekanntem Preis)
function Eta.forEntry(entry)
  if not Eta.enabled() or ns.inCombat() or type(entry) ~= "table" or type(entry.goal) ~= "table" or type(entry.result) ~= "table" then
    return nil
  end
  if cache[entry] ~= nil then
    return cache[entry] or nil
  end
  local goal, result = entry.goal, entry.result
  local info
  local value, remaining, real = measureOf(result, goal)
  if ELIGIBLE[goal.id] and not result.unavailable and not result.done and value then
    if remaining > 0 then
      if goal.id == "reputation" and ns.Battlegrounds then
        local okBg, bg = ns.safe("eta:bg", ns.Battlegrounds.forGoal, goal, result)
        if okBg and type(bg) == "table" then
          info = bg
        end
      end
      -- 0.28.0: jede andere Fraktion, bei der GoalHub Gegner oder Abgaben gemessen hat
      if goal.id == "reputation" and not info and ns.RepGains then
        local okRep, rep = ns.safe("eta:rep", ns.RepGains.forGoal, goal, result)
        if okRep and type(rep) == "table" then
          info = rep
        end
      end
      -- Die Farm-Sitzungen gehören dem eingeloggten Charakter: nur für sein Ziel oder ein Konto-Ziel ("*") zählen sie
      local farmOk = real and (goal.char == "*" or goal.char == ns.charKey())
      if farmOk and (goal.id == "gold" or goal.id == "goldfarm") then
        info = goldInfo(remaining)
      elseif farmOk and goal.id == "items" then
        info = itemInfo(goal.param, remaining)
      end
      info = info or progressInfo(goal, value, remaining) or { nodata = true }
      if goal.id == "reputation" and info.source ~= "bg" and info.source ~= "rep" and ns.RepGains then
        info.repHint = true -- der Tooltip nennt, wann GoalHub die Zahl der Gegner oder Abgaben kennt
      end
      if goal.id == "items" and type(goal.param) == "number" then
        local price = select(1, Compat.auctionPrice(goal.param))
        if isNumber(price) and price > 0 then
          info.buy = math.floor(remaining * price)
        end
      end
    end
  end
  cache[entry] = info or false
  return info
end

---------------------------------------------------------------------------
-- Texte
---------------------------------------------------------------------------

-- Zahl mit höchstens einer Nachkommastelle, in der Schreibweise der Sprache ("2,5" / "2.5")
local function decimalText(value)
  local text = string.format("%.1f", value)
  text = string.gsub(text, "%.0$", "")
  return (string.gsub(text, "%.", L.decimalSeparator))
end

-- "35 Min." / "2 Std." / "2,5 Std.": unter einer Stunde auf 5 Minuten gerundet, sonst auf eine halbe Stunde (ab 10 Stunden auf ganze)
function Eta.durationText(hours)
  hours = math.max(0, tonumber(hours) or 0)
  if hours < 1 then
    local minutes = math.max(5, math.floor(hours * 60 / 5 + 0.5) * 5)
    if minutes >= 60 then
      return string.format(L.etaHours, "1")
    end
    return string.format(L.etaMinutes, minutes)
  end
  local rounded = hours >= 10 and math.floor(hours + 0.5) or math.floor(hours * 2 + 0.5) / 2
  return string.format(L.etaHours, decimalText(rounded))
end

-- Zahl der Abende (aufgerundet, mindestens 1)
function Eta.evenings(hours)
  return math.max(1, math.ceil(hours / Eta.eveningHours() - 0.001))
end

-- Schlachtfeld-Ruf (0.27.0): "noch ca. 42 AVs bis Ehrfürchtig". Alteractal zählt AVs, die anderen Schlachtfelder "Matches".
-- Solange weniger als 3 eigene Matches gemessen sind, steht "(Schätzung)" dahinter, kompakt "(geschätzt)". Ohne Richtwert und ohne eigenes
-- Match (Darkspear-Inseln) gibt es keine Matchzahl, nur die fehlenden Rufpunkte.
-- 0.30.0: Hat der eingeloggte Charakter Marken in den Taschen (info.marks, Goals/Battlegrounds.lua), steht dahinter "(mit Marken 38)", bei Abgaben, die keine
-- Schlachtfeld-Marken sind, "(mit Abgaben 38)". Die Schätzung wandert in dieselbe Klammer: "(Schätzung, mit Marken 38)". Ändert sich die Zahl durch die
-- Marken nicht, gibt es keine Klammer. Reichen die Marken ganz: "genug Marken in den Taschen: noch 3 Abgaben bis Ehrfürchtig".

-- Der Text ohne Schätzung und ohne Marken für eine Zahl von Matches (count) bzw. fehlende Rufpunkte (missing, wenn es keine Matchzahl gibt)
local function bgPlainText(info, compact, count, missing)
  if not count then
    if compact or not info.target then
      return string.format(L.bgNoGuessCompact, ns.formatNumber(missing))
    end
    return string.format(L.bgNoGuess, ns.formatNumber(missing), Goals.standingName(info.target))
  end
  local one = count == 1
  local av = info.bg == "av"
  if compact or not info.target then
    if av then
      return string.format(one and L.avShortCompactOne or L.avShortCompact, count)
    end
    return string.format(one and L.bgShortCompactOne or L.bgShortCompact, count)
  end
  if one then
    return string.format(av and L.avShortOne or L.bgShortOne, Goals.standingName(info.target))
  end
  return string.format(av and L.avShort or L.bgShort, count, Goals.standingName(info.target))
end

-- "genug Marken in den Taschen: noch 3 Abgaben bis Ehrfürchtig" (bei anderen Gegenständen "genug in den Taschen: ...")
local function bgEnoughText(info, compact, marks)
  local one = marks.rounds == 1
  local withTarget = not compact and info.target ~= nil
  if marks.known then
    if withTarget then
      return one and string.format(L.bgMarksEnoughOne, Goals.standingName(info.target)) or string.format(L.bgMarksEnough, marks.rounds, Goals.standingName(info.target))
    end
    return one and L.bgMarksEnoughCompactOne or string.format(L.bgMarksEnoughCompact, marks.rounds)
  end
  if withTarget then
    return one and string.format(L.repEnoughShortOne, Goals.standingName(info.target)) or string.format(L.repEnoughShort, marks.rounds, Goals.standingName(info.target))
  end
  return one and L.repEnoughCompactOne or string.format(L.repEnoughCompact, marks.rounds)
end

-- Die kurze Zeile eines Schlachtfeld-Ziels (siehe oben); compact: ohne "bis <Stufe>"
local function bgShortText(info, compact)
  local marks = info.marks
  if marks and marks.enough then
    return bgEnoughText(info, compact, marks)
  end
  local text = bgPlainText(info, compact, info.count, info.missing)
  local est = info.estimate and info.count ~= nil
  -- Die Zahl nach den Marken: Matches, sonst fehlende Rufpunkte. Gleiche Zahl wie ohne Marken: keine Klammer.
  local changed = marks and ((info.count and marks.count ~= info.count) or (not info.count and marks.rest ~= info.missing))
  if changed then
    local value = ns.formatNumber(info.count and marks.count or marks.rest)
    local suffix
    if marks.known then
      suffix = est and (compact and L.bgMarksSuffixCompactEst or L.bgMarksSuffixEst) or L.bgMarksSuffix
    else
      suffix = est and (compact and L.bgTurnSuffixCompactEst or L.bgTurnSuffixEst) or L.bgTurnSuffix
    end
    return text .. " " .. string.format(suffix, value)
  end
  if est then
    text = text .. " " .. (compact and L.bgEstimateCompact or L.bgEstimate)
  end
  return text
end

-- "Name (12), Name2 (3)" aus Zeilen { name, have }
local function bgItemsText(rows, withCount)
  local parts = {}
  for _, row in ipairs(rows) do
    if withCount then
      parts[#parts + 1] = string.format("%d× %s", row.count, row.name)
    else
      parts[#parts + 1] = string.format("%s (%d)", row.name, row.have)
    end
  end
  return table.concat(parts, ", ")
end

-- Die Zeilen für den Tooltip beim Schlachtfeld-Ruf: Kurzzeile, aktueller Ruf, Grundlage (eigener Schnitt oder Richtwert), dann je nach Lage die Marken
local function bgTipLines(info)
  local lines = { bgShortText(info) }
  lines[#lines + 1] = string.format(L.bgTipNow, info.nowText or "?", ns.formatNumber(info.missing))
  local name = ns.Battlegrounds and ns.Battlegrounds.nameOf(info.bg) or ""
  if info.runs == 0 then
    if info.avg then
      lines[#lines + 1] = string.format(L.bgTipDefault, ns.formatNumber(info.avg), name)
    else
      lines[#lines + 1] = L.bgTipNoDefault
    end
  else
    lines[#lines + 1] = string.format(info.runs == 1 and L.bgTipAverageOne or L.bgTipAverage, ns.formatNumber(info.avg), name, info.runs)
    if info.estimate then
      lines[#lines + 1] = info.runs == 1 and L.bgTipFewOne or string.format(L.bgTipFew, info.runs)
    end
  end
  local marks = info.marks
  if marks then
    -- (a) Marken in den Taschen
    lines[#lines + 1] = string.format(L.bgTipMarksBags, bgItemsText(marks.items, false))
    if marks.rounds == 1 then
      lines[#lines + 1] = string.format(L.bgTipMarksRoundsOne, ns.formatNumber(marks.rep))
    else
      lines[#lines + 1] = string.format(L.bgTipMarksRounds, marks.rounds, ns.formatNumber(marks.gain), ns.formatNumber(marks.rep))
    end
    if marks.enough then
      lines[#lines + 1] = L.bgTipMarksEnough
    else
      -- Was danach bleibt, in derselben Schreibweise wie die Kurzzeile (ohne Marken-Klammer)
      local after = { bg = info.bg, target = info.target, estimate = info.estimate }
      lines[#lines + 1] = string.format(L.bgTipMarksAfter, bgPlainText(after, false, marks.count, marks.rest) .. ((info.estimate and marks.count) and (" " .. L.bgEstimate) or ""))
    end
    lines[#lines + 1] = L.bgTipMarksFuture
  elseif info.marksShort then
    -- (b) eine Abgabe ist bekannt, aber es sind zu wenige Marken in den Taschen
    lines[#lines + 1] = string.format(L.bgTipMarksShort, bgItemsText(info.marksShort.items, true), bgItemsText(info.marksShort.items, false))
    lines[#lines + 1] = L.bgTipMarksFuture
  elseif not info.useBags then
    lines[#lines + 1] = L.bgTipMarksOther
  elseif not info.marksMeasured then
    -- (c) noch nichts gemessen
    lines[#lines + 1] = L.bgTipMarksLearn
  end
  return lines
end

-- Die kurze Zeile für Leiste und Fensterzeile: "noch etwa 2 Std. (1 Abend)", nil ohne Schätzung. compact: ohne die Klammer mit den Abenden
function Eta.shortText(info, compact)
  if type(info) == "table" and info.source == "bg" and isNumber(info.missing) then
    return bgShortText(info, compact)
  end
  if type(info) == "table" and info.source == "rep" and isNumber(info.missing) and ns.RepGains then
    return ns.RepGains.shortText(info, compact)
  end
  if type(info) ~= "table" or info.nodata or not isNumber(info.hours) then
    return nil
  end
  local evenings = Eta.evenings(info.hours)
  if evenings > MAX_EVENINGS then
    return string.format(L.etaTooMany, MAX_EVENINGS)
  end
  if info.hours < 1 or compact then
    return string.format(L.etaShort, Eta.durationText(info.hours))
  end
  local evening = evenings == 1 and L.etaEveningOne or string.format(L.etaEveningMany, evenings)
  return string.format(L.etaShortEvenings, Eta.durationText(info.hours), evening)
end

-- Die Zeilen für den Tooltip: Grundlage, Zusätze, "geschätzt"; bei zu wenig Daten der Hinweis
function Eta.tipLines(info)
  local lines = {}
  if type(info) ~= "table" then
    return lines
  end
  if info.source == "bg" and isNumber(info.missing) then
    return bgTipLines(info)
  end
  if info.source == "rep" and isNumber(info.missing) and ns.RepGains then
    return ns.RepGains.tipLines(info)
  end
  if info.nodata then
    lines[1] = L.etaNone
  else
    lines[1] = Eta.shortText(info)
    if info.source == "farm" then
      lines[#lines + 1] = string.format(info.sessions == 1 and L.etaBasisFarmOne or L.etaBasisFarm, info.sessions, (ns.Farm and ns.Farm.shortMoney(info.rate) or ns.formatMoney(info.rate)))
    elseif info.source == "items" then
      lines[#lines + 1] = string.format(L.etaBasisItems, info.sessions, decimalText(info.rate))
    else
      lines[#lines + 1] = string.format(L.etaBasisProgress, Eta.durationText(info.span or 0))
    end
    if info.best then
      lines[#lines + 1] = string.format(L.etaBest, info.best.label, Eta.durationText(info.best.hours))
    end
  end
  if info.buy then
    lines[#lines + 1] = string.format(L.etaBuy, ns.formatMoney(info.buy))
  end
  if not info.nodata then
    lines[#lines + 1] = L.etaEstimated
  end
  if info.repHint then
    lines[#lines + 1] = L.repTipLearn
  end
  return lines
end

-- Für die Fenster (geschützt): die kurze Zeile, die Zeilen für den Tooltip und die kurze Zeile ohne Abende (für enge Stellen) eines Eintrags von Goals.list. nil, nil ohne Schätzung
-- (kein Ziel mit Zahlen, erreicht, Restzeit aus); bei zu wenig Daten nur der Hinweis in den Tooltip-Zeilen.
function Eta.display(entry)
  local ok, info = ns.safe("eta:display", Eta.forEntry, entry)
  if not ok or not info then
    return nil, nil
  end
  return Eta.shortText(info), Eta.tipLines(info), Eta.shortText(info, true)
end

---------------------------------------------------------------------------
-- Zeitgeber
---------------------------------------------------------------------------

local function loop()
  local state = Eta.state
  if state.ticking then
    return
  end
  state.ticking = true
  ns.safe("eta:tick", Eta.tick)
  if Eta.enabled() and not ns.inCombat() and ns.db and not ns.dbReadOnly then
    local key = ns.charKey()
    local at = key and Eta.online(key) or 0
    if key and state.nextRound == nil then
      state.nextRound = at + SAMPLE_GAP -- die erste Runde nach dem Einloggen kommt erst nach 9 Minuten: beim Einloggen lesen die Fenster die Ziele selbst
    elseif key and at >= state.nextRound then
      state.nextRound = at + SAMPLE_GAP
      ns.safe("eta:measure", Goals.measureAll) -- alle Ziele einmal frisch lesen: so entstehen die Messpunkte auch, wenn kein Fenster offen ist
      -- Hat sich dabei eine Schätzung geändert, zeichnen die Fenster neu (sparsam: höchstens einmal je Runde, nie im Kampf)
      local parts = {}
      for _, entry in ipairs(Goals.list()) do
        parts[#parts + 1] = (entry.uid or "?") .. "=" .. tostring(Eta.shortText(Eta.forEntry(entry)))
      end
      local signature = table.concat(parts, "|")
      local old = state.signature
      state.signature = signature
      -- 0.14.1: auch die erste Runde meldet sich (old == nil): die Fenster haben vorher nur den Stand aus dem Einloggen gezeichnet
      if old ~= signature and not ns.inCombat() then
        Goals.invalidate()
      end
    end
  end
  ns.safe("eta:schedule", ns.schedule, "etaTick", TICK_SECONDS, loop)
  state.ticking = false
end

-- Eine neue Liste der Ziele (Bestand geändert, Ziel hinzugefügt): die gemerkten Schätzungen sind veraltet
Goals.addListener(function()
  cache = setmetatable({}, { __mode = "k" })
end)

-- Eine Farm-Änderung (neue Beute, Sitzung beendet) macht die Schätzungen aus der Farm ungültig; die Fenster fragen beim nächsten Zeichnen neu
if ns.Farm then
  ns.Farm.addListener(function()
    cache = setmetatable({}, { __mode = "k" })
  end)
end

ns.addHook("enterWorld", function(start)
  if start then
    Eta.state.last = clock()
    ns.safe("eta:schedule", ns.schedule, "etaTick", TICK_SECONDS, loop)
  end
end)

-- Annahme, im Spiel prüfen: PLAYER_LOGOUT kommt beim Ausloggen und Beenden; sonst fehlen die letzten Sekunden der Online-Zeit (höchstens eine Minute)
if Compat.has("CreateFrame") then
  local made, frame = pcall(CreateFrame, "Frame")
  if made and type(frame) == "table" then
    pcall(frame.RegisterEvent, frame, "PLAYER_LOGOUT")
    pcall(frame.SetScript, frame, "OnEvent", function()
      ns.safe("eta:logout", Eta.tick)
    end)
  end
end
