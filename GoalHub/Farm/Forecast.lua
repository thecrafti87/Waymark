local ADDON, ns = ...

-- Nur die Prognose. Keine Umbuchungen in Sitzungen oder Post, keine Preise
-- zwischen Aufrufen merken. Alle Geldbeträge der fertigen Zeilen in Kupfer/h.
local Farm, Prices, C = ns.Farm, ns.Prices, ns.Compat
local Forecast = {}
ns.Forecast = Forecast

local function amount(v)
  v = C.num(v)
  if v and v > 0 and v < 1e15 and v == math.floor(v) then return v end
  return 0
end

local function entries(t)
  if type(t) == "table" then return t end
  return {}
end

-- Händlerwert auch bei einem eigenen Preis getrennt halten: Schon verkaufte
-- Stücke bringen höchstens das tatsächlich gebuchte Geld ein.
local function itemPrice(ctx, id)
  if ctx.prices[id] then return ctx.prices[id] end
  local unit, source, _, info = (ctx.readPrice or Prices.value)(id)
  local d = info.details
  local p = {
    vendor = amount(info.vendor), pending = info.pending or not d,
    name = d and C.str(d.name), quality = d and amount(d.quality) or 0,
    gear = d and (d.classID == 2 or d.classID == 4 or (d.equipLoc or "") ~= ""),
  }
  if source == "own" then
    p.unit, p.source = amount(unit), source -- auch 0, kein AH-Abzug
  elseif p.pending or d.classID == 12 or d.bindType == 4 then
    p.unit, p.source = 0, "none"
  elseif p.gear or amount(d.stackCount) <= 1 or d.equipLoc ~= "" or p.quality == 0
      or not (d.bindType == 0 or d.bindType == 2 or d.bindType == 3) then
    p.unit, p.source = p.vendor, p.vendor > 0 and "vendor" or "none"
  else
    p.scan = info.scan
    p.scanUnit = source == "scan" and amount(unit) or 0
  end
  ctx.prices[id] = p
  return p
end

-- Nur handelbare Stapelware. Der letzte eindeutige eigene Abschluss schlägt
-- jedes Angebot. Scan-Stückwerte sind bereits netto, Post und Markt sind brutto.
local function priceOpen(p, id, history, at, readMarket)
  if p.unit then return end
  local sold, back = amount(history.sold), amount(history.returned)
  -- Die Frist belegt nur, ob die letzte Verkaufsmail noch gültig ist.
  local price = sold > 0 and amount(history.lastExpires) > at and amount(history.lastPrice) or 0
  local unit, source, stamp = 0, "vendor"
  if price > 0 then
    unit, source = math.floor(price * Prices.FEE + 0.5), "ledger"
  elseif p.scan and amount(p.scan.seen) > 0 and p.scan.seen <= at
      and at - p.scan.seen <= Prices.FRESH_SECONDS and p.scan.fresh ~= false then
    -- Auch bei einem dünnen eigenen Markt kein Ausweichen auf Regionalpreise.
    if amount(p.scan.qty) >= 2 then unit, source, stamp = p.scanUnit, "scan", p.scan.seen end
  elseif readMarket then
    local gross, seen, qty = readMarket(id, at)
    gross, seen, qty = amount(gross), amount(seen), amount(qty)
    if gross > 0 and seen > 0 and seen <= at and qty >= 2 then
      unit, source, stamp = math.floor(gross * Prices.FEE + 0.5), "public", seen
    end
  end
  p.unit, p.source = p.vendor, p.vendor > 0 and "vendor" or "none"
  if unit > p.vendor then
    -- Ohne belegten Stückpreis nur die Hälfte des möglichen Aufschlags.
    -- Ein Startgewicht, sichere Rückläufer seit dem letzten Verkauf zählen doppelt.
    local weight = (1.0 + sold) / (1.0 + sold + back + math.min(back, amount(history.streak)))
    if price == 0 then weight = weight * 0.5 end
    p.unit = p.vendor + (unit - p.vendor) * weight
    p.source, p.stamp, p.weighted = source, stamp, price > 0 or back > 0
  end
end

