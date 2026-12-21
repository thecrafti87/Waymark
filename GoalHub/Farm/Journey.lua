local ADDON, ns = ...
local Compat = ns.Compat
local Journey = { rev = 0 }
ns.Journey = Journey

local MAX_ROUTES, MAX_SAMPLES, MAX_SECONDS = 120, 5, 180 * 60
local INTERVAL, STAY, MAX_GAP = 5, 20, 60
local active

local function number(n, low, high)
  return type(n) == "number" and n >= low and n <= high
end

local function integer(n, low, high)
  return number(n, low, high) and n == math.floor(n)
end

local function validMap(map)
  return integer(map, 1, 2147483647)
end

local function position(x, y)
  return number(x, 0, 1) and number(y, 0, 1) and (x ~= 0 or y ~= 0)
end

local function placeName(s)
  return type(s) == "string" and s:find("%S") and not s:find("[|%c]")
end

-- Wie Farm.spotNow, unabhängig von Sitzung und noch unbestätigten Platzwechseln.
-- Die Kartennummer bleibt auch dann erhalten, wenn die Position gerade fehlt.
local function currentPlace()
  local zone = Compat.zoneName()
  if not placeName(zone) then return nil end
  local inside = Compat.inInstance()
  if inside == nil then return nil end
  local sub, map, x, y
  if not inside then
    sub = Compat.subZoneName()
    if sub and not placeName(sub) then return nil end
    map = Compat.bestMap()
    if validMap(map) then
      x, y = Compat.mapPositionOn(map)
      if not position(x, y) then x, y = nil, nil end
    else
      map = nil
    end
  end
  return { key = zone .. "|" .. (sub or ""), zone = zone, sub = sub,
    map = map, x = x, y = y, inside = inside }
end

function Journey.origin()
  if ns.inCombat() then return nil end
  -- Ein überflogener Platz ist kein Ausgangspunkt und insbesondere nicht "hier".
  if Compat.playerState("taxi") or Compat.playerState("flying") or Compat.playerState("dead") then return nil end
  return currentPlace()
end

-- spotRanking liefert je nach Fassung nur den Schlüssel. Niemals den
-- übersetzten Anzeigenamen als Schlüssel verwenden, auch nicht für alte Gebiete.
local function target(row)
  if type(row) ~= "table" or row.other or type(row.key) ~= "string" then return nil end
  local zone, sub = row.key:match("^([^|]+)|([^|]*)$")
  if not placeName(zone) or (row.zone ~= nil and row.zone ~= zone) then return nil end
  if row.legacy ~= nil and type(row.legacy) ~= "boolean" then return nil end
  local legacy = row.legacy == true
  if legacy ~= (sub == "~zone") then return nil end
  if legacy then sub = "" end
  if sub ~= "" and not placeName(sub) then return nil end
  if row.sub ~= nil and row.sub ~= sub then return nil end
  if row.map ~= nil and not validMap(row.map) then return nil end
  local hasPos = row.mx ~= nil or row.my ~= nil
  if hasPos and (not row.map or not position(row.mx, row.my)) then return nil end
  if row.mn ~= nil and not integer(row.mn, hasPos and 1 or 0, 2147483647) then return nil end
  return { key = row.key, zone = zone, sub = sub, map = row.map, x = row.mx, y = row.my,
    legacy = legacy, instance = row.instance == true, name = type(row.name) == "string" and row.name or nil }
end

local function validOrigin(o)
  return type(o) == "table" and placeName(o.zone)
    and (o.sub == nil or o.sub == "" or (o.sub ~= "~zone" and placeName(o.sub)))
    and o.key == o.zone .. "|" .. (o.sub or "")
    and (o.map == nil or validMap(o.map))
    and ((o.x == nil and o.y == nil) or (o.map and position(o.x, o.y)))
    and (o.inside == nil or type(o.inside) == "boolean")
    and (not o.inside or (not o.map and not o.sub))
end

-- Nur auf derselben Karte und mit echten Kartenmaßen in Yard.
local function distance(o, t, batch)
  if o.inside or not o.x or not t.x or o.map ~= t.map or t.legacy then return nil end
  -- Ein Vergleich hat genau eine Ausgangskarte, auch wenn ihre Maße fehlen.
  local w, h
  if batch and batch.measured then
    w, h = batch.width, batch.height
  else
    w, h = Compat.mapWorldSize(o.map)
    if batch then batch.measured, batch.width, batch.height = true, w, h end
  end
  if not (type(w) == "number" and w > 0 and w < math.huge
      and type(h) == "number" and h > 0 and h < math.huge) then return nil end
  local d = math.sqrt(((o.x - t.x) * w) ^ 2 + ((o.y - t.y) * h) ^ 2)
  if d < math.huge then return d end
