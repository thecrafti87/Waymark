local ADDON, ns = ...

-- Compat: eine einheitliche Sicht auf die Spiel-Schnittstelle.
-- Jede Funktion prüft zuerst die moderne Fassung, dann die alte, und liefert
-- immer dasselbe Format. Fehlt beides, kommt nil (oder eine leere Liste) zurück.
-- Jeder Aufruf einer Spiel-Funktion läuft geschützt (pcall), kein Fehler dringt nach außen.
-- Annahme, im Spiel prüfen: Welche der Fassungen WoW Forever wirklich hat, ist ungeprüft.

local Compat = {}
ns.Compat = Compat

-- Wird gesetzt, wenn itemDetails() einen noch nicht geladenen Gegenstand angefragt hat.
-- Core stößt nach GET_ITEM_INFO_RECEIVED dann eine neue Auswertung an.
Compat.pendingDetails = false

local function pack(...)
  return { n = select("#", ...), ... }
end
Compat.pack = pack

local function index(obj, key)
  return obj[key]
end

-- Geht einen Pfad wie "C_Container.GetContainerNumSlots" durch _G, ohne je einen Fehler zu werfen.
local function resolve(path)
  local obj = _G
  for part in string.gmatch(path, "[^%.]+") do
    if type(obj) ~= "table" then
      return nil
    end
    local ok, nextObj = pcall(index, obj, part)
    if not ok then
      return nil
    end
    obj = nextObj
  end
  return obj
end
Compat.resolve = resolve

function Compat.typeOf(path)
  return type(resolve(path))
end

-- Gibt es an diesem Pfad eine Funktion?
function Compat.has(path)
  return type(resolve(path)) == "function"
end

-- Ist der Wert im Kampf "geheim"? Mit geheimen Werten darf man nicht rechnen oder vergleichen.
local function isSecret(v)
  if type(issecretvalue) ~= "function" then
    return false
  end
  local ok, result = pcall(issecretvalue, v)
  return (ok and result) and true or false
end
Compat.isSecret = isSecret

-- Ja/Nein-Wert: true oder false, bei geheimen Werten nil ("unbekannt"). 1 gilt wie true (alte Schnittstellen).
local function flag(v)
  if isSecret(v) then
    return nil
  end
  return v == true or v == 1
end
Compat.flag = flag

-- Wie flag, aber ein fehlender Wert (nil) bleibt "unbekannt" (nil). Für "gebunden": nur echtes true/false zählt.
function Compat.knownFlag(v)
  if v == nil or isSecret(v) then
    return nil
  end
  if v == true or v == 1 then
    return true
  end
  if v == false or v == 0 then
    return false
  end
  return nil
end

-- Zahl oder nil (geheime Werte werden zu nil)
local function num(v)
  if isSecret(v) then
    return nil
  end
  if type(v) == "number" then
    return v
  end
  return nil
end
Compat.num = num

-- Text oder nil (geheime Werte werden zu nil)
local function str(v)
  if isSecret(v) then
    return nil
  end
  if type(v) == "string" then
    return v
  end
  return nil
end
Compat.str = str

-- Eine globale Zahl (z. B. NUM_BAG_SLOTS) oder der Vorgabewert
function Compat.globalNumber(name, default)
  return num(resolve(name)) or default
end

-- Ruft die Funktion unter dem Pfad geschützt auf.
-- Liefert nil, wenn es sie nicht gibt; sonst das Ergebnis von pcall (true + Werte oder false + Fehler).
local function try(path, ...)
  local f = resolve(path)
  if type(f) ~= "function" then
    return nil
  end
  return pcall(f, ...)
end
Compat.try = try

-- Ruft eine Methode eines Fensterteils einzeln geschützt auf (statt ganze Blöcke in pcall zu hüllen).
-- Liefert wie pcall: true + Ergebnis oder false.
function Compat.callMethod(obj, name, ...)
  if type(obj) ~= "table" then
    return false
  end
  local found, method = pcall(index, obj, name)
  if not found or type(method) ~= "function" then
    return false
  end
  return pcall(method, obj, ...)
end
local callMethod = Compat.callMethod

-- Erst die moderne, dann die alte Funktion. Liefert "modern" oder "alt" und danach die Werte,
-- oder nil, wenn keine von beiden lief.
local function tryBoth(modern, alt, ...)
  if modern then
    local r = pack(try(modern, ...))
    if r[1] then
      return "modern", unpack(r, 2, r.n)
    end
  end
  if alt then
    local r = pack(try(alt, ...))
    if r[1] then
      return "alt", unpack(r, 2, r.n)
    end
  end
  return nil
