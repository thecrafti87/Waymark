local ADDON, ns = ...

-- Preisspeicher (0.10.0): die Preise, die Waymark aus einem eigenen Scan des Auktionshauses kennt, mit kurzem Verlauf.
-- Nur eigener Code; gelesen wird allein die öffentliche Schnittstelle des Spiels (siehe Scan.lua).
--
-- Gespeichert wird kontoweit (WaymarkDB.auction.markets[Markt].items[Gegenstand]) und klein: je Gegenstand EINE Zahlenreihe
--   { Preis, Menge, Zeitpunkt, Tag1, Preis1, Tag2, Preis2, ... }   (Preis in Kupfer je Stück, Tag = laufende Tagesnummer)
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

-- Laufende Nummer des Tages (ein Tag beginnt um 6 Uhr, siehe ns.dayKey)
function Prices.dayNumber(stamp)
  local y, m, d = string.match(ns.dayKey(stamp), "^(%d+)-(%d+)-(%d+)$")
  return daysFromCivil(tonumber(y) or 0, tonumber(m) or 1, tonumber(d) or 1)
end

---------------------------------------------------------------------------
-- Lesen
---------------------------------------------------------------------------

-- Zeitreihe -> "up", "down", "stable" oder "unknown": der heutige Preis gegen das Mittel der früheren Tage (Schwelle 10 %)
function Prices.trend(entry)
  local pairsCount = math.floor((#entry - 3) / 2)
  if pairsCount < 2 then
    return "unknown"
  end
  local current = entry[3 + pairsCount * 2]
  local earlier = 0
  for i = 1, pairsCount - 1 do
    earlier = earlier + entry[3 + i * 2] / (pairsCount - 1) -- erst teilen, dann addieren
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

-- Was der Scan zu einem Gegenstand weiß: { price, qty, seen, ageHours, fresh, trend } oder nil
function Prices.get(id)
  local m = market(false)
  local e = m and m.items[id]
  if type(e) ~= "table" or type(e[1]) ~= "number" then
    return nil
  end
  local age = math.max(0, now() - (e[3] or 0))
  return {
    price = e[1], qty = e[2] or 0, seen = e[3] or 0, ageHours = math.floor(age / 3600), fresh = age <= FRESH_SECONDS, trend = Prices.trend(e),
    source = "scan",
  }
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

-- Die EINE Preisfolge: eigener Preis des Spielers, eigener Scan (nicht älter als 7 Tage), Auctionator, Händlerpreis.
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
function Prices.commit(price, qty, stamp, seconds)
  local m = market(true)
  if not m then
    return 0
  end
  stamp = stamp or now()
  local day = Prices.dayNumber(stamp)
  local count = 0
  for id, p in pairs(price) do
    count = count + 1
    local e = m.items[id]
    if type(e) ~= "table" then
      e = { p, qty[id] or 0, stamp }
      m.items[id] = e
    else
      e[1], e[2], e[3] = p, qty[id] or 0, stamp
    end
    local len = #e
    if len >= 5 and e[len - 1] == day then
      e[len] = p -- derselbe Tag: der letzte Stand ersetzt den Eintrag
    else
      e[len + 1], e[len + 2] = day, p
    end
    while #e - 3 > MAX_DAYS * 2 do
      table.remove(e, 4)
      table.remove(e, 4)
    end
  end
  m.scanned, m.count, m.seconds, m.try = stamp, count, seconds or 0, nil
  -- Obergrenze: die mit der ältesten Sichtung zuerst heraus
  local total = 0
  for _ in pairs(m.items) do
    total = total + 1
  end
  if total > MAX_ITEMS then
    local order = {}
    for id, e in pairs(m.items) do
      order[#order + 1] = { id, type(e) == "table" and e[3] or 0 }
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
  changed()
  return count
end

-- Ein abgebrochener Scan: nur vermerkt; die alten, vollständigen Preise bleiben unberührt
function Prices.recordTry(count, stamp, reason)
  local m = market(true)
  if m then
    m.try = { at = stamp or now(), count = count or 0, reason = reason }
  end
  changed()
end

-- Alles vergessen (nur für den Probelauf)
function Prices.clear()
  if ns.db then
    ns.db.auction = {}
  end
  changed()
end
