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

-- Liest einen Pfad aus Tabellen FREMDER Addons nur mit rawget: so läuft nie Code des fremden Addons über eine Metatabelle.
-- Die Wurzel kommt über rawget(_G, name).
function Compat.rawPath(path)
  local root, rest = string.match(path, "^([^%.]+)%.?(.*)$")
  if not root then
    return nil
  end
  local obj = rawget(_G, root)
  for part in string.gmatch(rest, "[^%.]+") do
    if type(obj) ~= "table" then
      return nil
    end
    obj = rawget(obj, part)
  end
  return obj
end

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
  if isSecret(v) or v == nil then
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

-- Ein globaler Text (z. B. AUCTION_EXPIRED_MAIL_SUBJECT) oder nil
function Compat.globalString(name)
  return str(resolve(name))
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

-- Alle Spiel-Funktionen, die GoalHub nutzt. Die Diagnose geht diese Liste durch.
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
  { "factionByID", modern = "C_Reputation.GetFactionDataByID", alt = "GetFactionInfoByID" },
  { "bagTooltip", modern = "C_TooltipInfo.GetBagItem", alt = "GameTooltip.SetBagItem" },
  { "allRecipeIDs", modern = "C_TradeSkillUI.GetAllRecipeIDs", alt = "GetNumTradeSkills" },
  { "recipeInfo", modern = "C_TradeSkillUI.GetRecipeInfo", alt = "GetTradeSkillInfo" },
  { "recipeSchematic", modern = "C_TradeSkillUI.GetRecipeSchematic", alt = "GetTradeSkillNumReagents" },
  { "professionLine", modern = "C_TradeSkillUI.GetBaseProfessionInfo", alt = "GetTradeSkillLine" },
  { "reagentInfo", single = "GetTradeSkillReagentInfo" },
  { "reagentLink", single = "GetTradeSkillReagentItemLink" },
  { "questDone", modern = "C_QuestLog.IsQuestFlaggedCompleted", alt = "IsQuestFlaggedCompleted" },
  { "questTitle", single = "C_QuestLog.GetTitleForQuestID" },
  { "questWindow", single = "GetNumQuestItems" },
  { "questRepeatable", single = "C_QuestLog.IsRepeatableQuest" },
  { "itemUnique", single = "C_Item.GetItemUniquenessByID" },
  { "onQuest", modern = "C_QuestLog.IsOnQuest", alt = "GetQuestLogIndexByID" },
  { "questRequest", single = "C_QuestLog.RequestLoadQuestByID" },
  { "questLogIndex", modern = "C_QuestLog.GetLogIndexForQuestID", alt = "GetQuestLogIndexByID" },
  { "questWatch", single = "C_QuestLog.AddQuestWatch" },
  { "superTrack", single = "C_SuperTrack.SetSuperTrackedQuestID" },
  { "setWaypoint", single = "C_Map.SetUserWaypoint" },
  { "makeMapPoint", single = "UiMapPoint.CreateFromCoordinates" },
  { "mapPosition", single = "C_Map.GetPlayerMapPosition" },
  { "mapForUnit", single = "C_Map.GetBestMapForUnit" },
  { "questWaypoint", single = "C_QuestLog.GetNextWaypoint" },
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
  { "unitXP", single = "UnitXP" },
  { "unitXPMax", single = "UnitXPMax" },
  { "restedXP", single = "GetXPExhaustion" },
  { "playerAura", single = "C_UnitAuras.GetPlayerAuraBySpellID" },
  { "auraByIndex", single = "C_UnitAuras.GetAuraDataByIndex" },
  { "unitAura", single = "UnitAura" },
  { "itemCount", modern = "C_Item.GetItemCount", alt = "GetItemCount" },
  { "questLogCount", modern = "C_QuestLog.GetNumQuestLogEntries", alt = "GetNumQuestLogEntries" },
  { "questLogEntry", modern = "C_QuestLog.GetInfo", alt = "GetQuestLogTitle" },
  { "questObjectives", modern = "C_QuestLog.GetQuestObjectives", alt = "GetQuestLogLeaderBoard" },
  { "questSpecialItem", modern = "C_QuestLog.GetQuestLogSpecialItemInfo", alt = "GetQuestLogSpecialItemInfo" },
  { "spellKnown", modern = "IsPlayerSpell", alt = "IsSpellKnown" },
  { "spellInfo", modern = "C_Spell.GetSpellInfo", alt = "GetSpellInfo" },
  { "pvpStats", single = "GetPVPSessionStats" },
  { "hookSecure", single = "hooksecurefunc" },
  { "money", single = "GetMoney" },
  { "useItem", modern = "C_Container.UseContainerItem", alt = "UseContainerItem" },
  { "pickupItem", modern = "C_Container.PickupContainerItem", alt = "PickupContainerItem" },
  { "merchantCount", single = "GetMerchantNumItems" },
  { "merchantLink", single = "GetMerchantItemLink" },
  { "merchantInfo", single = "GetMerchantItemInfo" },
  { "buyItem", single = "BuyMerchantItem" },
  { "merchantTable", single = "C_MerchantFrame.GetItemInfo" },
  { "merchantCost", single = "GetMerchantItemCostInfo" },
  { "merchantItemID", single = "GetMerchantItemID" },
  { "itemInstant", modern = "C_Item.GetItemInfoInstant", alt = "GetItemInfoInstant" },
  { "cursorHasItem", single = "CursorHasItem" },
  { "attachItem", single = "ClickSendMailItemButton" },
  { "sendMailItem", single = "GetSendMailItem" },
  { "sendMailItemLink", single = "GetSendMailItemLink" },
  { "clearCursor", single = "ClearCursor" },
  { "tooltipPostCall", single = "TooltipDataProcessor.AddTooltipPostCall" },
  { "zoneName", single = "GetRealZoneText" },
  { "inInstance", single = "IsInInstance" },
  { "unitGUID", single = "UnitGUID" }, -- 0.12.2 (Gegnertypen der Farm-Sitzung)
  { "creatureType", single = "UnitCreatureType" },
  { "lootCount", single = "GetNumLootItems" },
  { "lootSource", single = "GetLootSourceInfo" },
  { "subZoneName", single = "GetSubZoneText" }, -- 0.16.0 (Farmplätze, Konkurrenz, Tipps)
  { "namePlates", single = "C_NamePlate.GetNamePlates" },
  { "unitIsPlayer", single = "UnitIsPlayer" },
  { "unitTapDenied", single = "UnitIsTapDenied" },
  { "freeSlots", modern = "C_Container.GetContainerNumFreeSlots", alt = "GetContainerNumFreeSlots" },
  { "isFalling", single = "IsFalling" }, -- 0.31.0 (Klippen-Hilfe für Jäger)
  { "isMounted", single = "IsMounted" },
  { "onTaxi", single = "UnitOnTaxi" },
  { "isFlying", single = "IsFlying" },
  { "isSwimming", single = "IsSwimming" },
  { "deadOrGhost", single = "UnitIsDeadOrGhost" },
  { "unitExists", single = "UnitExists" },
  { "bindingKey", single = "GetBindingKey" },
  { "mapSize", single = "C_Map.GetMapWorldSize" },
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
  local id, link, count, quality, bound, locked
  if kind == "modern" then
    -- Annahme, im Spiel prüfen: liefert eine Tabelle mit itemID, hyperlink, stackCount, quality, isBound
    if type(a) ~= "table" or isSecret(a) then
      return nil
    end
    id, link, count, quality = num(a.itemID), str(a.hyperlink), num(a.stackCount), num(a.quality)
    bound = Compat.knownFlag(a.isBound) -- nil = unbekannt (geheim oder fehlt)
    locked = Compat.knownFlag(a.isLocked)
  elseif kind == "alt" then
    -- Einzelwerte: Textur, Anzahl, gesperrt, Qualität, lesbar, plünderbar, Link, gefiltert, ohneWert, itemID, gebunden
    count, quality, link, id = num(b), num(d), str(g), num(j)
    bound = Compat.knownFlag(k)
    locked = Compat.knownFlag(c)
  else
    return nil
  end
  id = id or idFromLink(link)
  if not id then
    return nil
  end
  return { id = id, link = link, count = count, quality = quality, bound = bound, locked = locked }
end

-- Eine Ware beim Händler: { name, price, stackSize, available, purchasable, usable, extendedCost, itemID, link } oder nil.
-- Lesewege, neu zuerst: C_MerchantFrame.GetItemInfo (Tabelle), sonst GetMerchantItemInfo (zwei bekannte Reihenfolgen).
-- extendedCost: true/false, oder nil, wenn es sich nicht sicher sagen lässt.
-- Zusätzlich gilt GetMerchantItemCostInfo(index) > 0 als Sondertausch (Marken, Ehre ...), auch wenn die Tabelle etwas anderes sagt.
-- Annahme, im Spiel prüfen: Namen und Reihenfolge der Felder
function Compat.merchantItem(index)
  local okLink, link = try("GetMerchantItemLink", index)
  link = okLink and str(link) or nil
  local out = { link = link, itemID = link and idFromLink(link) or nil }
  local okTable, data = try("C_MerchantFrame.GetItemInfo", index)
  if okTable and type(data) == "table" and not isSecret(data) then
    out.name, out.price, out.stackSize = str(data.name), num(data.price), num(data.stackCount)
    out.available, out.purchasable, out.usable = num(data.numAvailable), Compat.knownFlag(data.isPurchasable), Compat.knownFlag(data.isUsable)
    out.extendedCost = Compat.knownFlag(data.hasExtendedCost)
  else
    local info = pack(try("GetMerchantItemInfo", index))
    if not info[1] then
      return nil
    end
    -- info[1] ist das "geklappt" von try; Stellen 1, 3, 4 des Spiels sind Name, Preis, Menge je Kauf
    out.name, out.price, out.stackSize = str(info[2]), num(info[4]), num(info[5])
    -- Sieben oder acht Rückgaben plus das Ergebnis von pcall. Die neuere Variante fügt vor "nutzbar" ein Feld ein.
    if info.n == 8 or info.n == 9 then
      out.available = num(info[6])
      out.usable = Compat.knownFlag(info[info.n - 1])
      if Compat.knownFlag(info[info.n]) == true then
        out.extendedCost = true
      end
      if info.n == 9 then
        out.purchasable = Compat.knownFlag(info[7])
      end
    end
  end
  local okCost, costs = try("GetMerchantItemCostInfo", index)
  costs = okCost and num(costs) or nil
  if costs ~= nil then
    if costs > 0 then
      out.extendedCost = true
    elseif out.extendedCost == nil then
      out.extendedCost = false
    end
  end
  return out
end

-- Gegenstandsnummer einer Ware beim Händler oder nil: aus dem Link, sonst direkt vom Spiel
function Compat.merchantItemID(index)
  local okLink, link = try("GetMerchantItemLink", index)
  local id = okLink and idFromLink(str(link)) or nil
  if id then
    return id
  end
  local okID, direct = try("GetMerchantItemID", index)
  return okID and num(direct) or nil
end

