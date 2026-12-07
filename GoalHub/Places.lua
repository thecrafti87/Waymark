local ADDON, ns = ...

-- Wo trainiere, kaufe und sammle ich? (0.23.0, Schritt 2 der Ortsdaten, Muster wie bei den Munitionshändlern in Reminders/Ammo.lua)
-- Quellen, in dieser Reihenfolge: im Spiel gemerkte Trainer und Händler (kontoweit, GoalHubDB.placesSeen; nur Nummern der Waren), die eigene
-- Liste Data/Places.lua (selbst zusammengestellt, im Spiel ungeprüft, nur Stadtmitten) und, wenn Questie geladen ist, dessen Händler zur Laufzeit
-- (Bridges.itemVendors; nichts davon wird gespeichert). Trainer liest GoalHub aus Questie nicht: Questie führt sie nicht nach Beruf.
-- Gemessen wird mit Ammo.measure (eigenes Gebiet und Nachbargebiete, wie bei der Munition); angezeigt als Zeilenart "place" (Ammo.placeEntry).
-- Regeln: Im Kampf wird nichts gelesen. Geheime Werte werden vor jedem Vergleich geprüft (Compat.isSecret).
-- Annahmen, im Spiel prüfen: Das Trainerfenster meldet TRAINER_SHOW; GetNumTrainerServices / GetTrainerServiceInfo(i) liefern die Namen der
-- Angebote (Rang-Stufen "Geselle Angeln", Rezepte), daran erkennt GoalHub den Beruf des Trainers. Händlerwaren: Gegenstandsklasse 7 (Handwerkswaren)
-- und 9 (Rezepte) werden gemerkt, höchstens MAX_ITEMS je Händler.

local Compat = ns.Compat
local L = ns.L
local Ammo = ns.Ammo

local Places = {}
ns.Places = Places

local MAX_ROWS = 3 -- höchstens so viele Orte je Ding
local MAX_SEEN = 150 -- höchstens so viele gemerkte Trainer und Händler
local MAX_ITEMS = 40 -- höchstens so viele Warennummern je Händler
local TRADE_GOODS, RECIPE = 7, 9
local ICON_TRAINER = "Interface\\Icons\\INV_Misc_Book_09" -- Annahme, im Spiel prüfen: diese Symbole gibt es
local ICON_VENDOR = "Interface\\Icons\\INV_Misc_Bag_10"
local ICON_AREA = "Interface\\Icons\\INV_Misc_Map_01"
local RETRY_DELAY = 0.5

local function area(name)
  local db = ns.db
  if type(db) ~= "table" then
    return {}
  end
  if type(db[name]) ~= "table" then
    db[name] = {}
  end
  return db[name]
end

local function valid(entry)
  return type(entry) == "table" and type(entry.name) == "string" and type(entry.map) == "number"
    and type(entry.x) == "number" and type(entry.y) == "number"
end

local function data()
  local d = ns.PlaceData
  if type(d) == "table" and type(d.trainers) == "table" and type(d.vendors) == "table" then
    return d
  end
  return { trainers = {}, vendors = {} }
end

local function hasItem(list, id)
  if type(list) ~= "table" then
    return false
  end
  for _, value in ipairs(list) do
    if value == id then
      return true
    end
  end
  return false
end

