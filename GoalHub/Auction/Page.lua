local ADDON, ns = ...

-- Reiter "Gold" im Hauptfenster (0.10.0). Oben ein fester Kopf (Stand der Preise, Knopf "Preise scannen", Fortschritt), darunter die gewohnte
-- Liste des Hauptfensters. Seit 0.16.2 (ein Reiter, eine Frage): Deine Ausbeute, Deine Farmplätze, Gegnertypen, Beste Zeiten, Deine Sitzungen (die einzige Liste
-- der Sitzungen) und "Das kannst du farmen" (Markt). "Das hast du schon" ist als "Wertvolles" in den Reiter Schätze umgezogen (Treasures/Valuables.lua, alle Charaktere);
-- hier steht der Verweis darauf. Die Zeilen sind Karten der Art "gold" (gezeichnet von Hub.lua mit Hilfe dieser Datei). Gerechnet wird nur aus den gespeicherten Daten
-- (Preisspeicher, Taschen, Bank, Berufe, Farm-Sitzungen); im Kampf öffnet das Hauptfenster nicht. GoalHub kauft und bietet nie und stellt nur auf deinen Klick ein.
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

local Page = { cache = nil, allSpots = true, allSessions = true } -- 0.22.0: Farmplätze und Sitzungen stehen von Anfang an ganz da ("Weniger zeigen" klappt zu)
ns.GoldPage = Page

local ui = {}
Page.ui = ui

local GENERIC_ICON = "Interface\\Icons\\INV_Misc_Bag_07" -- Annahme, im Spiel prüfen: diese Symbole gibt es
local SESSION_ICON = "Interface\\Icons\\INV_Misc_Coin_01"
local LIFE_ICON = "Interface\\Icons\\INV_Misc_Coin_02"
local MAX_FARM = 12
local FEW = 5 -- bis so viele im Angebot: "nur N im Angebot"
local MANY = 100 -- ab so vielen: "viel Angebot"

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

local PAPER = { goalhubSurface = "paper" } -- die Sätze stehen in "Veredelt" auf Pergament: dort die dunklen Farben der Rollen

local function trendText(kind)
  if kind == "up" then
    return Theme.coloredText(L.goldTrendUp, "doneText", PAPER)
  elseif kind == "down" then
    return Theme.coloredText(L.goldTrendDown, "error", PAPER)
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

Page.sourceLine = sourceLine