end

-- Benanntes Teilgebiet oder Instanz wie bei Session. Ohne Teilgebiet
-- reicht draußen der Gebietsname nicht: höchstens 80 Yard zum Mittelpunkt.
local function matches(o, t, batch)
  if t.legacy or o.key ~= t.key or (t.map and o.map ~= t.map) then return false end
  if o.inside then return not t.map and t.sub == "" end
  if t.sub ~= "" then return true end
  local d = distance(o, t, batch)
  return d ~= nil and d <= 80
end

local function route(o, t)
  -- Nur Schlüssel und Karten, nie Koordinaten oder Anzeigenamen speichern.
  return (o.inside and "i" or o.map or 0) .. "|" .. o.key .. "|" .. (t.map or 0) .. "|" .. t.key
end

local function character()
  local chars = ns.db and ns.db.chars
  if type(chars) ~= "table" or ns.dbReadOnly then return nil end
  local key = ns.charKey()
  local rec = key and chars[key]
  if type(rec) == "table" and (rec.farmJourneys == nil or type(rec.farmJourneys) == "table") then
    return rec
  end
end

-- Neueste Änderung zuerst. Lesen legt nichts an und ändert die Reihenfolge nicht.
local function find(rec, id)
  if rec and rec.farmJourneys then
    for i, entry in ipairs(rec.farmJourneys) do
      if type(entry) == "table" and entry.id == id then return entry, i end
    end
  end
end

