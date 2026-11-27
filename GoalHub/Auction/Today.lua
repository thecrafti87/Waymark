local ADDON, ns = ...

-- "Was farme ich heute?" (0.16.1): ein eigener Abschnitt im Reiter Heute (nach "Jetzt dran") mit höchstens drei Vorschlägen. Jeder sagt WAS, WARUM (ein Satz
-- mit der Zahl, auf der er beruht) und hat einen Knopf. Die Reihenfolge ist fest:
--   1. Für deinen Vorrat: das wichtigste fehlende Ding eines Raid-Vorrats (Goals/Supply.lua), mit Termin, wenn der Vorrat einen hat
--   2. Für Gold, dein bester Platz jetzt: aus den eigenen Farm-Sitzungen (Farm.spotRanking) und dem Tagesabschnitt von jetzt
--   3. Für Gold, was sich am Markt lohnt: Rohstoffe aus "Das kannst du farmen" (Preis, Trend, eigener Beruf); bevorzugt, was vor dem nächsten Termin gebraucht
--      wird und teurer wird. Der Terminbezug steht nur, wenn der Gegenstand in der eigenen Vorschlagsliste oder in einem bekannten Rezept dafür steht.
-- Nichts ist "magisch": wo die Daten fehlen, gibt es den Vorschlag nicht; sind alle drei leer, nennt eine Zeile den nächsten Schritt.
-- Der Vorschlag 1 und der Plan-Eintrag desselben Schritts schließen sich aus (Supply.claimed, vom Planner beachtet). Gelesen wird nur Gespeichertes (Sitzungen,
-- Preise, Bestand), im Kampf nichts.

local Compat = ns.Compat
local L = ns.L
local Hub = ns.Hub
local Theme = ns.Theme
local Prices = ns.Prices
local Supply = ns.Supply
local Calendar = ns.Calendar
local Materials = ns.Materials

local Today = {}
ns.FarmToday = Today

local SUPPLY_ICON = "Interface\\Icons\\INV_Potion_54" -- Annahme, im Spiel prüfen: diese Symbole gibt es
local SPOT_ICON = "Interface\\Icons\\INV_Misc_Map_01"
local MARKET_ICON = "Interface\\Icons\\INV_Misc_Coin_01"
local MIN_PERIOD_SECONDS = 300 -- wie in Auction/Page.lua (bestTimeOf)

local TOD_KEYS = { "todayTod1", "todayTod2", "todayTod3", "todayTod4" }
local COMP_KEYS = { alone = "goldCompAlone", few = "goldCompFew", many = "goldCompMany" }

local function now()
  return (type(time) == "function") and time() or 0
end

local function money(copper)
  return ns.formatMoney(copper)
end

-- "1 Std.", "1 Std. 20 Min.", "45 Min." (ohne "0 Min.")
local function durText(seconds)
  local minutes = math.floor((tonumber(seconds) or 0) / 60 + 0.5)
  local hours = math.floor(minutes / 60)
  minutes = minutes - hours * 60
  if hours == 0 then
    return string.format(L.todayDurM, math.max(1, minutes))
  elseif minutes == 0 then
    return string.format(L.todayDurH, hours)
  end
  return string.format(L.todayDurHM, hours, minutes)
end