end

function Compat.idFromLink(link)
  link = str(link)
  if not link then
    return nil
  end
  local id = string.match(link, "item:(%d+)")
  if id then
    return tonumber(id)
  end
  return nil
end
local idFromLink = Compat.idFromLink

-- Alle Spiel-Funktionen, die Waymark nutzt. Die Diagnose geht diese Liste durch.
-- Felder: modern/alt = zwei Fassungen derselben Sache, single = eine einzelne Funktion.
Compat.apiList = {
  { "numSlots", modern = "C_Container.GetContainerNumSlots", alt = "GetContainerNumSlots" },
  { "itemInfo", modern = "C_Container.GetContainerItemInfo", alt = "GetContainerItemInfo" },
  { "questInfo", modern = "C_Container.GetContainerItemQuestInfo", alt = "GetContainerItemQuestInfo" },
  { "itemDetails", modern = "C_Item.GetItemInfo", alt = "GetItemInfo" },
  { "itemStats", modern = "C_Item.GetItemStats", alt = "GetItemStats" },
  { "itemIcon", modern = "C_Item.GetItemIconByID", alt = "GetItemIcon" },
  { "isAddOnLoaded", modern = "C_AddOns.IsAddOnLoaded", alt = "IsAddOnLoaded" },
  { "setItemSearch", modern = "C_Container.SetItemSearch", alt = "SetItemSearch" },
  { "numSkillLines", modern = "C_SkillInfo.GetNumSkillLines", alt = "GetNumSkillLines" },
  { "skillLineInfo", modern = "C_SkillInfo.GetSkillLineInfo", alt = "GetSkillLineInfo" },
  { "professionIndexes", single = "GetProfessions" },
  { "professionInfo", single = "GetProfessionInfo" },
  { "numFactions", modern = "C_Reputation.GetNumFactions", alt = "GetNumFactions" },
  { "factionInfo", modern = "C_Reputation.GetFactionDataByIndex", alt = "GetFactionInfo" },
  { "bagTooltip", modern = "C_TooltipInfo.GetBagItem", alt = "GameTooltip.SetBagItem" },
  { "allRecipeIDs", modern = "C_TradeSkillUI.GetAllRecipeIDs", alt = "GetNumTradeSkills" },
  { "recipeInfo", modern = "C_TradeSkillUI.GetRecipeInfo", alt = "GetTradeSkillInfo" },
  { "recipeSchematic", modern = "C_TradeSkillUI.GetRecipeSchematic", alt = "GetTradeSkillNumReagents" },
  { "professionLine", modern = "C_TradeSkillUI.GetBaseProfessionInfo", alt = "GetTradeSkillLine" },
  { "reagentInfo", single = "GetTradeSkillReagentInfo" },
  { "reagentLink", single = "GetTradeSkillReagentItemLink" },
  { "questDone", modern = "C_QuestLog.IsQuestFlaggedCompleted", alt = "IsQuestFlaggedCompleted" },
  { "questTitle", single = "C_QuestLog.GetTitleForQuestID" },
  { "auctionPrice", single = "Auctionator.API.v1.GetAuctionPriceByItemID" },
  { "inventoryLink", single = "GetInventoryItemLink" },
  { "inventoryID", single = "GetInventoryItemID" },
  { "inboxCount", single = "GetInboxNumItems" },
  { "inboxHeader", single = "GetInboxHeaderInfo" },
  { "inboxItem", single = "GetInboxItem" },
  { "inboxLink", single = "GetInboxItemLink" },
  { "combatLock", single = "InCombatLockdown" },
  { "timer", single = "C_Timer.After" },
  { "secretCheck", single = "issecretvalue" },
  { "unitName", single = "UnitName" },
  { "realmName", single = "GetRealmName" },
  { "unitClass", single = "UnitClass" },
  { "unitLevel", single = "UnitLevel" },
  { "unitFaction", single = "UnitFactionGroup" },
  { "money", single = "GetMoney" },
}

---------------------------------------------------------------------------
-- Taschen
---------------------------------------------------------------------------

-- Anzahl der Plätze eines Behälters oder nil
function Compat.numSlots(bag)
  local kind, n = tryBoth("C_Container.GetContainerNumSlots", "GetContainerNumSlots", bag)
  if not kind then
    return nil
  end
  return num(n)
end

