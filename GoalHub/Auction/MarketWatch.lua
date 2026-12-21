local ADDON, ns = ...

-- ns.MarketWatch.evaluate(targets, sellList, previousProtected, options) -> Ergebnis, alle Argumente optional.
-- targets[id] = { direction = "up" oder "down", price = Kupfer je Stück }, inklusive Grenze.
-- sellList = ns.Sell.list() aktuell, previousProtected = Ergebnis.protected vom vorigen Aufruf
-- desselben Charakters und Markts. Keine Speicherung. Nur bei status "ok" Zustand übernehmen.
-- Ergebnis: status (ok/combat/missing/busy/stale), scanned, ageSeconds, ownedStatus
-- (closed/unavailable/partial/empty/ok), ownedCount, protected[id] = Schutzgrund,
-- deals, undercuts, alerts, recovered je als Liste, totals je Listenname vor Kürzung.
-- Zeilen: id, price, scanQty (Gesamtmenge!), quantityUncertain=true, way ("p"/"f").
-- deals zusätzlich reference (Median), days, discountPct, saving (netto je Stück).
-- undercuts: ownPrice, ownQty, difference. alerts: target, direction (Zustand, kein Ereignis).
-- recovered: reason (vorher), count (jetzt verkäuflich). Grenzen siehe limits.
-- Nur vorhandener AH-Puffer, keine Abfrage ans AH. Nach OWNED_AUCTIONS_UPDATED neu auswerten.
-- Bei leerem Puffer ist unbekannt, ob bereits geladen wurde. Keine Verkäuferdaten.
-- options (4. Argument): { discount = 50, minSaving = 0 }, Prozent und Kupfer je Stück.
-- options.alertsOnly=true: nur Ziele und Rückkehrer nachschlagen, kein AH-Zugriff,
-- ownedStatus="skipped", deals und undercuts leer. Eigene Preise zählen für beide Alarmrichtungen.
-- ns.MarketWatch.comparable(id) -> boolean, auch bei unbekannter Klasse oder im Kampf false.
-- Ersparnis muss auch bei minSaving=0 positiv sein. Nur bei Scan oder manuell aufrufen.

local C, Prices = ns.Compat, ns.Prices
local limits = { maxAge = 3600, minDays = 3, historyDays = 14, minQty = 3,
  maxOwned = 1000, maxRows = 100, discount = 50, minSaving = 0 }
local Watch = { limits = limits }
ns.MarketWatch = Watch

local function readable(t)
  return type(t) == "table" and not C.isSecret(t)
end