-- Die beiden Leser und die Ergebnisse bleiben nur während einer synchronen
-- Rechnung erhalten. Keine Markt- oder Charakterdaten über einen Wechsel merken.
local function readers(at)
  local market = ns.FarmMarket
  local ctx = {prices={}, readPrice=Prices.forecastReader(at)}
  if market and market.reader then
    ctx.readMarket,ctx.expires = market.reader(at)
  elseif market then
    ctx.readMarket = market.quote
  end
  return ctx
end

-- Derselbe ungerundete Erwartungswert wie in rows. Nur verwendete Angebote
-- haben einen Zeitstempel. Ein Abschluss hat im Ledger kein belastbares Datum.
local function unitOf(id, at, history, ctx)
  if ns.inCombat() then return 0, "none", nil, true end
  if amount(id) == 0 or amount(at) == 0 then return 0, "none", nil, false end
  ctx = ctx or readers(at)
  local p = itemPrice(ctx, id)
  if not p.unit then
    if history == nil then history = ns.Ledger.stats(id) end
    if type(history) ~= "table" or amount(history.id) ~= id then history = {} end
    priceOpen(p, id, history, at, ctx.readMarket)
  end
  return p.unit, p.source, p.stamp, p.pending == true
end

function Forecast.unit(id, at, history)
  return unitOf(id, at, history)
end

function Forecast.unitReader(at)
  if ns.inCombat() or amount(at) == 0 then return end
  local ctx = readers(at)
  return function(id, _, history) return unitOf(id, at, history or {}, ctx) end
end

local function position(row, spot)
  local map, n = amount(spot.map), amount(spot.mn)
  local x, y = C.num(spot.mx), C.num(spot.my)
  if map == 0 or n == 0 or not (x and y and x >= 0 and y >= 0 and x <= 1 and y <= 1)
      or (x == 0 and y == 0) then return end
  -- Gleiche Karten wie in Farm.spotRanking nach Anzahl der Messungen mitteln.
  if row.map == map then
    local total = row.mn + n
    row.mx = (row.mx * row.mn + x * n) / total
    row.my = (row.my * row.mn + y * n) / total
    row.mn = total
  elseif n > row.mn then
    row.map, row.mx, row.my, row.mn = map, x, y, n
  end
end

local function placeName(v)
  v = C.str(v)
  return v and string.find(v, "%S") and not string.find(v, "[|%c]") and string.sub(v, 1, 1) ~= "~"
      and v ~= "?" and v ~= ns.L.farmZoneUnknown
end

local function newRow(key, spot)
  return {
    key = key, zone = spot.z, sub = spot.u, name = Farm.spotName(spot), mn = 0,
    seconds = 0, runs = 0, idle = 0, probes = 0, withOthers = 0, kills = 0,
    legacy = false, costEstimated = false, pending = 0, weighted = 0,
    publicCount = 0, scanCount = 0, saleCount = 0, ownCount = 0, vendorCount = 0,
    cash = 0.0, cost = 0.0, items = {},
  }
end

-- Nur vollständig gebuchte Zeitabschnitte miteinander vergleichen. Wochenenden
-- und Werktage sind bereits in der achtteiligen Tageszeit der Sitzung getrennt.
-- Gold je Abschnitt wäre hier irreführend: der Altbestand verteilt es nach Zeit.
local function addTempo(row, slot, buckets, seconds, kills)
  if not slot or type(buckets) ~= "table" then return end
  local s, k, nowS, nowK = 0, 0, 0, 0
  for i = 1, 8 do
    local b = buckets[i]
    if type(b) == "table" then
      local span, count = amount(b.s), amount(b.k)
      if span > 0 then
        s, k = s + span, k + count
        if slot == i then nowS, nowK = span, count end
      end
    end
  end
  if s > seconds or k > kills or s == 0 then return end
  local t = row.tempo or { s = 0, k = 0, otherS = 0, otherK = 0, visits = 0, otherVisits = 0 }
  t.s, t.k = t.s + nowS, t.k + nowK
  t.otherS, t.otherK = t.otherS + (s - nowS), t.otherK + (k - nowK)
  if nowS >= 300 then t.visits = t.visits + 1 end
  if s - nowS >= 300 then t.otherVisits = t.otherVisits + 1 end
  row.tempo = t
