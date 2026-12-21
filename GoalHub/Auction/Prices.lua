local ADDON, ns = ...

-- Preisspeicher (0.10.0): die Preise, die GoalHub aus einem eigenen Scan des Auktionshauses kennt, mit kurzem Verlauf.
-- Nur eigener Code; gelesen wird allein die öffentliche Schnittstelle des Spiels (siehe Scan.lua).
--
-- Gespeichert wird kontoweit (GoalHubDB.auction.markets[Markt].items[Gegenstand]) und klein: je Gegenstand EIN Text
--   "Preis;Menge;Zeitpunkt|Tag:Preis,Tag:Preis,..."   (Preis in Kupfer je Stück, Zeitpunkt in Sekunden, Tag = kleine laufende Tagesnummer
--   seit 2020-01-01, siehe DAY_BASE). Lesen und Schreiben nur über decode und encode.
-- Geschätzte Größe: bei vollem Verlauf (14 Tage) etwa 120 bis 180 Byte je Gegenstand, also bei 20.000 Gegenständen höchstens rund 3 MB je
-- Markt in der Datei (die frühere Zahlenliste brauchte gut das Dreifache, im Speicher wegen der Tabelle je Gegenstand noch mehr).
-- Die Fassung 0.10.0 (Commit b1b3d1f) speicherte eine Zahlenliste { Preis, Menge, Zeitpunkt, Tag, Preis, ... }; decode liest sie noch und
-- Prices.maintain wandelt sie beim Einloggen um. Märkte ohne Scan seit 30 Tagen löscht Prices.maintain ebenfalls.
-- 0.17.2: Jeder Verlaufseintrag merkt den Weg des Scans, aus dem er stammt: "p" = Seiten-Scan (Vorgabe, auch alle älteren Einträge ohne Merkmal),
-- "f" = Schnell-Scan (im Text als Buchstabe hinter dem Preis, "Tag:Preisf"). Die beiden Wege messen nicht ganz dasselbe (der Schnell-Scan führt
-- Varianten zusammen und dämpft Lockangebote anders); Trends werden deshalb nur aus Einträgen DESSELBEN Wegs wie der neueste gebildet (sameWay).
-- Der Verlauf hat höchstens einen Eintrag je Tag (Tageswechsel 6 Uhr, ns.dayKey) und höchstens 14 Tage. Höchstens 20.000 Gegenstände; darüber
-- fallen die mit der ältesten Sichtung zuerst heraus.
-- Markt = Realm und Fraktion. Annahme, in Forever prüfen: ein Auktionshaus gehört zu Realm und Fraktion (ein neutrales Auktionshaus
-- würde dann auch so gespeichert).
-- Rechnen: erst teilen, dann multiplizieren bzw. mit Kommazahlen, damit auch große Kupferbeträge nichts überlaufen lassen.

local Compat = ns.Compat

local Prices = { listeners = {} }
ns.Prices = Prices

local MAX_ITEMS = 20000
local MAX_DAYS = 14
local FRESH_SECONDS = 7 * 86400 -- ältere Preise zählen nicht mehr
local MARKET_KEEP_SECONDS = 30 * 86400 -- ein Markt ohne Scan seit 30 Tagen wird beim Einloggen gelöscht
local DAY_BASE = 18262 -- Tagesnummer von 2020-01-01 (Tage seit 1970): so bleiben die Tagesnummern im Text vierstellig
local TREND_LIMIT = 0.10 -- ab 10 % Abstand zum Mittel der früheren Tage steigt oder fällt ein Preis

-- Auktionshaus-Abzug: 5 %. Annahme, in Forever prüfen (Retail: 5 % bei 12 Stunden bis 48 Stunden Laufzeit, Classic: 5 % bis 15 %).
Prices.FEE = 0.95
Prices.FRESH_SECONDS = FRESH_SECONDS

local function now()
  return (type(time) == "function") and time() or 0
end

local cachedKey

-- Der Markt dieses Charakters. Im Kampf gilt der zuletzt gelesene.
function Prices.marketKey()
  if cachedKey and ns.inCombat() then
    return cachedKey
  end
  local okRealm, realm = Compat.try("GetRealmName")
  local okFaction, faction = Compat.try("UnitFactionGroup", "player")
  realm = okRealm and Compat.str(realm) or nil
  faction = okFaction and Compat.str(faction) or nil
  if realm or faction or not cachedKey then
    cachedKey = (realm or "?") .. "|" .. (faction or "?")
  end
  return cachedKey
