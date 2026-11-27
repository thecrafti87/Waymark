local ADDON, ns = ...

-- Tooltip-Zusatz (0.4.0): bis zu vier kurze Zeilen (seit 0.12.0 mit der Ziel-Zeile) mit dem Wort "GoalHub" davor an Gegenstands-Tooltips. Dazu (0.10.0) eine Preiszeile, wenn
-- GoalHub einen Marktpreis kennt (eigener Scan oder Auctionator, Compat.auctionPrice) mit der Quelle.
-- Der ganze Rückruf läuft geschützt: ein Fehler darf den Tooltip nie zerstören. Im Kampf wird nichts angehängt.
-- Das Tooltip ändert nichts im Spiel (nur die eigene Anzeige), darum läuft es nicht über ns.Act.run.

local Compat = ns.Compat
local L = ns.L
local Act = ns.Act
local Treasures = ns.Treasures
local Shopping = ns.Shopping

local Tooltip = { cache = {}, hooked = false }
ns.Tooltip = Tooltip

local MAX_CHARS = 3
local MAX_LINES = 4
local RECIPE_INDEX_DELAY = 0.5 -- Sekunden nach einer Bestandsänderung

-- Index: itemID -> { [Charakter] = { bags, bank, mail } }. Wird erst bei einer Bestandsänderung (Treasures.invalidate)
-- neu gebaut, und zwar faul beim nächsten Tooltip, nicht bei jedem Tooltip.
Tooltip.index = nil
Tooltip.indexBuilds = 0

local function buildIndex()
  local index = {}
  for key, rec in pairs(ns.db and ns.db.chars or {}) do
    if type(rec) == "table" then
      for _, container in ipairs({ "bags", "bank", "mail", "keyring" }) do
        for _, item in ipairs(rec[container] or {}) do
          if item.id then
            local slotName = container == "keyring" and "bags" or container -- der Schlüsselbund zählt als Tasche
            local perItem = index[item.id]
            if not perItem then
              perItem = {}
              index[item.id] = perItem
            end
            local counts = perItem[key]
            if not counts then
              counts = { bags = 0, bank = 0, mail = 0 }
              perItem[key] = counts
            end
            counts[slotName] = counts[slotName] + (item.count or 1)
          end
        end
      end
    end
  end
  Tooltip.indexBuilds = Tooltip.indexBuilds + 1
  return index
end

-- Index (0.12.0): itemID -> Ziele, die den Gegenstand noch brauchen: ein offener Gegenstands-Schritt einer Anleitung ("guide") oder ein
-- offenes Ziel der Art "items". Er wird erst beim nächsten Tooltip neu gebaut, nachdem sich die Ziele oder der Bestand geändert haben
-- (Goals.addListener), nie bei jedem Tooltip. Im Kampf wird nichts gelesen.
Tooltip.goalIndex = nil
Tooltip.goalBuilds = 0

local function buildGoalIndex()
  local index = {}
  local function add(itemID, entry)
    if type(itemID) ~= "number" then
      return
    end
    index[itemID] = index[itemID] or {}
    table.insert(index[itemID], entry)
  end
  for _, entry in ipairs(ns.Goals.list()) do
    local goal, result = entry.goal, entry.result
    if type(goal) == "table" and type(result) == "table" and not result.unavailable and not result.done then
      if goal.id == "items" then
        add(goal.param, entry)
      elseif goal.id == "gearset" then
        -- 0.14.0: jeder Gegenstand des Sets, der noch nicht angelegt ist und gebraucht wird (nicht die Nebenhand bei einer Zweihandwaffe)
        for _, step in ipairs(result.steps or {}) do
          if step.itemID and step.gearSlot and not step.done and not step.info then
            add(step.itemID, { char = entry.char, charName = entry.charName, result = result, setName = goal.param, gearSlot = step.gearSlot })
          end
        end
      elseif goal.id == "supply" then
        -- 0.16.1: jedes Ding des Vorrats, das noch fehlt, und die Zutaten dafür (Schritt.reagents), mit der Menge, die noch fehlt
        for _, step in ipairs(result.steps or {}) do
          if step.itemID and not step.done and not step.info then
            add(step.itemID, { char = entry.char, charName = entry.charName, result = result, supplyName = goal.param, supplyLack = step.lack or 0 })
            for rid, need in pairs(step.reagentNeeds or {}) do
              add(rid, { char = entry.char, charName = entry.charName, result = result, supplyName = goal.param, supplyLack = (step.reagents or {})[rid] or 0, supplyNeed = need })
            end
          end
        end
      elseif goal.id == "guide" then
        local def = ns.Library and ns.Library.byKey[goal.param]
        for _, stepDef in ipairs(def and def.steps or {}) do
          if stepDef.check[1] == "item" then
            for _, step in ipairs(result.steps or {}) do
              if step.key == stepDef.key and not step.done then
                add(stepDef.check[2], entry)
              end
            end
          end
        end
      end
    end
  end
  Tooltip.goalBuilds = Tooltip.goalBuilds + 1
  return index
