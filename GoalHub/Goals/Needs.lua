local ADDON, ns = ...

-- Materialübersicht (0.17.0): "Was brauchen meine Ziele noch, und wo liegt es schon?" Eine Stelle sammelt den offenen Bedarf aller aktiven Ziele des
-- aktuellen Charakters: Gegenstands-Ziele (Goals/Items.lua), Raid-Vorräte (Goals/Supply.lua, mit den Zutaten bekannter Rezepte aus GoalHubDB.recipes) und
-- die Händlerliste (Actions/Shopping.lua). Je Gegenstand: gebraucht, vorhanden (über alle eigenen Charaktere, mit Fundort und Alter der Daten), fehlt, wofür
-- (Liste der Ziele) und der beste Weg dahin. Gezeigt wird das in Heute im Abschnitt "Besorgen" (Needs.entries); das Vorratsfenster bleibt die Detailansicht
-- EINES Vorrats.
--
-- Nichts davon liest live: es rechnet aus den gespeicherten Daten (Bestand, Rezepte, Preise). Das Ergebnis wird gemerkt (bis sich Ziele, Bestand oder Preise
-- ändern, höchstens eine Minute) und im Kampf nicht neu gerechnet.
--
-- Die gemeinsame Reservierung: Needs.reserved(id) sagt, wie viel von einem Gegenstand die Ziele brauchen (Vorräte samt Zutaten für Fehlendes und der Bedarf der
-- Gegenstands-Ziele, siehe itemGoalNeed). "Wertvolles" und "Kann weg" nehmen aus, was hier gebraucht wird; "Besorgen" (collect) rechnet den Bedarf mit
-- derselben Funktion: ein einziger Rechenweg, nicht zwei.
-- Mengen: Vorräte zählen zusammen (Vorrat 10 plus Sammelziel 20 ergeben 30); bei Gegenstands-Zielen desselben Charakters gilt das Größte (zwei Ziele "habe 20" brauchen nicht 40).

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals
local Supply = ns.Supply

local Needs = {}
ns.Needs = Needs

Needs.MAX_ROWS = 60 -- so viele Gegenstände zeigt "Besorgen" höchstens; der Rest steht als "und N weitere"
local MAX_GOAL_NAMES = 3 -- so viele Ziele nennt die Unterzeile (der Tooltip nennt alle)
local MAX_GOALS_PER_ROW = 8 -- so viele Ziele merkt sich eine Zeile
local ICON = "Interface\\Icons\\INV_Misc_Bag_10" -- Annahme, im Spiel prüfen: dieses Symbol gibt es

-- Ansicht der Liste: "item" (nach Gegenstand) oder "goal" (nach Ziel). Nur Seitenzustand, nie gespeichert.
Needs.view = "item"

local memo -- { bucket, result }
local demandMemo
local reserveMapMemo

function Needs.invalidate()
  memo = nil
  demandMemo = nil
  reserveMapMemo = nil
end

Goals.addListener(Needs.invalidate)
if ns.Prices and ns.Prices.addListener then
  ns.Prices.addListener(Needs.invalidate)
end

---------------------------------------------------------------------------
-- Die EINE Bedarfsrechnung für Gegenstands-Ziele (gilt für "Besorgen" und für die Reservierung von "Wertvolles" und "Kann weg")
---------------------------------------------------------------------------

-- Wie viel Stück ein Gegenstands-Ziel beim Charakter des Ziels halten muss, und welche Art es ist:
--   "hold"  Besitz-Ziel (langfristig, "N Stück haben"): N, solange das Ziel besteht; auch wenn es gerade erreicht ist, denn erreicht gilt es nur, solange man
--           die Ware hat (Goals/Engine.lua: doneAt gilt nur, solange das Ziel erreicht ist). Frei wird sie erst, wenn das Ziel gelöscht ist.
--   "today" Zuwachs-Ziel ("heute N sammeln", fester Startwert): Startwert plus N, solange es heute offen ist: ein Verkauf zerstört den Zuwachs. Ist es erreicht
--           (und verbucht: goal.announced) oder der Tag vorbei, hält es nichts mehr. Am Tageswechsel verlässt das Ziel die Liste (Goals.rollover).
-- Bewusst: ein als erreicht gemeldetes Heute-Ziel (goal.announced) hält nichts mehr zurück, auch wenn der Bestand danach wieder fällt.
-- Liefert nil, wenn das Ziel nichts hält. Aus gespeicherten Daten, nichts wird live gelesen.
local function itemGoalNeed(goal, rec)
  if type(goal) ~= "table" or goal.id ~= "items" or type(goal.param) ~= "number" or type(goal.target) ~= "number" or type(rec) ~= "table" then
    return nil
  end
  if goal.span == "today" then
    if goal.day and goal.day ~= ns.dayKey() then
      return nil
    end
    local have = Goals.countItem(rec, goal.param)
    local base = type(goal.base) == "number" and goal.base or have
    if goal.announced == true or have - base >= goal.target then
      return nil
    end
    return base + goal.target, "today"
  end
  return goal.target, "hold"