-- Die Namen der Angebote im offenen Trainerfenster (höchstens 80; nur Text) oder nil. Annahme, im Spiel prüfen: GetNumTrainerServices() und
-- GetTrainerServiceInfo(index) liefern die Anzahl und als ersten Wert den Namen.
function Compat.trainerServiceNames()
  local ok, count = try("GetNumTrainerServices")
  count = ok and num(count) or nil
  if not count then
    return nil
  end
  local names = {}
  for index = 1, math.min(count, 80) do
    local okInfo, name = try("GetTrainerServiceInfo", index)
    name = okInfo and str(name) or nil
    if name and name ~= "" then
      names[#names + 1] = name
    end
  end
  return names
end

-- Klasse und Unterklasse eines Gegenstands oder nil. Annahme, im Spiel prüfen: GetItemInfoInstant liefert beide an sechster und
-- siebter Stelle, auch bevor der Gegenstand geladen ist.
function Compat.itemClass(id)
  local kind, _, _, _, _, _, classID, subclassID = tryBoth("C_Item.GetItemInfoInstant", "GetItemInfoInstant", id)
  if kind and num(classID) then
    return classID, num(subclassID)
  end
  local details = Compat.itemDetails(id)
  if details and details.classID then
    return details.classID, details.subclassID
  end
  return nil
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

-- Die Taschen des Charakters (Rucksack, Taschenplätze und, wenn es sie gibt, die Reagenzientasche), 0.11.1. Snapshot und bagCounts lesen
-- dieselben Taschen. Annahme, im Spiel prüfen: Enum.BagIndex.Backpack / Bag_1..Bag_4 / ReagentBag; fehlt das, zählen 0 bis NUM_BAG_SLOTS
-- und danach NUM_REAGENTBAG_SLOTS Behälter (die Reagenzientasche folgt den normalen Taschen).
function Compat.playerBags()
  local list = {}
  local backpack = resolve("Enum.BagIndex.Backpack")
  if type(backpack) == "number" then
    list[1] = backpack
    local complete = true
    for i = 1, Compat.globalNumber("NUM_BAG_SLOTS", 4) do
      local bag = resolve("Enum.BagIndex.Bag_" .. i)
      if type(bag) ~= "number" then
        complete = false
        break
      end
      list[#list + 1] = bag
    end
    if complete then
      local reagent = resolve("Enum.BagIndex.ReagentBag")
      if type(reagent) == "number" then
        list[#list + 1] = reagent
      end
      return list
    end
    list = {}
  end
  for bag = 0, Compat.globalNumber("NUM_BAG_SLOTS", 4) + Compat.globalNumber("NUM_REAGENTBAG_SLOTS", 0) do
    list[#list + 1] = bag
  end
  return list
end

-- Der Schlüsselbund (0.12.0, Fassung 2): in Classic liegen Schlüssel in einem eigenen Behälter. Annahme, im Spiel prüfen:
-- Enum.BagIndex.Keyring bzw. die Zahl KEYRING_CONTAINER (-2). Liefert die Behälter-Nummer nur, wenn die Konstante existiert
-- UND das Spiel eine Platzzahl über 0 nennt, sonst nil (dann wird nichts gelesen, kein Fehler).
function Compat.keyringBag()
  local bag = resolve("Enum.BagIndex.Keyring")
  if type(bag) ~= "number" then
    bag = resolve("KEYRING_CONTAINER")
  end
  if type(bag) ~= "number" then
    return nil
  end
  local slots = Compat.numSlots(bag)
  if not slots or slots <= 0 then
    return nil
  end
  return bag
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

-- Ist das ein "rotes" Textfarbe-Tripel (Voraussetzung nicht erfüllt, wie im Spiel: 1, 0.13, 0.13)? Annahme, im Spiel prüfen.
local function isRed(r, g, b)
  return type(r) == "number" and type(g) == "number" and type(b) == "number" and not isSecret(r) and not isSecret(g) and not isSecret(b)
    and r >= 0.85 and g <= 0.3 and b <= 0.3
end

-- Textzeilen des Tooltips eines Platzes (Liste von Texten) oder nil, wenn es keinen Weg gibt.
-- Zweiter Rückgabewert (0.11.1): die Texte der ROT gefärbten Zeilen (ohne die erste, den Namen): das Spiel färbt nicht erfüllte Voraussetzungen rot.
function Compat.tooltipLines(bag, slot)
  local lines, reds = {}, {}
  local ok, data = try("C_TooltipInfo.GetBagItem", bag, slot)
  if ok then
    if type(data) == "table" and not isSecret(data) and type(data.lines) == "table" then
      for _, line in ipairs(data.lines) do
        if type(line) == "table" and not isSecret(line) then
          local text = str(line.leftText)
          if text then
            lines[#lines + 1] = text
            local color = line.leftColor
            if #lines > 1 and type(color) == "table" and not isSecret(color) and isRed(color.r, color.g, color.b) then
              reds[#reds + 1] = text
            end
          end
        end
      end
    end
    return lines, reds
  end
  -- Ausweg: verstecktes eigenes Tooltip auslesen
  if not Compat.has("CreateFrame") then
    return nil
  end
  if not Compat.scanTip then
    local made, tip = pcall(CreateFrame, "GameTooltip", "GoalHubScanTooltip", nil, "GameTooltipTemplate")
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
    local fs = resolve("GoalHubScanTooltipTextLeft" .. i)
    if type(fs) == "table" then
      local got, text = pcall(fs.GetText, fs)
      text = got and str(text) or nil
      if text then
        lines[#lines + 1] = text
        if #lines > 1 then
          local okColor, r, g, b = pcall(fs.GetTextColor, fs)
          if okColor and isRed(r, g, b) then
            reds[#reds + 1] = text
          end
        end
      end
    end
  end
  return lines, reds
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

-- Ist die Quest wiederholbar oder eine Tagesquest? (0.11.1) true/false oder nil = unbekannt (keine Schnittstelle, Fehler, geheimer Wert).
-- Annahme, im Spiel prüfen: C_QuestLog.IsRepeatableQuest(questID) liefert true/false. Wer "sicher" sagen will, braucht ausdrücklich false.
function Compat.questRepeatable(questID)
  if not num(questID) then
    return nil
  end
  local ok, value = try("C_QuestLog.IsRepeatableQuest", questID)
  if ok and not isSecret(value) and type(value) == "boolean" then
    return value
  end
  return nil
end

-- Ist der Gegenstand "Einzigartig anlegbar" (oder einzigartig)? (0.11.1) true/false oder nil = unbekannt.
-- Annahme, im Spiel prüfen: C_Item.GetItemUniquenessByID(itemID) liefert als erstes "isUnique" (true/false).
function Compat.itemUnique(itemID)
  if not num(itemID) then
    return nil
  end
  local ok, value = try("C_Item.GetItemUniquenessByID", itemID)
  if ok and not isSecret(value) and type(value) == "boolean" then
    return value
  end
  return nil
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

-- Das offene Fenster eines Questgebers (0.28.0, Ruf-Rechner): { questID (kann fehlen), title (kann fehlen), items = { { id, count, name } }, currencies (kann fehlen) }.
-- items sind die verlangten Gegenstände ("Abgabe"). nil, wenn das Spiel die Funktionen nicht hat. Nur für den Aufrufer außerhalb des Kampfs.
-- currencies (0.30.0): Zahl der Währungen, die das Fenster zeigt. Annahme, im Spiel prüfen: GetNumQuestCurrencies() zählt sie wie in Retail. Sind die
-- Marken in Forever eine Währung statt ein Gegenstand, bleibt items leer und diese Zahl steht über 0 (nur für die Diagnose, GoalHub rechnet keine Währungen).
-- Annahme, im Spiel prüfen: GetQuestID() und GetTitleText() liefern die Nummer und den Titel der Quest im Fenster; GetNumQuestItems() zählt die
-- verlangten Gegenstände nur im Fenster "Quest in Arbeit" (QUEST_PROGRESS); GetQuestItemInfo("required", i) liefert Name, Symbol, Anzahl,
-- Qualität, benutzbar und (wie in Retail) die Gegenstandsnummer an sechster Stelle, sonst liefert GetQuestItemLink("required", i) den Link.
function Compat.questWindow()
  local okN, count = try("GetNumQuestItems")
  local okT, title = try("GetTitleText")
  local okI, questID = try("GetQuestID")
  if okN == nil and okT == nil and okI == nil then
    return nil
  end
  local out = { items = {} }
  questID = okI and num(questID) or nil
  out.questID = (questID and questID > 0) and questID or nil
  title = okT and str(title) or nil
  out.title = (title and title ~= "") and title or nil
  count = okN and num(count) or 0
  local okC, currencies = try("GetNumQuestCurrencies")
  out.currencies = okC and num(currencies) or nil
  for index = 1, math.min(count, 6) do
    local r = pack(try("GetQuestItemInfo", "required", index))
    if r[1] then
      local name, amount, id = str(r[2]), num(r[4]), num(r[7])
      if not id then
        local okLink, link = try("GetQuestItemLink", "required", index)
        id = okLink and idFromLink(link) or nil
      end
      if id and amount and amount > 0 then
        out.items[#out.items + 1] = { id = id, count = amount, name = name }
      end
    end
  end
  return out
end

-- Hat der Charakter diese Quest gerade im Log? (0.8.1 nach Prüfung, Live-Frage vor jedem "nicht mehr im Log") true/false oder nil = unbekannt
-- (keine Schnittstelle, Fehler, geheimer Wert, Kampf). Annahme, im Spiel prüfen: C_QuestLog.IsOnQuest(questID) liefert true/false; sonst
-- C_QuestLog.GetLogIndexForQuestID bzw. GetQuestLogIndexByID: eine Zahl über 0 heißt "im Log", 0 oder nil heißt "nicht im Log".
function Compat.onQuest(questID)
  if not num(questID) then
    return nil
  end
  if type(ns.inCombat) == "function" and ns.inCombat() then
    return nil
  end
  local ok, value = try("C_QuestLog.IsOnQuest", questID)
  if ok and not isSecret(value) and type(value) == "boolean" then
    return value
  end
  local kind, index = tryBoth("C_QuestLog.GetLogIndexForQuestID", "GetQuestLogIndexByID", questID)
  if not kind or isSecret(index) then
    return nil
  end
  if index == nil then
    return false
  end
  if type(index) == "number" then
    return index > 0
  end
  return nil
end

-- Lässt das Spiel eine Quest verfolgen (nur wenn sie im Quest-Log steht). Alles geschützt.
-- Annahme, im Spiel prüfen: C_SuperTrack.SetSuperTrackedQuestID, sonst C_QuestLog.AddQuestWatch, sonst AddQuestWatch.
-- Liefert "super", "watch" oder nil (nicht im Log, keine Funktion, Fehler).
function Compat.trackQuest(questID)
  if not num(questID) then
    return nil
  end
  local kind, index = tryBoth("C_QuestLog.GetLogIndexForQuestID", "GetQuestLogIndexByID", questID)
  index = kind and num(index) or nil
  if not index or index <= 0 then
    return nil
  end
  if try("C_SuperTrack.SetSuperTrackedQuestID", questID) then
    return "super"
  end
  if try("C_QuestLog.AddQuestWatch", questID) or try("AddQuestWatch", index) then
    return "watch"
  end
  return nil
end

-- Gilde, Gruppe, Freunde (0.17.0, soziale Ziele). Annahme, im Spiel prüfen: IsInGuild, IsInGroup und C_FriendList.GetNumFriends gibt es und liefern
-- Wahrheitswert beziehungsweise Zahl. Geheime oder fehlende Werte ergeben nil. Nie im Kampf aufrufen.
function Compat.inGuild()
  local ok, value = try("IsInGuild")
  if not ok then
    return nil
  end
  return flag(value)
end

function Compat.inGroup()
  local ok, value = try("IsInGroup")
  if not ok then
    return nil
  end
  return flag(value)
end

function Compat.friendCount()
  local ok, value = try("C_FriendList.GetNumFriends")
  value = ok and num(value) or nil
  if not value or value < 0 then
    return nil
  end
  return math.floor(value)
end

-- Kartenpunkt (0.17.0, Auf der Karte zeigen). Alles Annahme, im Spiel prüfen: Forever hat dieselben Funktionen wie Retail
-- (C_Map.SetUserWaypoint, C_Map.GetUserWaypoint, C_Map.ClearUserWaypoint, C_Map.CanSetUserWaypointOnMap, UiMapPoint.CreateFromCoordinates,
-- C_SuperTrack.SetSuperTrackedUserWaypoint, C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition, C_QuestLog.GetNextWaypoint).
-- Fehlt eine, gibt es keinen Kartenpunkt (nil oder false), nie einen Fehler. Karten-Nummern und Koordinaten sind Zahlen von 0 bis 1.

-- Kann das Spiel einen Kartenpunkt setzen?
function Compat.waypointSupported()
  return Compat.has("C_Map.SetUserWaypoint") and Compat.has("UiMapPoint.CreateFromCoordinates")
end

-- Darf auf dieser Karte ein Punkt gesetzt werden? Fehlt die Frage-Funktion, gilt "ja"; ist die Antwort geheim oder unklar, gilt "nein".
function Compat.canWaypointOnMap(mapID)
  local ok, result = try("C_Map.CanSetUserWaypointOnMap", mapID)
  if ok == nil then
    return true
  end
  if not ok then
    return false
  end
  return flag(result) == true
end

-- Setzt den Kartenpunkt des Spiels und lässt ihn verfolgen. Liefert true oder false und den Grund ("args", "api", "map").
function Compat.setUserWaypoint(mapID, x, y)
  mapID, x, y = num(mapID), num(x), num(y)
  if not (mapID and x and y) or x < 0 or x > 1 or y < 0 or y > 1 then
    return false, "args"
  end
  if not Compat.waypointSupported() then
    return false, "api"
  end
  if not Compat.canWaypointOnMap(mapID) then
    return false, "map"
  end
  local made, point = try("UiMapPoint.CreateFromCoordinates", mapID, x, y)
  if not made or type(point) ~= "table" then
    return false, "api"
  end
  if not try("C_Map.SetUserWaypoint", point) then
    return false, "api"
  end
  try("C_SuperTrack.SetSuperTrackedUserWaypoint", true)
  return true
end

-- Der Kartenpunkt, der gerade gesetzt ist: Karte, x, y (oder nil, wenn keiner da ist oder das Spiel ihn nicht nennt)
function Compat.getUserWaypoint()
  local ok, point = try("C_Map.GetUserWaypoint")
  if not ok or type(point) ~= "table" then
    return nil
  end
  local map = num(point.uiMapID)
  local pos = point.position
  if not map or type(pos) ~= "table" then
    return nil
  end
  local x, y = num(pos.x), num(pos.y)
  if not (x and y) then
    local got, a, b = pcall(pos.GetXY, pos)
    if got then
      x, y = num(a), num(b)
    end
  end
  if not (x and y) then
    return nil
  end
  return map, x, y
end

-- Entfernt den Kartenpunkt des Spiels (egal, von wem er stammt: das prüft der Aufrufer). Liefert true, wenn das Spiel es getan hat.
function Compat.clearUserWaypoint()
  if not try("C_Map.ClearUserWaypoint") then
    return false
  end
  try("C_SuperTrack.SetSuperTrackedUserWaypoint", false)
  return true
end

-- Die Karte, auf der der Spieler steht (Nummer) oder nil. Nie im Kampf aufrufen.
function Compat.bestMap()
  local ok, map = try("C_Map.GetBestMapForUnit", "player")
  return ok and num(map) or nil
end

-- Name und übergeordnete Karte. Annahme, im Spiel prüfen: C_Map.GetMapInfo(karte) liefert { name, parentMapID }.
function Compat.mapInfo(map)
  local ok, info = try("C_Map.GetMapInfo", map)
  if not ok or type(info) ~= "table" then
    return nil
  end
  local name, parent = str(info.name), num(info.parentMapID)
  if name == "" then
    name = nil
  end
  if parent == 0 then
    parent = nil
  end
  return name, parent
end

-- Breite und Höhe der Karte in Yard oder nil. Annahme, im Spiel prüfen: C_Map.GetMapWorldSize(karte) liefert beide Zahlen.
function Compat.mapWorldSize(map)
  local ok, width, height = try("C_Map.GetMapWorldSize", map)
  if not ok then
    return nil
  end
  width, height = num(width), num(height)
  if not (width and height) or width <= 0 or height <= 0 then
    return nil
  end
  return width, height
end

-- Position des Spielers auf dieser Karte (x, y von 0 bis 1) oder nil. Nie im Kampf aufrufen.
function Compat.mapPositionOn(map)
  local got, pos = try("C_Map.GetPlayerMapPosition", map, "player")
  if not got or type(pos) ~= "table" then
    return nil
  end
  local x, y = num(pos.x), num(pos.y)
  if not (x and y) then
    local read, a, b = pcall(pos.GetXY, pos)
    if read then
      x, y = num(a), num(b)
    end
  end
  if not (x and y) or (x == 0 and y == 0) then
    return nil
  end
  return x, y
end

-- Wo steht der Spieler? Karte, x, y oder nil (in Instanzen und bei geheimen oder fehlenden Werten liefert das Spiel nichts). Nie im Kampf aufrufen.
function Compat.playerMapPosition()
  local map = Compat.bestMap()
  if not map then
    return nil
  end
  local x, y = Compat.mapPositionOn(map)
  if not x then
    return nil
  end
  return map, x, y
end

-- Der Ort, den das Spiel für den nächsten Schritt einer Quest nennt: Karte, x, y oder nil.
-- Annahme, im Spiel prüfen: C_QuestLog.GetNextWaypoint(questID) liefert (Karte, x, y) für Quests im Log.
function Compat.questWaypoint(questID)
  if not num(questID) then
    return nil
  end
  local ok, map, x, y = try("C_QuestLog.GetNextWaypoint", questID)
  if not ok then
    return nil
  end
  map, x, y = num(map), num(x), num(y)
  if not (map and x and y) then
    return nil
  end
  return map, x, y
end

-- Name der Zone (in einer Instanz: der Name der Instanz) oder nil. Annahme, im Spiel prüfen: GetRealZoneText liefert den Namen als Text.
function Compat.zoneName()
  local ok, name = try("GetRealZoneText")
  name = ok and str(name) or nil
  if name == "" then
    return nil
  end
  return name
end

-- Die Sprache des Spiels ("deDE", "enUS" ...) oder nil
function Compat.locale()
  local ok, value = try("GetLocale")
  value = ok and str(value) or nil
  return (value ~= "" and value) or nil
end

-- Die Quellen des offenen Beutefensters (0.12.2, Gegnertypen): Liste von GUID-Texten ("Creature-...", "GameObject-...") ohne Doppelte, oder nil,
-- wenn es keine gibt oder irgendein Wert geheim oder unlesbar ist (dann wird die ganze Probe verworfen, nie geraten).
-- Annahme, im Spiel prüfen: GetLootSourceInfo(platz) liefert Paare (GUID, Menge, GUID, Menge ...) und GetNumLootItems() die Zahl der Plätze.
function Compat.lootSources()
  local okCount, count = try("GetNumLootItems")
  if not okCount then
    return nil
  end
  count = num(count)
  if not count or count < 1 then
    return nil
  end
  local out, seen = {}, {}
  for slot = 1, math.min(count, 60) do
    local r = pack(try("GetLootSourceInfo", slot))
    if r[1] ~= true then
      return nil
    end
    for i = 2, r.n, 2 do
      local guid = str(r[i])
      if not guid then
        return nil -- geheim oder kein Text
      end
      if guid ~= "" and not seen[guid] then
        seen[guid] = true
        out[#out + 1] = guid
      end
    end
  end
  if #out == 0 then
    return nil
  end
  return out
end

-- GUID, Gegnertyp und Name einer Einheit ("target", "mouseover"); jeder Teil nil, wenn er fehlt oder geheim ist.
-- Annahme, im Spiel prüfen: UnitCreatureType(einheit) liefert den Typ in der Sprache des Spiels (z. B. "Humanoid") und kennt die Einheit
-- auch dann noch, wenn sie eine Leiche ist, die man gerade plündert.
function Compat.unitCreature(unit)
  local okGuid, guid = try("UnitGUID", unit)
  guid = okGuid and str(guid) or nil
  if not guid or guid == "" then
    return nil
  end
  local okType, ctype = try("UnitCreatureType", unit)
  local okName, name = try("UnitName", unit)
  ctype = okType and str(ctype) or nil
  name = okName and str(name) or nil
  return guid, (ctype ~= "" and ctype or nil), (name ~= "" and name or nil)
end

-- Ist der Spieler in einer Instanz? Liefert true/false und die Art ("party", "raid", "pvp", "arena", "scenario", "none") oder nil, wenn
-- das Spiel es nicht sagt. Annahme, im Spiel prüfen: IsInInstance() liefert (inInstance, instanceType) wie in Retail.
function Compat.inInstance()
  local ok, inside, kind = try("IsInInstance")
  if not ok then
    return nil
  end
  inside = flag(inside)
  if inside == nil then
    return nil
  end
  return inside, str(kind)
end

-- Name des Teilgebiets (0.16.0, Farmplätze) oder nil, wenn es keins gibt (leerer Text) oder das Spiel ihn nicht nennt.
-- Annahme, im Spiel prüfen: GetSubZoneText() liefert den Namen des Teilgebiets als Text, in Städten und Instanzen oft leer.
function Compat.subZoneName()
  local ok, name = try("GetSubZoneText")
  name = ok and str(name) or nil
  if name == "" then
    return nil
  end
  return name
end

-- Ein Wert, der "ja" heißt: nicht geheim, nicht nil, nicht false, nicht 0. Liefert true/false, bei geheimem Wert nil ("unbekannt").
local function present(v)
  if isSecret(v) then
    return nil
  end
  return v ~= nil and v ~= false and v ~= 0
end

-- Ein Ja/Nein-Wert aus einer Spielfunktion: true/false, oder nil, wenn es die Funktion nicht gibt, sie scheitert oder der Wert geheim ist
local function readPresent(path, ...)
  local ok, value = try(path, ...)
  if not ok then
    return nil
  end
  return present(value)
end

-- Ist die Einheit ein Spieler, der nicht ich selbst und nicht in meiner Gruppe ist? (0.16.0, Konkurrenz)
-- Liefert true/false und die GUID (flüchtig, nur für den Doppelt-Test der Probe, wird nie gespeichert); bei fehlender Schnittstelle oder
-- geheimem Wert nil. Annahme, im Spiel prüfen: UnitIsPlayer, UnitIsUnit, UnitInParty und UnitInRaid antworten für Einheiten aus
-- Namensplaketten, Ziel und Maus (auch UnitInRaid mit einer Zahl, auch 0, wenn sie im Schlachtzug sind).
local function strangerPlayer(unit)
  local exists = readPresent("UnitExists", unit)
  if exists == nil then
    return nil
  end
  if not exists then
    return false
  end
  local isPlayer = readPresent("UnitIsPlayer", unit)
  if isPlayer == nil then
    return nil
  end
  if not isPlayer then
    return false
  end
  local isSelf = readPresent("UnitIsUnit", unit, "player")
  if isSelf == nil then
    return nil
  end
  if isSelf then
    return false
  end
  local inParty = readPresent("UnitInParty", unit)
  local okRaid, raidIndex = try("UnitInRaid", unit) -- die Nummer im Schlachtzug (kann 0 sein) oder nil
  if inParty == nil or not okRaid or isSecret(raidIndex) then
    return nil
  end
  local inRaid = raidIndex ~= nil and raidIndex ~= false
  if inParty or inRaid then
    return false
  end
  local okGuid, guid = try("UnitGUID", unit)
  guid = okGuid and str(guid) or nil
  return true, guid
end

-- Wie viele fremde Spieler sind in der Nähe? (0.16.0, Konkurrenz am Farmplatz.) Zählt Spieler auf sichtbaren Namensplaketten plus Ziel und
-- Maus-Einheit (je GUID höchstens einmal), ohne mich und ohne meine Gruppe. Liefert die Zahl, oder nil ("unbekannt"), wenn die Schnittstelle
-- fehlt, ein Wert geheim ist oder die Plaketten fremder Spieler ausgeschaltet sind. Namen und GUIDs werden nie gemerkt, nur die Zahl.
-- Annahme, im Spiel prüfen: C_NamePlate.GetNamePlates() liefert Rahmen mit namePlateUnitToken; feindliche Spieler haben standardmäßig eine
-- Plakette, befreundete nur, wenn der Spieler sie eingeschaltet hat (CVar nameplateShowFriends): ohne sie sieht die Probe nur Feinde, Ziel und Maus.
function Compat.nearbyStrangers()
  local okPlates, plates = try("C_NamePlate.GetNamePlates")
  if not okPlates or type(plates) ~= "table" or isSecret(plates) then
    return nil
  end
  local okCvar, cvar = try("GetCVar", "nameplateShowEnemies")
  if okCvar and not isSecret(cvar) and (cvar == "0" or cvar == 0) then
    return nil -- ohne Plaketten für Feinde sähe die Probe fast nie jemanden: lieber "unbekannt" als "allein"
  end
  local count, seen = 0, {}
  for index, plate in ipairs(plates) do
    if index > 60 then
      break
    end
    local okToken, token = pcall(function()
      return plate.namePlateUnitToken
    end)
    token = okToken and str(token) or nil
    if token and token ~= "" then
      local stranger, guid = strangerPlayer(token)
      if stranger == nil then
        return nil
      end
      if stranger then
        local id = guid or token
        if not seen[id] then
          seen[id] = true
          count = count + 1
        end
      end
    end
  end
  for _, unit in ipairs({ "target", "mouseover" }) do
    local stranger, guid = strangerPlayer(unit)
    if stranger == nil then
      return nil
    end
    if stranger and guid and not seen[guid] then
      seen[guid] = true
      count = count + 1
    end
  end
  return count
end

-- Ist der Gegner (Ziel oder Maus-Einheit) schon von jemand anderem "vergeben" (grau)? (0.16.0) Liefert true/false und die GUID (flüchtig),
-- oder nil, wenn es kein lebender Nicht-Spieler ist oder etwas fehlt oder geheim ist.
-- Annahme, im Spiel prüfen: UnitIsTapDenied(einheit) ist true, wenn jemand anderes den Gegner zuerst angegriffen hat.
function Compat.unitTapped(unit)
  if readPresent("UnitExists", unit) ~= true then
    return nil
  end
  if readPresent("UnitIsPlayer", unit) ~= false then
    return nil
  end
  if readPresent("UnitIsDead", unit) ~= false then
    return nil
  end
  local tapped = readPresent("UnitIsTapDenied", unit)
  if tapped == nil then
    return nil
  end
  local okGuid, guid = try("UnitGUID", unit)
  guid = okGuid and str(guid) or nil
  if not guid or guid == "" then
    return nil
  end
  return tapped, guid
end

-- Freie Plätze in den normalen Taschen (0.16.0, Tipp "Taschen fast voll") oder nil. Zählt nur Taschen ohne Sonderart (Reagenzientasche,
-- Kräuterbeutel ... zählen nicht). Nur Taschen der Art 0 zählen; fehlt die Art und die Tasche meldet freie Plätze, gibt es nil, bei 0 freien Plätzen wird sie übersprungen. Annahme, im Spiel prüfen: GetContainerNumFreeSlots(tasche) liefert freie Plätze und die Taschenart (0 = normal).
function Compat.freeBagSlots()
  local total, available = 0, false
  for _, bag in ipairs(Compat.playerBags()) do
    local kind, free, family = tryBoth("C_Container.GetContainerNumFreeSlots", "GetContainerNumFreeSlots", bag)
    if kind then
      free, family = num(free), num(family)
      if not free then
        return nil -- Platzzahl unbekannt: lieber kein Tipp als ein falscher
      end
      if not family then
        -- Taschenart fehlt: bei 0 freien Plätzen (leerer Taschenplatz, Reagenzienplatz) egal, sonst lieber kein Tipp als ein falscher
        if free > 0 then
          return nil
        end
      else
        available = true
        if family == 0 then
          total = total + free
        end
      end
    end
  end
  return available and total or nil
end

-- Marktpreis eines Gegenstands (Kupfer je Stück), die EINE gemeinsame Stelle (0.10.0). Reihenfolge: der eigene Scan des Auktionshauses
-- (ns.Prices, nicht älter als 7 Tage), dann Auctionator (nur zur Laufzeit gelesen, geschützt). Eigener Preis und Händlerpreis ergänzt
-- ns.Prices.resolve. Liefert Preis, nil, Quelle ("scan" oder "auctionator") und bei "scan" die Angaben { price, qty, seen, ageHours, trend };
-- ohne Preis: nil und den Grund: "absent" (weder Scan noch Auctionator), "error" (Aufruf von Auctionator schlug fehl), "none" (kein Preis bekannt).
function Compat.auctionPrice(id)
  if ns.Prices then
    local entry = ns.Prices.fresh(id)
    if entry then
      return entry.price, nil, "scan", entry
    end
  end
  if not Compat.isAddOnLoaded("Auctionator") then
    return nil, "absent"
  end
  local fn = Compat.rawPath("Auctionator.API.v1.GetAuctionPriceByItemID")
  if type(fn) ~= "function" then
    return nil, "absent"
  end
  local ok, price = pcall(fn, "GoalHub", id)
  if not ok then
    return nil, "error"
  end
  price = num(price)
  if price and price > 0 then
    return price, nil, "auctionator"
  end
  return nil, "none"
end

-- 0.17.2: eine Uhr in Millisekunden für Zeitbudgets (debugprofilestop, öffentliche Funktion des Spiels), damit lange Arbeiten in Scheiben laufen
-- und das Spiel nicht ruckelt. Liefert eine Funktion oder nil (dann gilt nur die Zeilenzahl je Scheibe). Ein unlesbarer Wert zählt als 0.
function Compat.profileClock()
  local fn = resolve("debugprofilestop")
  if type(fn) ~= "function" then
    return nil
  end
  return function()
    local ok, value = pcall(fn)
    return ok and num(value) or 0
  end
end

-- Das Auktionshaus (0.10.0): lesen und Anfragen schicken; seit 0.32.0 auch Einstellen auf den Klick des Spielers (unten). Kaufen und Bieten gibt es nicht. Jeder Aufruf geschützt.
-- Annahme, in Forever prüfen: C_AuctionHouse hat SendBrowseQuery, RequestMoreBrowseResults, HasFullBrowseResults, GetBrowseResults und
-- IsThrottledMessageSystemReady wie in Retail (Warcraft Wiki: API C_AuctionHouse).
Compat.ah = {}

function Compat.ah.available()
  return Compat.has("C_AuctionHouse.SendBrowseQuery") and Compat.has("C_AuctionHouse.RequestMoreBrowseResults")
    and Compat.has("C_AuctionHouse.HasFullBrowseResults") and Compat.has("C_AuctionHouse.GetBrowseResults")
end

-- Darf eine Anfrage raus? Fehlt die Funktion oder ist der Wert unlesbar, gilt: ja (das Spiel lehnt sonst selbst ab)
function Compat.ah.throttleReady()
  local ok, ready = try("C_AuctionHouse.IsThrottledMessageSystemReady")
  if not ok or isSecret(ready) or type(ready) ~= "boolean" then
    return true
  end
  return ready
end

-- Leere Suche über alle Gegenstände. Liefert true, wenn der Aufruf lief.
function Compat.ah.sendBrowseQuery(query)
  local ok = try("C_AuctionHouse.SendBrowseQuery", query)
  return ok == true
end

function Compat.ah.requestMore()
  local ok = try("C_AuctionHouse.RequestMoreBrowseResults")
  return ok == true
end

function Compat.ah.hasFull()
  local ok, full = try("C_AuctionHouse.HasFullBrowseResults")
  return ok and not isSecret(full) and full == true
end

-- Die (kumulative) Ergebnisliste oder nil
function Compat.ah.browseResults()
  local ok, list = try("C_AuctionHouse.GetBrowseResults")
  if not ok or type(list) ~= "table" or isSecret(list) then
    return nil
  end
  return list
end

-- 0.17.2: der Komplettabzug (Schnell-Scan): ein Aufruf, ein Ereignis, dann liest GoalHub die ganze Liste aus dem Speicher des Spiels.
-- Nur öffentliche Schnittstelle (Warcraft Wiki, API C_AuctionHouse); alles Annahme, im Spiel prüfen:
--   C_AuctionHouse.ReplicateItems() fragt die Liste an, das Spiel antwortet mit dem Ereignis REPLICATE_ITEM_LIST_UPDATE (nur etwa alle 15 Minuten);
--   C_AuctionHouse.GetNumReplicateItems() = Zahl der Zeilen; C_AuctionHouse.GetReplicateItemInfo(i) liefert in dieser Reihenfolge: name, texture,
--   count, qualityID, usable, level, levelType, minBid, minIncrement, buyoutPrice, bidAmount, highBidder, bidderFullName, owner, ownerFullName,
--   saleStatus, itemID, hasAllInfo. buyoutPrice gilt dabei für den ganzen Stapel (Preis je Stück = buyoutPrice / count).
-- Was nicht passt (Typ, Wertebereich, geheimer Wert), wird nicht geglaubt: die Zeile zählt als unbrauchbar ("bad") oder wird übersprungen ("secret").
function Compat.ah.canReplicate()
  return Compat.has("C_AuctionHouse.ReplicateItems") and Compat.has("C_AuctionHouse.GetNumReplicateItems")
    and Compat.has("C_AuctionHouse.GetReplicateItemInfo")
end

-- Fordert den Komplettabzug an. Liefert true, wenn der Aufruf lief (das sagt noch nichts darüber, ob das Spiel antwortet).
function Compat.ah.replicate()
  local ok = try("C_AuctionHouse.ReplicateItems")
  return ok == true
end

-- Zahl der Zeilen des Komplettabzugs (ganze Zahl, 0 oder mehr) oder nil
function Compat.ah.numReplicate()
  local ok, n = try("C_AuctionHouse.GetNumReplicateItems")
  if not ok then
    return nil
  end
  n = num(n)
  if n and n >= 0 and n == math.floor(n) and n < 1e9 then
    return n
  end
  return nil
end

local MAX_ID, MAX_COUNT, MAX_COPPER = 1e8, 1e7, 1e13

-- Eine Funktion read(i), die Zeile i liest: liefert kind, itemID, count, buyoutPrice.
-- kind: "ok" (Sofortkaufpreis da), "nobuyout" (kein Sofortkauf: zählt nicht), "secret" (geheimer Wert: übersprungen), "bad" (unbrauchbar).
-- Ohne die Funktion des Spiels: nil. Die Funktion wird einmal aufgelöst (48.000 Zeilen sollen nicht 48.000 Pfadsuchen kosten).
function Compat.ah.replicateReader()
  local fn = resolve("C_AuctionHouse.GetReplicateItemInfo")
  if type(fn) ~= "function" then
    return nil
  end
  return function(i)
    local ok, name, texture, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, id = pcall(fn, i)
    if not ok then
      return "bad"
    end
    if isSecret(count) or isSecret(buyout) or isSecret(id) then
      return "secret"
    end
    -- Aufbau prüfen: Name Text oder leer (noch nicht geladen), Symbol Zahl oder leer, Rest ganze Zahlen im sinnvollen Bereich
    local nameKind, textureKind = type(name), type(texture)
    if (nameKind ~= "string" and nameKind ~= "nil") or (textureKind ~= "number" and textureKind ~= "nil") then
      return "bad"
    end
    if type(id) ~= "number" or id < 1 or id > MAX_ID or id ~= math.floor(id) then
      return "bad"
    end
    if type(count) ~= "number" or count < 1 or count > MAX_COUNT or count ~= math.floor(count) then
      return "bad"
    end
    if type(buyout) ~= "number" or buyout < 0 or buyout > MAX_COPPER or buyout ~= math.floor(buyout) then
      return "bad"
    end
    if buyout == 0 then
      return "nobuyout"
    end
    return "ok", id, count, buyout
  end
end

-- 0.32.0 (Schnell verkaufen): das Einstellen im Auktionshaus. Alles hier ist nur der Zugang zur öffentlichen Schnittstelle des Spiels (Warcraft Wiki,
-- API C_AuctionHouse, ItemLocation); GoalHub ruft ein Einstellen nur aus einem Klick oder Tastendruck auf (Auction/Sell.lua), nie aus einem Zeitgeber.
-- Alle Namen, Rückgaben und Feldnamen sind Annahme, im Spiel prüfen:
--   ItemLocation:CreateFromBagAndSlot(bag, slot); C_AuctionHouse.IsSellItemValid(loc, false), GetItemCommodityStatus(loc) (0 unbekannt, 1 Gegenstand,
--   2 Ware), GetItemKeyFromItem(loc) ({ itemID, itemLevel, itemSuffix, battlePetSpeciesID }), GetAvailablePostCount(loc), MakeItemKey(id),
--   SendSearchQuery(itemKey, sorts, separateOwnerItems) für Waren und SendSellSearchQuery(itemKey, sorts, separateOwnerItems) für Gegenstände,
--   GetNumCommoditySearchResults(itemID), GetCommoditySearchResultInfo(itemID, i) = { quantity, unitPrice, containsOwnerItem, containsAccountItem },
--   GetCommoditySearchResultsQuantity(itemID), GetNumItemSearchResults(itemKey), GetItemSearchResultInfo(itemKey, i) = { quantity, buyoutAmount (kann
--   fehlen), containsOwnerItem, itemLink }, PostCommodity(loc, duration, quantity, unitPrice), PostItem(loc, duration, quantity, bid, buyout) (duration
--   1, 2, 3 = 12, 24, 48 Stunden; beide können "braucht Bestätigung" (needsConfirmation) zurückgeben), ConfirmPostCommodity / ConfirmPostItem mit denselben
--   Werten, CalculateCommodityDeposit(itemID, duration, quantity), CalculateItemDeposit(loc, duration, quantity), SupportsCopperValues().
local SELL_API = {
  "C_AuctionHouse.PostCommodity", "C_AuctionHouse.PostItem", "C_AuctionHouse.GetItemCommodityStatus", "C_AuctionHouse.GetItemKeyFromItem",
  "C_AuctionHouse.SendSearchQuery", "C_AuctionHouse.SendSellSearchQuery", "C_AuctionHouse.GetNumCommoditySearchResults",
  "C_AuctionHouse.GetCommoditySearchResultInfo", "C_AuctionHouse.GetNumItemSearchResults", "C_AuctionHouse.GetItemSearchResultInfo",
  "C_AuctionHouse.GetAvailablePostCount", "C_AuctionHouse.IsSellItemValid", "C_AuctionHouse.ConfirmPostCommodity", "C_AuctionHouse.ConfirmPostItem",
  "C_AuctionHouse.SupportsCopperValues", "ItemLocation.CreateFromBagAndSlot",
}
Compat.ah.sellApiList = SELL_API

-- Welche Funktionen fehlen? Liefert die Liste der fehlenden Pfade (leer: alles da)
function Compat.ah.sellMissing()
  local missing = {}
  for _, path in ipairs(SELL_API) do
    if not Compat.has(path) then
      missing[#missing + 1] = path
    end
  end
  return missing
end

-- Genügt die Schnittstelle zum Einstellen? (Pflicht: Anlegen des Ortes, Status, Suche, Einstellen; die Bestätigungs-Aufrufe und der Gebühr-Rechner sind
-- nur nötig, wenn das Spiel sie braucht, und fehlende Hilfswerte machen den Knopf nicht aus.)
function Compat.ah.sellAvailable()
  for _, path in ipairs({ "ItemLocation.CreateFromBagAndSlot", "C_AuctionHouse.PostCommodity", "C_AuctionHouse.PostItem",
    "C_AuctionHouse.GetItemCommodityStatus", "C_AuctionHouse.SendSearchQuery", "C_AuctionHouse.GetNumCommoditySearchResults",
    "C_AuctionHouse.GetCommoditySearchResultInfo" }) do
    if not Compat.has(path) then
      return false
    end
  end
  return true
end

-- Nimmt das Spiel Kupferbeträge an? true oder false; fehlt die Funktion oder ist der Wert unklar: false (dann gilt immer ganzes Silber, weil das Spiel
-- Kupferbeträge sonst still ablehnt)
function Compat.ah.supportsCopper()
  local ok, value = try("C_AuctionHouse.SupportsCopperValues")
  return ok and not isSecret(value) and value == true
end

-- Der Ort eines Gegenstands in den Taschen (ItemLocation) oder nil
function Compat.ah.itemLocation(bag, slot)
  local root = resolve("ItemLocation")
  local make = type(root) == "table" and root.CreateFromBagAndSlot or nil
  if type(make) ~= "function" then
    return nil
  end
  local ok, loc = pcall(make, root, bag, slot)
  if ok and type(loc) == "table" and not isSecret(loc) then
    return loc
  end
  return nil
end

-- Kann dieser Gegenstand im Auktionshaus verkauft werden? true/false, nil = unbekannt
function Compat.ah.sellValid(loc)
  local ok, valid = try("C_AuctionHouse.IsSellItemValid", loc, false)
  if not ok or isSecret(valid) or type(valid) ~= "boolean" then
    return nil
  end
  return valid
end

-- 0 unbekannt, 1 Gegenstand, 2 Ware (Commodity); nil, wenn die Funktion fehlt oder der Wert unbrauchbar ist
function Compat.ah.commodityStatus(loc)
  local ok, status = try("C_AuctionHouse.GetItemCommodityStatus", loc)
  status = ok and num(status) or nil
  if status == 0 or status == 1 or status == 2 then
    return status
  end
  return nil
end

local function cleanKey(key)
  if type(key) ~= "table" or isSecret(key) then
    return nil
  end
  local id = num(key.itemID)
  if not id or id < 1 then
    return nil
  end
  return { itemID = id, itemLevel = num(key.itemLevel) or 0, itemSuffix = num(key.itemSuffix) or 0, battlePetSpeciesID = num(key.battlePetSpeciesID) or 0, raw = key }
end

-- Der ItemKey eines Gegenstands im Beutel (Nummer, Stufe, Zusatz, Haustier): { itemID, itemLevel, itemSuffix, battlePetSpeciesID, raw } oder nil
function Compat.ah.itemKeyOf(loc)
  local ok, key = try("C_AuctionHouse.GetItemKeyFromItem", loc)
  if not ok then
    return nil
  end
  return cleanKey(key)
end

-- Ein ItemKey nur aus der Nummer (MakeItemKey); fehlt die Funktion, baut GoalHub die Tabelle selbst
function Compat.ah.makeKey(id)
  local ok, key = try("C_AuctionHouse.MakeItemKey", id)
  local clean = ok and cleanKey(key) or nil
  if clean then
    return clean
  end
  return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0, raw = { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 } }
end

Compat.ah.cleanKey = cleanKey

function Compat.ah.sameKey(a, b)
  return type(a) == "table" and type(b) == "table" and a.itemID == b.itemID and (a.itemLevel or 0) == (b.itemLevel or 0)
    and (a.itemSuffix or 0) == (b.itemSuffix or 0) and (a.battlePetSpeciesID or 0) == (b.battlePetSpeciesID or 0)
end

-- Wie viele Stück dieses Gegenstands kann man mit diesem Ort einstellen? (Waren: alle Stapel zusammen); nil = unbekannt
function Compat.ah.postCount(loc)
  local ok, n = try("C_AuctionHouse.GetAvailablePostCount", loc)
  n = ok and num(n) or nil
  if n and n >= 0 and n == math.floor(n) then
    return n
  end
  return nil
end

-- Schickt die Suche nach den Angeboten (sortiert nach Preis, aufsteigend). kind: "commodity" oder "item"; gear: Waffe oder Rüstung. true, wenn der Aufruf lief.
-- Warcraft Wiki: SendSellSearchQuery sucht nur Varianten von Ausrüstung, und Stufe und Zusatz im Schlüssel müssen 0 sein (key kommt dann aus makeKey).
function Compat.ah.sendSearch(kind, key, gear)
  local order = num(resolve("Enum.AuctionHouseSortOrder.Price")) or 0
  local sorts = { { sortOrder = order, reverseSort = false } }
  local ok
  if kind == "commodity" or not gear or not Compat.has("C_AuctionHouse.SendSellSearchQuery") then
    ok = try("C_AuctionHouse.SendSearchQuery", key.raw or key, sorts, false)
  else
    ok = try("C_AuctionHouse.SendSellSearchQuery", key.raw or key, sorts, false)
  end
  return ok == true
end

-- Die Angebote einer Ware, billigstes zuerst: { { qty, price, own }, ... }, dazu die Gesamtmenge (nil, wenn das Spiel sie nicht nennt). Höchstens
-- maxRows Zeilen. nil, wenn das Spiel nichts lesbar liefert.
function Compat.ah.commodityOffers(itemID, maxRows)
  local ok, n = try("C_AuctionHouse.GetNumCommoditySearchResults", itemID)
  n = ok and num(n) or nil
  if not n or n < 0 then
    return nil
  end
  local offers = {}
  for i = 1, math.min(n, maxRows or 300) do
    local okRow, row = try("C_AuctionHouse.GetCommoditySearchResultInfo", itemID, i)
    if not okRow or type(row) ~= "table" or isSecret(row) then
      return nil
    end
    local qty, price = num(row.quantity), num(row.unitPrice)
    if not qty or not price or qty < 1 or price < 1 then
      return nil
    end
    offers[#offers + 1] = { qty = qty, price = price, own = flag(row.containsOwnerItem) == true }
  end
  local okTotal, total = try("C_AuctionHouse.GetCommoditySearchResultsQuantity", itemID)
  total = okTotal and num(total) or nil
  return offers, (total and total >= 0) and total or nil, n
end

-- Die Angebote eines Gegenstands (mit Sofortkauf), billigstes zuerst: { { qty, price, own }, ... }. Angebote ohne Sofortkauf zählen nicht.
-- variant: nur Zeilen genau dieser Variante (Stufe, Zusatz) zählen; nennt eine Zeile ihre Variante nicht, ist die Antwort unlesbar (nil), statt einen fremden Preis zu nehmen.
function Compat.ah.itemOffers(key, maxRows, variant)
  local ok, n = try("C_AuctionHouse.GetNumItemSearchResults", key.raw or key)
  n = ok and num(n) or nil
  if not n or n < 0 then
    return nil
  end
  local offers = {}
  for i = 1, math.min(n, maxRows or 300) do
    local okRow, row = try("C_AuctionHouse.GetItemSearchResultInfo", key.raw or key, i)
    if not okRow or type(row) ~= "table" or isSecret(row) then
      return nil
    end
    local qty, price = num(row.quantity) or 1, num(row.buyoutAmount)
    local fits = true
    if variant then
      local rowKey = cleanKey(row.itemKey)
      if not rowKey then
        return nil
      end
      fits = Compat.ah.sameKey(rowKey, variant)
    end
    if fits and price and price > 0 and qty >= 1 then
      offers[#offers + 1] = { qty = qty, price = price, own = flag(row.containsOwnerItem) == true }
    end
  end
  return offers, nil, n
end

-- Einstellen. Liefert ok (der Aufruf lief) und needsConfirmation (das Spiel will eine Bestätigung). Nur aus einem Klick oder Tastendruck rufen.
-- Gegenstände: PostItem(loc, duration, quantity, nil, buyout je Stück)
function Compat.ah.post(kind, loc, duration, quantity, price)
  local ok, confirm
  if kind == "commodity" then
    ok, confirm = try("C_AuctionHouse.PostCommodity", loc, duration, quantity, price)
  else
    ok, confirm = try("C_AuctionHouse.PostItem", loc, duration, quantity, nil, price)
  end
  if ok ~= true then
    return false, false
  end
  return true, (not isSecret(confirm)) and confirm == true
end

-- Die Bestätigung, wenn das Spiel danach gefragt hat: mit denselben Werten
function Compat.ah.confirmPost(kind, loc, duration, quantity, price)
  local ok
  if kind == "commodity" then
    ok = try("C_AuctionHouse.ConfirmPostCommodity", loc, duration, quantity, price)
  else
    ok = try("C_AuctionHouse.ConfirmPostItem", loc, duration, quantity, nil, price)
  end
  return ok == true
end

-- Die Einstellgebühr (Kupfer) oder nil, wenn sie sich nicht lesen lässt
function Compat.ah.deposit(kind, loc, itemID, duration, quantity)
  local ok, value
  if kind == "commodity" then
    ok, value = try("C_AuctionHouse.CalculateCommodityDeposit", itemID, duration, quantity)
  else
    ok, value = try("C_AuctionHouse.CalculateItemDeposit", loc, duration, quantity)
  end
  value = ok and num(value) or nil
  if value and value >= 0 and value < 1e12 then
    return value
  end
  return nil
end

---------------------------------------------------------------------------
-- Berufe und Ruf
---------------------------------------------------------------------------

-- Liest eine Fertigkeits-Zeile, egal ob das Spiel eine Tabelle oder Einzelwerte liefert.
-- Liefert name, isHeader, rank, maxRank, skillLineID (nil, wenn das Spiel keine Nummer liefert).
local function skillLineFields(a, ...)
  if type(a) == "table" then
    if isSecret(a) then
      return nil
    end
    local header = flag(a.isHeader)
    -- 5. Wert: die Nummer der Fertigkeit (Annahme, im Spiel prüfen: Feld skillLineID), sprachunabhängig
    return str(a.skillLineName or a.name), header,
      num(a.skillLineRank or a.skillRank or a.rank), num(a.skillLineMaxRank or a.skillMaxRank or a.maxRank), num(a.skillLineID)
  end
  -- Einzelwerte: Name, Kopfzeile, aufgeklappt, Rang, Zusatzpunkte, Modifikator, Höchstrang
  local isHeader, expanded, rank, temp, modifier, maxRank = ...
  return str(a), flag(isHeader), num(rank), num(maxRank), nil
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
  local inSecondary = false -- Sekundäre Fertigkeiten (Angeln, Kochen ...) sind keine Hauptberufe
  for i = 1, n do
    local r = pack(try(infoPath, i))
    if r[1] then
      local name, isHeader, rank, maxRank, lineId = skillLineFields(unpack(r, 2, r.n))
      -- Ist unklar, ob es eine Kopfzeile ist (geheimer Wert), lassen wir die Zeile aus
      if name and isHeader ~= nil then
        if isHeader then
          if hasHeaderNames then
            inProfessions = (name == TRADE_SKILLS or name == SECONDARY_SKILLS)
            inSecondary = (type(SECONDARY_SKILLS) == "string" and name == SECONDARY_SKILLS)
          end
        elseif inProfessions then
          out[#out + 1] = { name = name, rank = rank or 0, maxRank = maxRank or 0, secondary = inSecondary or nil, id = lineId }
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
          -- Annahme, im Spiel prüfen: GetProfessions liefert Beruf 1, Beruf 2, Archäologie, Angeln, Kochen, (Erste Hilfe);
          -- ab der dritten Stelle sind es sekundäre Fertigkeiten, wie unter der Kopfzeile "Sekundäre Fertigkeiten"
          -- Annahme, im Spiel prüfen: der 7. Rückgabewert von GetProfessionInfo ist die Nummer der Fertigkeit (skillLine; hier info[8], weil info[1] das Ergebnis von pcall ist)
          out[#out + 1] = { name = name, rank = num(info[4]) or 0, maxRank = num(info[5]) or 0, secondary = (i - 1 >= 3) or nil, id = num(info[8]) }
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

-- Eine Fraktion einzeln nach ihrer Nummer fragen (0.11.3). So kommen auch Fraktionen aus zugeklappten Abschnitten des Ruffensters
-- in den Bestand. Liefert { name, factionID, standing [, value, min, max] } oder nil, wenn Name oder Stufe nicht lesbar sind.
-- Annahme, im Spiel prüfen: neu C_Reputation.GetFactionDataByID(id) (Tabelle mit denselben Feldern wie GetFactionDataByIndex),
-- alt GetFactionInfoByID(id) (gleiche Rückgabereihenfolge wie GetFactionInfo). Ob das Spiel für nie getroffene Fraktionen
-- überhaupt etwas liefert (und welche Stufe), ist ungeprüft.
local function readFactionByID(id)
  local function entryOf(name, standing, value, low, high)
    if not name or not standing then
      return nil
    end
    local entry = { name = name, factionID = id, standing = standing }
    if value and low and high and high > low then
      entry.value, entry.min, entry.max = value, low, high
    end
    return entry
  end
  local ok, data = try("C_Reputation.GetFactionDataByID", id)
  -- Kopfzeile: nur aufnehmen, wenn das Feld lesbar ist und "keine Kopfzeile" sagt (flag liefert nil nur für geheime Werte)
  if ok and type(data) == "table" and not isSecret(data) and flag(data.isHeader) == false then
    local entry = entryOf(str(data.name), num(data.reaction or data.standingID), num(data.currentStanding),
      num(data.currentReactionThreshold), num(data.nextReactionThreshold))
    if entry then
      return entry
    end
  end
  local r = pack(try("GetFactionInfoByID", id))
  if r[1] and flag(r[10]) == false then
    -- Reihenfolge: Name, Beschreibung, Stand, min, max, Wert, ...
    return entryOf(str(r[2]), num(r[4]), num(r[7]), num(r[5]), num(r[6]))
  end
  return nil
end

-- Rufwerte: Liste { name, factionID, standing, value, min, max }. nil, wenn es keinen Weg gibt.
-- value, min, max (Fortschritt innerhalb der Stufe) stehen nur da, wenn das Spiel sie lesbar liefert.
-- Im Kampf liest der Aufrufer (Snapshot) nichts; diese Funktion selbst prüft das nicht.
function Compat.reputations()
  local kind, n = tryBoth("C_Reputation.GetNumFactions", "GetNumFactions")
  n = kind and num(n) or nil
  if not n then
    return nil
  end
  local out = {}
  for i = 1, n do
    local name, factionID, standing, isHeader, hasRep, value, low, high
    if kind == "modern" then
      local ok, data = try("C_Reputation.GetFactionDataByIndex", i)
      if ok and type(data) == "table" and not isSecret(data) then
        name, factionID, standing = str(data.name), num(data.factionID), num(data.reaction or data.standingID)
        isHeader, hasRep = flag(data.isHeader), flag(data.isHeaderWithRep)
        -- Annahme, im Spiel prüfen: Felder currentStanding, currentReactionThreshold, nextReactionThreshold
        value, low, high = num(data.currentStanding), num(data.currentReactionThreshold), num(data.nextReactionThreshold)
      end
    else
      local r = pack(try("GetFactionInfo", i))
      if r[1] then
        -- Reihenfolge: Name, Beschreibung, Stand, min, max, Wert, Krieg, umschaltbar, Kopfzeile, zugeklappt, hatRuf, ..., factionID
        name, standing = str(r[2]), num(r[4])
        isHeader, hasRep = flag(r[10]), flag(r[12])
        factionID = num(r[15])
        low, high, value = num(r[5]), num(r[6]), num(r[7]) -- min, max, Wert
      end
    end
    -- Annahme, im Spiel prüfen: zugeklappte Kopfzeilen verstecken ihre Fraktionen, das ändern wir nicht
    if name and isHeader ~= nil and (not isHeader or hasRep) then
      local entry = { name = name, factionID = factionID, standing = standing }
      if value and low and high and high > low then
        entry.value, entry.min, entry.max = value, low, high
      end
      out[#out + 1] = entry
    end
  end
  -- 0.11.3: Fraktionen des Katalogs (Data/Factions.lua), die das Ruffenster gerade nicht auflistet, einzeln nachfragen.
  -- Ohne den Katalog läuft alles wie vorher. Kopfzeilen werden dabei nicht auf- oder zugeklappt.
  local catalog = ns.Factions
  if type(catalog) == "table" and type(catalog.list) == "table" then
    local have = {}
    for _, entry in ipairs(out) do
      if entry.factionID then
        have[entry.factionID] = true
      end
    end
    -- Nur Fraktionen der eigenen Seite (oder beider Seiten) fragen; ist die Seite unbekannt, kommen alle
    local okSide, side = try("UnitFactionGroup", "player")
    side = okSide and str(side) or nil
    if side ~= "Alliance" and side ~= "Horde" then
      side = nil
    end
    for _, faction in ipairs(catalog.list) do
      if not have[faction.id] and (faction.side == nil or side == nil or faction.side == side) then
        local entry = readFactionByID(faction.id)
        if entry then
          out[#out + 1] = entry
        end
      end
    end
  end
  return out
end

-- Eine Fraktion nach ihrer Nummer (0.27.0, Schlachtfeld-Ruf): erst einzeln gefragt, sonst in der Liste des Ruffensters gesucht.
-- Liefert { name, factionID, standing [, value, min, max] } oder nil. value/min/max sind im Spiel absolut über alle Stufen
-- (Neutral beginnt bei 0, das Ende von Neutral liegt bei 3000). Liest nichts im Kampf: das ist Sache des Aufrufers.
function Compat.faction(id)
  if type(id) ~= "number" then
    return nil
  end
  local entry = readFactionByID(id)
  if entry then
    return entry
  end
  for _, faction in ipairs(Compat.reputations() or {}) do
    if faction.factionID == id then
      return faction
    end
  end
  return nil
end

---------------------------------------------------------------------------
-- Meine Ziele (0.6.0)
---------------------------------------------------------------------------

-- Liest das Quest-Log mit Platznummer (0.8.1): Liste { questID, title, index [, isComplete] } ohne Kopfzeilen. nil, wenn es keinen Weg
-- gibt oder gerade Kampf ist. withDone = true fragt zusätzlich je Quest, ob sie erfüllt ist (isComplete).
-- Annahme, im Spiel prüfen: neu C_QuestLog.GetNumQuestLogEntries und C_QuestLog.GetInfo(i) (Tabelle mit title, questID,
-- isHeader), C_QuestLog.IsComplete(questID); alt GetNumQuestLogEntries und GetQuestLogTitle(i) (Titel, Stufe, Gruppe,
-- Kopfzeile, zugeklappt, erledigt (1 oder -1), Häufigkeit, questID). Die Platznummer ist die Zahl i dieser Schleife.
function Compat.questLogEntries(withDone)
  if type(ns.inCombat) == "function" and ns.inCombat() then
    return nil
  end
  local kind, count = tryBoth("C_QuestLog.GetNumQuestLogEntries", "GetNumQuestLogEntries")
  count = kind and num(count) or nil
  if not count then
    return nil
  end
  -- Ein unvollständig gelesenes Log ist kein Log (0.8.1 nach Prüfung): Schlägt ein Eintrag fehl oder ist er unlesbar (oder gibt es mehr als
  -- 100), liefert die Funktion nil, statt still weniger Quests zu nennen. Wer das Log liest, behauptet sonst vielleicht "Quest nicht mehr im Log".
  if count > 100 then
    return nil
  end
  local out = {}
  for i = 1, count do
    if kind == "modern" then
      local ok, info = try("C_QuestLog.GetInfo", i)
      if not ok or type(info) ~= "table" or isSecret(info) then
        return nil
      end
      local isHeader = flag(info.isHeader)
      if isHeader == nil then
        return nil
      end
      if isHeader == false then
        local questID, title = num(info.questID), str(info.title)
        if not questID or not title then
          return nil
        end
        local entry = { questID = questID, title = title, index = i, frequency = num(info.frequency) } -- 0.11.1-f: Häufigkeit (0 = Standard; Annahme, im Spiel prüfen: Enum.QuestFrequency.Default = 0)
        if withDone then
          local okDone, done = try("C_QuestLog.IsComplete", questID)
          entry.isComplete = okDone and flag(done) == true or false
        end
        out[#out + 1] = entry
      end
    else
      local r = pack(try("GetQuestLogTitle", i))
      if not r[1] then
        return nil
      end
      local title, isHeader, done, questID = str(r[2]), flag(r[5]), num(r[7]), num(r[9])
      if not title then
        return nil
      end
      if not isHeader then
        -- Alte Fassung: die Kopfzeile ist true, sonst nil oder false
        if not questID then
          return nil
        end
        local entry = { questID = questID, title = title, index = i, frequency = num(r[8]) }
        if withDone then
          entry.isComplete = (done == 1)
        end
        out[#out + 1] = entry
      end
    end
  end
  return out
end

-- Das Quest-Log: Liste { questID, title, isComplete } ohne Kopfzeilen. nil, wenn es keinen Weg gibt oder gerade Kampf ist.
function Compat.questLog()
  local entries = Compat.questLogEntries(true)
  if not entries then
    return nil
  end
  local out = {}
  for i, entry in ipairs(entries) do
    out[i] = { questID = entry.questID, title = entry.title, isComplete = entry.isComplete }
  end
  return out
end

-- Die Ziele einer Quest im Log, die einen Gegenstand verlangen (0.8.1, Regel "Kann weg"): Liste von Zieltexten (z. B. "Wolfsfleisch: 3/8")
-- oder nil, wenn es keinen Weg gibt. Annahme, im Spiel prüfen: neu C_QuestLog.GetQuestObjectives(questID) liefert eine Liste von Tabellen mit
-- text und type ("item" bei Gegenständen); alt GetQuestLogLeaderBoard(nummer, logPlatz) liefert Text, Art ("item") und erfüllt.
function Compat.questObjectives(questID, logIndex)
  if not num(questID) then
    return nil
  end
  local ok, list = try("C_QuestLog.GetQuestObjectives", questID)
  if ok and type(list) == "table" and not isSecret(list) then
    local out = {}
    for _, objective in ipairs(list) do
      if type(objective) == "table" and not isSecret(objective) and str(objective.type) == "item" then
        local text = str(objective.text)
        if text and text ~= "" then
          out[#out + 1] = text
        end
      end
    end
    return out
  end
  if num(logIndex) and Compat.has("GetQuestLogLeaderBoard") then
    local out = {}
    for i = 1, 20 do
      local r = pack(try("GetQuestLogLeaderBoard", i, logIndex))
      if r[1] ~= true then
        break
      end
      local text, kind = str(r[2]), str(r[3])
      if text == nil then
        break -- Ende der Liste
      end
      if kind == "item" and text ~= "" then
        out[#out + 1] = text
      end
    end
    return out
  end
  return nil
end

-- Die Nummer des Quest-Gegenstands zum Benutzen einer Quest im Log (der Knopf neben dem Questlog) oder nil.
-- Annahme, im Spiel prüfen: die alte globale GetQuestLogSpecialItemInfo(logPlatz) liefert zuerst den Link des Gegenstands. Nur wenn es diese
-- Funktion nicht gibt, wird C_QuestLog.GetQuestLogSpecialItemInfo versucht: Ob sie wie die alte den Platz im Log nimmt (und nicht etwa die
-- Quest-Nummer) und was sie liefert (Link oder Tabelle mit itemID/hyperlink), ist UNGEPRÜFT. Liefert sie etwas Unplausibles (keinen Link,
-- keine Nummer), gilt das als "kein Gegenstand".
function Compat.questSpecialItem(logIndex)
  if not num(logIndex) then
    return nil
  end
  local first
  if Compat.has("GetQuestLogSpecialItemInfo") then
    local ok, value = try("GetQuestLogSpecialItemInfo", logIndex)
    if not ok then
      return nil
    end
    first = value
  else
    local ok, value = try("C_QuestLog.GetQuestLogSpecialItemInfo", logIndex)
    if not ok then
      return nil
    end
    first = value
  end
  if first == nil or isSecret(first) then
    return nil
  end
  if type(first) == "table" then
    return num(first.itemID) or idFromLink(first.hyperlink or first.link)
  end
  return idFromLink(first)
end

-- Kennt der Spieler diesen Zauber? true/false oder nil (keine Schnittstelle oder geheimer Wert)
function Compat.spellKnown(spellID)
  if not num(spellID) then
    return nil
  end
  local kind, known = tryBoth("IsPlayerSpell", "IsSpellKnown", spellID)
  if not kind or isSecret(known) then
    return nil
  end
  return known == true or known == 1
end

-- Name eines Zaubers oder nil. Annahme, im Spiel prüfen: C_Spell.GetSpellInfo liefert eine Tabelle mit name, GetSpellInfo den Namen zuerst.
function Compat.spellName(spellID)
  if not num(spellID) then
    return nil
  end
  local ok, info = try("C_Spell.GetSpellInfo", spellID)
  if ok and type(info) == "table" and not isSecret(info) then
    return str(info.name)
  end
  local okAlt, name = try("GetSpellInfo", spellID)
  if okAlt then
    return str(name)
  end
  return nil
end

-- Ehrenhafte Siege dieser Sitzung (erster Wert von GetPVPSessionStats; Annahme, im Spiel prüfen) oder nil
function Compat.honorKills()
  local ok, kills = try("GetPVPSessionStats")
  if not ok then
    return nil
  end
  return num(kills)
end

-- Erfahrung der aktuellen Stufe: xp, xpMax (jeweils nil, wenn nicht lesbar)
function Compat.experience()
  local okXP, xp = try("UnitXP", "player")
  local okMax, xpMax = try("UnitXPMax", "player")
  return okXP and num(xp) or nil, okMax and num(xpMax) or nil
end

-- Erholungs-EXP ("Ausgeruht", 0.7.1): Vorrat an Erfahrung, 0 ohne Erholung, nil wenn es keinen Weg gibt oder der Wert geheim ist.
-- Annahme aus Recherche 2026-11-20, im Spiel prüfen: GetXPExhaustion liefert nil ohne Erholung, sonst die Zahl.
function Compat.restedXP()
  local r = pack(try("GetXPExhaustion"))
  if r[1] ~= true then
    return nil
  end
  if r[2] == nil then
    return 0
  end
  return num(r[2])
end

-- Gesamte Stufe des Spielers (UnitLevel) oder nil
function Compat.playerLevel()
  local ok, level = try("UnitLevel", "player")
  return ok and num(level) or nil
end

-- Höchste Stufe des Spiels (GetMaxPlayerLevel) oder nil, wenn es die Funktion nicht gibt
function Compat.maxLevel()
  local ok, level = try("GetMaxPlayerLevel")
  return ok and num(level) or nil
end

-- Anzahl eines Gegenstands in den Taschen (C_Item.GetItemCount, sonst GetItemCount) oder nil. Die aufgelöste Spielfunktion wird
-- zwischengespeichert (0.9.2): das erste Mal sucht es moderne und alte, danach ruft es nur noch diese eine; scheitert sie, sucht es neu.
-- Annahme, im Spiel prüfen: GetItemCount liefert direkt nach einem Ladebildschirm schon die richtigen Zahlen.
local itemCountFn
function Compat.itemCount(itemID)
  if not num(itemID) then
    return nil
  end
  if itemCountFn then
    local ok, count = pcall(itemCountFn, itemID)
    if ok then
      return num(count)
    end
    itemCountFn = nil
  end
  local kind, count = tryBoth("C_Item.GetItemCount", "GetItemCount", itemID)
  if not kind then
    return nil
  end
  local fn = resolve(kind == "modern" and "C_Item.GetItemCount" or "GetItemCount")
  itemCountFn = type(fn) == "function" and fn or nil
  return num(count)
end

-- Alle Gegenstände in den Taschen mit einem Durchgang durch die Behälter (0.9.2): Tabelle Gegenstandsnummer -> Anzahl, oder nil, wenn das
-- Spiel die Taschen gar nicht hergibt. Spart die Frage je Gegenstand bei jedem Geldereignis am Händler. Bank und Post zählen nicht.
function Compat.bagCounts()
  local counts, available = {}, false
  -- 0.10.0: auch die Reagenzientasche; 0.11.1: dieselben Taschen wie Snapshot (Compat.playerBags)
  for _, bag in ipairs(Compat.playerBags()) do
    local slots = Compat.numSlots(bag)
    if slots then
      available = true
      for slot = 1, slots do
        local info = Compat.itemInfo(bag, slot)
        if info and info.id then
          counts[info.id] = (counts[info.id] or 0) + (info.count or 1)
        end
      end
    end
  end
  return available and counts or nil
end

-- Symbol eines Zaubers (Pfad oder Nummer) oder nil. Annahme, im Spiel prüfen: C_Spell.GetSpellInfo liefert iconID,
-- GetSpellInfo hat das Symbol an dritter Stelle.
function Compat.spellIcon(spellID)
  if not num(spellID) then
    return nil
  end
  local ok, info = try("C_Spell.GetSpellInfo", spellID)
  if ok and type(info) == "table" and not isSecret(info) then
    local icon = info.iconID or info.icon
    if not isSecret(icon) and (type(icon) == "number" or type(icon) == "string") then
      return icon
    end
  end
  local okAlt, _, _, icon = try("GetSpellInfo", spellID)
  if okAlt and not isSecret(icon) and (type(icon) == "number" or type(icon) == "string") then
    return icon
  end
  return nil
end

-- Eine Aura aus ihren Feldern: { stacks, expires (GetTime-Zeit oder nil), duration }
local function auraFields(stacks, expirationTime, duration)
  local count = num(stacks)
  local expires = num(expirationTime)
  return {
    stacks = (count and count > 0) and count or 1,
    expires = (expires and expires > 0) and expires or nil,
    duration = num(duration),
  }
end

local AURA_SCAN_LIMIT = 80

-- Eigene Aura eines Zaubers (0.7.1, EXP-Buffs). Liefert eine Tabelle { stacks, expires, duration }, wenn sie da ist, false, wenn sie
-- lesbar fehlt, und nil, wenn es keinen Weg gibt oder der Wert geheim ist (dann weiß GoalHub es nicht).
-- Wege: C_UnitAuras.GetPlayerAuraBySpellID, danach die Liste über C_UnitAuras.GetAuraDataByIndex, danach UnitAura.
-- Annahme aus Recherche 2026-11-20, im Spiel prüfen: welcher dieser Wege in Forever vorhanden ist.
function Compat.playerAura(spellID)
  spellID = num(spellID)
  if not spellID then
    return nil
  end
  local direct = pack(try("C_UnitAuras.GetPlayerAuraBySpellID", spellID))
  if direct[1] == true then
    local data = direct[2]
    if data == nil then
      return false
    end
    if type(data) == "table" and not isSecret(data) then
      return auraFields(data.applications, data.expirationTime, data.duration)
    end
    return nil
  end
  if Compat.has("C_UnitAuras.GetAuraDataByIndex") then
    local readable = false
    for index = 1, AURA_SCAN_LIMIT do
      local r = pack(try("C_UnitAuras.GetAuraDataByIndex", "player", index, "HELPFUL"))
      if r[1] ~= true then
        break
      end
      readable = true
      local data = r[2]
      if data == nil then
        return false
      end
      if type(data) == "table" and not isSecret(data) and num(data.spellId) == spellID then
        return auraFields(data.applications, data.expirationTime, data.duration)
      end
    end
    if readable then
      return nil -- die Liste war zu lang oder brach ab: unbekannt
    end
  end
  if Compat.has("UnitAura") then
    for index = 1, AURA_SCAN_LIMIT do
      -- Annahme, im Spiel prüfen: UnitAura liefert name, Symbol, Stapel, Art, Dauer, Ablaufzeit, Quelle, ..., Zauber-Nummer an Stelle 10
      local r = pack(try("UnitAura", "player", index, "HELPFUL"))
      if r[1] ~= true then
        return nil
      end
      if r[2] == nil then
        return false
      end
      if num(r[11]) == spellID then
        return auraFields(r[4], r[7], r[6])
      end
    end
  end
  return nil
end

---------------------------------------------------------------------------
-- Farbverläufe auf Texturen (0.7.0, Aussehen "Modern warm")
---------------------------------------------------------------------------

-- Färbt eine Textur mit einem Verlauf. orientation "VERTICAL" (von = unten, nach = oben) oder "HORIZONTAL" (von = links, nach = rechts);
-- von und nach sind { r, g, b, a }. Annahme, im Spiel prüfen: neue Schnittstelle Texture:SetGradient(orientation, CreateColor(...), CreateColor(...));
-- alte Schnittstelle Texture:SetGradientAlpha(orientation, r1, g1, b1, a1, r2, g2, b2, a2). Fehlen beide, wird die Textur einfarbig
-- (Mittelwert beider Farben). Liefert "gradient", "alpha" oder "solid" (was davon galt), nie einen Fehler.
local WHITE_TEXTURE = "Interface\\Buttons\\WHITE8X8"

local function solidColor(tex, r, g, b, a)
  if pcall(tex.SetColorTexture, tex, r, g, b, a) then
    -- Annahme, im Spiel prüfen: war auf der Textur vorher ein Verlauf (SetGradient), kann ein Rest der Färbung bleiben.
    -- Darum die Färbung auf Weiß zurücksetzen; die Farbe selbst kommt von SetColorTexture.
    if type(tex.SetVertexColor) == "function" then
      pcall(tex.SetVertexColor, tex, 1, 1, 1, 1)
    end
  else
    pcall(tex.SetTexture, tex, WHITE_TEXTURE)
    pcall(tex.SetVertexColor, tex, r, g, b, a)
  end
end
Compat.solidColor = solidColor

function Compat.gradient(tex, orientation, from, to)
  if type(tex) ~= "table" or type(from) ~= "table" or type(to) ~= "table" then
    return "solid"
  end
  local a1, a2 = from[4] or 1, to[4] or 1
  if type(CreateColor) == "function" and type(tex.SetGradient) == "function" then
    solidColor(tex, 1, 1, 1, 1) -- der Verlauf färbt eine weiße Fläche
    local okFrom, colorFrom = pcall(CreateColor, from[1], from[2], from[3], a1)
    local okTo, colorTo = pcall(CreateColor, to[1], to[2], to[3], a2)
    if okFrom and okTo and pcall(tex.SetGradient, tex, orientation, colorFrom, colorTo) then
      return "gradient"
    end
  end
  if type(tex.SetGradientAlpha) == "function" then
    solidColor(tex, 1, 1, 1, 1)
    if pcall(tex.SetGradientAlpha, tex, orientation, from[1], from[2], from[3], a1, to[1], to[2], to[3], a2) then
      return "alpha"
    end
  end
  solidColor(tex, (from[1] + to[1]) / 2, (from[2] + to[2]) / 2, (from[3] + to[3]) / 2, (a1 + a2) / 2)
  return "solid"
end

---------------------------------------------------------------------------
-- Atlanten des Spiels (0.8.0, Aussehen "Dunkel")
---------------------------------------------------------------------------

-- Gibt es den Atlas (die benannte Grafik des Spiels)? Annahme, im Spiel prüfen: C_Texture.GetAtlasInfo(name) liefert eine Tabelle
-- mit width und height, wenn es den Atlas gibt, sonst nil. Fehlt die Funktion, gilt jeder Atlas als nicht vorhanden. Nie ein Fehler.
function Compat.atlasInfo(name)
  if type(name) ~= "string" or name == "" then
    return nil
  end
  local api = _G.C_Texture
  if type(api) ~= "table" or type(api.GetAtlasInfo) ~= "function" then
    return nil
  end
  local ok, info = pcall(api.GetAtlasInfo, name)
  -- Nur mit echter Größe gilt der Atlas als vorhanden (falls ein Client für unbekannte Namen eine leere Tabelle liefert)
  if ok and type(info) == "table" and type(info.width) == "number" and info.width > 0 then
    return info
  end
  return nil
end

function Compat.atlasExists(name)
  return Compat.atlasInfo(name) ~= nil
end

-- Größe eines Atlas (Breite, Höhe) oder nil
function Compat.atlasSize(name)
  local info = Compat.atlasInfo(name)
  if info and type(info.width) == "number" and type(info.height) == "number" then
    return info.width, info.height
  end
  return nil
end

-- Setzt einen Atlas auf eine Textur. Mit useAtlasSize nimmt die Textur die Größe des Atlas an. Liefert true, wenn der Atlas gesetzt ist.
-- Ein unbekannter Name würde im Spiel still nichts setzen: darum vorher prüfen.
function Compat.setAtlas(tex, name, useAtlasSize)
  if type(tex) ~= "table" or not Compat.atlasExists(name) then
    return false
  end
  local ok, result = pcall(tex.SetAtlas, tex, name, useAtlasSize and true or false)
  return ok == true and result ~= false
end

---------------------------------------------------------------------------
-- Ausrüstungsplätze (0.8.0, Seite "Dein Charakter")
---------------------------------------------------------------------------

-- Symbol des angelegten Gegenstands am Platz (Zahl 1 bis 19) oder nil, wenn der Platz leer ist. Annahme, im Spiel prüfen:
-- GetInventoryItemTexture("player", platz) liefert den Dateipfad oder die Datei-ID des Symbols.
function Compat.inventoryTexture(slot)
  local ok, tex = try("GetInventoryItemTexture", "player", slot)
  if ok and (type(tex) == "string" or type(tex) == "number") and not isSecret(tex) then
    return tex
  end
  return nil
end

-- Qualität des angelegten Gegenstands (0 grau bis 7) oder nil
function Compat.inventoryQuality(slot)
  local ok, quality = try("GetInventoryItemQuality", "player", slot)
  if ok then
    return num(quality)
  end
  return nil
end

-- Lese-Helfer für den Munitionskauf (Actions/AmmoBuyer.lua). Alle liefern nil, wenn das Spiel etwas nicht sagt oder verbirgt.
-- Annahme, im Spiel prüfen: Fernkampf-Platz 18, Munitions-Platz 0 (wie in Reminders/Ammo.lua); GetContainerNumFreeSlots liefert als
-- zweiten Wert die Taschenart (Bit 1 = Köcher für Pfeile, Bit 2 = Munitionsbeutel für Kugeln).
function Compat.bagFamily(bag)
  local kind, _, family = tryBoth("C_Container.GetContainerNumFreeSlots", "GetContainerNumFreeSlots", bag)
  if kind then
    return num(family)
  end
  return nil
end

-- Ausgerüstete Fernkampfwaffe: Gegenstandsnummer, Klasse, Unterklasse (2 Bogen, 3 Gewehr, 18 Armbrust, 19 Zauberstab ...) oder nil
function Compat.rangedWeapon()
  local ok, id = try("GetInventoryItemID", "player", 18)
  id = ok and num(id) or nil
  if not id then
    return nil
  end
  local classID, subclassID = Compat.itemClass(id)
  if not classID then
    return nil
  end
  return id, classID, subclassID
end

-- Angelegte Munition: Gegenstandsnummer und Anzahl (0, wenn nichts liegt), oder nil, wenn das Spiel es nicht sagt
function Compat.ammoEquipped()
  local okID, id = try("GetInventoryItemID", "player", 0)
  local okCount, count = try("GetInventoryItemCount", "player", 0)
  if not okID or not okCount or isSecret(id) or isSecret(count) then
    return nil
  end
  id, count = num(id), num(count)
  if id == nil then
    return 0, 0
  end
  if count == nil then
    return nil
  end
  return id, count
end

-- Stufe des Spielers oder nil
function Compat.playerLevel()
  local ok, level = try("UnitLevel", "player")
  return ok and num(level) or nil
end

-- Geld des Spielers in Kupfer oder nil
function Compat.copper()
  local ok, money = try("GetMoney")
  return ok and num(money) or nil
end

-- Die Leer-Textur eines Platzes (aus GetInventorySlotInfo("HeadSlot") usw.): Dateipfad oder nil
function Compat.inventoryEmptyTexture(slotName)
  local ok, _, tex = try("GetInventorySlotInfo", slotName)
  if ok and (type(tex) == "string" or type(tex) == "number") then
    return tex
  end
  return nil
end

---------------------------------------------------------------------------
-- Klippen-Hilfe für Jäger (0.31.0, PetCliff.lua)
---------------------------------------------------------------------------

-- Fällt der Spieler gerade? true/false, nil ohne Schnittstelle oder bei geheimem Wert. Annahme, im Spiel prüfen: IsFalling() gibt es in Forever.
function Compat.isFalling()
  return readPresent("IsFalling")
end

-- Zustände des Spielers, in denen die Klippen-Hilfe nichts tut. Annahme, im Spiel prüfen: alle fünf Funktionen gibt es in Forever.
local PLAYER_STATES = {
  mounted = { "IsMounted" },
  taxi = { "UnitOnTaxi", "player" },
  flying = { "IsFlying" },
  swimming = { "IsSwimming" },
  dead = { "UnitIsDeadOrGhost", "player" },
}
local STATE_ORDER = { "dead", "mounted", "taxi", "flying", "swimming" }

-- Ein Zustand des Spielers ("mounted", "taxi", "flying", "swimming", "dead"): true/false, nil wenn unbekannt (scheitert, geheim). Gibt es die Funktion
-- im Spiel gar nicht, gilt der Zustand als nicht zutreffend: sonst bliebe die ganze Hilfe wegen einer fehlenden Nebenfunktion still aus.
function Compat.playerState(kind)
  local call = PLAYER_STATES[kind]
  if not call then
    return nil
  end
  if not Compat.has(call[1]) then
    return false
  end
  return readPresent(call[1], call[2])
end

-- Hindert etwas die Klippen-Hilfe? Liefert den ersten zutreffenden Zustand (Text), "unknown" wenn einer nicht lesbar ist (und keiner zutrifft),
-- sonst nil (alles frei).
function Compat.travelBlock()
  local unknown = false
  for _, kind in ipairs(STATE_ORDER) do
    local value = Compat.playerState(kind)
    if value == true then
      return kind
    elseif value == nil then
      unknown = true
    end
  end
  return unknown and "unknown" or nil
end

-- Der Begleiter: "alive", "dead", "none" (keiner) oder nil (nicht lesbar). Annahme, im Spiel prüfen: UnitExists("pet") und UnitIsDead("pet")
-- antworten auch für einen toten Begleiter (er "gibt es" dann noch).
function Compat.petState()
  local exists = readPresent("UnitExists", "pet")
  if exists == nil then
    return nil
  end
  if not exists then
    return "none"
  end
  local dead = readPresent("UnitIsDead", "pet")
  if dead == nil then
    return nil
  end
  return dead and "dead" or "alive"
end

-- Klassen-Kennung des Spielers ("HUNTER" ...) oder nil
function Compat.classToken()
  local ok, _, token = try("UnitClass", "player")
  token = ok and str(token) or nil
  if token == "" then
    return nil
  end
  return token
end

-- Die erste Taste einer Tastenbelegung (Name wie "CLICK GoalHubPetButton:LeftButton") als lesbarer Text, oder nil ohne Taste.
-- Zweiter Wert: die Taste so, wie das Spiel sie nennt. Annahme, im Spiel prüfen: GetBindingKey(name) liefert die Tasten, GetBindingText(taste)
-- den lesbaren Namen; fehlt er, gilt der Name der Taste.
function Compat.bindingKey(action)
  local ok, first, second = try("GetBindingKey", action)
  if not ok then
    return nil
  end
  local key = str(first)
  if not key or key == "" then
    key = str(second)
  end
  if not key or key == "" then
    return nil
  end
  local okText, text = try("GetBindingText", key)
  text = okText and str(text) or nil
  if not text or text == "" then
    text = key
  end
  return text, key
end
