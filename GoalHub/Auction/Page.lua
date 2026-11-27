local ADDON, ns = ...

-- Reiter "Gold" im Hauptfenster (0.10.0). Oben ein fester Kopf (Stand der Preise, Knopf "Preise scannen", Fortschritt), darunter die gewohnte
-- Liste des Hauptfensters mit drei Abschnitten: "Das hast du schon" (grün), "Das kannst du farmen" (blau) und "Aus deinen Farm-Sitzungen" (ocker).
-- Die Zeilen sind Karten der Art "gold" (gezeichnet von Hub.lua mit Hilfe dieser Datei). Gerechnet wird nur aus den gespeicherten Daten
-- (Preisspeicher, Taschen, Bank, Berufe, Farm-Sitzungen); im Kampf öffnet das Hauptfenster nicht. GoalHub kauft, bietet und verkauft nie.
-- Jede Zahl sagt, woher sie kommt (Tooltip): Preisquelle, Alter, Abzug.
-- 0.11.1: Alle Stückwerte kommen aus der einen Bewertung Prices.value (eigener Preis, graue Qualität Händlerpreis, sonst das Größere aus Marktpreis
-- mal 0,95 und Händlerpreis): dieselbe wie in der Farm-Sitzung und im Farmfenster. Die Werte der Sitzungen sind zwischengespeichert.

local Compat = ns.Compat
local L = ns.L
local Theme = ns.Theme
local Hub = ns.Hub
local Prices = ns.Prices
local Scan = ns.Scan
local Materials = ns.Materials
local kit = Hub.kit

local makeText, newButton, setButtonText, attachTip = kit.makeText, kit.newButton, kit.setButtonText, kit.attachTip

local Page = { cache = nil, allSpots = false }
ns.GoldPage = Page

local ui = {}
Page.ui = ui

local GENERIC_ICON = "Interface\\Icons\\INV_Misc_Bag_07" -- Annahme, im Spiel prüfen: diese Symbole gibt es
local SESSION_ICON = "Interface\\Icons\\INV_Misc_Coin_01"
local MAX_HAVE = 30 -- so viele Zeilen zeigt "Das hast du schon" höchstens
local MAX_FARM = 12
local MAX_SESS = 10
local FEW = 5 -- bis so viele im Angebot: "nur N im Angebot"
local MANY = 100 -- ab so vielen: "viel Angebot"
local MIN_RATE_SECONDS = 60
local ROUGH_SECONDS = 1800 -- unter einer halben Stunde bleibt eine Schätzung grob

local function now()
  return (type(time) == "function") and time() or 0
end

local function money(copper)
  return Theme.moneyText(copper, false, 11)
end

-- Uhrzeit eines Zeitpunkts ("14:32" / "02:32 PM")
local function timeOf(stamp)
  if type(date) ~= "function" then
    return ""
  end
  local ok, text = pcall(date, L.goldTimeFmt, stamp)
  return (ok and type(text) == "string") and text or ""
end

local function trendText(kind)
  if kind == "up" then
    return Theme.coloredText(L.goldTrendUp, "doneText")
  elseif kind == "down" then
    return Theme.coloredText(L.goldTrendDown, "error")
  elseif kind == "stable" then
    return L.goldTrendStable
  end
  return nil
end

local function supplyText(qty)
  if type(qty) ~= "number" or qty <= 0 then
    return nil
  end
  if qty <= FEW then
    return string.format(L.goldSupplyFew, qty)
  elseif qty >= MANY then
    return string.format(L.goldSupplyMany, qty)
  end
  return string.format(L.goldSupply, qty)
end

-- Gegenstandsklassen Waffe (2) und Rüstung (4): hier fasst der Scan Varianten mit Zusatz ("… des Bären") zum niedrigsten Preis zusammen
local CLASS_WEAPON, CLASS_ARMOR = 2, 4

-- Woher ein Preis kommt, in einem Satz (Tooltip); bei Ausrüstung kommt ein Hinweis dazu. info: die vierte Angabe von Prices.value
local function sourceLine(source, info)
  local line
  if source == "scan" and info and info.scan then
    line = string.format(L.goldSrcScan, Hub.ageText(info.scan.seen, "goldStatusNone"))
  elseif source == "auctionator" then
    line = L.goldSrcAuctionator
  elseif source == "own" then
    line = L.goldSrcOwn
  else
    line = L.goldSrcVendor
  end
  local details = info and info.details
  if info and info.market and details and (details.classID == CLASS_WEAPON or details.classID == CLASS_ARMOR) then
    line = line .. " " .. L.goldSrcGearNote
  end
  return line
end

