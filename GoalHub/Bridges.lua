local ADDON, ns = ...

-- Bridges: Lesen fremder Addons zur Laufzeit. Nur lesen, nie etwas verändern, alles geschützt.
-- Zuerst RestedXP. Nichts aus dem Addon wird mitgeliefert oder kopiert.

local Compat = ns.Compat

local Bridges = {}
ns.Bridges = Bridges

-- Annahme, im Spiel prüfen: Namen der Stellen, an denen RestedXP seinen Stand hält (nicht geprüft, vermutet).
-- Mehrere Wege nacheinander; der erste lesbare gilt.
local GUIDE_PATHS = {
  "RXPGuides.currentGuide.displayName",
  "RXPGuides.currentGuide.name",
  "RXPCData.currentGuideName",
}
local STEP_PATHS = {
  "RXPCData.currentStep",
  "RXPGuides.currentStep",
  "RXPGuides.currentGuide.currentStep",
}

local function readPath(paths, wanted)
  for _, path in ipairs(paths) do
    local value = Compat.rawPath(path) -- nur rawget: kein Code von RestedXP läuft über eine Metatabelle
    if wanted == "string" then
      value = Compat.str(value)
      if value and value == "" then
        value = nil
      end
    else
      value = Compat.num(value)
    end
    if value ~= nil then
      return value, path
    end
  end
  return nil, nil
end

-- nil, wenn RestedXP nicht geladen ist; sonst { loaded = true, guide = Name oder nil, step = Zahl oder nil,
-- guideSource, stepSource (der Weg, der geklappt hat) }. Lässt sich nichts lesen, bleibt es bei { loaded = true }.
function Bridges.restedxp()
  local ok, result = pcall(function()
    if not Compat.isAddOnLoaded("RXPGuides") then
      return nil
    end
    local info = { loaded = true }
    info.guide, info.guideSource = readPath(GUIDE_PATHS, "string")
    info.step, info.stepSource = readPath(STEP_PATHS, "number")
    return info
  end)
  if not ok then
    return { loaded = true }
  end
  return result
end

-- Pawn: nur lesen und seine Funktionen aufrufen (sie sind zum Aufrufen da). Nichts aus dem Addon wird mitgeliefert.
-- Fremde Tabellen und Funktionen kommen nur über Compat.rawPath (rawget); jeder Aufruf läuft geschützt, nie im Kampf.
-- Annahme, im Spiel prüfen: die Funktionsnamen von Pawn sind NICHT geprüft, vermutet:
--   PawnGetItemData(link) liefert die Daten eines Gegenstands,
--   PawnGetSingleValueFromItem(daten, skalenName) liefert den Wert für eine Skala.
-- Mehrere Wege werden nacheinander versucht; der erste, der eine Zahl liefert, gilt. Kommt etwas, das keine Zahl ist: "nichts".
local PAWN_SCALE_PATHS = { "PawnCommon.LastUsedScaleName", "PawnCommon.CurrentScaleName" }
local PAWN_SCALE_FUNCTIONS = { "PawnGetActiveScaleName", "PawnGetCurrentScaleName", "PawnGetFirstVisibleScale" }
local PAWN_DIRECT_FUNCTIONS = { "PawnGetItemValue", "PawnGetValueFromLink" }

local pawnCache = {}
local pawnState = { worked = false, lastError = nil }
Bridges.pawnState = pawnState

local function numberOf(value)
  if type(value) == "number" and value == value then
    return value
  end
  return nil
end

local function pawnScale()
  for _, path in ipairs(PAWN_SCALE_PATHS) do
    local name = Compat.str(Compat.rawPath(path))
    if name and name ~= "" then
      return name
    end
  end
  for _, path in ipairs(PAWN_SCALE_FUNCTIONS) do
    local fn = Compat.rawPath(path)
    if type(fn) == "function" then
      local ok, name = pcall(fn)
      if ok and Compat.str(name) and Compat.str(name) ~= "" then
        return Compat.str(name)
      end
    end
  end
  return nil