end
Needs.itemGoalNeed = itemGoalNeed

-- Der Bedarf aller Gegenstands-Ziele nach Charakter: { [Charakter] = { [Gegenstand] = { qty, kind, goal } } }; je Charakter und Gegenstand zählt das Größte
local function demand()
  if demandMemo then
    return demandMemo
  end
  local out = {}
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    local rec = type(goal) == "table" and goal.id == "items" and ns.db.chars and ns.db.chars[goal.char] or nil
    local qty, kind = itemGoalNeed(goal, rec)
    if qty then
      local c = out[goal.char]
      if not c then
        c = {}
        out[goal.char] = c
      end
      local d = c[goal.param]
      if not d or qty > d.qty then
        c[goal.param] = { qty = qty, kind = kind, goal = goal }
      end
    end
  end
  demandMemo = out
  return out
end

-- Was die Ziele konto-weit an einem Gegenstand brauchen: Vorräte (Menge und Zutaten für Fehlendes, Supply.reserveMap) plus der Bedarf der Gegenstands-Ziele
-- aller Charaktere. Vorrat 10 und Sammelziel 20 ergeben 30. Es ist der Bedarf, nicht der Bestand: mehr Bestand heißt nie weniger Reservierung
-- (höchstens reserviert "Wertvolles" ohnehin, was da ist).
function Needs.reserveMap()
  if reserveMapMemo then
    return reserveMapMemo
  end
  local map = {}
  for id, n in pairs(Supply.reserveMap()) do
    map[id] = n
  end
  for _, c in pairs(demand()) do
    for id, d in pairs(c) do
      map[id] = (map[id] or 0) + d.qty
    end
  end
  reserveMapMemo = map
  return map
end

-- Der FREIE Bestand eines anderen Charakters: sein Bestand minus der Bedarf seiner eigenen Ziele und Vorräte. Nur der zählt für andere Charaktere
-- ("Besorgen" und Reservierung), nie der ganze.
local function ownNeed(charKey, id)
  local d = demand()[charKey]
  local need = d and d[id] and d[id].qty or 0
  for _, goal in ipairs(Supply.listFor(charKey)) do
    need = need + (type(goal.items) == "table" and tonumber(goal.items[id]) or 0)
  end
  return need
end

local function freeStock(charKey, id)
  local rec = ns.db and ns.db.chars and ns.db.chars[charKey]
  if type(rec) ~= "table" then
    return 0
  end
  return math.max(0, (Goals.countItem(rec, id)) - ownNeed(charKey, id))
end
Needs.freeStock = freeStock

function Needs.reserved(id)
  return Needs.reserveMap()[id] or 0
end