end

local function market(create)
  local db = ns.db
  if type(db) ~= "table" then
    return nil
  end
  if type(db.auction) ~= "table" then
    if not create then
      return nil
    end
    db.auction = {}
  end
  if type(db.auction.markets) ~= "table" then
    if not create then
      return nil
    end
    db.auction.markets = {}
  end
  local key = Prices.marketKey()
  local m = db.auction.markets[key]
  if type(m) ~= "table" then
    if not create then
      return nil
    end
    m = { items = {} }
    db.auction.markets[key] = m
  end
  if type(m.items) ~= "table" then
    m.items = {}
  end
  return m
end

---------------------------------------------------------------------------
-- Tage
---------------------------------------------------------------------------

-- Tage seit 1970-01-01 für ein Datum (reine Rechnung, ohne os.time)
local function daysFromCivil(y, m, d)
  if m <= 2 then
    y = y - 1
  end
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local mp = (m + 9) % 12 -- März = 0
  local doy = math.floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

Prices.daysFromCivil = daysFromCivil -- 0.16.1: der Kalender (Data/Calendar.lua) rechnet damit

-- Laufende Nummer des Tages (ein Tag beginnt um 6 Uhr, siehe ns.dayKey)
function Prices.dayNumber(stamp)
  local y, m, d = string.match(ns.dayKey(stamp), "^(%d+)-(%d+)-(%d+)$")
  return daysFromCivil(tonumber(y) or 0, tonumber(m) or 1, tonumber(d) or 1)
end

---------------------------------------------------------------------------
-- Format eines Eintrags
---------------------------------------------------------------------------

local function num0(n)
  return string.format("%.0f", n)
end