end

local function pawnLookup(link)
  local scale = pawnScale()
  local getData = Compat.rawPath("PawnGetItemData")
  local single = Compat.rawPath("PawnGetSingleValueFromItem")
  if type(getData) == "function" and type(single) == "function" and scale then
    local ok, data = pcall(getData, link)
    if not ok then
      pawnState.lastError = tostring(data) -- ein Fehler in Pawn dringt nie nach außen
    end
    if ok and data ~= nil then
      local okValue, value = pcall(single, data, scale)
      if not okValue then
        pawnState.lastError = tostring(value)
      end
      if okValue and numberOf(value) then
        return value
      end
    end
  end
  for _, path in ipairs(PAWN_DIRECT_FUNCTIONS) do
    local fn = Compat.rawPath(path)
    if type(fn) == "function" then
      local ok, value = pcall(fn, link)
      if not ok then
        pawnState.lastError = tostring(value)
      end
      if ok and numberOf(value) then
        return value
      end
    end
  end
  return nil
end

local NOTHING_SECONDS = 30 -- ein "nichts" von Pawn wird höchstens so lange gemerkt

-- nil, wenn Pawn nicht geladen ist; sonst { loaded = true, value = function(link) -> Zahl oder nil }
-- Der Zwischenspeicher gilt je Skalenname und Link, wird bei jeder Bestandsänderung geleert, ein "nichts" verfällt nach 30 Sekunden.
function Bridges.pawn()
  local okLoaded, loaded = pcall(Compat.isAddOnLoaded, "Pawn")
  if not okLoaded or not loaded then
    return nil
  end
  return {
    loaded = true,
    value = function(link)
      if type(link) ~= "string" or ns.inCombat() then
        return nil -- im Kampf wird nichts aufgerufen
      end
      local okScale, scale = pcall(pawnScale)
      local key = tostring(okScale and scale or "-") .. "|" .. link
      local cached = pawnCache[key]
      if cached ~= nil then
        if type(cached) == "number" then
          return cached
        elseif GetTime() < cached.untilTime then
          return nil
        end
        pawnCache[key] = nil -- das "nichts" ist abgelaufen: neu fragen
      end
      local ok, value = pcall(pawnLookup, link)
      if not ok then
        pawnState.lastError = tostring(value) -- ein Fehler in Pawn dringt nie nach außen
        value = nil
      end
      if value ~= nil then
        pawnState.worked = true
        pawnCache[key] = value
      else
        pawnCache[key] = { untilTime = GetTime() + NOTHING_SECONDS }
      end
      return value
    end,
  }
end

-- Zwischenspeicher leeren (Einstellung gewechselt, neuer Bestand)
function Bridges.resetPawnCache()
  pawnCache = {}
end

-- Eine Bestandsänderung (die Funde werden neu gerechnet) leert den Speicher
if ns.Treasures then
  ns.Treasures.addListener(function()
    pawnCache = {}
  end)
end

