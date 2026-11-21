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
local function decode(e)
  if type(e) == "table" then
    if type(e[1]) ~= "number" then
      return nil
    end
    local hist = {}
    for i = 4, #e - 1, 2 do
      if type(e[i]) == "number" and type(e[i + 1]) == "number" then
        hist[#hist + 1] = { e[i] - DAY_BASE, e[i + 1] }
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
  for day, price in string.gmatch(tail or "", "(%-?%d+):(%-?%d+%.?%d*)") do
    hist[#hist + 1] = { tonumber(day), tonumber(price) }
  end
  return p, tonumber(q) or 0, tonumber(t) or 0, hist
end

local function encode(price, qty, stamp, hist)
  local parts = {}
  for i = 1, #hist do
    parts[i] = num0(hist[i][1]) .. ":" .. num0(hist[i][2])
  end
  return num0(price) .. ";" .. num0(qty) .. ";" .. num0(stamp) .. "|" .. table.concat(parts, ",")
end

Prices.decode, Prices.encode = decode, encode

---------------------------------------------------------------------------
-- Lesen
---------------------------------------------------------------------------

-- Verlauf -> "up", "down", "stable" oder "unknown": der heutige Preis gegen das Mittel der früheren Tage (Schwelle 10 %)
local function trendOf(hist)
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
function Prices.get(id)
  local m = market(false)
  local price, qty, seen, hist = decode(m and m.items[id])
  if not price then
    return nil
  end
  local age = math.max(0, now() - seen)
  return {
    price = price, qty = qty, seen = seen, ageHours = math.floor(age / 3600), fresh = age <= FRESH_SECONDS, trend = trendOf(hist),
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
    local _, _, _, hist = decode(m.items[id])
    hist = hist or {}
    local last = hist[#hist]
    if last and last[1] == day - DAY_BASE then
      last[2] = p -- derselbe Tag: der letzte Stand ersetzt den Eintrag
    else
      hist[#hist + 1] = { day - DAY_BASE, p }
    end
    while #hist > MAX_DAYS do
      table.remove(hist, 1)
    end
    m.items[id] = encode(p, qty[id] or 0, stamp, hist)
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

-- Beim Einloggen: alte Listenform (0.10.0, Commit b1b3d1f) in den Text umwandeln und Märkte ohne Scan seit 30 Tagen löschen
function Prices.maintain()
  local db = ns.db
  if type(db) ~= "table" or type(db.auction) ~= "table" or type(db.auction.markets) ~= "table" then
    return
  end
  local at = now()
  for key, m in pairs(db.auction.markets) do
    local last = type(m) == "table" and math.max(type(m.scanned) == "number" and m.scanned or 0, type(m.try) == "table" and type(m.try.at) == "number" and m.try.at or 0) or 0
    if type(m) ~= "table" or (at > 0 and last < at - MARKET_KEEP_SECONDS) then
      db.auction.markets[key] = nil
    elseif type(m.items) == "table" then
      for id, e in pairs(m.items) do
        if type(e) == "table" then
          local price, qty, stamp, hist = decode(e)
          m.items[id] = price and encode(price, qty, stamp, hist) or nil
        end
      end
    end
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
