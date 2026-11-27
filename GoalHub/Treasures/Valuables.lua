local ADDON, ns = ...

-- Regel "Wertvolles": ungebundene Gegenstände, die sich zu verkaufen lohnen.
-- Preis (0.11.1-f, ns.Prices.value, die eine Bewertung mit Abzug des Auktionshauses): dein eigener Preis, der eigene Scan des Auktionshauses, Auctionator (wenn geladen), sonst der Händlerpreis. Mehrere Stapel desselben Gegenstands werden zusammengefasst.
-- Graue Gegenstände werden zu einem einzigen Fund "Plunder verkaufen" gebündelt.
-- Angelegte Gegenstände (stehen nicht in Taschen) und Gegenstände, die "Bessere Ausrüstung" meldet, fehlen hier.
-- 0.11.1: Zutaten, die die Regel "Material" zum Behalten meldet (ctx.shared.keep), werden nicht zugleich zum Verkauf angeboten.
-- 0.16.1: Gegenstände und Zutaten, die ein Raid-Vorrat noch braucht (Supply.reserveMap), werden nur als Überschuss angeboten.
-- Die Plunder-Summe zählt nur, was in den Taschen liegt: Bank und Post kann man nicht an einem Händler verkaufen.
-- 0.16.2 (ein Reiter, eine Frage): "Wertvolles" ist die einzige Liste dessen, was sich zu verkaufen lohnt, und gilt für ALLE Charaktere (die Liste "Das hast du schon" im
-- Reiter Gold ist hier aufgegangen). Je Gegenstand ein Fund:
--   - Hält der aktuelle Charakter genug (Mindestwert), ist es wie bisher ein Fund mit action = "sell" und value = Wert dieses Charakters (das ist, was der Planer als
--     "Verkaufen" und das Ziel "Gold" als Schritt zählt; der Planer-Eintrag bleibt genau einer).
--   - Sonst, wenn es zusammen bei allen Charakteren genug ist, ein Fund mit action = "sellother" (nur zum Ansehen: nicht im Plan, kein Schritt, kein Toast),
--     value = nil, valueAll = Wert aller.
-- Zusätze zum Anzeigen: placesText (wer hat wie viel wo: Taschen, Bank, Post), sellHint (ein Satz: wo sich der Verkauf lohnt, mit Händler- und Auktionspreis je Stück).

local Compat = ns.Compat
local L = ns.L
local Treasures = ns.Treasures

local RULE = "valuables"
local QUEST_CLASS = Compat.num(Compat.resolve("Enum.ItemClass.Questitem")) or 12
local MAX_PLACES = 3 -- so viele Charaktere nennt die Zeile, der Rest steht als "+N weitere"