end

local function finishTempo(r)
  local t = r.tempo
  r.tempo = nil
  if not t or t.visits<2 or t.otherVisits<2 or t.s<1800 or t.otherS<1800
      or t.k<10 or t.otherK<10 then return end
  r.paceNow = math.floor(3600.0*t.k/t.s + .5)
  r.paceOther = math.floor(3600.0*t.otherK/t.otherS + .5)
  -- Keine zweite Kürzung der Einnahmen wegen Konkurrenz oder Pausen.
  -- Deutlich langsamer als üblich? Die Empfehlung ist dann ein Testlauf.
  r.slower = r.paceOther >= 20 and r.paceNow < .75*r.paceOther
end

-- Die Indizes gelten nur innerhalb dieser Sitzung. Kürzere Abschnitte und
-- unbekannte Orte behalten ihren Zeitanteil, auch wenn sie keine Zeile liefern.
local function places(s, at, byKey, sessionSeconds, slot)
  local parts, zones, used = {}, {}, {}
  local timed, coins = 0.0, 0.0
  local legacy = s.spots == nil and not s.pcur and not s.pmark and not s.pvisit
  local function add(no, spot, seconds)
    local money = amount(spot.coins)
    timed, coins = timed + seconds, coins + money
    if seconds <= 0 or not placeName(spot.z) or (spot.u ~= nil and not placeName(spot.u)) then return end
    local key = Farm.spotKey(spot.z, legacy and "~zone" or spot.u)
    if spot.k ~= key or used[key] then return end
    used[key] = true
    local row = byKey[key] or newRow(key, spot)
    byKey[key] = row
    row.runs, row.seconds = row.runs + 1, row.seconds + seconds
    row.legacy = row.legacy or legacy
    if spot.instance == true then row.instance = true end
    row.kills = row.kills + amount(spot.kills)
    row.idle = row.idle + math.min(seconds, amount(spot.idle))
    local probes = amount(spot.probes)
    row.probes = row.probes + probes
    row.withOthers = row.withOthers + math.min(probes, amount(spot.withOthers))
    if s.state == "ended" then addTempo(row, slot, spot.tod, seconds, amount(spot.kills)) end
    position(row, spot)
    zones[spot.z] = (zones[spot.z] or 0.0) + seconds
    parts[no] = { row = row, seconds = seconds, coins = money }
  end

  if legacy then
    -- Nur echte Altbestände. Eine leere oder defekte neue Platzliste ist kein
    -- Anlass, stattdessen die ganze Sitzung dem Startgebiet zuzuschreiben.
    for _, entry in pairs(entries(s.loot)) do
      if type(entry) == "table" and entry.spots ~= nil then return parts end
    end
  elseif type(s.spots) ~= "table" or #s.spots == 0 then
    return parts
  end

  -- Die Stoppuhr (inklusive pcur/pmark) und die Altzonenschlüssel stammen aus
  -- derselben Auswertung wie spotRanking. Ihren Bruttowert nie übernehmen.
  local ok, native = pcall(Farm.sessionSpots, s, at)
  if not ok then return parts end
  for no, place in ipairs(native) do
    if legacy and place.legacy then
      local z = place.name
      add(z, { z = z, k = place.key, coins = entries(s.coinsZ)[z] }, amount(place.seconds))
    elseif not legacy and not place.legacy then
      add(no, s.spots[no], amount(place.seconds))
    end
  end
  if not next(parts) then return parts end

  local spent, assigned = amount(s.spent), 0.0
  local byZone = entries(s.spentZ)
  -- Auch kurze Besuche ohne erfassten Platz können eigene Gebietskosten haben.
  for _, value in pairs(byZone) do assigned = assigned + amount(value) end
  local scale = assigned > spent and spent / assigned or 1.0
  local rest = math.max(0, spent - assigned)
  local duration = math.max(timed, amount(sessionSeconds))
  local coinScale = coins > 0 and s.coins ~= nil and math.min(1, amount(s.coins) / coins) or 1
  for _, part in pairs(parts) do
    local r, t = part.row, part.seconds
    r.cash = r.cash + part.coins * coinScale
    local group = zones[r.zone]
    local known = amount(byZone[r.zone]) * scale
    r.cost = r.cost + 1.0 * known * t / group + 1.0 * rest * t / duration
    if (known > 0 and (t < group or scale < 1)) or (rest > 0 and t < duration) then
      r.costEstimated = true
    end
  end
  return parts, legacy