end

-- Zeile 0: der Gegenstand wird für ein Ziel gebraucht (zuerst ein Ziel des aktuellen Charakters, sonst eines eines anderen eigenen Charakters)
local function goalNeedsLine(id)
  if not ns.db or ns.inCombat() then
    return nil
  end
  if not Tooltip.goalIndex then
    Tooltip.goalIndex = buildGoalIndex()
  end
  local entries = Tooltip.goalIndex[id]
  if not entries then
    return nil
  end
  local me = ns.charKey()
  for _, entry in ipairs(entries) do
    if entry.char == me then
      if entry.setName then
        return string.format(L.tipGearSet, entry.setName, ns.Gear.slotName(entry.gearSlot))
      end
      if entry.supplyName then
        if (entry.supplyLack or 0) <= 0 and entry.supplyNeed then
          return string.format(L.tipSupplyNeed, entry.supplyName, entry.supplyNeed) -- die Zutat ist da, aber der Vorrat braucht sie
        end
        return string.format(L.tipSupply, entry.supplyName, entry.supplyLack or 0)
      end
      return string.format(L.tipGoalNeeds, entry.result.title or "")
    end
  end
  for _, entry in ipairs(entries) do
    if entry.char ~= "*" then
      if entry.setName then
        return string.format(L.tipGearSetChar, entry.setName, entry.charName or entry.char or "?", ns.Gear.slotName(entry.gearSlot))
      end
      if entry.supplyName then
        if (entry.supplyLack or 0) <= 0 and entry.supplyNeed then
          return string.format(L.tipSupplyNeedChar, entry.supplyName, entry.charName or entry.char or "?", entry.supplyNeed)
        end
        return string.format(L.tipSupplyChar, entry.supplyName, entry.charName or entry.char or "?", entry.supplyLack or 0)
      end
      return string.format(L.tipGoalNeedsChar, entry.charName or entry.char or "?", entry.result.title or "")
    end
  end
  return nil
end