---------------------------------------------------------------------------
-- Fundorte und Dropchancen (0.12.3, nach Gutachten 0.13.0): Questie und AtlasLootClassic, nur lesen, zur Laufzeit
---------------------------------------------------------------------------
-- Nichts aus den Addons wird mitgeliefert oder kopiert. Fremde Tabellen und Funktionen kommen nur über Compat.rawPath (rawget);
-- jeder Aufruf läuft geschützt und nie im Kampf. Ohne Questie liefert Bridges.dropInfo nil (dann gibt es keine Zeile).
--
-- Questie liefert die Gegner: QuestieDB.QueryItemSingle(itemID, "npcDrops") -> Gegner-Nummern, QuestieDB.QueryNPCSingle(npcID, "name") -> Name.
--   Das Modul liegt unter QuestieLoader._modules.QuestieDB (rawget, kein ImportModule, das würde ein leeres Modul anlegen); bereit ist die
--   Datenbank, wenn Questie.started wahr ist. Annahme, im Spiel prüfen: Item.Get liefert für "npcDrops" eine Liste von Zahlen.
-- AtlasLoot ergänzt nur den Prozentwert: öffentlich ist allein AtlasLoot.Data.Droprate:GetData(npcNummer, gegenstandsNummer) -> Prozent oder nil.
--   GoalHub fragt es nur für die Gegner, die Questie nennt (billig). Ohne Questie gibt es keine Zeile: AtlasLoot zeigt seine Dropchance selbst.
--   Zeigt AtlasLoot den Prozentwert schon in seiner eigenen Tooltip-Zeile (Modul "Sources" an und showDropRate), lässt GoalHub den Prozentteil weg
--   und zeigt nur "Fällt bei ...": keine Doppelinfo. Annahme, im Spiel prüfen: AtlasLoot.Addons:GetAddon("Sources").db.enabled / .showDropRate
--   (steht so im installierten AtlasLoot, Addons/Sources.lua); ist das nicht lesbar, zeigt GoalHub den Prozentwert wie bisher.
--   Die Daten der Instanzen liegen im Modul AtlasLootClassic_DungeonsAndRaids; GoalHub lädt es nie selbst (AtlasLoot lädt es beim Start,
--   wenn showDropRate an ist).
-- Die Werte stammen aus Classic-Daten; in Forever können sie abweichen.
-- Zwischenspeicher: für die ganze Sitzung (auch "nichts"), höchstens MAX_CACHE Gegenstände (die ältesten fallen heraus). Er wird nur geleert,
-- wenn Questie oder AtlasLoot geladen werden (ADDON_LOADED) oder Questie von "noch nicht bereit" auf "bereit" wechselt, nicht beim Betreten der Welt.

local ATLAS_MODULE = "AtlasLootClassic_DungeonsAndRaids"
local MAX_CANDIDATES = 400 -- so viele Questie-Gegner prüft GoalHub höchstens je Gegenstand
local MAX_NAMES = 12 -- so viele Namen schlägt GoalHub je Gegenstand nach (gezeigt werden zwei)
local MAX_CACHE = 500

local dropCache = {} -- itemID -> { info oder false }
local cacheOrder = {} -- Reihenfolge des Eintragens (die ältesten zuerst)
local dropState = { lastError = nil, queries = 0, wasReady = false, clears = 0 }
Bridges.dropState = dropState

-- AtlasLoot: die Tabelle Droprate und ihre Funktion GetData, oder nil
local function atlasApi()
  local drop = Compat.rawPath("AtlasLoot.Data.Droprate")
  if type(drop) ~= "table" then
    return nil
  end
  local fn = rawget(drop, "GetData")
  if type(fn) ~= "function" then
    return nil
  end
  return drop, fn
end

-- "absent" (nicht geladen), "noapi" (geladen, Schnittstelle fehlt), "nodata" (die Instanzdaten sind nicht geladen), "ready"
function Bridges.atlasStatus()
  local okCore, core = pcall(Compat.isAddOnLoaded, "AtlasLootClassic")
  if not okCore or not core then
    return "absent"
  end
  if not atlasApi() then
    return "noapi"
  end
  local okMod, module = pcall(Compat.isAddOnLoaded, ATLAS_MODULE)
  if not okMod or not module then
    return "nodata"
  end
  return "ready"
end

-- Zeigt AtlasLoot den Prozentwert selbst im Tooltip? true / false, oder nil, wenn es sich nicht lesen lässt (dann gilt: GoalHub zeigt ihn auch)
function Bridges.atlasShowsOwn()
  local ok, result = pcall(function()
    local addons = Compat.rawPath("AtlasLoot.Addons")
    if type(addons) ~= "table" then
      return nil
    end
    local get = rawget(addons, "GetAddon")
    if type(get) ~= "function" then
      return nil
    end
    local sources = get(addons, "Sources")
    local db = type(sources) == "table" and rawget(sources, "db") or nil
    if type(db) ~= "table" then
      return nil
    end
    return rawget(db, "enabled") == true and rawget(db, "showDropRate") == true
  end)
  if ok then
    return result
  end
  return nil