-- Gemerkte Einträge, die pred erfüllen, als Kandidaten für Ammo.measure (nach Nummer sortiert, damit die Reihenfolge fest ist)
local function learned(pred)
  local seen, ids, out = area("placesSeen"), {}, {}
  for id, entry in pairs(seen) do
    if type(id) == "number" and valid(entry) and pred(entry) then
      ids[#ids + 1] = id
    end
  end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local e = seen[id]
    out[#out + 1] = {
      id = "npc" .. id, npc = id, name = e.name, map = e.map, mapName = e.mapName, x = e.x, y = e.y,
      f = (e.A and e.H) and "N" or (e.A and "A") or "H", confirmed = true,
    }
  end
  return out
end

-- Steht in diesem Gebiet schon ein im Spiel bestätigter Eintrag? Dann entfällt der Stadtmitte-Eintrag der Liste.
local function covered(list, map)
  local name = Ammo.zoneName(map)
  for _, v in ipairs(list) do
    if v.map == map or (v.mapName and v.mapName == name) then
      return true
    end
  end
  return false
end

local function acceptor()
  local mine = Ammo.side()
  return function(v)
    return v.f == "N" or (mine ~= nil and v.f == mine)
  end
end

-- Eine Zeile ohne Messung (Spieler an einem unbekannten Ort oder Gebiet weit weg): Name, Gebiet, Koordinaten, keine Entfernung
local function plainRow(v)
  local zone = Ammo.zoneName(v.map)
  if zone == tostring(v.map) and v.mapName then
    zone = v.mapName
  end
  return {
    id = v.id, name = Ammo.vendorName(v), map = v.map, x = v.x / 100, y = v.y / 100, depth = 9, zone = zone,
    confirmed = v.confirmed, questie = v.questie, mitte = v.mitte,
  }
end

-- Kandidaten messen: { list (höchstens MAX_ROWS, nächster zuerst), nearest }
local function measured(cands)
  local result = { list = {}, nearest = nil }
  if ns.inCombat() or #cands == 0 then
    return result
  end
  local accept = acceptor()
  local ok, got = ns.safe("places:measure", Ammo.measure, cands, accept, function(row)
    row.refKind = "place"
  end)
  local rows = ok and got and got.list or {}
  if #rows == 0 then
    -- unbekannter Ort oder alles weit weg: die Treffer ohne Entfernung zeigen (erst im eigenen Gebiet gefundene wären nie leer)
    for _, v in ipairs(cands) do
      if accept(v) and type(v.x) == "number" and type(v.y) == "number" then
        rows[#rows + 1] = plainRow(v)
      end
    end
  end
  for index = 1, math.min(#rows, MAX_ROWS) do
    rows[index].refKind = "place"
    result.list[index] = rows[index]
  end
  result.nearest = result.list[1]
  return result
end

Places.measure = measured -- für Professions/Spots.lua

---------------------------------------------------------------------------
-- Abfragen
---------------------------------------------------------------------------

-- Trainer eines Berufs (key wie in Data/ProfessionRoutes.lua); profName = der Name im Spiel, nur für die Beschriftung
function Places.trainers(key, profName)
  local cands = learned(function(e)
    return e.prof == key
  end)
  local label = string.format(L.placeTrainerOf, profName or key)
  for _, t in ipairs(data().trainers) do
    if t.prof == key and not covered(cands, t.map) then
      cands[#cands + 1] = { id = "d:t:" .. key .. ":" .. t.map, name = label, map = t.map, x = t.x, y = t.y, f = t.f, mitte = t.mitte }
    end
  end
  return measured(cands)
end

-- Händler, der diese Ware führt (Gegenstandsnummer)
function Places.vendors(itemID)
  local cands = {}
  if type(itemID) ~= "number" then
    return measured(cands)
  end
  cands = learned(function(e)
    return hasItem(e.items, itemID)
  end)
  local label = L.placeVendorGoods
  for _, v in ipairs(data().vendors) do
    if hasItem(v.items, itemID) and not covered(cands, v.map) then
      cands[#cands + 1] = { id = "d:v:" .. v.map, name = label, map = v.map, x = v.x, y = v.y, f = v.f, mitte = v.mitte }
    end
  end
  local extra = ns.Bridges and ns.Bridges.itemVendors and ns.Bridges.itemVendors(itemID)
  local have = {}
  for _, v in ipairs(cands) do
    if v.npc then
      have[v.npc] = true
    end
  end
  for _, v in ipairs(extra or {}) do
    if not have[v.id] then
      have[v.id] = true
      cands[#cands + 1] = { id = "q" .. v.id, npc = v.id, name = v.de, map = v.map, x = v.x, y = v.y, f = v.f, questie = true }
    end
  end
  return measured(cands)
end

-- Händler, bei dem das Rezept (Eintrag der Skillroute mit de/en) im Angebot war: nur gemerkte Händler (der Name des Rezepts steht
-- in der Ware "Rezept: ..."; die Nummern der Rezepte kennt die eigene Liste nicht)
function Places.recipeVendors(recipe)
  if type(recipe) ~= "table" or ns.inCombat() or not ns.Supply then
    return measured({})
  end
  local words = {}
  for _, word in ipairs({ recipe.de, recipe.en }) do
    if type(word) == "string" and word ~= "" then
      words[#words + 1] = string.lower(word)
    end
  end
  local cands = learned(function(e)
    for _, id in ipairs(e.items or {}) do
      local classID = Compat.itemClass(id)
      if classID == RECIPE or classID == nil then
        local name = Compat.itemDetails(id)
        name = name and name.name and string.lower(name.name) or nil
        for _, word in ipairs(words) do
          if name and string.find(name, word, 1, true) then
            return true
          end
        end
      end
    end
    return false
  end)
  return measured(cands)
end

-- Ein Gebiet zum Angeln oder Kürschnern: eine Zeile mit der Gebietsmitte
function Places.zone(map, label)
  if type(map) ~= "number" then
    return measured({})
  end
  return measured({ { id = "z:" .. map, name = label, map = map, x = 50, y = 50, f = "N", mitte = true } })
end

-- Gibt es einen bekannten Händler für diese Ware? (billig: ohne Messung)
function Places.hasVendor(itemID)
  if type(itemID) ~= "number" or ns.inCombat() then
    return false
  end
  for _, v in ipairs(data().vendors) do
    if hasItem(v.items, itemID) then
      return true
    end
  end
  if #learned(function(e) return hasItem(e.items, itemID) end) > 0 then
    return true
  end
  local extra = ns.Bridges and ns.Bridges.itemVendors and ns.Bridges.itemVendors(itemID)
  return extra ~= nil and #extra > 0
end

---------------------------------------------------------------------------
-- Anzeige
---------------------------------------------------------------------------

-- Zeilen (Art "place") zu einem Ergebnis; o = { icon, sells }
function Places.toEntries(result, o)
  local out = {}
  for index, row in ipairs(result.list) do
    out[#out + 1] = Ammo.placeEntry(row, row.name, index == 1, { generic = true, sells = o and o.sells or nil, icon = o and o.icon or nil })
  end
  return out
end

function Places.trainerEntries(key, profName)
  return Places.toEntries(Places.trainers(key, profName), { icon = ICON_TRAINER })
end

-- Name nur zum Anzeigen: ein noch nicht geladener Name setzt nicht das Merkzeichen "Gegenstand fehlt noch" (das bremst sonst den Planer)
function Places.displayName(itemID)
  local pending = Compat.pendingDetails
  local name = ns.Supply and ns.Supply.itemName(itemID) or tostring(itemID)
  Compat.pendingDetails = pending
  return name
end

function Places.vendorEntries(itemID)
  return Places.toEntries(Places.vendors(itemID), { icon = ICON_VENDOR, sells = string.format(L.placeSells, Places.displayName(itemID)) })
end

function Places.recipeEntries(recipe)
  return Places.toEntries(Places.recipeVendors(recipe), { icon = ICON_VENDOR, sells = L.placeSellsRecipe })
end

function Places.zoneEntries(map, label)
  return Places.toEntries(Places.zone(map, label), { icon = ICON_AREA })
end

-- "Name, Gebiet (x, y), etwa 120 Meter Richtung Norden"
local function whereText(row)
  local text = Ammo.placeText(row)
  local way = Ammo.wayText(row)
  if way then
    text = text .. ", " .. way
  end
  return text
end

-- Der Satz für "Besorgen" (nächster Händler der Ware) und die Zeilen für den Tooltip; nil, wenn keiner bekannt ist
function Places.vendorSentence(itemID)
  local result = Places.vendors(itemID)
  local row = result.nearest
  if not row then
    return nil
  end
  local lines = {}
  for _, r in ipairs(result.list) do
    lines[#lines + 1] = string.format("%s: %s", r.name, whereText(r))
  end
  return string.format(L.needWayVendorAt, row.name, whereText(row)), lines
end

-- Wie viele Trainer und Händler kennt GoalHub, wie viele davon im Spiel bestätigt? { trainers, vendors, trainersSeen, vendorsSeen }
function Places.counts()
  local d = data()
  local out = { trainers = #d.trainers, vendors = #d.vendors, trainersSeen = 0, vendorsSeen = 0 }
  for _, e in pairs(area("placesSeen")) do
    if valid(e) then
      if e.prof then
        out.trainersSeen = out.trainersSeen + 1
        out.trainers = out.trainers + 1
      end
      if type(e.items) == "table" and #e.items > 0 then
        out.vendorsSeen = out.vendorsSeen + 1
        out.vendors = out.vendors + 1
      end
    end
  end
  return out
end

---------------------------------------------------------------------------
-- Lernen: Händler- und Trainerfenster
---------------------------------------------------------------------------

-- Gegenstände, die der Händler führen kann, auch wenn das Spiel die Klasse noch nicht nennt: die der eigenen Listen
local function wantedItems()
  local set = {}
  for _, v in ipairs(data().vendors) do
    for _, id in ipairs(v.items or {}) do
      set[id] = true
    end
  end
  local routes = ns.ProfessionRouteData
  for id, item in pairs(routes and routes.items or {}) do
    if item.kind == "vendor" then
      set[id] = true
    end
  end
  return set
end

local function side()
  return Ammo.side()
end

-- NPC-Nummer und Name des offenen Fensters (die Erkennung teilt sich Places mit AmmoMemory)
local function npcUnit()
  local memory = ns.AmmoMemory
  if memory and memory.npcUnit then
    return memory.npcUnit()
  end
  return nil
end

-- Legt den Eintrag an oder ergänzt ihn: Name, Ort, Fraktion. Gibt ihn zurück (nil: ohne Ort oder Platz).
local function entryFor(id, name)
  local list = area("placesSeen")
  local old = valid(list[id]) and list[id] or nil
  local map, x, y = Compat.playerMapPosition()
  if map then
    x, y = math.floor(x * 1000 + 0.5) / 10, math.floor(y * 1000 + 0.5) / 10
  elseif old then
    map, x, y = old.map, old.x, old.y -- ohne Position bleibt der alte Ort
  else
    return nil -- ein Händler ohne Ort nützt niemandem
  end
  if not old then
    local count = 0
    for _ in pairs(list) do
      count = count + 1
    end
    if count >= MAX_SEEN then
      return nil -- voll: nichts Neues mehr
    end
  end
  local mine = side()
  local different = not old or old.name ~= name or old.map ~= map or old.x ~= x or old.y ~= y or not old[mine]
  local entry = old or {}
  entry.name, entry.map, entry.x, entry.y = name, map, x, y
  entry.mapName = Compat.mapInfo(map) or entry.mapName
  entry[mine] = true
  entry.seen = (type(time) == "function") and time() or 0
  list[id] = entry
  return entry, different
end

local function changed()
  if ns.Hub and ns.Hub.refresh then
    ns.Hub.refresh()
  end
end

-- Schaut in das offene Händlerfenster und merkt sich den Händler, wenn er Handwerkswaren oder Rezepte führt
function Places.learnMerchant()
  if ns.inCombat() or type(ns.db) ~= "table" or not side() then
    return
  end
  local ok, count = Compat.try("GetMerchantNumItems")
  count = ok and Compat.num(count) or nil
  local wanted, found = wantedItems(), {}
  for index = 1, math.min(count or 0, 200) do
    local id = Compat.merchantItemID(index)
    if id then
      local classID = Compat.itemClass(id)
      if classID == TRADE_GOODS or classID == RECIPE or wanted[id] then
        found[#found + 1] = id
      end
    end
  end
  if #found == 0 then
    return
  end
  local id, name = npcUnit()
  if not id then
    return
  end
  local entry, different = entryFor(id, name)
  if not entry then
    return
  end
  entry.items = type(entry.items) == "table" and entry.items or {}
  local added = false
  for _, itemID in ipairs(found) do
    if #entry.items < MAX_ITEMS and not hasItem(entry.items, itemID) then
      entry.items[#entry.items + 1] = itemID -- nur Nummern
      added = true
    end
  end
  if different or added then
    changed()
  end
end

-- Welcher Beruf (Schlüssel) passt zu den Angeboten des offenen Trainerfensters? nil, wenn keiner der vier.
local function trainerProfession(names)
  local routes = ns.ProfessionRouteData
  if not routes then
    return nil
  end
  local words = {}
  for key, prof in pairs(routes.professions or {}) do
    local list = { prof.de, prof.en }
    for _, alias in ipairs(prof.alias or {}) do
      list[#list + 1] = alias
    end
    local rec = ns.db and ns.db.chars and ns.db.chars[ns.charKey() or ""] or nil
    for _, p in ipairs(rec and rec.professions or {}) do
      if ns.ProfessionRoute and (ns.ProfessionRoute.keyOf(p.id) == key or ns.ProfessionRoute.keyOf(p.name) == key) and p.name then
        list[#list + 1] = p.name -- der Name im Spiel
      end
    end
    for _, recipe in ipairs(routes.recipes and routes.recipes[key] or {}) do
      list[#list + 1] = recipe.de
      list[#list + 1] = recipe.en
    end
    words[key] = list
  end
  local best, bestScore = nil, 0
  for key, list in pairs(words) do
    local score = 0
    for _, name in ipairs(names) do
      local lower = string.lower(name)
      for _, word in ipairs(list) do
        if type(word) == "string" and word ~= "" and string.find(lower, string.lower(word), 1, true) then
          score = score + 1
          break
        end
      end
    end
    if score > bestScore or (score == bestScore and score > 0 and best and key < best) then
      best, bestScore = key, score
    end
  end
  return best
end

-- Schaut in das offene Trainerfenster und merkt sich den Trainer, wenn er einen der vier Berufe lehrt
function Places.learnTrainer()
  if ns.inCombat() or type(ns.db) ~= "table" or not side() then
    return
  end
  local names = Compat.trainerServiceNames()
  if not names or #names == 0 then
    return
  end
  local prof = trainerProfession(names)
  if not prof then
    return
  end
  local id, name = npcUnit()
  if not id then
    return
  end
  local entry, different = entryFor(id, name)
  if not entry then
    return
  end
  local was = entry.prof
  entry.prof = prof
  if different or was ~= prof then
    changed()
  end
end

-- Ruft AmmoMemory beim Öffnen eines Händler- oder Trainerfensters (siehe dort); nach kurzer Zeit noch einmal, weil die Waren später kommen
Places.opened = {}

function Places.onOpen(kind)
  if ns.inCombat() then
    return
  end
  local learn = kind == "trainer" and Places.learnTrainer or Places.learnMerchant
  Places.opened[kind] = true
  ns.safe("places:learn", learn)
  ns.after(RETRY_DELAY, function()
    if Places.opened[kind] and not ns.inCombat() then
      ns.safe("places:learn", learn)
    end
  end)
end

function Places.onClose(kind)
  Places.opened[kind] = false
end