local function join(parts)
  local out = {}
  for _, part in ipairs(parts) do
    if part then
      out[#out + 1] = part
    end
  end
  return table.concat(out, " ")
end

---------------------------------------------------------------------------
-- 1. Für deinen Vorrat
---------------------------------------------------------------------------

local function supplySuggestion()
  local top = Supply.topStep()
  if not top then
    return nil
  end
  local row, goal = top.row, top.goal
  local itemName = Supply.itemName(row.id)
  local craft = Supply.craftFor(row.id, row.lack, top.chars, top.me)
  local eventTitle = top.event and L[Calendar.byKey[top.event].title] or nil
  local whenText = top.event and Calendar.inText(top.days) or nil
  local priceEntry, priceInfo, what
  local where, why
  if craft then
    -- die Zutat, bei der das Sammeln oder Kaufen am meisten bringt (größter Wert aus fehlender Menge mal Preis; ohne Preis zählt die Menge)
    local pick
    for _, entry in ipairs(craft.reagents) do
      if entry.lack > 0 then
        local value = entry.price and entry.price.price * entry.lack or 0
        if not pick or value > pick.value or (value == pick.value and (entry.lack > pick.entry.lack or (entry.lack == pick.entry.lack and entry.id < pick.entry.id))) then
          pick = { entry = entry, value = value }
        end
      end
    end
    if pick then
      priceEntry = pick.entry
      what = Supply.itemName(pick.entry.id)
      if eventTitle then
        where = string.format(L.todayReagentDated, eventTitle, whenText, pick.entry.lack, what, row.lack, itemName)
      else
        where = string.format(L.todayReagent, pick.entry.lack, what, row.lack, itemName)
      end
      priceInfo = pick.entry.price
    else
      where = string.format(L.todayCraftReady, row.lack, itemName)
    end
  end
  if not where then
    what = itemName
    priceInfo = Supply.priceInfo(row.id)
    if eventTitle then
      where = string.format(L.todayItemDated, eventTitle, whenText, row.lack, itemName)
    else
      where = string.format(L.todayItem, row.lack, itemName)
    end
  end
  -- Die Zahl, auf der der Vorschlag beruht: der Preis am Auktionshaus (mit Trend) und ob man es selbst sammeln kann
  if priceInfo then
    if priceEntry and priceEntry.gather and priceEntry.gather.can then
      why = string.format(L.todayWhyGather, money(priceInfo.price), Supply.trendSuffix(priceInfo.trend))
    elseif priceEntry and priceEntry.gather and not priceEntry.gather.can then
      why = join({ string.format(L.todayWhyBuy, money(priceInfo.price), Supply.trendSuffix(priceInfo.trend)),
        string.format(L.todayWhySkill, L[Materials.PROFESSION_KEYS[priceEntry.gather.prof]], priceEntry.gather.skill) })
    else
      why = string.format(L.todayWhyBuy, money(priceInfo.price), Supply.trendSuffix(priceInfo.trend))
    end
  else
    why = L.todayWhyNoPrice
  end
  local uid = goal.uid
  -- Gegenstand und Zutaten dieses Vorschlags: der Markt-Vorschlag nennt sie nicht noch einmal
  local claim = { [row.id] = true }
  local recipe = Supply.recipeFor(row.id)
  for rid in pairs(recipe and recipe.reagents or {}) do
    claim[rid] = true
  end
  return {
    kind = "gold", icon = SUPPLY_ICON, today = true, which = "supply", itemID = row.id, uid = uid, stepKey = "item" .. row.id, claim = claim, subLines = 3,
    title = string.format(L.todayTitleSupply, goal.param), -- Name des Vorrats gehört dem Spieler
    where = where, reason = why, cardSub = join({ where, why }),
    action = function()
      Hub.showGoal(uid)
    end,
    actionText = L.todayBtnSupply,
    tip = { L.todayTipSupply },
  }
end

---------------------------------------------------------------------------
-- 2. Dein bester Platz jetzt
---------------------------------------------------------------------------

local function rateOfPeriod(row, period)
  local secs = (row.tod[period] and row.tod[period].s or 0) + (row.tod[period + 4] and row.tod[period + 4].s or 0)
  local value = (row.tod[period] and row.tod[period].v or 0) + (row.tod[period + 4] and row.tod[period + 4].v or 0)
  if secs >= MIN_PERIOD_SECONDS then
    return math.floor(value / secs * 3600)
  end
  return nil
end

local function startOrShow()
  local Farm = ns.Farm
  if not Farm.current() then
    local session, err = Farm.start()
    if not session then
      ns.print(L[err] or L.farmErrNoData)
    end
  end
  Hub.setTab("farm")
end

local function spotSuggestion()
  local Farm = ns.Farm
  local rows = Farm.spotRanking()
  local slot = Farm.todSlot(now())
  local period = slot and ((slot - 1) % 4) + 1 or nil
  local best, bestRate, usedPeriod
  if period then
    for _, r in ipairs(rows) do
      if r.enough and not r.other and not r.legacy then
        local rate = rateOfPeriod(r, period)
        if rate and rate > 0 and (not bestRate or rate > bestRate) then
          best, bestRate, usedPeriod = r, rate, true
        end
      end
    end
  end
  if not best then
    for _, r in ipairs(rows) do
      if r.enough and not r.other and r.perHour and r.perHour > 0 then
        best, bestRate = r, r.perHour
        break -- die Rangliste ist schon nach Gold pro Stunde geordnet
      end
    end
  end
  if not best then
    return nil
  end
  local rate = money(bestRate) .. " " .. L.goldPerHourShort
  local where
  if usedPeriod then
    where = string.format(L.todaySpotPeriod, L[TOD_KEYS[period]], best.name, rate)
  else
    where = string.format(L.todaySpot, best.name, rate)
  end
  local why = join({ best.comp and string.format(L.todaySpotComp, L[COMP_KEYS[best.comp]]) or nil, string.format(L.todaySpotBasis, durText(best.seconds)) })
  return {
    kind = "gold", icon = SPOT_ICON, today = true, which = "spot", subLines = 3,
    title = string.format(L.todayTitleGold, best.name), -- Gebiet und Teilgebiet gehören dem Spiel
    where = where, reason = why, cardSub = join({ where, why }),
    action = startOrShow, actionText = Farm.current() and L.todayBtnToFarm or L.todayBtnStart,
    tip = { L.todayTipSpot },
  }
end

---------------------------------------------------------------------------
-- 3. Was sich am Markt lohnt
---------------------------------------------------------------------------

-- Die Rohstoffe der kleinen Liste, die zu den Sammelberufen passen und einen Marktpreis haben: { id, name, price, trend, scans, material }
local function marketRows()
  local skills = Supply.gatherSkills()
  local out = {}
  for _, material in ipairs(Materials.list) do
    local skill = material.prof and skills[material.prof] or nil
    if material.prof == nil or (skill and skill.rank >= material.skill) then
      local price, source, _, info = Prices.value(material.id)
      local details = info and info.details
      if price and price > 0 and details and (info.market or source == "own") then
        out[#out + 1] = {
          id = material.id, name = details.name, price = price, trend = info.scan and info.scan.trend or "unknown", scans = Prices.scanCount(material.id),
          material = material,
        }
      end
    end
  end
  return out
end

-- Was die Vorschlagsliste und bekannte Rezepte vor dem nächsten Termin brauchen: Gegenstand -> { product (Nummer des Vorschlags), key, days }
local function neededBeforeEvent()
  local need = {}
  for _, upcoming in ipairs(Calendar.upcoming()) do
    local key = upcoming.event.key
    for _, item in ipairs(Calendar.items) do
      if (not item.events) or item.events[key] then
        local function mark(id)
          if not need[id] or upcoming.days < need[id].days then
            need[id] = { product = item.id, key = key, days = upcoming.days }
          end
        end
        mark(item.id)
        local recipe = Supply.recipeFor(item.id)
        if recipe then
          for rid in pairs(recipe.reagents) do
            mark(rid)
          end
        end
      end
    end
  end
  return need
end

local function marketSuggestion(exclude)
  -- ohne Preise (kein Scan, kein Auctionator) gibt es nichts zu raten, und es werden auch keine Gegenstandsdaten angefragt
  if not (Prices.hasFreshScan() or Compat.isAddOnLoaded("Auctionator")) then
    return nil
  end
  local rows = {}
  for _, r in ipairs(marketRows()) do
    if not (exclude and exclude[r.id]) then -- nichts, was der Vorrats-Vorschlag schon nennt
      rows[#rows + 1] = r
    end
  end
  if #rows == 0 then
    return nil
  end
  local need = neededBeforeEvent()
  local function rank(r)
    local up = r.trend == "up" and r.scans >= 2
    local before = need[r.id] ~= nil
    if before and up then
      return 1
    elseif before then
      return 2
    elseif up then
      return 3
    end
    return 4
  end
  table.sort(rows, function(a, b)
    local ra, rb = rank(a), rank(b)
    if ra ~= rb then
      return ra < rb
    end
    if ra <= 2 and need[a.id].days ~= need[b.id].days then
      return need[a.id].days < need[b.id].days
    end
    if a.price ~= b.price then
      return a.price > b.price
    end
    return a.id < b.id
  end)
  local r = rows[1]
  local up = r.trend == "up" and r.scans >= 2
  local where
  if up then
    -- "jetzt" ist der letzte Scan-Preis ohne Abzug, die Scan-Tage sind die früheren Tage des Mittels
    local latest = Prices.get(r.id)
    where = string.format(L.todayMarketUp, money(latest and latest.price or r.price), money(Prices.earlierMean(r.id) or r.price), math.max(1, r.scans - 1))
  else
    where = string.format(L.todayMarketPrice, money(r.price), Supply.trendSuffix(r.trend))
  end
  local why
  local mark = need[r.id]
  if mark then
    local product = Supply.itemName(mark.product)
    why = string.format(L.todayMarketNeed, product, L[Calendar.byKey[mark.key].title], Calendar.inText(mark.days))
  elseif r.material.prof then
    why = string.format(L.todayMarketProf, L[Materials.PROFESSION_KEYS[r.material.prof]], r.material.skill)
  else
    why = L.todayMarketCloth
  end
  return {
    kind = "gold", icon = MARKET_ICON, today = true, which = "market", itemID = r.id, subLines = 3,
    title = string.format(L.todayTitleGold, r.name), -- Name aus dem Spiel
    where = where, reason = why, cardSub = join({ where, why }),
    action = function()
      Hub.setTab("gold")
    end,
    actionText = L.todayBtnMarket,
    tip = { L.todayTipMarket },
  }
end

---------------------------------------------------------------------------
-- Zusammenstellen
---------------------------------------------------------------------------

local memo

function Today.invalidate()
  memo = nil
end

-- Die Vorschläge in fester Reihenfolge (höchstens drei). Im Kampf: keine (nichts wird gelesen). Zwischengespeichert, bis sich Ziele, Preise, Sitzungen oder
-- die Sprache ändern oder eine halbe Stunde vergeht (Termin und Tagesabschnitt).
function Today.suggestions()
  if ns.inCombat() or not ns.db then
    return {}
  end
  local stamp = math.floor(now() / 1800)
  if memo and memo.stamp == stamp then
    return memo.list
  end
  local list = {}
  local claimed
  for _, build in ipairs({ supplySuggestion, spotSuggestion, marketSuggestion }) do
    local ok, entry = ns.safe("today:suggest", build, claimed)
    if ok and type(entry) == "table" then
      list[#list + 1] = entry
      if entry.claim then
        claimed = entry.claim
      end
    end
  end
  memo = { stamp = stamp, list = list }
  return list
end

-- Der Abschnitt im Reiter Heute
function Today.collect(entries)
  entries[#entries + 1] = { kind = "heading", tone = "green", text = Hub.headingText(L.todayHead, L.todayHeadCaps) }
  Hub.explainNote(entries, L.todayExplain)
  local list = Today.suggestions()
  if #list == 0 then
    entries[#entries + 1] = { kind = "note", text = L.todayEmpty }
    return
  end
  for _, entry in ipairs(list) do
    entries[#entries + 1] = entry
  end
end

-- Die Zeile im Reiter Gold: dort steht nur der Verweis auf den Reiter Heute
function Today.goldLink()
  return {
    kind = "gold", icon = MARKET_ICON, today = true, pointer = "today", which = "link", title = L.todayLinkTitle, where = L.todayLinkWhere, reason = "", cardSub = L.todayLinkWhere,
    action = function()
      Hub.setTab("today")
    end,
    actionText = L.todayBtnToToday,
    actionTip = string.format(L.pointerGoTip, L.tabToday),
    tip = { L.todayLinkTitle, L.todayLinkWhere },
  }
end

ns.Goals.addListener(Today.invalidate)
ns.Farm.addListener(Today.invalidate)
Prices.addListener(Today.invalidate)
ns.addHook("language", Today.invalidate)
