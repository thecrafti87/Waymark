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
-- Dropchancen und Fundorte (0.12.3): AtlasLootClassic und Questie, nur lesen, zur Laufzeit
---------------------------------------------------------------------------
-- Nichts aus den Addons wird mitgeliefert oder kopiert. Fremde Tabellen und Funktionen kommen nur über Compat.rawPath (rawget);
-- jeder Aufruf läuft geschützt und nie im Kampf. Ohne beide Addons liefert Bridges.dropInfo nil (dann gibt es keine Zeile).
--
-- AtlasLoot: Die Prozentwerte liegen in einer Tabelle, die nur das Addon selbst sieht; öffentlich ist allein
--   AtlasLoot.Data.Droprate:GetData(npcNummer, gegenstandsNummer) -> Prozent oder nil.
--   Es gibt also keinen Weg von Gegenstand zu Gegner. Darum kommen die Kandidaten (Gegner-Nummern) aus Questie; ohne Questie geht
--   GoalHub die Gegner-Nummern 1 bis ATLAS_SCAN_MAX in Stücken durch (je Gegenstand einmal, in Stücken über Zeitgeber, nie im Kampf),
--   das Ergebnis steht danach im Speicher (nicht in SavedVariables).
--   Annahme, im Spiel prüfen: Die Daten der Instanzen liegen im Modul AtlasLootClassic_DungeonsAndRaids (LoadOnDemand). GoalHub lädt es
--   nicht selbst; ist es nicht geladen, gibt es keine Prozentwerte (die Diagnose sagt das).
-- Questie: QuestieDB.QueryItemSingle(itemID, "npcDrops") -> Gegner-Nummern, QuestieDB.QueryNPCSingle(npcID, "name") -> Name.
--   Das Modul liegt unter QuestieLoader._modules.QuestieDB (rawget, kein ImportModule, das würde ein leeres Modul anlegen);
--   bereit ist die Datenbank, wenn Questie.started wahr ist. Annahme, im Spiel prüfen: Item.Get liefert für "npcDrops" eine Liste von Zahlen.
-- Die Werte stammen aus Classic-Daten; in Forever können sie abweichen.

local ATLAS_MODULE = "AtlasLootClassic_DungeonsAndRaids"
local ATLAS_SCAN_MAX = 70000 -- größte Gegner-Nummer, die der Durchgang ohne Questie prüft
local ATLAS_CHUNK = 7000 -- Gegner-Nummern je Zeitgeber-Schritt
local MAX_CANDIDATES = 400 -- so viele Questie-Gegner prüft GoalHub höchstens je Gegenstand
local MAX_NAMES = 12 -- so viele Namen schlägt GoalHub je Gegenstand nach (gezeigt werden zwei)
local DROP_NOTHING_SECONDS = 60 -- "nichts gefunden" wird so lange gemerkt (Questie startet verzögert)
local DROP_FOUND_SECONDS = 3600

local dropCache = {} -- itemID -> { info oder false, gültig bis }
local atlasScans = {} -- itemID -> { next = Nummer, best = Prozent, npc = Nummer } (laufende Durchgänge ohne Questie)
local dropState = { lastError = nil, scans = 0 }
Bridges.dropState = dropState

local function clockNow()
  return (type(GetTime) == "function") and GetTime() or 0
end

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

-- "absent" (nicht geladen), "waiting" (geladen, Datenbank noch nicht bereit oder Schnittstelle fehlt), "ready"
function Bridges.questieStatus()
  local okLoaded, loaded = pcall(Compat.isAddOnLoaded, "Questie")
  if not okLoaded or not loaded then
    return "absent"
  end
  if not questieApi() then
    return "waiting"
  end
  return "ready"
end