end

local function atlasChance(drop, fn, npc, itemID)
  local ok, value = pcall(fn, drop, npc, itemID)
  if not ok then
    dropState.lastError = tostring(value)
    return nil
  end
  value = numberOf(value)
  if value and value > 0 then
    return value
  end
  return nil
end

-- Questie: die Funktionen QueryItemSingle und QueryNPCSingle, oder nil, solange die Datenbank nicht bereit ist
local function questieApi()
  local okLoaded, loaded = pcall(Compat.isAddOnLoaded, "Questie")
  if not okLoaded or not loaded then
    return nil
  end
  if Compat.rawPath("Questie.started") ~= true then
    return nil
  end
  local db = Compat.rawPath("QuestieLoader._modules.QuestieDB")
  if type(db) ~= "table" then
    return nil
  end
  local item, npc = rawget(db, "QueryItemSingle"), rawget(db, "QueryNPCSingle")
  if type(item) ~= "function" or type(npc) ~= "function" then
    return nil
  end
  return item, npc
end

local function clearCache()
  dropCache = {}
  cacheOrder = {}
  dropState.clears = dropState.clears + 1
end

-- "absent" (nicht geladen), "waiting" (geladen, Datenbank noch nicht bereit oder Schnittstelle fehlt), "ready".
-- Wechselt Questie von "nicht bereit" auf "bereit", wird der Zwischenspeicher geleert (vorher gemerkte "nichts" gelten nicht mehr).
function Bridges.questieStatus()
  local okLoaded, loaded = pcall(Compat.isAddOnLoaded, "Questie")
  if not okLoaded or not loaded then
    dropState.wasReady = false
    return "absent"
  end
  if not questieApi() then
    dropState.wasReady = false
    return "waiting"
  end
  if not dropState.wasReady then
    dropState.wasReady = true
    clearCache()
  end
  return "ready"
end

-- Munitionshändler laut Questie (nur Lücken füllen, siehe Reminders/Ammo.lua): QueryItemSingle(Munition, "vendors"), dazu QueryNPCSingle
-- "name", "spawns" ({ [Gebietsnummer] = { { x, y } } }) und "friendlyToFaction"; ZoneDB:GetUiMapIdByAreaId übersetzt die Gebietsnummer.
-- Annahme, im Spiel prüfen. Nur lesen; das Ergebnis bleibt im Speicher dieser Sitzung und wird nie gespeichert. Nie im Kampf.
local AMMO_ITEMS = { arrows = { 2512, 2515, 3030, 11285 }, bullets = { 2516, 2519, 3033, 11284 } }
local MAX_VENDORS = 600
local EMPTY_RETRY = 60 -- Sekunden: ein leeres Ergebnis wird so lange gemerkt, dann einmal neu gefragt
local ammoCache, ammoStamp = nil, 0

-- Ein Händler aus Questie als Eintrag { id, de, en, map, x, y, f, questie } oder false (unbekannte Seite, kein Ort)
local function questieVendor(id, npc, zoneDB, toMap)
  local okName, name = pcall(npc, id, "name")
  local okSide, friendly = pcall(npc, id, "friendlyToFaction")
  local okSpawns, spawns = pcall(npc, id, "spawns")
  local f = okSide and ({ A = "A", H = "H", AH = "N" })[friendly] or nil -- unbekannte Seite: nicht zeigen
  if okName and type(name) == "string" and f and okSpawns and type(spawns) == "table" then
    for area, points in pairs(spawns) do
      local point = type(points) == "table" and points[1] or nil
      local x, y = type(point) == "table" and numberOf(point[1]) or nil, type(point) == "table" and numberOf(point[2]) or nil
      local okMap, map = pcall(toMap, zoneDB, area)
      if x and y and x >= 0 and y >= 0 and okMap and type(map) == "number" then
        return { id = id, de = name, en = name, map = map, x = x, y = y, f = f, questie = true }
      end
    end
  end
  return false