-- Trend und Angebot eines Marktpreises als Klammer " (↑ steigt, nur 3 im Angebot)" (leer ohne Scan-Angaben); info: die vierte Angabe von Prices.value
function Page.marketNote(info)
  local scan = info and info.scan
  if not scan then
    return ""
  end
  local parts = {}
  local trend = trendText(scan.trend or "unknown")
  if trend then
    parts[#parts + 1] = trend
  end
  local supply = supplyText(scan.qty)
  if supply then
    parts[#parts + 1] = supply
  end
  if #parts == 0 then
    return ""
  end
  return " (" .. table.concat(parts, ", ") .. ")"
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

-- Verdientes Gold (0.37.0): der dauerhafte Zähler des Charakters (GoldFarm.lifetime), auch ohne Farm-Sitzung. Aufteilung und Startwert stehen als
-- Notizen darunter: die brechen um, eine Karte würde sie abschneiden.
local function lifeEntries(entries)
  local Farm = ns.Farm
  local life = ns.GoldFarm.lifetime()
  local base = life and life.base
  local total = life and life.total or 0
  entries[#entries + 1] = { kind = "heading", tone = "ochre", text = Hub.headingText(L.goldHeadLife, L.goldHeadLifeCaps) }
  Hub.explainNote(entries, L.goldLifeExplain)
  local since = (life and life.since) and string.format(L.goldLifeSince, Farm.dateText(life.since)) or ""
  entries[#entries + 1] = {
    kind = "gold", icon = LIFE_ICON, title = L.goldLifeTitle, where = money(total), reason = since, cardValue = money(total), cardSub = since,
    tip = { L.goldLifeTipLoot, L.goldLifeTipQuest, L.goldLifeTipVendor, L.goldLifeTipMail, L.goldLifeTipLimits },
  }
  if total == 0 then
    entries[#entries + 1] = { kind = "note", text = L.goldLifeEmpty }
    return
  end
  local parts = {}
  local function part(pattern, amount)
    if amount > 0 then
      parts[#parts + 1] = string.format(pattern, money(amount))
    end
  end
  part(L.goldLifeLoot, life.loot + (base and base.loot or 0))
  part(L.goldLifeQuest, life.quest)
  part(L.goldLifeVendor, life.vendor + (base and base.vendor or 0))
  part(L.goldLifeMail, life.mail)
  if #parts > 2 and not Theme.book() then
    entries[#entries + 1] = { kind = "note", text = join({ parts[1], parts[2] }) } -- schmales Fenster: zwei Zeilen
    table.remove(parts, 1)
    table.remove(parts, 1)
  end
  entries[#entries + 1] = { kind = "note", text = join(parts) }
  local fromBase = base and (base.loot + base.vendor) or 0
  if fromBase > 0 then
    local text
    if base.from and base.sessions == 1 then
      text = string.format(L.goldLifeBaseOne, money(fromBase), Farm.dateText(base.from))
    elseif base.from and base.sessions > 1 then
      text = string.format(L.goldLifeBaseMany, money(fromBase), base.sessions, Farm.dateText(base.from))
    else
      text = string.format(L.goldLifeBasePlain, money(fromBase))
    end
    entries[#entries + 1] = { kind = "note", text = text }
  end
end

-- Ausbeute: heute, 7 Tage, insgesamt
local function dashEntries(entries)
  local Farm = ns.Farm
  local heading = Hub.headingText(L.goldHeadDash, L.goldHeadDashCaps)
  if Theme.refined() then
    heading = heading .. " · " .. (Farm.settings().spend and L.fbReportNet or L.fbReportGross)
  end
  entries[#entries + 1] = { kind = "heading", tone = "green", text = heading }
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
      local entry = {
        kind = "gold", icon = SESSION_ICON, title = title, where = where, reason = counts,
        cardValue = sum.perHour and rateText(sum.perHour) or nil, cardSub = join({ where, counts }), tip = { title, where, counts, L.goldTipBasisTotal },
      }
      if def[1] == "all" then
        -- 0.16.2: "Alle zusammen" ist nicht mehr ein Schalter im Reiter Farmen; hier öffnet "Insgesamt" die Beute aller Sitzungen dort
        entry.action = function()
          Page.openAll()
        end
        entry.actionText = L.goldBtnAllLoot
        entry.actionTip = L.goldTipAllLoot
        entry.tip[#entry.tip + 1] = L.goldTipAllLoot
      end
      entries[#entries + 1] = entry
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
  lines[#lines + 1] = L.goldTipBasisLoot -- 0.16.2: eine Rechenart für Gold pro Stunde; was sie vom Gesamtwert der Ausbeute unterscheidet, steht in einem Satz
  return lines
end

-- Deine Farmplätze: die Rangliste nach Gold pro Stunde
local function spotEntries(entries)
  local Farm = ns.Farm
  local rows = Farm.spotRanking()
  entries[#entries + 1] = { kind = "heading", tone = "blue", text = Hub.headingText(L.goldHeadSpots, L.goldHeadSpotsCaps), count = #rows }
  Hub.explainNote(entries, L.goldSpotsExplain)
  local without = Farm.sessionsWithoutPlace()
  local function oldNote()
    -- 0.16.2: sehr alte Sitzungen ohne Ortsdaten haben keinen Platz; eine kleine Zeile sagt es (sie stehen in Deine Sitzungen und zählen in der Ausbeute)
    if without > 0 then
      entries[#entries + 1] = { kind = "note", text = string.format(L.goldSpotsOldNone, without) }
    end
  end
  if #rows == 0 then
    entries[#entries + 1] = { kind = "note", text = L.goldSpotsEmpty }
    oldNote()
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
    -- 0.22.0: die gespeicherte Position steht in der Zeile (Karten-Koordinaten wie im Spiel), nicht nur hinter dem Knopf "Auf Karte zeigen"
    local hasPos = type(r.mx) == "number" and type(r.my) == "number" and not r.other
    if hasPos then
      sub = string.format(L.goldSpotPos, string.format("%.1f, %.1f", r.mx * 100, r.my * 100)) .. " · " .. sub
    end
    local entry = {
      kind = "gold", icon = SPOT_ICON, title = counted and string.format(L.goldSpotTitle, rank, r.name) or r.name, -- Gebiet und Teilgebiet gehören dem Spiel
      where = good and rateText(r.perHour) or "", reason = sub, cardValue = good and rateText(r.perHour) or nil, cardSub = sub,
      bar = (good and best > 0) and math.max(0, r.perHour) / best or nil, tip = spotTip(r), subLines = hasPos and 2 or nil,
    }
    if ns.Waypoint and not r.other then
      -- 0.17.0: "Auf Karte zeigen" (zweiter Klick: Kartenpunkt entfernen); ohne gespeicherten Ort ausgegraut mit einem Satz dazu
      local state = ns.Waypoint.spotState(r)
      entry.action = function()
        ns.Waypoint.toggleSpot(r, r.name)
        Hub.refresh()
      end
      entry.actionText, entry.actionTip, entry.actionDisabled = state.text, state.tip, not state.enabled
      entry.spotKey = r.key
    end
    entries[#entries + 1] = entry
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
  oldNote()
end

-- Deine Sitzungen: die neuesten zuerst, ein Klick öffnet sie im Reiter Farmen
local function sessionListEntries(entries)
  local Farm = ns.Farm
  local list = Farm.list()
  entries[#entries + 1] = { kind = "heading", tone = "ochre", text = Hub.headingText(L.goldHeadFSess, L.goldHeadFSessCaps), count = #list }
  Hub.explainNote(entries, string.format(L.goldFSessExplain, Farm.MAX_SESSIONS))
  local shownCount = Page.allSessions and #list or math.min(#list, MAX_FSESS_SHOWN)
  for i = 1, shownCount do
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
    tipLines[#tipLines + 1] = L.goldTipBasisTotal
    tipLines[#tipLines + 1] = L.goldTipFSess
    entries[#entries + 1] = {
      kind = "gold", icon = SESSION_ICON, title = title, where = place, reason = join({ total, counts }), sessionId = s.id,
      cardValue = st.perHour and rateText(st.perHour) or nil, cardSub = join({ place ~= "" and place or false, total, counts }), tip = tipLines,
    }
  end
  if #list > MAX_FSESS_SHOWN then
    -- "Alle zeigen" klappt die ganze Liste auf (und wieder zu): keine Sitzung ist nur in einer Liste im anderen Reiter erreichbar
    local title = Page.allSessions and string.format(L.goldSessShown, #list) or string.format(L.goldSessMore, #list - MAX_FSESS_SHOWN)
    entries[#entries + 1] = {
      kind = "gold", icon = SESSION_ICON, title = title, where = "", reason = "", cardSub = "", tip = { title, L.goldTipAllSessions },
      action = function()
        Page.allSessions = not Page.allSessions
        Hub.refresh()
      end,
      actionText = Page.allSessions and L.goldBtnLess or L.goldBtnAll,
      actionTip = L.goldTipAllSessions,
    }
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
      tip = { title, sub, string.format(L.goldTipTimes, part(slot.weekday), part(slot.weekend)), L.goldTipBasisLoot },
    }
  end
end

-- Die Seite zeigt zuerst die Auswertung der Farm-Sitzungen (nur, wenn es welche gibt: sonst steht dort der Weg zum Reiter Farmen), danach den Markt
-- (Das kannst du farmen).
local function summaryEntries(entries)
  if dashEntries(entries) then
    spotEntries(entries)
    ns.FarmPage.typeEntries(entries) -- 0.16.2: die Gegnertypen sind aus dem Reiter Farmen hierher umgezogen
    timeEntries(entries)
    sessionListEntries(entries)
  end
end

-- Öffnet die Beute aller Sitzungen zusammen im Reiter Farmen ("Deine Ausbeute", Zeile "Insgesamt"); dort führt "Zurück" wieder hierher
function Page.openAll()
  if ns.FarmPage then
    ns.FarmPage.state.viewId = nil
  end
  if ns.FarmPage then
    ns.FarmPage.state.scope = "all"
  end
  Hub.setTab("farm")
end

-- Öffnet eine Sitzung im Reiter Farmen (auch eine, die gerade läuft: dann zeigt der Reiter die laufende)
function Page.openSession(id)
  if type(id) ~= "string" or not ns.Farm.byId(id) then
    return
  end
  if ns.FarmPage then
    ns.FarmPage.state.viewId = id
  end
  if ns.FarmPage then
    ns.FarmPage.state.scope = "this"
  end
  Hub.setTab("farm")
end

---------------------------------------------------------------------------
-- Liste (Einträge für Hub.collect)
---------------------------------------------------------------------------

function Page.collect(entries)
  local data = Page.cache
  if not (Scan.isRunning() and data) then
    local farm, anyGatherer = farmEntries()
    data = { farm = farm, anyGatherer = anyGatherer }
    Page.cache = data
  end
  local priced = hasPrices()
  lifeEntries(entries) -- 0.37.0: ganz oben
  summaryEntries(entries) -- 0.16.0: zuerst die Auswertung der Farm-Sitzungen
  -- 0.16.2: was du schon hast und sich zu verkaufen lohnt, steht als "Wertvolles" im Reiter Schätze (für alle Charaktere); hier der Verweis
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
  -- Ganz unten (0.16.2, Gutachten G1): die Verweise auf "Was farme ich heute?" (Heute) und auf "Das hast du schon" (jetzt Wertvolles unter Schätze)
  local cards = {}
  if ns.FarmToday then
    cards[#cards + 1] = ns.FarmToday.goldLink()
  end
  cards[#cards + 1] = Hub.pointer("treasures", "pointHaveTitle", "pointHaveWhere")
  Hub.moved(entries, cards)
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
    if entry.actionDisabled then
      Compat.callMethod(row.show, "SetEnabled", false) -- 0.17.0: ausgegraut (resetRow macht es bei der nächsten Zeile wieder an)
    end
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
    if Scan.isRunning() then
      return L.goldTipCancel
    end
    -- 0.17.2: dazu der Satz, welcher Weg beim Klick gilt (Schnell-Scan oder Seite für Seite)
    local way = string.format(L.goldWayLine, Scan.wayText())
    if Theme.book() and ui.note and not ui.note:IsShown() then
      return { L.goldTipScan, Page.noteText(true), way } -- 0.10.1: der Satz darunter steht im Aussehen Dunkel nur im Tooltip (außer im leeren Zustand)
    end
    return { L.goldTipScan, way }
  end)
  ui.note = makeText(h, "note")
  ui.note:SetWidth(layout.rowW)
  pcall(ui.note.SetWordWrap, ui.note, true)
  pcall(ui.note.SetMaxLines, ui.note, 3)
  -- 0.10.1 nach Prüfung (Aussehen Dunkel): solange der Knopf aus ist, steht ein kurzer Satz sichtbar darunter, warum (der Tooltip sagt mehr)
  ui.offNote = makeText(h, "note")
  ui.offNote:SetWidth(Theme.refined() and Hub.layout().rowW or 160)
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

-- Der Satz unter dem Stand: was gerade läuft oder was zu tun ist. noWay: ohne den Satz, welcher Weg gilt (der Tooltip hängt ihn selbst an).
function Page.noteText(noWay)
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
    if not noWay then
      parts[2] = string.format(L.goldWayLine, Scan.wayText()) -- 0.17.2: Schnell-Scan oder Seite für Seite, vorher gesagt
    end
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
end

-- Neue Preise, ein neuer Stand des Scans oder ein Sprachwechsel: der Reiter zeichnet sich neu (entprellt, nie im Kampf)
local function refreshIfShown()
  if Hub.currentTab() == "gold" then
    Hub.scheduleRefresh()
  end
end

-- 0.16.0: eine neue Beute oder ein Platzwechsel ändert die Auswertung (entprellt)
ns.Farm.addListener(refreshIfShown)
ns.GoldFarm.addLifeListener(refreshIfShown) -- 0.37.0: auch ohne Farm-Sitzung

Prices.addListener(function()
  Page.cache = nil
  refreshIfShown()
end)
Scan.addListener(refreshIfShown)
ns.addHook("language", function()
  Page.cache = nil
end)