-- Text (oder die alte Zahlenliste) -> price, qty, stamp, hist (Liste von { Tag, Preis }, älteste zuerst); nil bei Unbrauchbarem
local function decode(e, latestOnly)
  if type(e) == "table" then
    if type(e[1]) ~= "number" then
      return nil
    end
    local hist = {}
    for i = latestOnly and math.max(4, #e - 1) or 4, #e - 1, 2 do
      if type(e[i]) == "number" and type(e[i + 1]) == "number" then
        hist[#hist + 1] = { e[i] - DAY_BASE, e[i + 1], "p" }
      end
    end
    return e[1], e[2] or 0, e[3] or 0, hist
  end
  if type(e) ~= "string" then
    return nil
  end
  local head, tail = string.match(e, "^([^|]*)|?(.*)$")
  local p, q, t = string.match(head or "", "^(%-?%d+%.?%d*);(%-?%d+);(%-?%d+)$")
  p = tonumber(p)
  if not p then
    return nil
  end
  local hist = {}
  if latestOnly then tail = string.match(tail or "", "[^,]+$") end
  for day, price, way in string.gmatch(tail or "", "(%-?%d+):(%-?%d+%.?%d*)(%a?)") do
    hist[#hist + 1] = { tonumber(day), tonumber(price), way == "f" and "f" or "p" }
  end
  return p, tonumber(q) or 0, tonumber(t) or 0, hist
end

local function encode(price, qty, stamp, hist)
  local parts = {}
  for i = 1, #hist do
    parts[i] = num0(hist[i][1]) .. ":" .. num0(hist[i][2]) .. (hist[i][3] == "f" and "f" or "")
  end
  return num0(price) .. ";" .. num0(qty) .. ";" .. num0(stamp) .. "|" .. table.concat(parts, ",")
end

Prices.decode, Prices.encode = decode, encode

---------------------------------------------------------------------------
-- Lesen
---------------------------------------------------------------------------

-- Nur die Einträge desselben Wegs wie der neueste (0.17.2). Wechseln die Wege sich ab, gibt es nur wenige davon: dann kein Trend statt eines falschen.
local function sameWay(hist)
  local newest = hist[#hist]
  if not newest then
    return hist
  end
  local way, out = newest[3] or "p", {}
  for i = 1, #hist do
    if (hist[i][3] or "p") == way then
      out[#out + 1] = hist[i]
    end
  end
  return out
end

-- Verlauf -> "up", "down", "stable" oder "unknown": der heutige Preis gegen das Mittel der früheren Tage (Schwelle 10 %)
local function trendOf(hist)
  hist = sameWay(hist)
  local n = #hist
  if n < 2 then
    return "unknown"
  end
  local current = hist[n][2]
  local earlier = 0
  for i = 1, n - 1 do
    earlier = earlier + hist[i][2] / (n - 1) -- erst teilen, dann addieren
  end
  if type(current) ~= "number" or earlier <= 0 then
    return "unknown"
  end
  local ratio = current / earlier
  if ratio >= 1 + TREND_LIMIT then
    return "up"
  elseif ratio <= 1 - TREND_LIMIT then
    return "down"
  end
  return "stable"
end

-- Eintrag (Text oder alte Liste) -> Trend
function Prices.trend(entry)
  local price, _, _, hist = decode(entry)
  if not price then
    return "unknown"
  end
  return trendOf(hist)
end

-- Was der Scan zu einem Gegenstand weiß: { price, qty, seen, ageHours, fresh, trend } oder nil
local function scanEntry(m, id, at)
  local price, qty, seen, hist = decode(m and m.items[id])
  if not price then
    return nil
  end
  local age = math.max(0, (at or now()) - seen)
  return {
    price = price, qty = qty, seen = seen, ageHours = math.floor(age / 3600), fresh = age <= FRESH_SECONDS, trend = trendOf(hist),
    source = "scan",
  }
end

function Prices.get(id)
  return scanEntry(market(false), id)
end

-- Aus wie vielen Scan-Tagen der Verlauf eines Gegenstands besteht (0.16.1, "Preis steigt seit N Scans"); 0 ohne Eintrag
function Prices.scanCount(id)
  local m = market(false)
  local price, _, _, hist = decode(m and m.items[id])
  if not price then
    return 0
  end
  return #sameWay(hist)
end

-- Das Mittel der früheren Scan-Tage (ohne den neuesten) eines Gegenstands in Kupfer, oder nil bei weniger als zwei Tagen (0.16.1)
function Prices.earlierMean(id)
  local m = market(false)
  local price, _, _, hist = decode(m and m.items[id])
  if not price then
    return nil
  end
  hist = sameWay(hist)
  if #hist < 2 then
    return nil
  end
  local sum = 0
  for i = 1, #hist - 1 do
    sum = sum + hist[i][2]
  end
  return math.floor(sum / (#hist - 1) + 0.5)
end

-- Wie get, aber nur, wenn die Sichtung nicht älter als 7 Tage ist
function Prices.fresh(id)
  local entry = Prices.get(id)
  if entry and entry.fresh then
    return entry
  end
  return nil
end

-- Der Stand des letzten Scans dieses Marktes: { scanned, count, seconds, try } (try = abgebrochener Versuch { at, count, reason }) oder nil
function Prices.status()
  local m = market(false)
  if not m then
    return nil
  end
  if not m.scanned and not m.try then
    return nil
  end
  return { scanned = m.scanned, count = m.count or 0, seconds = m.seconds or 0, try = m.try }
end

-- Gibt es einen Scan, dessen Preise noch zählen?
function Prices.hasFreshScan()
  local m = market(false)
  return m ~= nil and type(m.scanned) == "number" and now() - m.scanned <= FRESH_SECONDS
end

-- Die EINE Bewertung eines Gegenstands (0.11.1): Farm-Sitzung, Farmfenster, Reiter Gold und Reiter Farmen rechnen nur hiermit.
-- Reihenfolge: 1. der eigene Preis des Spielers (genau wie eingegeben, auch 0); 2. Quest-Gegenstände zählen 0; 3. graue Qualität und an sich
-- gebundene Gegenstände: immer der Händlerpreis; 4. sonst das Größere aus Marktpreis mal 0,95 (Abzug des Auktionshauses) und Händlerpreis.
-- Marktpreis = eigener Scan (höchstens 7 Tage alt) vor Auctionator.
-- skipOwn: den eigenen Preis übergehen (die Farm-Sitzung hält den eigenen Preis immer live, siehe Farm.unitOf).
-- Liefert Stückwert in Kupfer, Quelle ("own", "scan", "auctionator", "vendor", "none"), Alter des Scans in Stunden (nur bei "scan") und eine
-- Tabelle { pending, details, vendor, market, marketSource, scan }: pending = die Daten des Gegenstands sind noch nicht da (dann sind Wert und
-- Quelle nil, nichts wird festgeschrieben); market = der Marktpreis je Stück vor dem Abzug (oder nil); scan = der Eintrag des Scans (Trend, Menge).
-- Rechnen: erst den Preis mit 0,95 malnehmen (Kommazahl), dann auf ganze Kupfer runden, nie Kupfer mal Menge als Ganzzahl.
local function value(id, skipOwn, quote)
  if not skipOwn and ns.Farm and ns.Farm.ownPrice then
    local own = ns.Farm.ownPrice(id)
    if own then
      local details = (not ns.inCombat()) and Compat.itemDetails(id) or nil
      return own, "own", nil, { details = details, vendor = details and details.sellPrice or 0 }
    end
  end
  if ns.inCombat() then
    return nil, nil, nil, { pending = true } -- im Kampf liest GoalHub nichts
  end
  local details = Compat.itemDetails(id)
  if not details then
    return nil, nil, nil, { pending = true }
  end
  local vendor = details.sellPrice or 0
  local info = { details = details, vendor = vendor }
  local function vendorOnly()
    if vendor > 0 then
      return vendor, "vendor", nil, info
    end
    return 0, "none", nil, info
  end
  -- Quest-Gegenstände (Klasse 12, Bindung "Quest" = 4) zählen nichts; Annahme, im Spiel prüfen: classID 12 und bindType 4 sind richtig
  if details.classID == 12 or details.bindType == 4 then
    return 0, "none", nil, info
  end
  -- Graue Gegenstände und an sich gebundene (bindType 1) lohnen sich nicht im Auktionshaus bzw. gehen dort nicht: nur der Händlerpreis
  if details.quality == 0 or details.bindType == 1 then
    return vendorOnly()
  end
  local market, _, source, scan = quote(id)
  if not market then
    return vendorOnly()
  end
  info.market, info.marketSource, info.scan = market, source, scan
  local net = math.floor(market * Prices.FEE + 0.5)
  if net > vendor then
    return net, source, scan and scan.ageHours or nil, info
  end
  return vendorOnly()
end

function Prices.value(id, skipOwn)
  return value(id, skipOwn, Compat.auctionPrice)
end

-- Kurzlebiger Leser für genau eine gemeinsame Auswertung im Farmberater.
-- Dieser nutzt nur eigene Scans, keine Preise aus fremden Addons. Den Markt
-- daher einmal ermitteln und ansonsten dieselben Regeln auf alle Waren anwenden.
function Prices.forecastReader(at)
  if ns.inCombat() then return nil end
  local m = market(false)
  local function localQuote(id)
    local entry = scanEntry(m, id, at)
    if entry and entry.fresh then return entry.price, nil, "scan", entry end
  end
  return function(id)
    if ns.inCombat() then return nil, nil, nil, { pending = true } end
    return value(id, false, localQuote)
  end
end

-- Die ältere Preisfolge für Aufrufer, die nur den Preis ohne Abzug brauchen (Schätze: "Wertvolles"): eigener Preis des Spielers, eigener Scan
-- (nicht älter als 7 Tage), Auctionator, Händlerpreis.
-- vendor: der Händlerpreis je Stück (oder nil). Liefert Preis, Quelle ("own", "scan", "auctionator", "vendor", "none"), die Angaben zum Scan
-- (nur bei "scan") und den Grund, falls der Marktpreis fehlt ("absent", "error", "none").
function Prices.resolve(id, vendor)
  local own = ns.Farm and ns.Farm.ownPrice and ns.Farm.ownPrice(id) or nil
  if own then
    return own, "own"
  end
  local price, why, source, info = Compat.auctionPrice(id)
  if price then
    return price, source, info
  end
  if type(vendor) == "number" and vendor > 0 then
    return vendor, "vendor", nil, why
  end
  return 0, "none", nil, why
end

-- Erlös nach Abzug für count Stück zu Stückpreis price (Kupfer)
function Prices.net(price, count)
  return math.floor(price * (count or 1) * Prices.FEE)
end

---------------------------------------------------------------------------
-- Schreiben
---------------------------------------------------------------------------

function Prices.addListener(fn)
  if type(fn) == "function" then
    Prices.listeners[#Prices.listeners + 1] = fn
  end
end

local function changed()
  for _, fn in ipairs(Prices.listeners) do
    ns.safe("prices:listener", fn)
  end
end

-- Übernimmt einen vollständigen Scan: price[id] und qty[id] (Kupfer je Stück, Menge). Liefert die Zahl der Gegenstände.
-- 0.11.1: in Scheiben. Die ersten COMMIT_SLICE Gegenstände werden sofort geschrieben, der Rest scheibenweise in den nächsten Bildern (so ruckelt
-- das Spiel nach dem Scan nicht); Stand, Obergrenze und die Hörer kommen erst nach der letzten Scheibe. done (optional) läuft danach.
-- Ein neuer Scan beendet vorher einen noch laufenden (Prices.flush).
local COMMIT_SLICE = 2000
local job -- der gerade laufende Übertrag { m, ids, at, price, qty, stamp, day, seconds, count, done }

-- Nur abgeschlossene Scans. Der Aufrufer erhält eine frische Historie mit relativen Tagesnummern.
-- Mit Auswahl (ID -> true) nur diese IDs und jeweils den letzten Tageswert lesen.
function Prices.visitScan(visitor, maxAge, selection)
  if ns.inCombat() then return "combat" end
  if job then return "busy" end
  local m = market(false)
  local stamp = m and m.scanned
  if type(stamp) ~= "number" or stamp <= 0 then return "missing" end
  local age = now() - stamp
  if age < 0 or age > maxAge then return "stale", stamp, age end
  local day = Prices.dayNumber(stamp) - DAY_BASE
  for id in pairs(selection or m.items) do
    local price, qty, seen, hist = decode(m.items[id], selection ~= nil)
    if seen == stamp and price and price > 0 and hist and hist[#hist] and hist[#hist][1] == day then
      visitor(id, price, qty, hist, day)
    end
  end
  return "ok", stamp, age
end

local function trimToLimit(m)
  local total = 0
  for _ in pairs(m.items) do
    total = total + 1
  end
  if total > MAX_ITEMS then
    local order = {}
    for id, e in pairs(m.items) do
      local _, _, seen = decode(e)
      order[#order + 1] = { id, seen or 0 }
    end
    table.sort(order, function(a, b)
      if a[2] ~= b[2] then
        return a[2] < b[2]
      end
      return a[1] < b[1]
    end)
    for i = 1, total - MAX_ITEMS do
      m.items[order[i][1]] = nil
    end
  end
end

-- 0.17.2: zusätzlich ein Zeitbudget je Scheibe (COMMIT_BUDGET_MS, gemessen alle 100 Gegenstände mit debugprofilestop): Decodieren und Codieren
-- kostet je Gegenstand Zeit, 2000 am Stück können ein Bild lang hängen. Ohne die Uhr gilt nur die Zahl COMMIT_SLICE.
local COMMIT_BUDGET_MS = 8

local function commitStep(j)
  local last = math.min(#j.ids, j.at + COMMIT_SLICE - 1)
  local profile = Compat.profileClock()
  local started = profile and profile() or 0
  local i = j.at
  while i <= last do
    local id = j.ids[i]
    local p = j.price[id]
    local _, _, _, hist = decode(j.m.items[id])
    hist = hist or {}
    local tail = hist[#hist]
    if tail and tail[1] == j.day - DAY_BASE then
      tail[2], tail[3] = p, j.way -- derselbe Tag: der letzte Stand ersetzt den Eintrag (samt Weg)
    else
      hist[#hist + 1] = { j.day - DAY_BASE, p, j.way }
    end
    while #hist > MAX_DAYS do
      table.remove(hist, 1)
    end
    j.m.items[id] = encode(p, j.qty[id] or 0, j.stamp, hist)
    i = i + 1
    if profile and (i - j.at) % 100 == 0 and i <= last and profile() - started > COMMIT_BUDGET_MS then
      break -- das Budget dieses Bildes ist aufgebraucht: der Rest kommt in der nächsten Scheibe
    end
  end
  j.at = i
end

local function commitFinish(j)
  job = nil
  local m = j.m
  m.scanned, m.count, m.seconds, m.try = j.stamp, j.count, j.seconds or 0, nil
  trimToLimit(m) -- Obergrenze: die mit der ältesten Sichtung zuerst heraus
  changed()
  if j.done then
    ns.safe("prices:done", j.done, j.count)
  end
end

local function commitNext()
  local j = job
  if not j then
    return
  end
  commitStep(j)
  if j.at > #j.ids then
    commitFinish(j)
  else
    ns.schedule("pricesCommit", 0, commitNext)
  end
end

-- Schreibt einen noch laufenden Übertrag sofort zu Ende (vor einem neuen Scan, im Probelauf)
function Prices.flush()
  local j = job
  while j and job == j do
    commitStep(j)
    if j.at > #j.ids then
      commitFinish(j)
    end
  end
end

-- way: "f" = Schnell-Scan, sonst Seiten-Scan (0.17.2, siehe sameWay)
function Prices.commit(price, qty, stamp, seconds, done, way)
  Prices.flush()
  local m = market(true)
  if not m then
    return 0
  end
  stamp = stamp or now()
  local ids = {}
  for id in pairs(price) do
    ids[#ids + 1] = id
  end
  local j = { m = m, ids = ids, at = 1, price = price, qty = qty, stamp = stamp, day = Prices.dayNumber(stamp), seconds = seconds, count = #ids, done = done, way = way == "f" and "f" or "p" }
  job = j
  commitStep(j)
  if j.at > #j.ids then
    commitFinish(j)
  else
    ns.schedule("pricesCommit", 0, commitNext)
  end
  return j.count
end

-- Ein abgebrochener Scan: nur vermerkt; die alten, vollständigen Preise bleiben unberührt
function Prices.recordTry(count, stamp, reason)
  local m = market(true)
  if m then
    m.try = { at = stamp or now(), count = count or 0, reason = reason }
  end
  changed()
end

-- Beim Einloggen: alte Listenform (0.10.0, Commit b1b3d1f) in den Text umwandeln und Märkte ohne Scan seit 30 Tagen löschen.
-- 0.11.1: höchstens einmal am Tag (db.auction.maintained = Tagesschlüssel) und über mehrere Bilder verteilt (MAINTAIN_SLICE Gegenstände je Bild).
local MAINTAIN_SLICE = 1500
local maintainRun = 0

local function maintainSlice(key, last, run)
  if run ~= maintainRun then
    return -- ein neuerer Lauf hat übernommen
  end
  local db = ns.db
  local m = type(db) == "table" and type(db.auction) == "table" and type(db.auction.markets) == "table" and db.auction.markets[key] or nil
  if type(m) ~= "table" or type(m.items) ~= "table" then
    return
  end
  local id, e = last, nil
  for _ = 1, MAINTAIN_SLICE do
    id, e = next(m.items, id)
    if id == nil then
      return
    end
    if type(e) == "table" then
      local price, qty, stamp, hist = decode(e)
      m.items[id] = price and encode(price, qty, stamp, hist) or nil -- nur ein vorhandener Schlüssel wird überschrieben oder gelöscht: next bleibt gültig
    end
  end
  ns.schedule("pricesMaintain:" .. tostring(key), 0, function() -- je Markt ein eigener Name, sonst verschluckt ein anstehender Lauf den anderen
    maintainSlice(key, id, run)
  end)
end

function Prices.maintain()
  local db = ns.db
  if type(db) ~= "table" or type(db.auction) ~= "table" or type(db.auction.markets) ~= "table" then
    return
  end
  local today = ns.dayKey()
  if db.auction.maintained == today then
    return
  end
  db.auction.maintained = today
  maintainRun = maintainRun + 1
  local at = now()
  local keys = {}
  for key, m in pairs(db.auction.markets) do
    local last = type(m) == "table" and math.max(type(m.scanned) == "number" and m.scanned or 0, type(m.try) == "table" and type(m.try.at) == "number" and m.try.at or 0) or 0
    if type(m) ~= "table" or (at > 0 and last < at - MARKET_KEEP_SECONDS) then
      db.auction.markets[key] = nil
    elseif type(m.items) == "table" then
      keys[#keys + 1] = key
    end
  end
  for _, key in ipairs(keys) do
    maintainSlice(key, nil, maintainRun)
  end
end

ns.addHook("enterWorld", function()
  Prices.maintain()
end)

-- Alles vergessen (nur für den Probelauf)
function Prices.clear()
  if ns.db then
    ns.db.auction = {}
  end
  changed()
end