end

-- Eine benannte Verkaufskasse kann außerhalb der ausgewählten Runden liegen.
-- Von dort zählt allein die Obergrenze des belegten Händlererlöses.
local function salePool(ctx, sid)
  local pool = ctx.pools[sid]
  if not pool then
    local payer = Farm.byId(sid)
    pool = { total = 0.0, limit = amount(payer and payer.vendor), claims = {} }
    ctx.pools[sid] = pool
  end
  return pool
end

-- Händlergold bleibt bis zur Prüfung auf Einzelfunde am Artikel. Alle
-- Ansprüche an dieselbe Kasse teilen sich später genau eine Obergrenze.
local function vendorSale(pool, shares, id, count, sold, vendor)
  if pool.limit == 0 or sold == 0 or vendor == 0 then return end
  local value = 1.0 * sold * vendor
  pool.total = pool.total + value
  for row, n in pairs(shares) do
    local item = row.items[id]
    pool.claims[item] = (pool.claims[item] or 0.0) + value * n / count
  end
end

local function collect(ctx, s, item, parts, legacy)
  local id, count = amount(item.id), amount(item.count)
  local entry = s.loot[id]
  if id == 0 or count == 0 or type(entry) ~= "table" then return end
  local shares, found = {}, 0.0
  local locations = entry.spots
  if legacy then locations = entry.zones end
  for no, qty in pairs(entries(locations)) do
    local n = amount(qty)
    found = found + n
    if n > 0 and parts[no] then shares[parts[no].row] = n end
  end
  if not next(shares) or found > count then return end
  local sold = math.min(count, amount(item.sold))
  local net = math.min(count - sold, amount(item.net))
  -- stats.net enthält soldLater noch. soldPaid ist darin enthalten, kein
  -- zweiter Abgang. Nur der Teil ohne Buchung zählt zum Händlerwert als Beute.
  local paid = math.min(net, amount(entry.soldPaid))
  local later = math.min(net, math.max(paid, amount(item.soldLater)))
  local open = net - later
  for row, n in pairs(shares) do
    local b = row.items[id] or {
      count = 0, open = 0.0, later = 0.0, cash = 0.0, name = C.str(item.name) or tostring(id),
    }
    b.count = b.count + n
    b.open = b.open + 1.0 * n * open / count
    b.later = b.later + 1.0 * n * (later - paid) / count
    row.items[id] = b
  end
  if sold > 0 then
    vendorSale(ctx.pools[s.id or s], shares, id, count, sold, itemPrice(ctx, id).vendor)
  end
  if paid > 0 then
    local origins, linked = entries(entry.soldFrom), 0.0
    for _, qty in pairs(origins) do linked = linked + amount(qty) end
    if linked <= paid then
      for sid, qty in pairs(origins) do
        if amount(qty) > 0 then
          vendorSale(salePool(ctx, sid), shares, id, count, qty, itemPrice(ctx, id).vendor)
        end
      end
    end
  end
end

local function confidence(r)
  if r.legacy or r.pending > 0 or r.runs < 2 or r.seconds < Farm.SPOT_MIN_SECONDS then return "low" end
  if r.runs >= 3 and r.seconds >= 3600 then return "high" end
  return "medium"
end