-- Die Teile einer Zeile nach "·" zusammenfügen; fehlende Teile (nil) entfallen
local function join(parts)
  local out = {}
  for i = 1, #parts do
    if parts[i] then
      out[#out + 1] = parts[i]
    end
  end
  return table.concat(out, " · ")
end

-- Gibt es irgendeine Quelle für Marktpreise?
local function hasPrices()
  return Prices.hasFreshScan() or Compat.isAddOnLoaded("Auctionator")
end

---------------------------------------------------------------------------
-- Daten der Abschnitte
---------------------------------------------------------------------------

local function charKeys()
  local keys = {}
  for key, rec in pairs(ns.db and ns.db.chars or {}) do
    if type(rec) == "table" then
      keys[#keys + 1] = key
    end
  end
  local me = ns.charKey()
  table.sort(keys, function(a, b)
    if (a == me) ~= (b == me) then
      return a == me
    end
    return a < b
  end)
  return keys
end

-- "Das hast du schon": Gegenstände (ungebunden) in Taschen und Bank aller bekannten Charaktere, die im Auktionshaus mehr bringen als beim Händler
local function haveEntries()
  local out, total = {}, 0
  local minValue = ns.db and ns.db.settings.minValue or 10000
  local items, order = {}, {}
  for _, key in ipairs(charKeys()) do
    local rec = ns.db.chars[key]
    for _, container in ipairs({ "bags", "bank" }) do
      for _, item in ipairs(rec[container] or {}) do
        if type(item.id) == "number" and item.bound == false and not item.isQuestItem and not item.startsQuest then
          local t = items[item.id]
          if not t then
            t = { count = 0, chars = {}, charOrder = {}, link = item.link }
            items[item.id] = t
            order[#order + 1] = item.id
          end
          local c = t.chars[key]
          if not c then
            c = { bags = 0, bank = 0 }
            t.chars[key] = c
            t.charOrder[#t.charOrder + 1] = key
          end
          local n = item.count or 1
          t.count = t.count + n
          c[container] = c[container] + n
        end
      end
    end
  end
  for _, id in ipairs(order) do
    local t = items[id]
    local unit, source, _, vinfo = Prices.value(id)
    local details = vinfo.details
    -- 0.16.1: was ein Raid-Vorrat noch braucht (Supply.reserveMap), steht hier nicht; nur der Überschuss darüber
    local count = t.count - (ns.Supply and ns.Supply.reserveOf(id) or 0)
    -- Im Auktionshaus (oder nach deinem eigenen Preis) mehr wert als beim Händler: der Stückwert liegt über dem Händlerpreis
    if count > 0 and details and unit and (source == "scan" or source == "auctionator" or source == "own") and unit > (vinfo.vendor or 0) then
      local net = unit * count
      local price = vinfo.market or unit -- je Stück vor dem Abzug (bei deinem eigenen Preis: der Preis selbst)
      local info = vinfo.scan
      if net >= minValue then
        local places = {}
        local me = ns.charKey()
        for _, key in ipairs(t.charOrder) do
          local c = t.chars[key]
          local parts = {}
          if c.bags > 0 then
            parts[#parts + 1] = string.format(L.goldPlaceBags, c.bags)
          end
          if c.bank > 0 then
            parts[#parts + 1] = string.format(L.goldPlaceBank, c.bank)
          end
          local text = table.concat(parts, ", ")
          if key ~= me then
            local rec = ns.db.chars[key]
            text = string.format(L.goldPlaceChar, rec.name or key, text)
          end
          if #places < 3 then
            places[#places + 1] = text
          end
        end
        total = total + 1
        local trend = info and info.trend or "unknown"
        out[#out + 1] = {
          kind = "gold", id = id, name = details.name, icon = details.texture or Compat.itemIcon(id), quality = details.quality, link = t.link or details.link,
          net = net, canShow = true,
          title = string.format(L.goldHaveTitle, details.name, count),
          where = string.format(L.goldHaveWhere, table.concat(places, "; "), money(price)),
          reason = join({ string.format(L.goldHaveReason, money(net)), trendText(trend), info and supplyText(info.qty) or nil }),
          cardValue = money(net), -- Dunkel: der Erlös rechtsbündig in der Wertespalte, links Ort, Trend und Angebot
          cardSub = join({ table.concat(places, "; "), trendText(trend), info and supplyText(info.qty) or nil }),
          tip = { L.goldTipHave, sourceLine(source, vinfo) },
        }
      end
    end
  end
  table.sort(out, function(a, b)
    if a.net ~= b.net then
      return a.net > b.net
    end
    return a.id < b.id
  end)
  local shown = {}
  for i = 1, math.min(#out, MAX_HAVE) do
    shown[i] = out[i]
  end
  return shown, total
end

-- Der beste Stand je Sammelberuf über alle bekannten Charaktere: Beruf -> { rank, char }
local function gatherSkills()
  local best = {}
  for _, key in ipairs(charKeys()) do
    for _, profession in ipairs(ns.db.chars[key].professions or {}) do
      local prof = Materials.professionOf(profession)
      if prof and type(profession.rank) == "number" and (not best[prof] or profession.rank > best[prof].rank) then
        best[prof] = { rank = profession.rank, char = key }
      end
    end
  end
  return best
end

-- "Das kannst du farmen": Rohstoffe, die zu den Sammelberufen und der Fertigkeit passen, nach Stückpreis
local function farmEntries()
  local skills = gatherSkills()
  local any = next(skills) ~= nil
  local out = {}
  for _, material in ipairs(Materials.list) do
    local skill = material.prof and skills[material.prof] or nil
    if material.prof == nil or (skill and skill.rank >= material.skill) then
      local price, source, _, vinfo = Prices.value(material.id)
      local details = vinfo.details
      local info = vinfo.scan
      if price and price > 0 and details and (vinfo.market or source == "own") then
        local where
        if material.prof then
          where = string.format(L.goldFarmWhere, L[Materials.PROFESSION_KEYS[material.prof]], material.skill, money(price))
        else
          where = string.format(L.goldFarmCloth, money(price))
        end
        out[#out + 1] = {
          kind = "gold", id = material.id, name = details.name, icon = details.texture or Compat.itemIcon(material.id), quality = details.quality,
          link = details.link, price = price, trend = info and info.trend or "unknown",
          title = details.name,
          where = where,
          reason = join({ trendText(info and info.trend or "unknown"), info and supplyText(info.qty) or nil }),
          cardValue = money(price),
          cardSub = join({ material.prof and string.format(L.goldFarmSub, L[Materials.PROFESSION_KEYS[material.prof]], material.skill) or L.goldClothSub,
            trendText(info and info.trend or "unknown"), info and supplyText(info.qty) or nil }),
          tip = { L.goldTipFarm, sourceLine(source, vinfo) },
        }
      end
    end
  end
  table.sort(out, function(a, b)
    if a.price ~= b.price then
      return a.price > b.price
    end
    return a.id < b.id
  end)
  local shown = {}
  for i = 1, math.min(#out, MAX_FARM) do
    shown[i] = out[i]
  end
  return shown, any
end

-- Preis eines Gegenstands (0.11.1): derselbe wie im Farmfenster, der Wert, den die Sitzung führt (eigener Preis vor Sitzungspreis, Farm.sessionUnit).
-- "Preise neu berechnen" (Farm.recalc) holt die heutigen Preise in die Sitzung.
local todayUnit = function(id, entry)
  return (ns.Farm.sessionUnit(entry, id))
end

-- Wert einer beendeten Sitzung mit dem Preis, den die Sitzung führt, aufgeteilt nach Gebiet. Liefert { byZone, unknown, total }.
local function sessionValue(s)
  local skip = ns.db.farmIgnored or {}
  local spend = ns.Farm.settings().spend == true
  local byZone, unknown = {}, 0
  local function add(zone, amount)
    if zone then
      byZone[zone] = (byZone[zone] or 0) + amount
    else
      unknown = unknown + amount
    end
  end
  for id, entry in pairs(s.loot or {}) do
    if not skip[id] then
      local unit = todayUnit(id, entry)
      local count = entry.count or 0
      local keep = count > 0 and math.max(0, count - (entry.sold or 0)) / count or 0
      local named = 0
      for zone, n in pairs(entry.zones or {}) do
        add(zone, n * keep * unit)
        named = named + n
      end
      add(nil, math.max(0, count - named) * keep * unit)
    end
  end
  for id, entry in pairs(s.other and s.other.ids or {}) do
    if not skip[id] then
      add(nil, (entry.n or 0) * todayUnit(id, entry))
    end
  end
  add(nil, s.other and s.other.restValue or 0)
  -- Münzen und Verkäufe: nach Gebiet, was das Gebiet kennt; der Rest ist "unbekannt"
  -- 0.11.1: Ausgaben zählen wie im Farmfenster ("Ausgaben abziehen")
  local parts = { { s.coins or 0, s.coinsZ, 1 }, { s.vendor or 0, s.vendorZ, 1 } }
  if spend then
    parts[3] = { s.spent or 0, s.spentZ, -1 }
  end
  for _, pair in ipairs(parts) do
    local total, zones, sign = pair[1], pair[2] or {}, pair[3]
    local named = 0
    for zone, amount in pairs(zones) do
      add(zone, amount * sign)
      named = named + amount
    end
    add(nil, math.max(0, total - named) * sign)
  end
  local total = unknown
  for _, v in pairs(byZone) do
    total = total + v
  end
  return { byZone = byZone, unknown = unknown, total = math.floor(total + 0.5) }
end
Page.sessionValue = sessionValue

-- "Aus deinen Farm-Sitzungen": je Gebiet (sonst je Sitzungsname) der Wert der Sitzung (Preis der Sitzung) und Gold pro Stunde.
-- 0.11.1: zwischengespeichert, bis sich etwas an den Sitzungen (Farm.rev; auch eigene Preise, Ignoriertes, Ausgaben-Schalter) oder an den Preisen
-- (priceRev, vom Preisspeicher gemeldet) ändert oder die Sprache wechselt.
local priceRev = 0
local sessionCache

local function sessionEntries()
  local spend = ns.Farm.settings().spend == true
  local cache = sessionCache
  if cache and cache.rev == ns.Farm.rev and cache.prices == priceRev and cache.spend == spend then
    return cache.shown, cache.total
  end
  local groups, order = {}, {}
  local function group(key, name)
    local g = groups[key]
    if not g then
      g = { name = name, seconds = 0, value = 0, sessions = {}, count = 0 }
      groups[key] = g
      order[#order + 1] = key
    end
    return g
  end
  local function touch(g, s)
    if not g.sessions[s.id] then
      g.sessions[s.id] = true
      g.count = g.count + 1
    end
  end
  for _, s in ipairs(ns.Farm.list()) do
    if s.state == "ended" then
      local secs = ns.Farm.seconds(s)
      local value = sessionValue(s)
      local zsecs = s.zsecs or {}
      local zsum = 0
      for _, t in pairs(zsecs) do
        zsum = zsum + t
      end
      if zsum <= 0 then
        local g = group("n:" .. tostring(ns.Farm.displayName(s)), ns.Farm.displayName(s))
        g.seconds, g.value = g.seconds + secs, g.value + value.total
        touch(g, s)
      else
        local named = 0
        for zone, t in pairs(zsecs) do
          local g = group("z:" .. zone, zone)
          g.seconds, g.value = g.seconds + t, g.value + (value.byZone[zone] or 0)
          touch(g, s)
          named = named + t
        end
        for zone, v in pairs(value.byZone) do
          if not zsecs[zone] then
            local g = group("z:" .. zone, zone)
            g.value = g.value + v
            touch(g, s)
          end
        end
        -- Was kein Gebiet trägt (Verkäufe, Sonstiges), verteilt sich nach der Zeit auf die Gebiete der Sitzung
        if named > 0 then
          for zone, t in pairs(zsecs) do
            local g = group("z:" .. zone, zone)
            g.value = g.value + value.unknown * t / named
          end
        end
      end
    end
  end
  local out = {}
  for _, key in ipairs(order) do
    local g = groups[key]
    local rate = g.seconds >= MIN_RATE_SECONDS and math.floor(g.value / g.seconds * 3600) or nil
    local duration = ns.Farm.durationText(g.seconds)
    local conf
    if g.count == 1 then
      conf = string.format(L.goldConfOne, duration)
    elseif g.seconds < ROUGH_SECONDS then
      conf = string.format(L.goldConfFew, g.count, duration)
    else
      conf = string.format(L.goldConfMany, g.count, duration)
    end
    out[#out + 1] = {
      kind = "gold", icon = SESSION_ICON, rate = rate, value = math.floor(g.value), key = key,
      title = g.name, -- Gebiet und Sitzungsname gehören dem Spiel bzw. dem Spieler
      where = rate and string.format(L.goldSessWhere, money(rate)) or L.goldSessNoRate,
      reason = join({ string.format(L.goldSessValue, money(math.floor(g.value))), conf }),
      cardValue = rate and (money(rate) .. " " .. L.goldPerHourShort) or nil,
      cardSub = join({ rate and string.format(L.goldSessValue, money(math.floor(g.value))) or L.goldSessNoRate, conf }),
      tip = { L.goldTipSess, conf },
    }
  end
  table.sort(out, function(a, b)
    if (a.rate or -1) ~= (b.rate or -1) then
      return (a.rate or -1) > (b.rate or -1)
    end
    if a.value ~= b.value then
      return a.value > b.value
    end
    return a.key < b.key
  end)
  local shown = {}
  for i = 1, math.min(#out, MAX_SESS) do
    shown[i] = out[i]
  end
  sessionCache = { rev = ns.Farm.rev, prices = priceRev, spend = spend, shown = shown, total = #out }
  return shown, #out
end

---------------------------------------------------------------------------
-- Auswertung der Farmplätze (0.16.0): Ausbeute, Farmplätze, Sitzungen, beste Zeiten
-- Alles aus den gespeicherten Farm-Sitzungen (Farm.periodTotals, Farm.spotRanking, Farm.timeSlots), nichts aus dem Spiel; im Kampf öffnet das
-- Fenster nicht. Die Zeilen sind Karten der Art "gold" wie die übrigen Abschnitte; entry.bar ist ein Balken (0 bis 1), entry.action ein Knopf,
-- entry.sessionId macht die Zeile klickbar (öffnet die Sitzung im Reiter Farmen).
---------------------------------------------------------------------------

local MAX_SPOTS_SHOWN = 10
local MAX_FSESS_SHOWN = 10
local SPOT_ICON = "Interface\\Icons\\INV_Misc_Map_01" -- Annahme, im Spiel prüfen: diese Symbole gibt es
local TIME_ICON = "Interface\\Icons\\INV_Misc_PocketWatch_01"
local TOD_KEYS = { "goldTod1", "goldTod2", "goldTod3", "goldTod4" }
local DENS_KEYS = { dense = "goldDensDense", medium = "goldDensMedium", thin = "goldDensThin" }
local COMP_KEYS = { alone = "goldCompAlone", few = "goldCompFew", many = "goldCompMany" }

local function openFarmTab()
  Hub.setTab("farm")
end

local function minutesNeeded()
  return math.floor(ns.Farm.SPOT_MIN_SECONDS / 60)
end

local function rateText(perHour)
  return money(perHour) .. " " .. L.goldPerHourShort
end

-- Ausbeute: heute, 7 Tage, insgesamt
local function dashEntries(entries)
  local Farm = ns.Farm
  entries[#entries + 1] = { kind = "heading", tone = "green", text = Hub.headingText(L.goldHeadDash, L.goldHeadDashCaps) }
  Hub.explainNote(entries, L.goldDashExplain)
  if #Farm.list() == 0 then
    entries[#entries + 1] = {
      kind = "gold", icon = SESSION_ICON, title = L.goldDashEmptyTitle, where = L.goldDashEmptyShort, reason = "", cardSub = L.goldDashEmptyShort,
      action = openFarmTab, actionText = L.goldBtnToFarm, tip = { L.goldDashEmptyTitle, L.goldDashEmptyHint },
    }
    return false
  end
  local totals = Farm.periodTotals()
  for _, def in ipairs({ { "today", "goldDashToday" }, { "week", "goldDashWeek" }, { "all", "goldDashAll" } }) do
    local sum = totals[def[1]]
    local title = L[def[2]]
    if sum.sessions == 0 then
      entries[#entries + 1] = { kind = "gold", icon = SESSION_ICON, title = title, where = L.goldDashNone, reason = "", cardSub = L.goldDashNone, tip = { title, L.goldDashNone } }
    else
      local where = string.format(L.goldDashWhere, money(sum.gold), Farm.durationText(sum.seconds))
      local counts
      if not sum.killsKnown then
        counts = string.format(L.goldDashCountsNoKills, sum.items)
      elseif sum.killsMissing then
        counts = string.format(L.goldDashCountsPartial, sum.kills, sum.items) -- 0.16.1: ältere Sitzungen kennen keine Gegnerzahl
      else
        counts = string.format(L.goldDashCounts, sum.kills, sum.items)
      end
      entries[#entries + 1] = {
        kind = "gold", icon = SESSION_ICON, title = title, where = where, reason = counts,
        cardValue = sum.perHour and rateText(sum.perHour) or nil, cardSub = join({ where, counts }), tip = { title, where, counts },
      }
    end
  end
  return true
end

-- Die beste Tageszeit eines Platzes (Name und Gold pro Stunde) aus seinen Tagesabschnitten, oder nil
local function bestTimeOf(row)
  local best, bestRate
  for period = 1, 4 do
    local secs = (row.tod[period] and row.tod[period].s or 0) + (row.tod[period + 4] and row.tod[period + 4].s or 0)
    local value = (row.tod[period] and row.tod[period].v or 0) + (row.tod[period + 4] and row.tod[period + 4].v or 0)
    if secs >= 300 then
      local rate = math.floor(value / secs * 3600)
      if not bestRate or rate > bestRate then
        best, bestRate = period, rate
      end
    end
  end
  if best then
    return L[TOD_KEYS[best]], bestRate
  end
  return nil
end

local function spotTip(r)
  local Farm = ns.Farm
  local lines
  if r.legacy or r.killsDoubt then
    -- 0.16.1: ältere Sitzungen und zweifelhafte Zahlen: keine Gegnerzahl, sondern "unbekannt"
    lines = { r.name, string.format(L.goldTipSpotBasisNoKills, Farm.durationText(r.seconds), r.visits, r.items) }
  else
    lines = { r.name, string.format(L.goldTipSpotBasis, Farm.durationText(r.seconds), r.visits, r.kills, r.items) }
  end
  if r.comp then
    lines[#lines + 1] = string.format(L.goldTipSpotComp, r.withOthers, r.probes, r.maxOthers)
  else
    lines[#lines + 1] = L.goldTipSpotCompNone
  end
  if r.tapped > 0 then
    lines[#lines + 1] = string.format(L.goldTipSpotTapped, r.tapped)
  end
  if r.legacy then
    lines[#lines + 1] = L.goldSpotLegacy
  else
    lines[#lines + 1] = L.goldTipSpotKills
  end
  local timeName, timeRate = bestTimeOf(r)
  if timeName then
    lines[#lines + 1] = string.format(L.goldTipSpotTime, timeName, money(timeRate))
  end
  if #r.topTypes > 0 then
    local parts = {}
    for i = 1, math.min(3, #r.topTypes) do
      parts[#parts + 1] = string.format(L.farmTypeNameCount, r.topTypes[i].key, r.topTypes[i].n) -- Typnamen kommen aus dem Spiel
    end
    lines[#lines + 1] = string.format(L.goldTipSpotTypes, table.concat(parts, ", "))
  end
  lines[#lines + 1] = r.enough and L.goldTipSpotEstimate or string.format(L.goldTipSpotFew, minutesNeeded())
  return lines
end

-- Deine Farmplätze: die Rangliste nach Gold pro Stunde
local function spotEntries(entries)
  local Farm = ns.Farm
  local rows = Farm.spotRanking()
  entries[#entries + 1] = { kind = "heading", tone = "blue", text = Hub.headingText(L.goldHeadSpots, L.goldHeadSpotsCaps), count = #rows }
  Hub.explainNote(entries, L.goldSpotsExplain)
  if #rows == 0 then
    entries[#entries + 1] = { kind = "note", text = L.goldSpotsEmpty }
    return
  end
  local best = 0
  for _, r in ipairs(rows) do
    if r.enough and r.perHour and r.perHour > best then
      best = r.perHour
    end
  end
  local rank = 0
  local shownCount = Page.allSpots and #rows or math.min(#rows, MAX_SPOTS_SHOWN)
  for i = 1, shownCount do
    local r = rows[i]
    local counted = r.enough and r.perHour ~= nil and not r.other
    if counted then
      rank = rank + 1
    end
    local parts = {}
    local sub
    if r.enough and r.perHour then
      if r.legacy then
        parts[#parts + 1] = L.goldSpotLegacy
      else
        if r.density then
          parts[#parts + 1] = string.format(L.goldSpotDens, L[DENS_KEYS[r.density]], r.killsPerHour)
        else
          parts[#parts + 1] = L.goldSpotNoKills
        end
        if r.idleShare then
          parts[#parts + 1] = string.format(L.goldSpotIdle, math.floor(r.idleShare * 100 + 0.5))
        end
        parts[#parts + 1] = r.comp and L[COMP_KEYS[r.comp]] or L.goldCompUnknown
      end
      sub = join(parts)
    else
      sub = string.format(L.goldSpotFew, ns.Farm.durationText(r.seconds), minutesNeeded())
    end
    local good = r.enough and r.perHour ~= nil
    entries[#entries + 1] = {
      kind = "gold", icon = SPOT_ICON, title = counted and string.format(L.goldSpotTitle, rank, r.name) or r.name, -- Gebiet und Teilgebiet gehören dem Spiel
      where = good and rateText(r.perHour) or "", reason = sub, cardValue = good and rateText(r.perHour) or nil, cardSub = sub,
      bar = (good and best > 0) and math.max(0, r.perHour) / best or nil, tip = spotTip(r),
    }
  end
  if #rows > MAX_SPOTS_SHOWN then
    -- "Alle zeigen" klappt die ganze Liste auf (und wieder zu)
    local title = Page.allSpots and string.format(L.goldSpotsShown, #rows) or string.format(L.goldSpotsMore, #rows - MAX_SPOTS_SHOWN)
    entries[#entries + 1] = {
      kind = "gold", icon = SPOT_ICON, title = title, where = "", reason = "", cardSub = "", tip = { title, L.goldTipAll },
      action = function()
        Page.allSpots = not Page.allSpots
        Hub.refresh()
      end,
      actionText = Page.allSpots and L.goldBtnLess or L.goldBtnAll,
      actionTip = L.goldTipAll,
    }
  end
end

-- Deine Sitzungen: die neuesten zuerst, ein Klick öffnet sie im Reiter Farmen
local function sessionListEntries(entries)
  local Farm = ns.Farm
  local list = Farm.list()
  entries[#entries + 1] = { kind = "heading", tone = "ochre", text = Hub.headingText(L.goldHeadFSess, L.goldHeadFSessCaps), count = #list }
  Hub.explainNote(entries, L.goldFSessExplain)
  for i = 1, math.min(#list, MAX_FSESS_SHOWN) do
    local s = list[i]
    local st = Farm.stats(s)
    local kills, killsKnown = Farm.sessionKills(s)
    local tag = (s.state == "running" and L.goldFSessRunning) or (s.state == "paused" and L.goldFSessPaused) or nil
    local title = Farm.displayName(s) -- der Name gehört dem Spieler
    -- Datum und Ort stehen schon im Vorschlag für den Namen ("Gebiet · Datum"): nur wer die Sitzung umbenannt hat, bekommt sie zusätzlich
    local place = (title ~= Farm.proposeName(s)) and string.format(L.farmSessWhere, Farm.dateText(s.started), s.zone or L.farmZoneUnknown) or ""
    local total = string.format(L.goldDashWhere, money(st.total), Farm.durationText(st.seconds))
    local counts = killsKnown and string.format(L.goldDashCounts, kills, st.itemCount or 0) or string.format(L.goldDashCountsNoKills, st.itemCount or 0)
    if tag then
      title = title .. " (" .. tag .. ")"
    end
    local tipLines = { title }
    if place ~= "" then
      tipLines[#tipLines + 1] = place
    end
    tipLines[#tipLines + 1] = total
    tipLines[#tipLines + 1] = counts
    tipLines[#tipLines + 1] = L.goldTipFSess
    entries[#entries + 1] = {
      kind = "gold", icon = SESSION_ICON, title = title, where = place, reason = join({ total, counts }), sessionId = s.id,
      cardValue = st.perHour and rateText(st.perHour) or nil, cardSub = join({ place ~= "" and place or false, total, counts }), tip = tipLines,
    }
  end
  if #list > MAX_FSESS_SHOWN then
    entries[#entries + 1] = { kind = "more", count = #list - MAX_FSESS_SHOWN }
  end
end

-- Beste Zeiten: die vier Tagesabschnitte im Vergleich
local function timeEntries(entries)
  local Farm = ns.Farm
  local slots = Farm.timeSlots()
  entries[#entries + 1] = { kind = "heading", tone = "green", text = Hub.headingText(L.goldHeadTimes, L.goldHeadTimesCaps) }
  Hub.explainNote(entries, L.goldTimesExplain)
  local any, best = false, 0
  for _, slot in ipairs(slots) do
    if slot.seconds >= 60 then
      any = true
    end
    if slot.enough and slot.perHour and slot.perHour > best then
      best = slot.perHour
    end
  end
  if not any then
    entries[#entries + 1] = { kind = "note", text = L.goldTimesEmpty }
    return
  end
  for period, slot in ipairs(slots) do
    local title = L[TOD_KEYS[period]]
    local good = slot.enough and slot.perHour ~= nil
    local sub = good and string.format(L.goldTimesSub, Farm.durationText(slot.seconds), slot.kills)
      or string.format(L.goldSpotFew, Farm.durationText(slot.seconds), minutesNeeded())
    local function part(p)
      return p.perHour and rateText(p.perHour) or L.goldTipTimesNone
    end
    entries[#entries + 1] = {
      kind = "gold", icon = TIME_ICON, title = title, where = good and rateText(slot.perHour) or "", reason = sub, cardValue = good and rateText(slot.perHour) or nil,
      cardSub = sub, bar = (good and best > 0) and math.max(0, slot.perHour) / best or nil,
      tip = { title, sub, string.format(L.goldTipTimes, part(slot.weekday), part(slot.weekend)) },
    }
  end
end

-- Die Seite zeigt zuerst die Auswertung der Farm-Sitzungen (nur, wenn es welche gibt: sonst steht dort der Weg zum Reiter Farmen), danach das
-- Bisherige (Das hast du schon, Das kannst du farmen, Aus deinen Farm-Sitzungen).
local function summaryEntries(entries)
  -- 0.16.1: "Was farme ich heute?" steht im Reiter Heute; hier nur der Verweis darauf
  if ns.FarmToday then
    entries[#entries + 1] = ns.FarmToday.goldLink()
  end
  if dashEntries(entries) then
    spotEntries(entries)
    ns.FarmPage.typeEntries(entries) -- 0.16.2: die Gegnertypen sind aus dem Reiter Farmen hierher umgezogen
    timeEntries(entries)
    sessionListEntries(entries)
  end
end

-- Öffnet eine Sitzung im Reiter Farmen (auch eine, die gerade läuft: dann zeigt der Reiter die laufende)
function Page.openSession(id)
  if type(id) ~= "string" or not ns.Farm.byId(id) then
    return
  end
  if ns.FarmPage then
    ns.FarmPage.state.viewId = id
  end
  ns.Farm.settings().scope = "this"
  Hub.setTab("farm")
end

---------------------------------------------------------------------------
-- Liste (Einträge für Hub.collect)
---------------------------------------------------------------------------

function Page.collect(entries)
  local data = Page.cache
  if not (Scan.isRunning() and data) then
    local have, haveTotal = haveEntries()
    local farm, anyGatherer = farmEntries()
    local sessions, sessionTotal = sessionEntries()
    data = { have = have, haveTotal = haveTotal, farm = farm, anyGatherer = anyGatherer, sessions = sessions, sessionTotal = sessionTotal }
    Page.cache = data
  end
  local priced = hasPrices()
  summaryEntries(entries) -- 0.16.0: zuerst die Auswertung der Farm-Sitzungen
  local function noteAndRows(rows, emptyKey)
    if #rows == 0 then
      entries[#entries + 1] = { kind = "note", text = priced and L[emptyKey] or L.goldNoPrices }
    end
    for _, row in ipairs(rows) do
      entries[#entries + 1] = row
    end
  end
  entries[#entries + 1] = { kind = "heading", tone = "green", text = Hub.headingText(L.goldHeadHave, L.goldHeadHaveCaps), count = data.haveTotal }
  Hub.explainNote(entries, L.goldHaveExplain) -- Dunkel: Erklärung im Tooltip des Balkens (?)
  noteAndRows(data.have, "goldHaveEmpty")
  if data.haveTotal > #data.have then
    entries[#entries + 1] = { kind = "more", count = data.haveTotal - #data.have }
  end
  entries[#entries + 1] = { kind = "heading", tone = "blue", text = Hub.headingText(L.goldHeadFarm, L.goldHeadFarmCaps), count = #data.farm }
  Hub.explainNote(entries, L.goldFarmExplain)
  if not data.anyGatherer then
    entries[#entries + 1] = { kind = "note", text = L.goldFarmNoProf }
  end
  if #data.farm == 0 and data.anyGatherer then
    entries[#entries + 1] = { kind = "note", text = priced and L.goldFarmEmpty or L.goldNoPrices }
  elseif #data.farm == 0 and not priced then
    entries[#entries + 1] = { kind = "note", text = L.goldNoPrices }
  end
  for _, row in ipairs(data.farm) do
    entries[#entries + 1] = row
  end
  entries[#entries + 1] = { kind = "heading", tone = "ochre", text = Hub.headingText(L.goldHeadSess, L.goldHeadSessCaps), count = data.sessionTotal }
  Hub.explainNote(entries, L.goldSessExplain)
  if #data.sessions == 0 then
    entries[#entries + 1] = { kind = "note", text = L.goldSessEmpty }
  end
  for _, row in ipairs(data.sessions) do
    entries[#entries + 1] = row
  end
  return entries
end

---------------------------------------------------------------------------
-- Zeilen (Hub.fillRow ruft das auf)
---------------------------------------------------------------------------

function Page.fill(row, entry)
  row.icon:Show()
  row.icon:SetTexture(entry.icon or GENERIC_ICON)
  Theme.tintIcon(row.icon, entry.quality)
  Hub.placeButtons(row, "default")
  row.title:SetText(entry.title) -- Name aus dem Spiel, Gebiet oder Sitzungsname
  row.where:SetText(entry.where or "")
  row.reason:SetText(entry.reason or "")
  local hasButton = entry.canShow or entry.action
  local width = hasButton and 340 or 440
  row.title:SetWidth(width)
  row.where:SetWidth(width)
  row.reason:SetWidth(width)
  if Theme.book() then
    row.cardValue, row.cardSub = entry.cardValue, entry.cardSub -- 0.10.1: Wert rechts, Zweittext eine Zeile (Hub.bookLayout)
    if entry.cardValue then
      row.cardValueW = 150 -- 0.16.0: Gold pro Stunde mit Münzsymbolen und "pro Std." muss ganz sichtbar sein
    end
  end
  if hasButton then
    row.show:ClearAllPoints()
    row.show:SetWidth(entry.action and 150 or 78)
    row.show:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.show.goalhubOffset = 0
    setButtonText(row.show, entry.action and entry.actionText or L.goldBtnShow)
    row.show:Show()
  end
  if entry.bar and Theme.book() then
    -- 0.16.0: Gold pro Stunde im Vergleich zum besten Platz als dünner Balken unter dem Zweittext (Hub.bookLayout setzt ihn)
    row.barObj:SetProgress(entry.bar, false)
    row.barObj:Show()
  end
  row.hideMode = entry.action and "goldgo" or "gold"
end

function Page.tooltip(entry)
  if not entry.tip then
    return nil
  end
  local lines = {}
  if not entry.link then
    lines[1] = entry.title or ""
  end
  for _, line in ipairs(entry.tip) do
    lines[#lines + 1] = line
  end
  if Theme.book() then
    -- Zusatzinfos, die die Karte nicht mehr zeigt (Preis je Stück, Erlös), stehen im Tooltip
    for _, text in ipairs({ entry.where or "", entry.reason or "" }) do
      if text ~= "" then
        lines[#lines + 1] = text
      end
    end
  end
  return lines, entry.link
end

-- Der Knopf "Zeigen": sucht den Gegenstand in den Taschen. Eingestellt wird im Auktionshaus immer vom Spieler.
function Page.onButton(entry)
  if entry and entry.action then
    entry.action()
  elseif entry and entry.name then
    Hub.showItem({ title = entry.name })
  end
end

---------------------------------------------------------------------------
-- Kopf des Reiters
---------------------------------------------------------------------------

local function scanClick()
  if Scan.isRunning() then
    Scan.cancel()
  else
    Scan.start()
  end
  Hub.refresh()
end

function Page.build(page)
  local layout = Hub.layout()
  local h = CreateFrame("Frame", nil, page)
  ui.head = h
  h:SetSize(layout.rowW, 70)
  h:Hide()
  ui.status = makeText(h, "bodyStrong")
  ui.status:SetWidth(layout.rowW - 170)
  pcall(ui.status.SetWordWrap, ui.status, true)
  pcall(ui.status.SetMaxLines, ui.status, 2)
  ui.statusTip = CreateFrame("Frame", nil, h)
  ui.statusTip:SetSize(layout.rowW - 170, 20)
  ui.statusTip:EnableMouse(true)
  attachTip(ui.statusTip, function()
    return Page.statusTip()
  end)
  ui.scan = newButton(h, 160, 24, scanClick, "primary")
  attachTip(ui.scan, function()
    local base = Scan.isRunning() and L.goldTipCancel or L.goldTipScan
    if Theme.book() and ui.note and not ui.note:IsShown() then
      return { base, Page.noteText() } -- 0.10.1: der Satz darunter steht im Aussehen Dunkel nur im Tooltip (außer im leeren Zustand)
    end
    return base
  end)
  ui.note = makeText(h, "note")
  ui.note:SetWidth(layout.rowW)
  pcall(ui.note.SetWordWrap, ui.note, true)
  pcall(ui.note.SetMaxLines, ui.note, 3)
  -- 0.10.1 nach Prüfung (Aussehen Dunkel): solange der Knopf aus ist, steht ein kurzer Satz sichtbar darunter, warum (der Tooltip sagt mehr)
  ui.offNote = makeText(h, "note")
  ui.offNote:SetWidth(160)
  ui.offNote:SetJustifyH("RIGHT")
  pcall(ui.offNote.SetWordWrap, ui.offNote, true)
  pcall(ui.offNote.SetMaxLines, ui.offNote, 2)
  ui.offNote:Hide()
end

-- Stand der Preise: Satz und Erklärung
function Page.statusLine()
  local status = Prices.status()
  if not (status and status.scanned) then
    return L.goldStatusNone
  end
  local days = Prices.dayNumber(now()) - Prices.dayNumber(status.scanned)
  if days <= 0 then
    return string.format(L.goldStatusToday, timeOf(status.scanned))
  elseif days == 1 then
    return string.format(L.goldStatusYesterday, timeOf(status.scanned))
  elseif now() - status.scanned > Prices.FRESH_SECONDS then
    return string.format(L.goldStatusStale, days)
  end
  return string.format(L.goldStatusOld, days)
end

function Page.statusTip()
  local status = Prices.status()
  local lines = {}
  if status and status.scanned then
    lines[#lines + 1] = string.format(L.goldTipStatus, ns.formatNumber(status.count), status.seconds)
  else
    lines[#lines + 1] = L.goldTipScan
  end
  if status and status.try then
    lines[#lines + 1] = string.format(status.scanned and L.goldTipStatusTry or L.goldTipStatusTryFirst, ns.formatNumber(status.try.count))
  end
  return lines
end

-- Der Satz unter dem Stand: was gerade läuft oder was zu tun ist
function Page.noteText()
  local st = Scan.state
  local parts = {}
  local progress = Scan.progressText()
  if progress then
    parts[1] = progress
  elseif st.phase == "done" then
    parts[1] = string.format(L.goldScanDone, ns.formatNumber(st.count or 0), st.seconds or 0)
  elseif not Scan.supported() then
    parts[1] = L.goldNoApi
  elseif Scan.open then
    parts[1] = L.goldReady
  else
    parts[1] = L.goldNeedAH
  end
  local status = Prices.status()
  if status and status.try and (not status.scanned or status.try.at >= status.scanned) and not progress then
    parts[#parts + 1] = string.format(status.scanned and L.goldTipStatusTry or L.goldTipStatusTryFirst, ns.formatNumber(status.try.count))
  end
  if Compat.isAddOnLoaded("Auctionator") and not Prices.hasFreshScan() then
    parts[#parts + 1] = L.goldAuctionatorUntil
  end
  return table.concat(parts, " ")
end

local function textHeight(fs, min, max)
  local height = fs:GetStringHeight()
  if type(height) ~= "number" or height ~= height or height <= 0 then
    height = min
  end
  return math.max(min, math.min(max, math.ceil(height)))
end

-- Ordnet den Kopf an und liefert seine Höhe (Hub.refresh setzt die Liste darunter)
function Page.layout(top)
  local h = ui.head
  local rowW = Hub.layout().rowW
  h:ClearAllPoints()
  h:SetPoint("TOPLEFT", Hub.ui.page, "TOPLEFT", 16, top)
  h:Show()
  ui.status:SetText(Page.statusLine())
  local statusH = textHeight(ui.status, 18, 34)
  ui.status:SetHeight(statusH)
  ui.status:ClearAllPoints()
  ui.status:SetPoint("TOPLEFT", h, "TOPLEFT", 0, -3)
  ui.statusTip:SetHeight(statusH)
  ui.statusTip:ClearAllPoints()
  ui.statusTip:SetPoint("TOPLEFT", h, "TOPLEFT", 0, -3)
  local running = Scan.isRunning()
  setButtonText(ui.scan, running and L.goldBtnCancel or L.goldBtnScan)
  Compat.callMethod(ui.scan, "SetEnabled", running or Scan.canStart() == true)
  ui.scan:ClearAllPoints()
  ui.scan:SetPoint("TOPRIGHT", h, "TOPRIGHT", 0, 0)
  ui.note:SetText(Page.noteText())
  local noteH = textHeight(ui.note, 14, 40)
  ui.note:SetHeight(noteH)
  ui.note:ClearAllPoints()
  local y = math.max(26, statusH + 6)
  ui.note:SetPoint("TOPLEFT", h, "TOPLEFT", 0, -y)
  local height = y + noteH + 4
  if Theme.book() then
    -- 0.10.1: Stand und Knopf stehen in einer Zeile; der Satz darunter nur, solange gescannt wird oder noch gar keine Preise da sind
    -- (der leere Zustand nennt groß den nächsten Schritt), sonst steht er im Tooltip des Knopfes
    local showNote = running or not hasPrices()
    ui.note:SetShown(showNote)
    if not showNote then
      height = 28
    end
    -- 0.10.1 nach Prüfung: ein ausgeschalteter Knopf erklärt sich: der kurze Satz steht darunter (Am Auktionshaus möglich.); im leeren Zustand
    -- steht der lange Satz ohnehin da
    local offText
    if not showNote and not running then
      local can, reason = Scan.canStart()
      if can ~= true then
        offText = (reason == "goldNeedAH" and L.goldOffShort) or (reason and L[reason]) or nil
      end
    end
    ui.offNote:ClearAllPoints()
    ui.offNote:SetPoint("TOPRIGHT", h, "TOPRIGHT", 0, -28)
    ui.offNote:SetText(offText or "")
    ui.offNote:SetShown(offText ~= nil)
    if offText then
      height = 28 + textHeight(ui.offNote, 14, 28) + 2
    end
  else
    ui.offNote:Hide()
  end
  h:SetHeight(height)
  return height
end

function Page.hideHeader()
  if ui.head then
    ui.head:Hide()
  end
end

function Page.applyTexts()
  Page.cache = nil
  sessionCache = nil
end

-- Neue Preise, ein neuer Stand des Scans oder ein Sprachwechsel: der Reiter zeichnet sich neu (entprellt, nie im Kampf)
local function refreshIfShown()
  if Hub.currentTab() == "gold" then
    Hub.scheduleRefresh()
  end
end

-- 0.16.0: eine neue Beute oder ein Platzwechsel ändert die Auswertung (entprellt)
ns.Farm.addListener(refreshIfShown)

Prices.addListener(function()
  Page.cache = nil
  priceRev = priceRev + 1
  sessionCache = nil
  refreshIfShown()
end)
Scan.addListener(refreshIfShown)
ns.addHook("language", function()
  Page.cache = nil
  sessionCache = nil
end)