-- Zeile 1: wo andere eigene Charaktere den Gegenstand haben (höchstens drei, nie der aktuelle)
local function otherCharsLine(id)
  if not ns.db then
    return nil
  end
  if not Tooltip.index then
    Tooltip.index = buildIndex()
  end
  local perItem = Tooltip.index[id]
  if not perItem then
    return nil
  end
  local me = ns.charKey()
  local keys = {}
  for key in pairs(perItem) do
    if key ~= me then
      keys[#keys + 1] = key
    end
  end
  table.sort(keys)
  local parts = {}
  for _, key in ipairs(keys) do
    local rec = ns.db.chars[key]
    if type(rec) == "table" and #parts < MAX_CHARS then
      local counts = perItem[key]
      local places = {}
      if counts.bank > 0 then
        places[#places + 1] = string.format(L.tipInBank, counts.bank)
      end
      if counts.bags > 0 then
        places[#places + 1] = string.format(L.tipInBags, counts.bags)
      end
      if counts.mail > 0 then
        places[#places + 1] = string.format(L.tipInMail, counts.mail)
      end
      if #places > 0 then
        parts[#parts + 1] = (rec.name or key) .. ": " .. table.concat(places, ", ")
      end
    end
  end
  if #parts == 0 then
    return nil
  end
  return table.concat(parts, "; ")
end

-- Lässt sich der Gegenstand an einen anderen Charakter weitergeben? Im eigenen Bestand zählt "bound == false"
-- (Post-Anhänge sind nie gebunden); sonst (fremde Tooltips) nur, wenn er nicht beim Aufheben gebunden wird.
-- Annahme, im Spiel prüfen: bindType 0 = keine, 1 = beim Aufheben, 2 = beim Anlegen, 3 = beim Benutzen, 4 = Quest
local function sendable(id, link)
  local me = ns.db and ns.db.chars[ns.charKey() or ""]
  local known = false
  if type(me) == "table" then
    for _, container in ipairs({ "bags", "bank", "mail" }) do
      for _, item in ipairs(me[container] or {}) do
        if item.id == id then
          known = true
          if container == "mail" or item.bound == false then
            return true
          end
        end
      end
    end
  end
  if known then
    return false -- im eigenen Bestand, aber gebunden oder nicht sicher ungebunden
  end
  local details = Compat.itemDetails(link or id)
  local bindType = details and details.bindType
  return bindType == 0 or bindType == 2 or bindType == 3
end

-- Zeile 2: besser für dich oder einen anderen Charakter (wie in "Schätze"; je Link gemerkt)
local function gearLine(id, link)
  if not link then
    return nil
  end
  local entry = Tooltip.cache[link]
  if entry == nil then
    local ok, verdict = ns.safe("tooltip:gear", Treasures.gearVerdict, link)
    entry = (ok and verdict) or false
    Tooltip.cache[link] = entry
  end
  if not entry then
    return nil
  end
  if entry.mine then
    return string.format(L.tipBetterMine, entry.mine)
  end
  if entry.held then
    if entry.heldMine then
      return string.format(L.tipHeldMine, entry.set) -- das Set gehört dem aktuellen Charakter
    end
    return string.format(L.tipHeldForSet, entry.set, entry.who) -- 0.14.1: gehört zum Set eines anderen Charakters, wird nicht weitergeraten
  end
  if not sendable(id, link) then
    return nil -- "für X besser" nur, wenn man es X auch schicken kann
  end
  return string.format(L.tipBetterOther, entry.other, entry.slot)
end

-- Nachschlagetabelle "Rezepte für andere Charaktere" (0.11.1): itemID -> Name. Sie wird nach einer Bestandsänderung EINMAL zeitversetzt aus den
-- Funden gebaut (nicht beim Überfahren eines Gegenstands); der Tooltip schlägt nur nach. Solange sie fehlt, fehlt nur dieser Teil der Zeile 3.
Tooltip.recipeWho = nil
Tooltip.recipeBuilds = 0
local buildPending = false

local function buildRecipeIndex()
  buildPending = false
  if ns.inCombat() then
    ns.afterCombat(buildRecipeIndex) -- im Kampf wird nichts ausgewertet
    return
  end
  local who = {}
  for _, find in ipairs((Treasures.find())) do
    if find.rule == "recipes" and find.action == "send" and find.who and find.itemID and who[find.itemID] == nil then
      who[find.itemID] = find.who
    end
  end
  Tooltip.recipeWho = who
  Tooltip.recipeBuilds = Tooltip.recipeBuilds + 1
end

local function scheduleRecipeIndex()
  if buildPending then
    return
  end
  buildPending = true
  if not ns.after(RECIPE_INDEX_DELAY, buildRecipeIndex) then
    buildPending = false
  end
end
Tooltip.scheduleRecipeIndex = scheduleRecipeIndex

-- Zeile 3: ein anderer Charakter kann das lernen, oder es steht auf der Einkaufsliste
local function learnOrListLine(id)
  local parts = {}
  if Tooltip.recipeWho then
    local who = Tooltip.recipeWho[id]
    if who then
      parts[#parts + 1] = string.format(L.tipCanLearn, who)
    end
  else
    scheduleRecipeIndex() -- noch nicht gebaut: zeitversetzt bauen, diesmal ohne diesen Teil
  end
  if Shopping.enabled() then
    local need = Shopping.count(id)
    if need > 0 then
      parts[#parts + 1] = string.format(L.tipOnShoppingList, need)
    end
  end
  if #parts == 0 then
    return nil
  end
  return table.concat(parts, "; ")
end

-- Die Preiszeile: Marktpreis je Stück mit Quelle ("eigener Scan, vor 3 Stunden" / "Auctionator"), oder nil
local function priceLine(id)
  local price, _, source, info = Compat.auctionPrice(id)
  if not price then
    return nil
  end
  if source == "scan" and info then
    return string.format(L.tipPriceScan, ns.formatMoney(price), ns.Hub.ageText(info.seen, "goldStatusNone"))
  end
  return string.format(L.tipPriceAuctionator, ns.formatMoney(price))
end

-- Die Zeilen für einen Gegenstand (ohne das Wort "GoalHub")
function Tooltip.linesFor(id, link)
  local lines = {}
  -- Nicht mit ipairs über eine Liste mit Lücken (nil) gehen: jede Zeile einzeln anfügen
  local candidates = { goalNeedsLine, otherCharsLine, gearLine, learnOrListLine }
  for i = 1, 4 do
    local line = candidates[i](id, link)
    if line and #lines < MAX_LINES then
      lines[#lines + 1] = line
    end
  end
  local price = priceLine(id)
  if price then
    lines[#lines + 1] = price -- 0.10.0: zusätzlich zu den bis zu drei Zeilen
  end
  -- 0.12.3: höchstens eine Zeile zur Dropchance oder zum Fundort (AtlasLoot, sonst Questie; nur wenn eines der beiden Addons da ist und die
  -- Einstellung an ist). Der Rückruf läuft geschützt, im Kampf liest die Brücke nichts.
  local okDrop, dropLine = ns.safe("tooltip:drop", ns.Bridges.dropLine, id)
  if okDrop and dropLine then
    lines[#lines + 1] = dropLine
  end
  return lines
end

local function addLines(tooltip, id, link)
  local lines = Tooltip.linesFor(id, link)
  local r, g, b = ns.Theme.rgba("tipAccent") -- Farbe der Zeilen von GoalHub im Tooltip (Rolle in Theme.lua)
  for _, line in ipairs(lines) do
    Compat.callMethod(tooltip, "AddLine", L.tipPrefix .. " " .. line, r, g, b, true)
  end
end

-- Vergleichs-Tooltips (das Spiel zeigt beim Überfahren den angelegten Gegenstand daneben) bekommen keine Zeilen von GoalHub (0.11.1).
-- Annahme, im Spiel prüfen: sie heißen ShoppingTooltip1/2 bzw. ItemRefShoppingTooltip1/2.
local COMPARISON = { ShoppingTooltip1 = true, ShoppingTooltip2 = true, ItemRefShoppingTooltip1 = true, ItemRefShoppingTooltip2 = true }

local function isComparison(tooltip)
  local ok, name = Compat.callMethod(tooltip, "GetName")
  return ok and type(name) == "string" and COMPARISON[name] == true
end

-- Neue Fassung: das Spiel reicht die Daten des Tooltips mit (Annahme, im Spiel prüfen: data.id, data.hyperlink)
local function onTooltipData(tooltip, data)
  ns.safe("tooltip:data", function()
    if not Act.enabled("tooltip") or ns.inCombat() or type(data) ~= "table" or Compat.isSecret(data) or isComparison(tooltip) then
      return
    end
    local id = Compat.num(data.id)
    local link = Compat.str(data.hyperlink)
    id = id or Compat.idFromLink(link)
    if id then
      addLines(tooltip, id, link)
    end
  end)
end

-- Alte Fassung: GameTooltip:GetItem() liefert Name und Link (Annahme, im Spiel prüfen)
local function onTooltipSetItem(tooltip)
  ns.safe("tooltip:item", function()
    if not Act.enabled("tooltip") or ns.inCombat() or type(tooltip) ~= "table" or isComparison(tooltip) then
      return
    end
    local ok, _, link = Compat.callMethod(tooltip, "GetItem")
    link = ok and Compat.str(link) or nil
    local id = link and Compat.idFromLink(link) or nil
    if id then
      addLines(tooltip, id, link)
    end
  end)
end

-- Meldet den Rückruf an (nur einmal, ein Rückruf lässt sich nicht wieder abmelden: ausgeschaltet tut er nichts)
function Tooltip.hook()
  if Tooltip.hooked then
    return
  end
  local processor = Compat.rawPath("TooltipDataProcessor")
  local types = Compat.rawPath("Enum.TooltipDataType")
  -- Annahme, im Spiel prüfen: TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, fn)
  if type(processor) == "table" and type(types) == "table" and type(types.Item) == "number" then
    local add = rawget(processor, "AddTooltipPostCall")
    if type(add) == "function" and pcall(add, types.Item, onTooltipData) then
      Tooltip.hooked = "post"
      return
    end
  end
  -- Annahme, im Spiel prüfen: sonst GameTooltip:HookScript("OnTooltipSetItem", fn)
  local tip = Compat.rawPath("GameTooltip")
  if type(tip) == "table" and Compat.callMethod(tip, "HookScript", "OnTooltipSetItem", onTooltipSetItem) then
    Tooltip.hooked = "script"
  end
end

-- Ein neuer Stand der Funde macht die gemerkten Bewertungen ungültig
Treasures.addListener(function()
  Tooltip.cache = {}
  Tooltip.index = nil -- wird beim nächsten Tooltip neu gebaut
  Tooltip.recipeWho = nil -- die Rezepte für andere Charaktere baut der erste Tooltip danach zeitversetzt, einmal (er rechnet nicht selbst)
end)

-- Ändern sich Ziele oder Bestand (Goals.invalidate), wird der Index "gebraucht für ein Ziel" beim nächsten Tooltip neu gebaut
ns.Goals.addListener(function()
  Tooltip.goalIndex = nil
end)

Act.onSwitch(function(name, on)
  if name == "tooltip" and on then
    Tooltip.hook()
  end
end)

ns.addHook("init", function()
  if Act.enabled("tooltip") then
    Tooltip.hook()
  end
end)