local function finish(ctx, r, at)
  local ids, total = {}, 0.0
  for id in pairs(r.items) do ids[#ids + 1] = id end
  table.sort(ids) -- gleiche Werte: kleinere ID zuerst
  for _, id in ipairs(ids) do
    local p, item = itemPrice(ctx, id), r.items[id]
    item.name = p.name or item.name
    if p.pending then r.pending = r.pending + 1 end
    item.loot = item.later * p.vendor
    item.source = "vendor"
    if item.open > 0 then
      priceOpen(p, id, ctx.history[id] or {}, at, ctx.readMarket)
      item.loot = item.loot + item.open * p.unit
      item.source = p.source
      if p.weighted then r.weighted = r.weighted + 1 end
      if p.source == "public" then
        r.publicCount = r.publicCount + 1
        r.publicAt = math.min(r.publicAt or p.stamp, p.stamp)
      elseif p.source == "scan" then r.scanCount = r.scanCount + 1
      elseif p.source == "ledger" then r.saleCount = r.saleCount + 1
      elseif p.source == "own" then r.ownCount = r.ownCount + 1 end
    end
    if item.source == "vendor" and item.loot > 0 then r.vendorCount = r.vendorCount + 1 end
    item.value = item.loot + item.cash
    total = total + item.value
  end

  -- Einzelne grüne oder bessere Ausrüstung und dominante Einzelfunde
  -- (ab 1 Gold und mehr als das Doppelte aller übrigen Erträge) separat.
  -- Das gilt auch nach Händlerverkauf. Münzen und wiederholte Funde bleiben.
  local loot, cash, rare, best, lucky = 0.0, r.cash, 0.0, 0, 0
  for _, id in ipairs(ids) do
    local p, item = ctx.prices[id], r.items[id]
    local value = item.value
    local rest = r.cash + (total - value)
    local spike = value >= 10000 and value > 2.0 * rest
    if item.count == 1 and ((p.gear and p.quality >= 2) or spike) then
      rare = rare + value
      if value > lucky then lucky, r.rareName, r.rareSource = value, item.name, item.source end
    else
      loot, cash = loot + item.loot, cash + item.cash
      if value > best then best, r.top, r.topSource = value, item.name, item.source end
    end
  end
  local function hour(sum) return math.floor(3600.0 * sum / r.seconds) end
  r.cashHour, r.costHour = hour(cash), hour(r.cost)
  r.lootHour, r.rareHour = hour(loot), hour(rare)
  r.perHour = 1.0 * r.cashHour + r.lootHour - r.costHour
  finishTempo(r)
  r.confidence = confidence(r)
  r.items, r.cash, r.cost = nil, nil, nil
  return r
end

function Forecast.rows(at, sessions)
  if ns.inCombat() then return {} end
  if amount(at) == 0 then return {} end
  local ctx = readers(at)
  ctx.history, ctx.pools = {}, {}
  -- Nur gewählte Runden liefern Plätze und Beute. Ausnahmen beim Nachschlagen
  -- sind explizite Verweise auf Händlererlöse (soldFrom).
  if sessions == nil then sessions = Farm.list() end
  if type(sessions) ~= "table" or #sessions == 0 then return {} end
  local byKey, selected, out = {}, {}, {}
  local slot = Farm.todSlot(at)
  for _, h in ipairs(ns.Ledger.list()) do
    if amount(h.id) > 0 then ctx.history[h.id] = h end
  end
  for _, s in ipairs(sessions) do
    local key = type(s) == "table" and (s.id or s)
    if key and not ctx.pools[key] then
      ctx.pools[key] = { total = 0.0, limit = amount(s.vendor), claims = {} }
      selected[#selected + 1] = s
    end
  end
  for _, s in ipairs(selected) do
    -- stats liefert nur nicht ignorierte Artikel. Weder diese Liste noch
    -- die Sitzung verändern. Defekte alte Beute darf andere Runden nicht sperren.
    local ok, stats = pcall(Farm.stats, s, at)
    if ok then
      local parts, legacy = places(s, at, byKey, stats.seconds, slot)
      if next(parts) then
        for _, item in ipairs(stats.items) do collect(ctx, s, item, parts, legacy) end
      end
    end
  end
  for _, pool in pairs(ctx.pools) do
    if pool.total > 0 then
      for item, value in pairs(pool.claims) do
        if pool.limit < pool.total then value = value * pool.limit / pool.total end
        item.cash = item.cash + value
      end
    end
  end
  for _, row in pairs(byKey) do
    if row.seconds >= 300 then out[#out + 1] = finish(ctx, row, at) end
  end
  table.sort(out, function(a, b) return a.key < b.key end)
  return out, ctx.expires
end