-- Die Gegner-Nummern, bei denen Questie den Gegenstand kennt (Liste, höchstens MAX_CANDIDATES), oder nil
local function questieNpcs(itemID)
  local queryItem = questieApi()
  if not queryItem then
    return nil
  end
  local ok, value = pcall(queryItem, itemID, "npcDrops")
  if not ok then
    dropState.lastError = tostring(value)
    return nil
  end
  local ids = {}
  if numberOf(value) then
    ids[1] = value
  elseif type(value) == "table" and not Compat.isSecret(value) then
    local readOk = pcall(function()
      for _, id in pairs(value) do
        if numberOf(id) and #ids < MAX_CANDIDATES then
          ids[#ids + 1] = id
        end
      end
    end)
    if not readOk then
      return nil
    end
  end
  table.sort(ids)
  return ids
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

-- { source, chance, names, more, total }: names = Namen (höchstens zwei), more = wie viele Gegner darüber hinaus
local function shape(source, chance, npcs)
  local names, tried = {}, 0
  for _, npc in ipairs(npcs) do
    if #names >= 2 or tried >= MAX_NAMES then
      break
    end
    tried = tried + 1
    local name = questieName(npc)
    if name then
      names[#names + 1] = name
    end
  end
  return { source = source, chance = chance, names = names, more = math.max(0, #npcs - #names), total = #npcs }
end

-- Mit den Kandidaten aus Questie: AtlasLoot gibt zu jedem Kandidaten den Prozentwert (wenn es ihn kennt); der höchste gilt
local function fromCandidates(itemID, npcs, atlasReady)
  local best, bestNpc
  if atlasReady then
    local drop, fn = atlasApi()
    for _, npc in ipairs(npcs) do
      local chance = atlasChance(drop, fn, npc, itemID)
      if chance and (not best or chance > best) then
        best, bestNpc = chance, npc
      end
    end
  end
  if best then
    return shape("atlasloot", best, { bestNpc })
  end
  if #npcs > 0 then
    return shape("questie", nil, npcs)
  end
  return nil
end

-- Ohne Questie: ein Stück des Durchgangs über die Gegner-Nummern. Liefert nil (läuft noch), false (nichts gefunden) oder das Ergebnis
local function scanStep(itemID)
  local scan = atlasScans[itemID]
  if not scan then
    return false
  end
  local drop, fn = atlasApi()
  if not drop then
    atlasScans[itemID] = nil
    return false
  end
  local last = math.min(scan.next + ATLAS_CHUNK - 1, ATLAS_SCAN_MAX)
  local ok, err = pcall(function()
    for npc = scan.next, last do
      local value = fn(drop, npc, itemID)
      if type(value) == "number" and value == value and value > 0 and (not scan.best or value > scan.best) then
        scan.best, scan.npc = value, npc
      end
    end
  end)
  if not ok then
    dropState.lastError = tostring(err)
    last = ATLAS_SCAN_MAX -- ein Fehler im fremden Addon beendet den Durchgang (mit dem, was bis dahin gefunden war)
  end
  scan.next = last + 1
  if scan.next > ATLAS_SCAN_MAX then
    atlasScans[itemID] = nil
    return scan.best and { source = "atlasloot", chance = scan.best, names = {}, more = 0, total = 1 } or false
  end
  return nil
end

local function runScan(itemID)
  if ns.inCombat() then
    ns.afterCombat(function()
      runScan(itemID)
    end)
    return
  end
  local result = scanStep(itemID)
  if result == nil then
    if not ns.after(0.05, function()
      runScan(itemID)
    end) then
      atlasScans[itemID] = nil -- kein Zeitgeber: der Durchgang läuft nicht weiter
    end
    return
  end
  dropCache[itemID] = { result, clockNow() + (result and DROP_FOUND_SECONDS or DROP_NOTHING_SECONDS) }
end

-- nil, wenn es nichts (oder noch nichts) zu sagen gibt; sonst { source = "atlasloot" | "questie", chance = Prozent oder nil, names = {...},
-- more = Zahl, total = Zahl }. Im Kampf wird nichts gelesen. Das Ergebnis steht im Zwischenspeicher: ein gefundenes eine Stunde,
-- ein "nichts" eine Minute (Bridges.resetDropCache leert ihn).
function Bridges.dropInfo(itemID)
  if type(itemID) ~= "number" or ns.inCombat() then
    return nil
  end
  local cached = dropCache[itemID]
  if cached and clockNow() < cached[2] then
    return cached[1] or nil
  end
  local ok, result = pcall(function()
    local atlasReady = Bridges.atlasStatus() == "ready"
    local npcs = questieNpcs(itemID)
    if npcs and #npcs > 0 then
      return fromCandidates(itemID, npcs, atlasReady) or false
    end
    if atlasReady then
      -- Keine Kandidaten von Questie (nicht installiert, noch nicht bereit oder der Gegenstand fehlt dort): AtlasLoot allein. Erst der Durchgang
      -- über die Gegner-Nummern (zeitversetzt, in Stücken); beim nächsten Tooltip steht das Ergebnis da
      if not atlasScans[itemID] then
        atlasScans[itemID] = { next = 1 }
        dropState.scans = dropState.scans + 1
        if not ns.after(0.05, function()
          runScan(itemID)
        end) then
          atlasScans[itemID] = nil
        end
      end
      return nil
    end
    return false
  end)
  if not ok then
    dropState.lastError = tostring(result)
    result = false
  end
  if result == nil then
    return nil -- der Durchgang läuft noch
  end
  dropCache[itemID] = { result, clockNow() + (result and DROP_FOUND_SECONDS or DROP_NOTHING_SECONDS) }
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

-- Die fertige Zeile für Tooltip und Zielansicht ("Dropchance laut AtlasLoot: 56 % (Name)"), oder nil. Nur, wenn die Einstellung an ist.
function Bridges.dropLine(itemID)
  if not (ns.db and ns.db.settings.dropInfo ~= false) then
    return nil
  end
  local info = Bridges.dropInfo(itemID)
  if not info then
    return nil
  end
  local L = ns.L
  if info.source == "atlasloot" and info.chance then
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

-- Zwischenspeicher leeren (Einstellung gewechselt, Questie ist bereit geworden)
function Bridges.resetDropCache()
  dropCache = {}
end

-- Questie startet verzögert und AtlasLoot lädt Daten nach: beim Betreten der Welt wird neu gefragt
ns.addHook("enterWorld", function()
  dropCache = {}
end)