end

local function readAmmoVendors(item, npc, zoneDB, toMap)
  local byID, list, count = {}, {}, 0
  for _, kind in ipairs({ "arrows", "bullets" }) do
    for _, itemID in ipairs(AMMO_ITEMS[kind]) do
      local ok, ids = pcall(item, itemID, "vendors")
      if ok and type(ids) == "table" then
        for _, id in pairs(ids) do
          if type(id) == "number" then
            if byID[id] == nil and count < MAX_VENDORS then
              count = count + 1
              local entry = questieVendor(id, npc, zoneDB, toMap)
              byID[id] = entry
              if entry then
                list[#list + 1] = entry
              end
            end
            if byID[id] then
              byID[id][kind] = true
            end
          end
        end
      end
    end
  end
  table.sort(list, function(a, b)
    return a.id < b.id
  end)
  return list
end

function Bridges.ammoVendors()
  if ns.inCombat() or Bridges.questieStatus() ~= "ready" then
    return nil
  end
  if ammoCache and (#ammoCache > 0 or GetTime() - ammoStamp < EMPTY_RETRY) then
    return ammoCache
  end
  local item, npc = questieApi()
  local zoneDB = Compat.rawPath("QuestieLoader._modules.ZoneDB")
  local toMap = type(zoneDB) == "table" and zoneDB.GetUiMapIdByAreaId or nil
  if not item or type(toMap) ~= "function" then
    return nil
  end
  local ok, list = ns.safe("bridges:ammo", readAmmoVendors, item, npc, zoneDB, toMap)
  ammoCache, ammoStamp = (ok and type(list) == "table") and list or {}, GetTime()
  return ammoCache
end

-- Händler eines Gegenstands laut Questie (0.23.0, für Places.lua: Fäden, Gewürze ...): Liste { id, de, en, map, x, y, f, questie } oder nil.
-- Wie bei den Munitionshändlern: nur lesen, nur im Speicher dieser Sitzung, nie im Kampf; höchstens MAX_ITEM_VENDORS je Gegenstand.
local MAX_ITEM_VENDORS = 12
local MAX_ITEM_CACHE = 40
local itemVendorCache, itemVendorCount = {}, 0

function Bridges.itemVendors(itemID)
  if type(itemID) ~= "number" or ns.inCombat() or Bridges.questieStatus() ~= "ready" then
    return nil
  end
  local cached = itemVendorCache[itemID]
  if cached and (#cached.list > 0 or GetTime() - cached.stamp < EMPTY_RETRY) then
    return cached.list
  end
  local item, npc = questieApi()
  local zoneDB = Compat.rawPath("QuestieLoader._modules.ZoneDB")
  local toMap = type(zoneDB) == "table" and zoneDB.GetUiMapIdByAreaId or nil
  if not item or type(toMap) ~= "function" then
    return nil
  end
  local list = {}
  local ok, ids = pcall(item, itemID, "vendors")
  if ok and type(ids) == "table" and not Compat.isSecret(ids) then
    local seen = {}
    for _, id in pairs(ids) do
      if type(id) == "number" and not seen[id] and #list < MAX_ITEM_VENDORS then
        seen[id] = true
        local entry = questieVendor(id, npc, zoneDB, toMap)
        if entry then
          list[#list + 1] = entry
        end
      end
    end
    table.sort(list, function(a, b)
      return a.id < b.id
    end)
  end
  if not cached then
    if itemVendorCount >= MAX_ITEM_CACHE then
      itemVendorCache, itemVendorCount = {}, 0
    end
    itemVendorCount = itemVendorCount + 1
  end
  itemVendorCache[itemID] = { list = list, stamp = GetTime() }
  return list
end

-- Die Gegner-Nummern, bei denen Questie den Gegenstand kennt: Liste (höchstens MAX_CANDIDATES, sortiert) und die echte Länge; nil, wenn Questie nicht bereit ist
local function questieNpcs(itemID)
  local queryItem = questieApi()
  if not queryItem then
    return nil
  end
  dropState.queries = dropState.queries + 1
  local ok, value = pcall(queryItem, itemID, "npcDrops")
  if not ok then
    dropState.lastError = tostring(value)
    return nil
  end
  local ids, total = {}, 0
  if numberOf(value) then
    ids[1], total = value, 1
  elseif type(value) == "table" and not Compat.isSecret(value) then
    local readOk = pcall(function()
      for _, id in pairs(value) do
        if numberOf(id) then
          total = total + 1 -- die echte Länge, vor dem Kappen
          if #ids < MAX_CANDIDATES then
            ids[#ids + 1] = id
          end
        end
      end
    end)
    if not readOk then
      return nil
    end
  end
  table.sort(ids)
  return ids, total
end

local function questieName(npcID)
  local _, queryNpc = questieApi()
  if not queryNpc then
    return nil
  end
  local ok, name = pcall(queryNpc, npcID, "name")
  if not ok then
    dropState.lastError = tostring(name)
    return nil
  end
  name = Compat.str(name)
  if name and name ~= "" then
    return name
  end
  return nil
end

-- { source, chance, names, npcIDs, more, total }: names = Namen (höchstens zwei; der Gegner mit der höchsten Chance zuerst, sonst die ersten zwei),
-- npcIDs = deren Nummern in derselben Reihenfolge (0.15.0, für den Wowhead-Link), more = wie viele Gegner (echte Länge der Liste von Questie) darüber hinaus
local function shape(source, chance, npcs, total, firstNpc)
  local order = {}
  if firstNpc then
    order[1] = firstNpc
  end
  for _, npc in ipairs(npcs) do
    if npc ~= firstNpc then
      order[#order + 1] = npc
    end
  end
  local names, npcIDs, tried = {}, {}, 0
  for _, npc in ipairs(order) do
    if #names >= 2 or tried >= MAX_NAMES then
      break
    end
    tried = tried + 1
    local name = questieName(npc)
    if name then
      names[#names + 1] = name
      npcIDs[#npcIDs + 1] = npc
    end
  end
  return { source = source, chance = chance, names = names, npcIDs = npcIDs, more = math.max(0, total - #names), total = total }
end

local function lookup(itemID)
  local npcs, total = questieNpcs(itemID)
  if not npcs then
    return nil -- Questie ist nicht (mehr) bereit: nichts merken
  end
  if #npcs == 0 then
    return false
  end
  local best, bestNpc
  if Bridges.atlasStatus() == "ready" then
    local drop, fn = atlasApi()
    for _, npc in ipairs(npcs) do
      local chance = atlasChance(drop, fn, npc, itemID)
      if chance and (not best or chance > best) then
        best, bestNpc = chance, npc
      end
    end
  end
  return shape(best and "atlasloot" or "questie", best, npcs, total, bestNpc)
end

local function remember(itemID, info)
  if dropCache[itemID] == nil then
    cacheOrder[#cacheOrder + 1] = itemID
    while #cacheOrder > MAX_CACHE do
      dropCache[table.remove(cacheOrder, 1)] = nil
    end
  end
  dropCache[itemID] = info
end

-- Zahl der gemerkten Gegenstände (für den Probelauf)
function Bridges.dropCacheSize()
  return #cacheOrder
end

-- nil, wenn es nichts (oder noch nichts) zu sagen gibt; sonst { source = "atlasloot" | "questie", chance = Prozent oder nil, names = {...},
-- more = Zahl, total = Zahl }. Im Kampf wird nichts gelesen.
function Bridges.dropInfo(itemID)
  if type(itemID) ~= "number" or ns.inCombat() then
    return nil
  end
  local cached = dropCache[itemID]
  if cached ~= nil then
    return cached or nil
  end
  Bridges.questieStatus() -- erkennt den Wechsel auf "bereit" und leert dann den Speicher
  local ok, result = pcall(lookup, itemID)
  if not ok then
    dropState.lastError = tostring(result)
    result = false
  end
  if result == nil then
    return nil -- Questie noch nicht bereit: nichts merken, später neu fragen
  end
  remember(itemID, result)
  return result or nil
end

-- "56 %" / "5,2 %": ab 10 Prozent ganze Zahlen
function Bridges.percentText(chance)
  local text
  if chance >= 10 then
    text = string.format("%d", math.floor(chance + 0.5))
  else
    text = string.format("%.1f", chance)
    text = string.gsub(text, "%.0$", "")
    text = string.gsub(text, "%.", ns.L.decimalSeparator)
  end
  return string.format(ns.L.dropPercent, text)
end

-- Die fertige Zeile für Tooltip und Zielansicht ("Dropchance laut AtlasLoot: 56 % (Name)" oder "Fällt bei: A, B (+3) – laut Questie"), oder nil.
-- Nur, wenn die Einstellung an ist. Zeigt AtlasLoot den Prozentwert schon selbst, steht hier nur der Fundort.
function Bridges.dropLine(itemID)
  if not (ns.db and ns.db.settings.dropInfo ~= false) then
    return nil
  end
  local info = Bridges.dropInfo(itemID)
  if not info then
    return nil
  end
  local L = ns.L
  if info.source == "atlasloot" and info.chance and Bridges.atlasShowsOwn() ~= true then
    if info.names[1] then
      return string.format(L.tipDropAtlas, Bridges.percentText(info.chance), info.names[1])
    end
    return string.format(L.tipDropAtlasNoName, Bridges.percentText(info.chance))
  end
  if #info.names == 0 then
    return nil -- ohne Namen gibt es nichts zu sagen
  end
  local list = table.concat(info.names, ", ")
  if info.more > 0 then
    return string.format(L.tipDropQuestieMore, list, info.more)
  end
  return string.format(L.tipDropQuestie, list)
end

-- Wowhead-Link (0.15.0). Forever liegt bei Wowhead unter "/forever"; "/item=123" ist geprüft. Annahme, im Spiel prüfen: "/quest=123" und
-- "/npc=123" gibt es dort genauso. Die Basis-Adresse steht nur hier, an EINER Stelle.
-- Ein Addon darf keine Webseite öffnen; die Oberfläche zeigt den Link markiert zum Kopieren (ns.LinkBox).
Bridges.WOWHEAD_BASE = "https://www.wowhead.com/forever"
local WOWHEAD_PATHS = { item = "item", quest = "quest", npc = "npc" }

-- Die Adresse zu einem Gegenstand, einer Quest oder einem Gegner (kind "item", "quest", "npc"); nil bei unbekannter Art oder ungültiger Nummer
function Bridges.wowheadUrl(kind, id)
  local path = WOWHEAD_PATHS[kind]
  if not path or type(id) ~= "number" or id ~= math.floor(id) or id <= 0 or id > 99999999 then
    return nil
  end
  return string.format("%s/%s=%d", Bridges.WOWHEAD_BASE, path, id)
end

-- Zwischenspeicher leeren (Einstellung gewechselt)
function Bridges.resetDropCache()
  clearCache()
end

-- Questie oder AtlasLoot werden geladen (auch ihre Module): was bisher gemerkt wurde, gilt nicht mehr
if Compat.has("CreateFrame") then
  local made, frame = pcall(CreateFrame, "Frame")
  if made and type(frame) == "table" then
    pcall(frame.RegisterEvent, frame, "ADDON_LOADED")
    pcall(frame.SetScript, frame, "OnEvent", function(_, _, name)
      if type(name) == "string" and (name == "Questie" or string.sub(name, 1, 9) == "AtlasLoot") then
        clearCache()
      end
    end)
  end
end