-- Gegenstand auf einem Platz: { id, link, count, quality, bound } oder nil (leer oder keine Schnittstelle)
function Compat.itemInfo(bag, slot)
  local kind, a, b, c, d, e, f, g, h, i, j, k =
    tryBoth("C_Container.GetContainerItemInfo", "GetContainerItemInfo", bag, slot)
  local id, link, count, quality, bound
  if kind == "modern" then
    -- Annahme, im Spiel prüfen: liefert eine Tabelle mit itemID, hyperlink, stackCount, quality, isBound
    if type(a) ~= "table" or isSecret(a) then
      return nil
    end
    id, link, count, quality = num(a.itemID), str(a.hyperlink), num(a.stackCount), num(a.quality)
    bound = Compat.knownFlag(a.isBound) -- nil = unbekannt (geheim oder fehlt)
  elseif kind == "alt" then
    -- Einzelwerte: Textur, Anzahl, gesperrt, Qualität, lesbar, plünderbar, Link, gefiltert, ohneWert, itemID, gebunden
    count, quality, link, id = num(b), num(d), str(g), num(j)
    bound = Compat.knownFlag(k)
  else
    return nil
  end
  id = id or idFromLink(link)
  if not id then
    return nil
  end
  return { id = id, link = link, count = count, quality = quality, bound = bound }
end

-- Fragt, ob ein Gegenstand eine Quest startet: { isQuestItem, questID, isActive } oder nil
function Compat.questInfo(bag, slot)
  local kind, a, b, c = tryBoth("C_Container.GetContainerItemQuestInfo", "GetContainerItemQuestInfo", bag, slot)
  if kind == "modern" then
    if type(a) ~= "table" or isSecret(a) then
      return nil
    end
    return { isQuestItem = flag(a.isQuestItem), questID = num(a.questID), isActive = flag(a.isActive) }
  elseif kind == "alt" then
    return { isQuestItem = flag(a), questID = num(b), isActive = flag(c) }
  end
  return nil
end