-- "Taschen 5, Bank 2, Post 1" für einen Charakter
local function placeParts(place)
  local parts = {}
  if place.bags > 0 then
    parts[#parts + 1] = string.format(L.goldPlaceBags, place.bags)
  end
  if place.bank > 0 then
    parts[#parts + 1] = string.format(L.goldPlaceBank, place.bank)
  end
  if place.mail > 0 then
    parts[#parts + 1] = string.format(L.goldPlaceMail, place.mail)
  end
  return table.concat(parts, ", ")
end

-- Wer hat wie viel wo: der aktuelle Charakter zuerst ohne Namen, andere mit Namen. nil, wenn nur der aktuelle Charakter den Gegenstand hat
-- (dann gilt der bisherige Satz "Rucksack, Platz 5").
local function placesText(group, ctx)
  local others = 0
  for _, key in ipairs(group.placeOrder) do
    if key ~= ctx.myKey then
      others = others + 1
    end
  end
  if others == 0 then
    return nil
  end
  local out, shown = {}, 0
  for _, key in ipairs(group.placeOrder) do
    if shown < MAX_PLACES then
      local text = placeParts(group.places[key])
      if key ~= ctx.myKey then
        local rec = ctx.chars[key]
        text = string.format(L.goldPlaceChar, (rec and rec.name) or key, text)
      end
      out[#out + 1] = text
      shown = shown + 1
    end
  end
  local text = table.concat(out, "; ")
  if #group.placeOrder > shown then
    text = text .. " " .. string.format(L.valPlacesMore, #group.placeOrder - shown)
  end
  return text
end

-- Ein Satz: wo lohnt sich der Verkauf? (unit = Wert je Stück nach Abzug, info = die vierte Angabe von Prices.value)
local function sellHint(unit, source, info)
  local vendor = info and info.vendor or 0
  local money = ns.formatMoney
  if source == "scan" or source == "auctionator" then
    local note = ns.GoldPage and ns.GoldPage.marketNote and ns.GoldPage.marketNote(info) or ""
    if vendor > 0 then
      return string.format(L.valSellAuction, money(unit), note, money(vendor))
    end
    return string.format(L.valSellAuctionOnly, money(unit), note)
  elseif source == "own" then
    return string.format(L.valSellOwn, money(unit), money(vendor))
  end
  return string.format(L.valSellVendor, money(unit))
end

local function run(ctx)
  local me = ctx.me
  if not me then
    return {}, { unavailable = "reasonNoData" }
  end
  local minValue = ctx.settings.minValue or 10000
  local groups, order = {}, {}
  local junk = { total = 0, count = 0 }
  local auctionFailed = false
  -- 0.16.2: erst der aktuelle Charakter, dann die anderen (nach Name); die Plunder-Summe zählt nur die Taschen des aktuellen Charakters
  local function scan(char, isMe)
    ctx.eachItem(char, function(item, where)
      -- Annahme, im Spiel prüfen: Post-Anhänge sind handelbar, also nicht seelengebunden (bound ist dort unbekannt)
      -- Nur sicher Ungebundenes (bound == false); bei Post-Anhängen ist bound unbekannt (nil), sie sind aber handelbar
      local unbound = item.bound == false or (where.container == "mail" and item.bound ~= true)
      if not unbound or item.startsQuest or item.isQuestItem or ctx.shared.keep[item.id] then
        return
      end
      -- 0.16.2 (Gutachten): nur ein wirklich gemeldeter, nicht ausgeblendeter Aufwertungsfund schließt das Stück aus, und nur bei dem Charakter, der den Fund hat
      -- (nicht jeder Kandidat, den die Regel prüft, und nicht dieselbe Nummer bei anderen Charakteren)
      if ctx.shared.upgradeFinds[item.id] == where.char and not (ctx.ignored and ctx.ignored["gearUpgrade:" .. tostring(item.id)]) then
        return
      end
      local details = Compat.itemDetails(item.id)
      if not details or details.classID == QUEST_CLASS then
        return
      end
      local count = item.count or 1
      if details.quality == 0 then
        if isMe and where.container == "bags" then
          local value = (details.sellPrice or 0) * count
          if value > 0 then
            junk.total = junk.total + value
            junk.count = junk.count + count
            junk.first = junk.first or { item = item, where = where }
          end
        end
        return
      end
      local group = groups[item.id]
      if not group then
        group = { details = details, count = 0, items = 0, all = 0, places = {}, placeOrder = {} }
        groups[item.id] = group
        order[#order + 1] = item.id
      end
      if isMe then
        group.count = group.count + count
        group.items = group.items + 1
        group.first = group.first or { item = item, where = where }
      else
        group.firstOther = group.firstOther or { item = item, where = where }
      end
      group.all = group.all + count
      local key = where.char
      local place = group.places[key]
      if not place then
        place = { bags = 0, bank = 0, mail = 0 }
        group.places[key] = place
        group.placeOrder[#group.placeOrder + 1] = key
      end
      place[where.container] = (place[where.container] or 0) + count
    end)
  end
  -- Rechenaufwand (0.16.2): alle Charaktere mal alle Gegenstände. Faul (nur wenn die Fundliste neu gerechnet wird, danach gemerkt bis invalidate()); Gegenstandsdaten,
  -- die das Spiel noch nicht geliefert hat (Compat.itemDetails = nil), werden übersprungen und kommen bei der nächsten Auswertung dazu. Im Spiel mit vielen Twinks prüfen.
  scan(me, true)
  for _, other in ipairs(ctx.others) do
    scan(other.rec, false)
  end

  local finds = {}
  for _, id in ipairs(order) do
    local group = groups[id]
    -- 0.16.1: was ein Raid-Vorrat noch braucht, wird nicht angeboten; nur der Überschuss darüber (hier für den aktuellen Charakter, bei allen für das Konto)
    local here = group.count - (ctx.shared.reserveFor and ctx.shared.reserveFor(id) or 0)
    if here < 0 then
      here = 0
    end
    local all = group.all - (ns.Needs and ns.Needs.reserved(id) or 0)
    if all < 0 then
      all = 0
    end
    -- 0.11.1-f: die eine Bewertung (Prices.value, mit Abzug des Auktionshauses), nicht mehr die ältere Preisfolge ohne Gebühr
    local price, source, _, info = ns.Prices.value(id)
    price = price or 0 -- Daten noch nicht da: diesmal kein Fund
    local auction = source == "scan" or source == "auctionator"
    if not auction and source ~= "own" then
      local _, why = Compat.auctionPrice(id) -- warum kein Marktpreis? ("error": Auctionator liefert einen Fehler)
      if why == "error" then
        auctionFailed = true
      end
    end
    local totalHere, totalAll = price * here, price * all
    local sellHere = here > 0 and totalHere >= minValue and totalHere > 0
    local elsewhere = (not sellHere) and all > 0 and totalAll >= minValue and totalAll > 0
    if sellHere or elsewhere then
      local count, total = sellHere and here or all, sellHere and totalHere or totalAll
      local key = auction and "valReasonAuction" or (source == "own" and "valReasonOwn" or "valReasonVendor")
      local score = 30 + math.min(30, math.floor(total / minValue * 5))
      local anchor = group.first or group.firstOther
      finds[#finds + 1] = Treasures.newFind(RULE, id, anchor.item.link, anchor.where, {
        title = group.details.name,
        tooltipLink = anchor.item.link, -- derselbe Gegenstand, auch bei mehreren Stapeln
        value = sellHere and total or nil, -- nur, was der aktuelle Charakter jetzt verkaufen kann (Planer, Ziel "Gold")
        valueAll = totalAll, -- 0.16.2: bei allen Charakteren zusammen
        action = sellHere and "sell" or "sellother",
        -- 0.16.2: ein Fund nur bei anderen Charakteren hat einen eigenen Schlüssel zum Ausblenden (sonst versteckte er den Fund des aktuellen Charakters mit)
        -- und nennt sie als Besitzer: die Engine hängt dann das Alter ihres gespeicherten Standes an ("Stand: vor N Tagen", ab 14 Tagen "bitte prüfen")
        key = (not sellHere) and (tostring(id) .. ":other") or nil,
        owner = (not sellHere) and group.firstOther and group.firstOther.where.char or nil,
        score = score,
        reason = string.format(L[key], ns.formatMoney(total), count),
        placesText = placesText(group, ctx),
        sellHint = sellHint(price, source, info),
        reserveLine = (here < group.count or all < group.all) and ns.Needs and ns.Needs.reserveNote(id) or nil, -- 0.17.0: warum ein Teil zurückgehalten wird
        sourceLine = ns.GoldPage and ns.GoldPage.sourceLine and ns.GoldPage.sourceLine(source, info) or nil, -- woher der Preis kommt (Tooltip)
        subLines = 3, -- Dunkel: die Karte hat drei Zeilen (Fundort, Wert, wo sich der Verkauf lohnt)
      })
    end
  end
  if junk.total > 0 then
    local item, where = junk.first.item, junk.first.where
    finds[#finds + 1] = Treasures.newFind(RULE, item.id, item.link, where, {
      key = "junk",
      value = junk.total,
      action = "sell",
      title = string.format(L.junkTitle, ns.formatMoney(junk.total)),
      reason = string.format(L.junkReason, junk.count),
      score = 25,
      canShow = false, -- der Titel ist kein Gegenstandsname, also gibt es keine Suche
    })
  end
  local note
  if not Compat.isAddOnLoaded("Auctionator") and not ns.Prices.hasFreshScan() then
    note = "hintNoAuctionator"
  elseif auctionFailed then
    note = "hintAuctionatorFailed"
  end
  return finds, { note = note }
end

Treasures.register({
  id = RULE,
  order = 50,
  titleKey = "ruleValuablesTitle",
  explainKey = "ruleValuablesExplain",
  run = run,
})