local function samples(entry)
  local list = {}
  if entry and type(entry.times) == "table" then
    for _, seconds in ipairs(entry.times) do
      if integer(seconds, 1, MAX_SECONDS) then
        list[#list + 1] = seconds
        if #list == MAX_SAMPLES then break end
      end
    end
  end
  return list
end

local function save(rec, id, minutes, seconds)
  local old, index = find(rec, id)
  local times = samples(old)
  if seconds then
    table.insert(times, 1, seconds)
    times[MAX_SAMPLES + 1] = nil
    if old and integer(old.minutes, 1, 180) then minutes = old.minutes end
  elseif minutes == (old and old.minutes) then
    return
  end
  local routes = rec.farmJourneys or {}
  if index then table.remove(routes, index) end
  if minutes or #times > 0 then
    table.insert(routes, 1, { id = id, minutes = minutes, times = times })
  end
  while #routes > MAX_ROUTES do routes[#routes] = nil end
  rec.farmJourneys = routes
  Journey.rev = Journey.rev + 1
end

local function estimate(o, row, batch)
  if ns.inCombat() then return nil, "unknown", 0 end
  local t = target(row)
  if not t or not validOrigin(o) then return nil, "unknown", 0 end
  if matches(o, t, batch) then return 0, "here", 0 end
  local id = route(o, t)
  local entry
  if batch then entry = batch.routes[id] else entry = find(character(), id) end
  if entry and integer(entry.minutes, 1, 180) then return entry.minutes * 60, "manual", 0 end
  local times = samples(entry)
  local n = #times
  if n > 0 then
    table.sort(times)
    local middle = math.floor((n + 1) / 2)
    return (times[middle] + times[n + 1 - middle]) / 2, "learned", n
  end
  local d = distance(o, t, batch)
  -- Annahme: 7 Yard/s zu Fuß und 40 % Umweg für Gelände. Kein Routenwissen.
  if d and d > 0 then return math.ceil(d / 7 * 1.4), "distance", 0 end
  return nil, "unknown", 0
end

-- at ist absichtlich ohne Einfluss: keine angenommene Tageszeit oder Abkürzung.
function Journey.estimate(o, row, at)
  return estimate(o, row)
end

-- Nur für die Dauer einer einzigen synchronen Sortierung, nie im Spielstand.
-- Aktive Figur und ihre Wege einmal lesen. Wie find zählt der erste Treffer.
function Journey.reader(o)
  local batch = { routes = {} }
  if not ns.inCombat() and validOrigin(o) then
    local rec = character()
    for _, entry in ipairs(rec and rec.farmJourneys or {}) do
      if type(entry) == "table" and type(entry.id) == "string" and not batch.routes[entry.id] then
        batch.routes[entry.id] = entry
      end
    end
  end
  return function(row) return estimate(o, row, batch) end
end

function Journey.setMinutes(o, row, minutes)
  if ns.inCombat() then return false end
  if minutes ~= nil and not integer(minutes, 1, 180) then return false end
  local t = target(row)
  if not t or not validOrigin(o) then return false end
  local rec = character()
  if not rec then return false end
  save(rec, route(o, t), minutes)
  return true
end

local function stop()
  if active then
    active = nil
    Journey.rev = Journey.rev + 1
  end
end
Journey.cancel = stop
ns.addHook("combatStart", stop)

function Journey.pending()
  if ns.inCombat() or not active then return nil end
  local t = active.target
  return { key = t.key, name = t.name or (t.sub ~= "" and t.sub or t.zone), started = active.started }
end

local function stamp(at)
  if at == nil then
    local ok, value = Compat.try("time")
    if ok then at = Compat.num(value) end
  end
  if integer(at, 0, 9007199254740991) then return at end
end

-- Tod und AFK verwerfen die Messung. Unlesbare Zustände sind keine Freigabe.
local function awake()
  if not Compat.has("UnitIsDeadOrGhost") or Compat.playerState("dead") ~= false then return false end
  local ok, afk = Compat.try("UnitIsAFK", "player")
  return ok and Compat.knownFlag(afk) == false
end

local function grounded()
  return Compat.has("UnitOnTaxi") and Compat.playerState("taxi") == false
    and Compat.has("IsFlying") and Compat.playerState("flying") == false
    and Compat.isFalling() == false
end

function Journey.sample(at)
  if ns.inCombat() then stop() return false end
  if not active then return false end
  at = stamp(at)
  if not at then return false end
  local trip = active
  local gap = at - trip.last
  if gap < 0 or gap > MAX_GAP or at - trip.started > MAX_SECONDS or not awake() then
    stop()
    return false
  end
  trip.last = at
  local o = grounded() and currentPlace()
  if at == trip.started or not o or not matches(o, trip.target) then
    trip.since = nil
    return false
  end
  -- Erst nach durchgehendem Aufenthalt bestätigen. Die Wartezeit selbst zählt nicht.
  if not trip.since or gap > INTERVAL * 2 then trip.since = at end
  if at - trip.since < STAY then return false end
  local elapsed = trip.since - trip.started
  stop()
  if elapsed < 1 or character() ~= trip.rec then return false end
  save(trip.rec, trip.id, nil, elapsed)
  return true
end

-- Ein einziger ausstehender Aufruf, auch bei sofortigem Abbruch und Neustart.
-- Core.schedule ruft bei fehlendem Timer synchron zurück: keine Rekursion.
local scheduling = false
local tick
local function schedule()
  scheduling = true
  ns.schedule("farm:journey", INTERVAL, tick)
  scheduling = false
end

tick = function()
  if not active then return end
  if ns.inCombat() or scheduling then stop() return end
  local at = stamp()
  if not at then stop() return end
  Journey.sample(at)
  if active then schedule() end
end

local frame
local function watch()
  if frame then return true end
  local ok, f = Compat.try("CreateFrame", "Frame")
  if not ok or not Compat.callMethod(f, "SetScript", "OnEvent", stop) then return false end
  if not Compat.callMethod(f, "RegisterEvent", "PLAYER_DEAD")
      or not Compat.callMethod(f, "RegisterEvent", "PLAYER_LOGOUT") then return false end
  frame = f
  return true
end

local function detectable(t)
  if not t or t.legacy then return false end
  -- Draußen brauchen wir ein benanntes Teilgebiet oder eine Position.
  -- Alte Gebietszeilen ohne beides werden weiterhin manuell geplant.
  return t.sub ~= "" or (t.map ~= nil and t.x ~= nil) or (not t.map and t.instance)
end

function Journey.canTime(row)
  if ns.inCombat() then return false end
  return detectable(target(row))
end

function Journey.begin(o, row, at)
  if ns.inCombat() or active then return false end
  local t = target(row)
  at = stamp(at)
  if not at or not detectable(t) or not validOrigin(o) then return false end
  local live = currentPlace()
  if not live or route(live, t) ~= route(o, t) or matches(live, t) then return false end
  local rec = character()
  if not rec or not awake() or not grounded() or not watch() then return false end
  active = { target = t, id = route(live, t), rec = rec, started = at, last = at }
  Journey.rev = Journey.rev + 1
  schedule()
  return active ~= nil
end