-- Behälter der Bank (nur sinnvoll, solange die Bank offen ist)
function Compat.bankBags()
  local list = {}
  -- Annahme, im Spiel prüfen: neue Bank mit Reitern heißt Enum.BagIndex.CharacterBankTab_N
  if type(resolve("Enum.BagIndex.CharacterBankTab_1")) == "number" then
    for i = 1, 12 do
      local bag = resolve("Enum.BagIndex.CharacterBankTab_" .. i)
      if type(bag) ~= "number" then
        break
      end
      list[#list + 1] = bag
    end
    return list
  end
  list[1] = -1
  local count = Compat.globalNumber("NUM_BANKBAGSLOTS", 6)
  for bag = 5, 4 + count do
    list[#list + 1] = bag
  end
  return list
end

-- Textzeilen des Tooltips eines Platzes (Liste von Texten) oder nil, wenn es keinen Weg gibt
function Compat.tooltipLines(bag, slot)
  local lines = {}
  local ok, data = try("C_TooltipInfo.GetBagItem", bag, slot)
  if ok then
    if type(data) == "table" and not isSecret(data) and type(data.lines) == "table" then
      for _, line in ipairs(data.lines) do
        if type(line) == "table" and not isSecret(line) then
          local text = str(line.leftText)
          if text then
            lines[#lines + 1] = text
          end
        end
      end
    end
    return lines
  end
  -- Ausweg: verstecktes eigenes Tooltip auslesen
  if not Compat.has("CreateFrame") then
    return nil
  end
  if not Compat.scanTip then
    local made, tip = pcall(CreateFrame, "GameTooltip", "WaymarkScanTooltip", nil, "GameTooltipTemplate")
    if not made or type(tip) ~= "table" then
      return nil
    end
    Compat.scanTip = tip
  end
  local tip = Compat.scanTip
  if not (callMethod(tip, "SetOwner", UIParent, "ANCHOR_NONE") and callMethod(tip, "ClearLines")
    and callMethod(tip, "SetBagItem", bag, slot)) then
    return nil
  end
  local read, count = callMethod(tip, "NumLines")
  if not read then
    return nil
  end
  count = num(count) or 0
  for i = 1, count do
    local fs = resolve("WaymarkScanTooltipTextLeft" .. i)
    if type(fs) == "table" then
      local got, text = pcall(fs.GetText, fs)
      text = got and str(text) or nil
      if text then
        lines[#lines + 1] = text
      end
    end
  end
  return lines
end

---------------------------------------------------------------------------
-- Gegenstände
---------------------------------------------------------------------------

-- Daten zu einem Gegenstand (Link oder ID). nil, wenn es keine Schnittstelle gibt
-- oder das Spiel den Gegenstand noch nicht geladen hat (dann ist pendingDetails gesetzt).
function Compat.itemDetails(linkOrID)
  if linkOrID == nil or isSecret(linkOrID) then
    return nil
  end
  local kind, name, link, quality, itemLevel, minLevel, itemType, subType, stackCount, equipLoc, texture, sellPrice, classID, subclassID, bindType =
    tryBoth("C_Item.GetItemInfo", "GetItemInfo", linkOrID)
  if not kind then
    return nil
  end
  if isSecret(name) then
    return nil
  end
  if type(name) ~= "string" then
    Compat.pendingDetails = true
    return nil
  end
  local id = type(linkOrID) == "number" and linkOrID or idFromLink(linkOrID)
  return {
    id = id or idFromLink(link),
    name = name,
    link = str(link),
    quality = num(quality),
    itemLevel = num(itemLevel),
    minLevel = num(minLevel),
    type = str(itemType),
    subType = str(subType),
    stackCount = num(stackCount),
    equipLoc = str(equipLoc),
    texture = texture,
    sellPrice = num(sellPrice),
    classID = num(classID),
    subclassID = num(subclassID),
    bindType = num(bindType),
  }
end

-- Werte eines Gegenstands: Tabelle "ITEM_MOD_..." -> Zahl, oder nil
function Compat.itemStats(link)
  if link == nil or isSecret(link) then
    return nil
  end
  local fill = {}
  local kind, result = tryBoth("C_Item.GetItemStats", "GetItemStats", link, fill)
  if not kind then
    return nil
  end
  -- Annahme, im Spiel prüfen: die alte Fassung füllt die übergebene Tabelle, die neue liefert eine
  local source
  if type(result) == "table" and not isSecret(result) then
    source = result
  elseif next(fill) ~= nil then
    source = fill
  else
    return nil -- das Spiel hat nichts geliefert (z. B. Gegenstand noch nicht geladen)
  end
  local out = {}
  for key, value in pairs(source) do
    if type(key) == "string" and num(value) then
      out[key] = value
    end
  end
  return out
end

function Compat.itemIcon(id)
  if id == nil or isSecret(id) then
    return nil
  end
  local kind, icon = tryBoth("C_Item.GetItemIconByID", "GetItemIcon", id)
  if not kind or isSecret(icon) then
    return nil
  end
  return icon
end

function Compat.isAddOnLoaded(name)
  local kind, loaded = tryBoth("C_AddOns.IsAddOnLoaded", "IsAddOnLoaded", name)
  if not kind or isSecret(loaded) then
    return false
  end
  return loaded and true or false
end

-- Setzt die Taschen-Suche (leerer Text leert sie). Liefert true, wenn es dafür eine Funktion gab.
function Compat.setItemSearch(text)
  local kind = tryBoth("C_Container.SetItemSearch", "SetItemSearch", text)
  return kind ~= nil
end

-- Wurde die Quest schon abgeschlossen? true/false oder nil, wenn das Spiel es nicht sagt
function Compat.questDone(questID)
  if not num(questID) then
    return nil
  end
  local kind, done = tryBoth("C_QuestLog.IsQuestFlaggedCompleted", "IsQuestFlaggedCompleted", questID)
  if not kind or isSecret(done) then
    return nil
  end
  return done == true
end

-- Name einer Quest oder nil (noch nicht geladen / keine Schnittstelle)
function Compat.questTitle(questID)
  if not num(questID) then
    return nil
  end
  local kind, title = tryBoth("C_QuestLog.GetTitleForQuestID", nil, questID)
  if not kind then
    return nil
  end
  return str(title)
end

-- Auktionspreis über Auctionator (nur zur Laufzeit gelesen, geschützt).
-- Liefert den Preis, oder nil und den Grund: "absent" (nicht geladen), "error" (Aufruf schlug fehl), "none" (kein Preis bekannt).
function Compat.auctionPrice(id)
  if not Compat.isAddOnLoaded("Auctionator") then
    return nil, "absent"
  end
  local ok, price = try("Auctionator.API.v1.GetAuctionPriceByItemID", "Waymark", id)
  if ok == nil then
    return nil, "absent"
  end
  if not ok then
    return nil, "error"
  end
  price = num(price)
  if price and price > 0 then
    return price
  end
  return nil, "none"
end

---------------------------------------------------------------------------
-- Berufe und Ruf
---------------------------------------------------------------------------

-- Liest eine Fertigkeits-Zeile, egal ob das Spiel eine Tabelle oder Einzelwerte liefert.
-- Liefert name, isHeader, rank, maxRank.
local function skillLineFields(a, ...)
  if type(a) == "table" then
    if isSecret(a) then
      return nil
    end
    local header = flag(a.isHeader)
    return str(a.skillLineName or a.name), header,
      num(a.skillLineRank or a.skillRank or a.rank), num(a.skillLineMaxRank or a.skillMaxRank or a.maxRank)
  end
  -- Einzelwerte: Name, Kopfzeile, aufgeklappt, Rang, Zusatzpunkte, Modifikator, Höchstrang
  local isHeader, expanded, rank, temp, modifier, maxRank = ...
  return str(a), flag(isHeader), num(rank), num(maxRank)
end

local function readSkillLines(numPath, infoPath)
  local ok, n = try(numPath)
  if not ok then
    return nil
  end
  n = num(n)
  if not n then
    return nil
  end
  local out = {}
  local hasHeaderNames = type(TRADE_SKILLS) == "string" or type(SECONDARY_SKILLS) == "string"
  -- Ohne bekannte Kopfzeilen-Namen nehmen wir alle Zeilen (Annahme, im Spiel prüfen)
  local inProfessions = not hasHeaderNames
  for i = 1, n do
    local r = pack(try(infoPath, i))
    if r[1] then
      local name, isHeader, rank, maxRank = skillLineFields(unpack(r, 2, r.n))
      -- Ist unklar, ob es eine Kopfzeile ist (geheimer Wert), lassen wir die Zeile aus
      if name and isHeader ~= nil then
        if isHeader then
          if hasHeaderNames then
            inProfessions = (name == TRADE_SKILLS or name == SECONDARY_SKILLS)
          end
        elseif inProfessions then
          out[#out + 1] = { name = name, rank = rank or 0, maxRank = maxRank or 0 }
        end
      end
    end
  end
  return out
end

local function readProfessionsList()
  local r = pack(try("GetProfessions"))
  if not r[1] then
    return nil
  end
  local out = {}
  for i = 2, r.n do
    local index = num(r[i])
    if index then
      local info = pack(try("GetProfessionInfo", index))
      if info[1] then
        local name = str(info[2])
        if name then
          out[#out + 1] = { name = name, rank = num(info[4]) or 0, maxRank = num(info[5]) or 0 }
        end
      end
    end
  end
  return out
end

-- Berufe des Charakters: Liste { name, rank, maxRank }. nil, wenn es keinen Weg gibt.
function Compat.professions()
  local firstEmpty
  local readers = {
    function() return readSkillLines("C_SkillInfo.GetNumSkillLines", "C_SkillInfo.GetSkillLineInfo") end,
    readProfessionsList,
    function() return readSkillLines("GetNumSkillLines", "GetSkillLineInfo") end,
  }
  for _, reader in ipairs(readers) do
    local ok, list = pcall(reader)
    if ok and type(list) == "table" then
      if #list > 0 then
        return list
      end
      firstEmpty = firstEmpty or list
    end
  end
  return firstEmpty
end

-- Rufwerte: Liste { name, factionID, standing }. nil, wenn es keinen Weg gibt.
function Compat.reputations()
  local kind, n = tryBoth("C_Reputation.GetNumFactions", "GetNumFactions")
  n = kind and num(n) or nil
  if not n then
    return nil
  end
  local out = {}
  for i = 1, n do
    local name, factionID, standing, isHeader, hasRep
    if kind == "modern" then
      local ok, data = try("C_Reputation.GetFactionDataByIndex", i)
      if ok and type(data) == "table" and not isSecret(data) then
        name, factionID, standing = str(data.name), num(data.factionID), num(data.reaction or data.standingID)
        isHeader, hasRep = flag(data.isHeader), flag(data.isHeaderWithRep)
      end
    else
      local r = pack(try("GetFactionInfo", i))
      if r[1] then
        -- Reihenfolge: Name, Beschreibung, Stand, min, max, Wert, Krieg, umschaltbar, Kopfzeile, zugeklappt, hatRuf, ..., factionID
        name, standing = str(r[2]), num(r[4])
        isHeader, hasRep = flag(r[10]), flag(r[12])
        factionID = num(r[15])
      end
    end
    -- Annahme, im Spiel prüfen: zugeklappte Kopfzeilen verstecken ihre Fraktionen, das ändern wir nicht
    if name and isHeader ~= nil and (not isHeader or hasRep) then
      out[#out + 1] = { name = name, factionID = factionID, standing = standing }
    end
  end
  return out
end