-- Wie viel davon gehört dem aktuellen Charakter zurückgelegt? (others bleibt für die Aufrufer; gezählt wird der freie Bestand aller anderen Charaktere.) Reihenfolge der Deckung: erst der Bestand beim Charakter des Ziels, dann bei den anderen.
--   * Ziele des aktuellen Charakters: voll (der Bestand hier deckt sie zuerst).
--   * Ziele anderer Charaktere: nur was bei jenem Charakter noch fehlt (bis zur Fehlmenge): das deckt der aktuelle Charakter mit ("schick es dir per Post").
--   * Vorräte: wie Supply.reserveHere (was andere eigene Charaktere schon halten, zählt ab).
-- others: Liste von Charakter-Datensätzen (nicht der aktuelle)
function Needs.reservedHere(id, others)
  local me = ns.charKey()
  -- Vorräte: was andere Charaktere FREI halten (nicht ihre eigene Ware für eigene Ziele), deckt den Bedarf mit ab
  -- Eigene Vorräte zählen voll; die Vorräte anderer Charaktere nur mit ihrem Fehlbetrag (Bedarf minus Bestand dort, ohne dessen Ziele): deckt jener sie selbst,
  -- sperren sie hier nichts.
  local freeElsewhere, otherSupply, shortfall = 0, 0, 0
  for key, rec in pairs(ns.db and ns.db.chars or {}) do
    if key ~= me then
      freeElsewhere = freeElsewhere + freeStock(key, id)
      local want = 0
      for _, goal in ipairs(Supply.listFor(key)) do
        want = want + (type(goal.items) == "table" and tonumber(goal.items[id]) or 0)
      end
      if want > 0 then
        local goals = demand()[key]
        local itemGoal = goals and goals[id] and goals[id].qty or 0
        local stock = type(rec) == "table" and (Goals.countItem(rec, id)) or 0
        otherSupply = otherSupply + want
        shortfall = shortfall + math.max(0, want - math.max(0, stock - itemGoal))
      end
    end
  end
  local total = math.max(0, Supply.reserveOf(id) - otherSupply - freeElsewhere) + shortfall
  for key, c in pairs(demand()) do
    local d = c[id]
    if d then
      if key == me then
        total = total + d.qty
      else
        local rec = ns.db.chars[key]
        local stock = type(rec) == "table" and Goals.countItem(rec, id) or 0
        total = total + math.max(0, d.qty - stock)
      end
    end
  end
  return total
end

-- Ein Satz, warum etwas zurückgehalten wird (für den Tooltip von "Wertvolles"), oder nil
function Needs.reserveNote(id)
  -- der Heute-Satz nur, wenn die Reservierung HIER von einem offenen Heute-Ziel dieses Charakters stammt
  local mine = demand()[ns.charKey()]
  local d = mine and mine[id]
  if d and d.kind == "today" then
    local details = Compat.itemDetails(id)
    local title = string.format(L.goalItemsToday, d.goal.target, details and details.name or string.format(L.itemN, tostring(id)))
    return string.format(L.needReserveToday, title)
  end
  local n = Needs.reserved(id)
  if n > 0 then
    return string.format(L.needReserveHeld, n)
  end
  return nil
end

---------------------------------------------------------------------------
-- Bestand
---------------------------------------------------------------------------