-- Aktive Sofortkäufe. Bei Stapeln ist buyoutAmount der gesamte Posten.
local function owned(result)
  local byID = {}
  result.ownedStatus = "closed"
  if not ns.Scan or not ns.Scan.open then return byID end
  local ok, n = C.try("C_AuctionHouse.GetNumOwnedAuctions")
  n = ok and C.num(n)
  local rows
  if not n then
    ok, rows = C.try("C_AuctionHouse.GetOwnedAuctions")
    if ok and readable(rows) then n = #rows end
  end
  if not n or n < 0 or n % 1 ~= 0 then
    result.ownedStatus = "unavailable"
    return byID
  end
  result.ownedStatus = n == 0 and "empty" or n > limits.maxOwned and "partial" or "ok"
  local active = Enum and Enum.AuctionStatus and Enum.AuctionStatus.Active or 0
  for i = 1, math.min(n, limits.maxOwned) do
    local a
    if rows then
      a = rows[i]
    else
      local success, entry = C.try("C_AuctionHouse.GetOwnedAuctionInfo", i)
      if success then a = entry end
    end
    local status = readable(a) and C.num(a.status)
    if not status then
      result.ownedStatus = "partial"
    elseif status == active then
      local key = a.itemKey
      local id = readable(key) and C.num(key.itemID) or C.num(a.itemID)
      local qty, unit, total = C.num(a.quantity), C.num(a.unitPrice), C.num(a.buyoutAmount)
      if qty and qty > 0 and total and total > 0 and (not unit or unit <= 0) then
        unit = total / qty
      end
      if not id or not qty or qty <= 0 then
        result.ownedStatus = "partial"
      elseif unit and unit > 0 then
        local group = byID[id] or { auctions = {}, lowest = unit }
        byID[id] = group
        group.lowest = math.min(group.lowest, unit)
        group.auctions[#group.auctions + 1] = { price = unit, qty = qty }
        result.ownedCount = result.ownedCount + 1
      end
    end
  end
  return byID
end

-- Nur frühere Tage desselben Scanwegs. Der untere Median bleibt bei gerader
-- Stichprobe konservativ. Ein einzelner hoher Ausreißer erzeugt keinen Treffer.
local function reference(hist, day, way)
  local values, seen = {}, {}
  for i = #hist - 1, 1, -1 do
    local d, p, w = unpack(hist[i])
    if w == way and d < day and d >= day - limits.historyDays and p > 0 and not seen[d] then
      seen[d] = true
      values[#values + 1] = p
    end
  end
  if #values >= limits.minDays then
    table.sort(values)
    return values[math.ceil(#values / 2)], #values
  end
end

-- Der Scan kennt keine Varianten mehr. Nur Klassen ohne Ausrüstungs- oder Käfigvarianten.
local comparable = { [0]=true, [3]=true, [5]=true, [6]=true, [7]=true, [8]=true,
  [9]=true, [12]=true, [16]=true }
local protection = { min=true, vendor=true, earlier=true, lot=true }
local ranking = { deals="saving", undercuts="difference", alerts="id", recovered="id" }

function Watch.comparable(id)
  if ns.inCombat() or not C.num(id) or id <= 0 or id % 1 ~= 0 then return false end
  return comparable[C.itemClass(id)] == true
end

function Watch.evaluate(targets, sellList, previousProtected, options)
  local r = { deals={}, undercuts={}, alerts={}, recovered={}, totals={}, protected={}, ownedCount=0 }
  options = options or {}
  local selection = options.alertsOnly and {} or nil
  local discount = math.max(0, math.min(100, C.num(options.discount) or limits.discount))
  local minimum = math.max(0, C.num(options.minSaving) or limits.minSaving)
  local own, recovered = nil, {}
  local function visit(id, price, qty, hist, day)
    if not selection and not own then own = owned(r) end
    local group = own and own[id]
    local way = hist[#hist][3]
    local target = targets and targets[id]
    local hit = type(target) == "table" and C.num(target.price) and target.price > 0 and
      ((target.direction == "up" and price >= target.price) or (target.direction == "down" and price <= target.price))
    local ref, days, saving
    if not selection and qty >= limits.minQty and #hist > limits.minDays then
      ref, days = reference(hist, day, way)
      if ref and price <= ref * (100 - discount) / 100 then
        saving = Prices.net(ref, 1) - price
      end
    end
    local deal = saving and saving > 0 and saving >= minimum
    if not (deal or hit or group or recovered[id]) then return end
    if not Watch.comparable(id) then return end
    local function add(list, row)
      row.id, row.price, row.scanQty = id, price, qty
      row.quantityUncertain, row.way = true, way
      list[#list + 1] = row
    end
    if hit then add(r.alerts, { target=target.price, direction=target.direction }) end
    if recovered[id] then add(r.recovered, recovered[id]) end
    -- Auch bei mehreren eigenen Posten nur unter dem billigsten eigenen Preis.
    if group then
      if price >= math.floor(group.lowest) then return end
      for _, a in ipairs(group.auctions) do
        add(r.undercuts, { ownPrice=a.price, ownQty=a.qty, difference=a.price-price })
      end
    end
    if deal then
      add(r.deals, { reference=ref, days=days, saving=saving, discountPct=math.floor((ref-price)*100/ref) })
    end
  end
  if ns.inCombat() then r.status = "combat" return r end
  if sellList then
    for _, entry in ipairs(sellList.excluded or {}) do
      if protection[entry.reason] then r.protected[entry.id] = entry.reason end
    end
    for _, entry in ipairs(sellList.items or {}) do
      local reason = previousProtected and previousProtected[entry.id]
      if protection[reason] and not r.protected[entry.id] then
        recovered[entry.id] = { reason=reason, count=entry.count }
      end
    end
  end
  if selection then
    r.ownedStatus = "skipped"
    for id in pairs(targets or {}) do selection[id] = true end
    for id in pairs(recovered) do selection[id] = true end
  end
  r.status, r.scanned, r.ageSeconds = Prices.visitScan(visit, limits.maxAge, selection)
  if r.status == "ok" and not selection and not own then owned(r) end
  for name, field in pairs(ranking) do
    local list = r[name]
    r.totals[name] = #list
    table.sort(list, function(a,b)
      if a[field] ~= b[field] then return a[field] > b[field] end
      return a.id < b.id
    end)
    if name == "deals" or name == "undercuts" then
      for i = #list, limits.maxRows + 1, -1 do list[i] = nil end
    end
  end
  return r
end