-- Wie viel von einem Gegenstand alle eigenen Charaktere haben und wo: Summe und Liste { key, name, bags, bank, mail, n, seen } (der aktuelle zuerst).
-- seen: der älteste Stand der Daten, aus dem diese Zahl kommt (nur bei anderen Charakteren; der aktuelle ist live).
local function holdingsOf(id, chars, me)
  local total, list = 0, {}
  for key, rec in pairs(chars or {}) do
    if type(rec) == "table" then
      local n, info = Goals.countItem(rec, id)
      if key ~= me then
        n = freeStock(key, id) -- von anderen Charakteren zählt nur der freie Bestand
      end
      if n > 0 then
        local oldest
        if key ~= me and type(rec.seen) == "table" then
          for _, container in ipairs({ "bags", "bank", "mail" }) do
            local stamp = rec.seen[container]
            if info[container] > 0 and type(stamp) == "number" and (not oldest or stamp < oldest) then
              oldest = stamp
            end
          end
        end
        total = total + n
        local bags, bank, mail = info.bags, info.bank, info.mail
        if key ~= me then
          -- nur der freie Teil steht da: erst Taschen, dann Bank, dann Post
          bags = math.min(bags, n)
          bank = math.min(bank, n - bags)
          mail = math.min(mail, n - bags - bank)
        end
        list[#list + 1] = { key = key, name = rec.name or key, bags = bags, bank = bank, mail = mail, n = n, seen = oldest }
      end
    end
  end
  table.sort(list, function(a, b)
    if (a.key == me) ~= (b.key == me) then
      return a.key == me
    end
    return tostring(a.key) < tostring(b.key)
  end)
  return total, list
end

-- "Taschen 3, Bank 2 · Twink: Bank 12" und, wenn der Stand eines anderen Charakters einen Tag oder älter ist, "(Stand: vor 3 Tagen)"
local function placesText(places, me)
  if #places == 0 then
    return ""
  end
  local text = Supply.whereText({ places = places }, me)
  local oldest
  for _, place in ipairs(places) do
    if place.seen and (not oldest or place.seen < oldest) then
      oldest = place.seen
    end
  end
  if oldest and time() - oldest >= 86400 and ns.Hub and ns.Hub.ageText then
    text = text .. " " .. string.format(L.needPlacesAge, ns.Hub.ageText(oldest, "ageNeverSeen"))
  end
  return text
end

---------------------------------------------------------------------------
-- Sammeln
---------------------------------------------------------------------------

local function emptyResult()
  return { rows = {}, goals = {}, total = nil, noPrice = 0, count = 0 }
end

-- Der beste Weg zu einem Gegenstand, der fehlt: { key, short, text, price }. Reihenfolge: es liegt schon bei einem anderen Charakter, selbst herstellen
-- (Rezept bekannt), selbst sammeln (Beruf reicht), Händler (steht auf der Einkaufsliste), Auktionshaus (Preis bekannt), sonst "anderswo".
-- Dieselben Bausteine wie im Vorratsfenster: Supply.recipeFor, Supply.gatherInfo, Supply.priceInfo.
local function wayFor(row, skills)
  if row.lack <= 0 then
    return { key = "mail", short = L.needWayMailShort, text = L.needWayMail }
  end
  if row.primary and Supply.recipeFor(row.id) then
    return { key = "craft", short = L.needWayCraftShort, text = L.needWayCraft }
  end
  local gather = Supply.gatherInfo(row.id, skills)
  if gather and gather.can then
    return { key = "gather", short = L.needWayGatherShort, text = string.format(L.needWayGather, L[ns.Materials.PROFESSION_KEYS[gather.prof]], gather.skill) }
  end
  if (ns.Shopping and ns.Shopping.get and ns.Shopping.get(row.id)) or (ns.Places and ns.Places.hasVendor(row.id)) then
    -- 0.23.0: auch ein bekannter Händler zählt (Places.lua); der Satz mit dem Ort entsteht beim Zeichnen (rowEntry), damit die Entfernung stimmt
    return { key = "vendor", short = L.needWayVendorShort, text = L.needWayVendor }
  end
  local price = Supply.priceInfo(row.id)
  if price then
    local scan = ns.Prices and ns.Prices.get and ns.Prices.get(row.id) or nil
    local age = ""
    if scan and scan.seen and ns.Hub and ns.Hub.ageText and time() - scan.seen >= 3600 then
      age = " " .. string.format(L.needWayAuctionAge, ns.Hub.ageText(scan.seen, "ageNeverSeen"))
    end
    return {
      key = "auction", short = L.needWayAuctionShort, price = price.price,
      text = string.format(L.needWayAuction, ns.formatMoney(price.price), Supply.trendSuffix(price.trend)) .. age,
    }
  end
  return { key = "other", short = L.needWayOtherShort, text = L.needWayOther }
end

-- Der offene Bedarf des aktuellen Charakters. Liefert { rows, goals, total, noPrice, count }:
--   rows  Liste { id, name, need, have, here, lack, toMove, places, goals = { { uid, title } }, way, onShop, primary } nach Namen sortiert
--   goals Liste { uid, title, icon, rows } der Ziele mit offenem Bedarf (für die Ansicht "Nach Ziel")
--   total was "alles kaufen" im Auktionshaus etwa kostet (Kupfer, nur Gegenstände mit bekanntem Preis, nie doppelt gezählt) oder nil
--   noPrice wie viele zu besorgende Gegenstände dabei ohne Preis sind (nicht mitgerechnet)
function Needs.collect(forKey)
  local bucket = math.floor((type(time) == "function" and time() or 0) / 60)
  if not forKey and memo and (memo.bucket == bucket or ns.inCombat()) then
    return memo.result
  end
  if ns.inCombat() or not ns.db then
    return emptyResult()
  end
  local me = forKey or ns.charKey()
  if not me then
    return emptyResult()
  end
  local chars = ns.db.chars or {}
  local byId, order = {}, {}
  local goalList, goalByUid = {}, {}

  local function rowOf(id)
    local row = byId[id]
    if not row then
      row = { id = id, sup = 0, hold = 0, craft = 0, goals = {}, goalSeen = {}, primary = false }
      byId[id] = row
      order[#order + 1] = row
    end
    return row
  end
  local function goalOf(entry)
    local uid = entry.uid or entry.goal
    local goal = goalByUid[uid]
    if not goal then
      goal = { uid = entry.uid, title = (entry.result and entry.result.title) or tostring(entry.goal and entry.goal.param or "?"), icon = entry.def and entry.def.icon, rows = {} }
      goalByUid[uid] = goal
      goalList[#goalList + 1] = goal
    end
    return goal
  end
  local function tie(row, goal)
    if not row.goalSeen[goal] and #row.goals < MAX_GOALS_PER_ROW then
      row.goalSeen[goal] = true
      row.goals[#row.goals + 1] = goal
      goal.rows[#goal.rows + 1] = row
    end
  end

  -- 1. Vorräte und Gegenstands-Ziele des aktuellen Charakters (nur offene)
  local ties = {} -- erst alles zählen, dann gegen den Bestand rechnen: { row, goal } in der Reihenfolge der Ziele
  for _, entry in ipairs(Goals.list()) do
    local goal = entry.goal
    if entry.char == me and type(goal) == "table" and entry.result and not entry.result.unavailable then -- auch erreichte Ziele zählen: ein Vorrat oder Besitz-Ziel hält seine Ware, derselbe Bestand deckt sonst zwei Ziele zugleich
      if goal.id == "supply" then
        local rows = Supply.analyse(goal, chars, me)
        local g = goalOf(entry)
        for _, sr in ipairs(rows) do
          -- Auch ein Ding, das schon reicht, zählt mit: derselbe Bestand deckt sonst zwei Ziele zugleich (Vorrat 10 und Sammelziel 20 brauchen 30)
          local row = rowOf(sr.id)
          row.sup = row.sup + sr.need
          row.primary = true
          ties[#ties + 1] = { row, g }
        end
      elseif goal.id == "items" and type(goal.param) == "number" and type(goal.target) == "number" then
        local want = itemGoalNeed(goal, chars[me]) -- dieselbe Rechnung wie bei der Reservierung
        if want then
          local row = rowOf(goal.param)
          if want > row.hold then
            row.hold = want -- zwei Ziele "habe N": das Größte zählt
          end
          row.primary = true
          ties[#ties + 1] = { row, goalOf(entry) }
        end
      end
    end
  end
  for _, pair in ipairs(ties) do
    tie(pair[1], pair[2])
  end

  -- 2. Zutaten für Fehlendes, wenn das Rezept bekannt ist (aus dem eigenen Berufsfenster; eine Ebene tief, wie Supply.recipeNeeds)
  local primaries = {}
  for _, row in ipairs(order) do
    if row.primary then
      primaries[#primaries + 1] = row
    end
  end
  for _, row in ipairs(primaries) do
    local have = holdingsOf(row.id, chars, me)
    local lack = row.sup + row.hold - have
    if lack > 0 and Supply.recipeFor(row.id) then
      for rid, n in pairs(Supply.recipeNeeds(row.id, lack, chars, me) or {}) do
        local reagent = rowOf(rid)
        reagent.craft = reagent.craft + n
        for _, goal in ipairs(row.goals) do
          tie(reagent, goal)
        end
      end
    end
  end

  -- 3. Ein Gegenstand der Einkaufsliste ohne Ziel: eigene Zeile "Einkaufsliste" (nur wenn die Hilfe an ist)
  local onShop = {}
  if ns.Shopping and ns.Shopping.enabled and ns.Shopping.enabled() then
    for _, item in ipairs(ns.Shopping.list()) do
      onShop[item.id] = item.count
    end
  end

  -- 4. Rechnen
  local skills = Supply.gatherSkills()
  local rows = {}
  for _, row in ipairs(order) do
    local have, places = holdingsOf(row.id, chars, me)
    row.have, row.places = have, places
    row.need = row.sup + row.hold + row.craft
    row.here = (places[1] and places[1].key == me) and places[1].n or 0
    row.lack = math.max(0, row.need - have)
    row.toMove = 0
    if row.hold > 0 then
      row.toMove = math.max(0, math.min(row.hold, have) - row.here) -- das Ziel zählt nur, was bei diesem Charakter liegt
    end
    row.onShop = onShop[row.id] ~= nil
    if row.lack > 0 or row.toMove > 0 then
      row.name = Supply.itemName(row.id)
      row.way = wayFor(row, skills)
      rows[#rows + 1] = row
    end
  end
  table.sort(rows, function(a, b)
    local na, nb = string.lower(a.name), string.lower(b.name)
    if na ~= nb then
      return na < nb
    end
    return a.id < b.id
  end)

  local result = { rows = rows, goals = {}, count = #rows, noPrice = 0 }
  local total, priced = 0, 0
  for _, row in ipairs(rows) do
    if row.lack > 0 then
      if row.way.key == "auction" then
        total = total + row.way.price * row.lack
        priced = priced + 1
      elseif row.way.key == "other" or row.way.key == "vendor" then
        result.noPrice = result.noPrice + 1
      end
    end
  end
  if priced > 0 then
    result.total = total
  end
  for _, goal in ipairs(goalList) do
    local shown = {}
    for _, row in ipairs(goal.rows) do
      if row.lack > 0 or row.toMove > 0 then
        shown[#shown + 1] = row
      end
    end
    if #shown > 0 then
      table.sort(shown, function(a, b)
        return string.lower(a.name) < string.lower(b.name)
      end)
      result.goals[#result.goals + 1] = { uid = goal.uid, title = goal.title, icon = goal.icon, rows = shown }
    end
  end
  if not forKey then
    memo = { bucket = bucket, result = result }
  end
  return result
end

-- Gehört dieser Gegenstand zum offenen Bedarf (dann zeigt "Besorgen" ihn selbst, die Einkaufsliste nicht noch einmal)?
function Needs.covers(id)
  for _, row in ipairs(Needs.collect().rows) do
    if row.id == id then
      return true
    end
  end
  return false
end

---------------------------------------------------------------------------
-- Zeilen für "Besorgen"
---------------------------------------------------------------------------

local function goalNames(row, full)
  local names = {}
  for index, goal in ipairs(row.goals) do
    if full or index <= MAX_GOAL_NAMES then
      names[#names + 1] = goal.title
    end
  end
  local text = table.concat(names, ", ")
  if not full and #row.goals > MAX_GOAL_NAMES then
    text = text .. " " .. string.format(L.needMoreGoals, #row.goals - MAX_GOAL_NAMES)
  end
  return text
end

-- Kürzt einen Text auf höchstens max Zeichen an einer Wortgrenze (mit "…"), nie mitten im Wort
local function cutWords(text, max)
  if ns.textLength(text) <= max then
    return text
  end
  local cut = ns.textCut(text, max)
  local space = string.find(cut, " [^ ]*$")
  if space and space > 1 then
    cut = string.sub(cut, 1, space - 1)
  end
  for _ = 1, 3 do
    cut = string.gsub(cut, "%s*·$", "") -- nie auf einem Trennpunkt enden
    cut = string.gsub(cut, "[%s,;:]+$", "")
  end
  return cut .. "…"
end

local function rowEntry(row, withGoals)
  local value = (row.lack > 0) and string.format(L.needLack, row.lack) or string.format(L.needMove, row.toMove)
  value = value .. " · " .. row.way.short -- rechts: Menge und der Weg in einem Wort; der ganze Satz steht in der Unterzeile und im Tooltip
  -- Unterzeile (0.22.0): zuerst der Weg als ganzer Satz (nicht nur das Wort rechts), dann wo es liegt, dann wofür; zwei Zeilen, nichts bricht
  -- mitten im Wort ab
  local wayText, placeLines, wayMax = row.way.text, nil, 90
  if row.way.key == "vendor" and ns.Places then
    local sentence, lines = ns.Places.vendorSentence(row.id)
    if sentence then
      wayText, placeLines, wayMax = sentence, lines, 140 -- der Händler mit Ort steht direkt in der Zeile
    end
  end
  local parts = { cutWords(wayText, wayMax) }
  local at = placesText(row.places, ns.charKey())
  if at ~= "" then
    parts[#parts + 1] = cutWords(string.format(L.needAt, at), 70)
  end
  if withGoals then
    parts[#parts + 1] = cutWords(string.format(L.needFor, goalNames(row, false)), 60)
  end
  local sub = table.concat(parts, " · ")
  local name = row.name
  local tip = { name }
  tip[#tip + 1] = string.format(L.needTipCount, row.need, row.have, row.lack)
  if row.toMove > 0 then
    tip[#tip + 1] = string.format(L.needTipMove, row.toMove)
  end
  tip[#tip + 1] = string.format(L.needFor, goalNames(row, true))
  if at ~= "" then
    tip[#tip + 1] = string.format(L.needAt, at)
  else
    tip[#tip + 1] = L.needNowhere
  end
  tip[#tip + 1] = wayText
  for _, line in ipairs(placeLines or {}) do
    tip[#tip + 1] = line
  end
  tip[#tip + 1] = L.needTipBasis
  local entry = {
    kind = "gold", icon = Compat.itemIcon(row.id) or ICON, title = name, -- der Name gehört dem Spiel
    where = value, reason = sub, cardValue = value, cardSub = sub, needItem = row.id, tip = tip, subLines = 2,
  }
  if row.onShop and ns.Shopping and ns.Shopping.remove then
    entry.action = function()
      ns.Shopping.remove(row.id)
      ns.Hub.refresh()
    end
    entry.actionText, entry.actionTip = L.needBtnUnlist, { L.needBtnUnlist, L.needTipUnlist }
  end
  return entry
end

-- Hängt die Zeilen des offenen Bedarfs an entries: Umschalter, die Gegenstände (nach Gegenstand oder nach Ziel), die Summe.
-- Der leere Zustand nennt den nächsten Schritt. Liefert die Zahl der Gegenstände, die hier stehen.
function Needs.entries(entries)
  local Hub = ns.Hub
  if ns.inCombat() then
    return 0 -- im Kampf liest GoalHub nichts (das Fenster ist ohnehin zu)
  end
  local data = Needs.collect()
  if #data.rows == 0 then
    entries[#entries + 1] = {
      kind = "gold", icon = ICON, title = L.needEmptyTitle, where = "", reason = L.needEmptyHint, cardSub = L.needEmptyHint, needEmpty = true,
      action = function()
        Hub.setTab("stock")
      end,
      actionText = L.btnGoStand, actionTip = { L.btnGoStand, L.needEmptyHint }, tip = { L.needEmptyTitle, L.needEmptyHint },
    }
    return 0
  end
  local byGoal = Needs.view == "goal"
  local other = byGoal and L.needViewItem or L.needViewGoal
  entries[#entries + 1] = {
    kind = "gold", icon = ICON, title = L.needViewTitle, where = byGoal and L.needViewGoal or L.needViewItem, reason = L.needViewWhy,
    cardValue = byGoal and L.needViewGoal or L.needViewItem, cardSub = L.needViewWhy, needView = true,
    action = function()
      Needs.view = byGoal and "item" or "goal"
      Hub.refresh()
    end,
    actionText = other, actionTip = { other, L.needViewWhy }, tip = { L.needViewTitle, L.needViewWhy },
  }
  local shown = 0
  if byGoal then
    for _, goal in ipairs(data.goals) do
      entries[#entries + 1] = {
        kind = "gold", icon = goal.icon or ICON, title = goal.title, where = string.format(L.needGoalCount, #goal.rows), reason = "",
        cardValue = string.format(L.needGoalCount, #goal.rows), cardSub = "", needGoal = goal.uid, tip = { goal.title, string.format(L.needGoalCount, #goal.rows) },
      }
      for _, row in ipairs(goal.rows) do
        if shown < Needs.MAX_ROWS then
          entries[#entries + 1] = rowEntry(row, false)
          shown = shown + 1
        end
      end
    end
  else
    for _, row in ipairs(data.rows) do
      if shown < Needs.MAX_ROWS then
        entries[#entries + 1] = rowEntry(row, true)
        shown = shown + 1
      end
    end
  end
  if #data.rows > Needs.MAX_ROWS and not byGoal then
    entries[#entries + 1] = { kind = "note", text = string.format(L.needMore, #data.rows - Needs.MAX_ROWS) }
  end
  if data.total then
    local text = string.format(L.needTotal, ns.formatMoney(data.total))
    if data.noPrice > 0 then
      text = text .. " " .. string.format(L.needTotalPart, data.noPrice)
    end
    entries[#entries + 1] = { kind = "note", text = text, needTotal = data.total }
  end
  return #data.rows
end
