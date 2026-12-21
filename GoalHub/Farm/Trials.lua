local ADDON, ns = ...
local C = ns.Compat
local Trials = {}
ns.FarmTrials = Trials

-- Kein Aufbau beim Laden. Alle Listen, auch die Questie-Treffer, leben nur
-- in diesem Aufruf. Grenzen gelten schon beim ersten Öffnen des Reiters.
local MAX_IDS, MAX_ROWS = 40, 12
local MAX_ITEMS, MAX_NPCS, MAX_AREAS = 20, 32, 48
local function clean(v)
  if not C.isSecret(v) then return v end
end

local function number(v)
  v = clean(v)
  if type(v) == "number" and v >= 0 and v < math.huge then return v end
end

local function idOf(v)
  v = number(v)
  if v and v > 0 and v < 1e8 and v == math.floor(v) then return v end
end

local function nameOf(v)
  v = clean(v)
  if type(v) == "string" and v:find("%S") then return v end
end

local function field(t, k)
  t = clean(t)
  if type(t) == "table" then return clean(rawget(t, k)) end
end

local function call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, value = pcall(fn, ...)
  if ok then return clean(value) end
end

-- next statt pairs: keine fremden Iteratoren oder Längenoperationen.
-- Auch Fehler und ungültige Einträge verbrauchen das Kontingent.
local function each(t, limit, visit)
  t = clean(t)
  if type(t) ~= "table" then return end
  local key
  for i = 1, limit do
    local ok, k, v = pcall(next, t, key)
    if not ok or C.isSecret(k) or k == nil then break end
    key = k
    if not C.isSecret(v) and visit(k, v) then break end
  end
end

local function add(p, id, drop)
  if not id then return end
  if not p.seen[id] and #p.ids < MAX_IDS then
    p.seen[id] = true
    p.ids[#p.ids + 1] = id
  end
  if drop and p.seen[id] and not p.drop[id] then
    p.drop[id] = true
    p.queries[#p.queries + 1] = id
  end
end

-- Gleiche Stufentoleranz wie Professions/Spots. Für Angeln ausschließlich
-- ausdrücklich beim Fisch genannte Gebiete, für Leder gemeinsame Tierstufen.
local function builtins(p)
  local data = ns.ProfessionRouteData or {}
  local side = call(ns.Ammo and ns.Ammo.side)
  local ids = {}
  for id, item in pairs(data.items or {}) do
    if idOf(id) and type(item) == "table" then ids[#ids + 1] = id end
  end
  table.sort(ids)
  local function areas(list, kind)
    for _, z in ipairs(list or {}) do
      local map, low, high = idOf(z.map), idOf(field(z.lvl, 1)), idOf(field(z.lvl, 2))
      if map and low and high and low <= high then
        local allowed = low <= p.level + 3 and (not side or not z.f or z.f == "N" or z.f == side)
        p.blocked[map] = not allowed or high < p.level - 15
        p.gap[map] = math.max(0, p.level - high, low - p.level)
        if not p.blocked[map] then
          for _, id in ipairs(ids) do
            local item, fits = data.items[id], false
            if item.kind == kind then
              if kind == "skin" then
                local a, b = idOf(field(item.mob, 1)), idOf(field(item.mob, 2))
                local c, d = idOf(field(z.mob, 1)), idOf(field(z.mob, 2))
                fits = a and b and c and d and math.max(a, c, p.level - 15) <= math.min(b, d, p.level + 3)
              else
                for _, area in ipairs(item.zones or {}) do
                  if area == map then fits = true break end
                end
              end
              if fits then
                add(p, id)
                p.centers[#p.centers + 1] = { kind = kind, id = id, map = map, center = true, mx = .5, my = .5 }
              end
            end
          end
        end
      end
    end
  end
  areas(data.skinningZones, "skin")
  areas(data.fishingZones, "fish")
  return ids
end

-- Ledger.list ist im Projekt auf 500 Belege begrenzt. Ein Angebot ist kein
-- Verkauf. Nur positive Verkaufsbilanz ohne jüngste Retouren für die Auswahl.
local function personal(p)
  local sold, loot, ids = {}, {}, {}
  local function consider(id)
    if not sold[id] and not loot[id] then ids[#ids + 1] = id end
  end
  local entries = call(ns.Ledger and ns.Ledger.list)
  for i = 1, 500 do
    local r = field(entries, i)
    if not r then break end
    local id = idOf(field(r, "id"))
    if id then
      p.sales[id] = r
      local n, back, streak = number(field(r, "sold")), number(field(r, "returned")), number(field(r, "streak"))
      if n and back and n > back and streak == 0 then
        consider(id)
        sold[id] = n - back
      end
    end
  end
  local sessions = call(ns.Farm and ns.Farm.list)
  for i = 1, 6 do
    local s = field(sessions, i)
    if not s then break end
    each(field(s, "loot"), 32, function(id, entry)
      local count = idOf(field(entry, "count"))
      if idOf(id) and count then
        consider(id)
        loot[id] = (loot[id] or 0) + count
      end
    end)
  end
  local function better(a, b)
    if sold[a] ~= sold[b] then return (sold[a] or 0) > (sold[b] or 0) end
    if loot[a] ~= loot[b] then return (loot[a] or 0) > (loot[b] or 0) end
    return a < b
  end
  -- Auch bei vielen Verkäufen Platz für selbst gesammelte Materialien
  -- lassen, sowohl vor der Klassenprüfung als auch vor den Questie-Abfragen.
  local function alternate(list)
    local trades, gathered, out = {}, {}, {}
    for _, id in ipairs(list) do
      local group = sold[id] and trades or gathered
      group[#group + 1] = id
    end
    for i = 1, math.max(#trades, #gathered) do
      if trades[i] then out[#out + 1] = trades[i] end
      if gathered[i] then out[#out + 1] = gathered[i] end
    end
    return out
  end
  table.sort(ids, better)
  local order = alternate(ids)
  local materials, selection, scanned = {}, {}, {}
  local pending = C.pendingDetails
  for i = 1, math.min(48, #order) do
    local id = order[i]
    if call(C.itemClass, id) == 7 then
      materials[#materials + 1] = id
      if sold[id] then selection[id] = true end
    end
  end
  C.pendingDetails = pending
  -- Niemals den gesamten Markt durchlaufen, auch nicht zur Vorauswahl.
  if next(selection) then
    local status = call(ns.Prices and ns.Prices.visitScan, function(id, price)
      if idOf(id) and selection[id] and number(price) and price > 0 then scanned[id] = true end
    end, 3600, selection)
    if status ~= "ok" then scanned = {} end
  end
  table.sort(materials, function(a, b)
    if scanned[a] ~= scanned[b] then return scanned[a] == true end
    return better(a, b)
  end)
  return alternate(materials)
end

local function pool()
  local p = { ids = {}, seen = {}, queries = {}, drop = {}, centers = {}, blocked = {}, gap = {}, sales = {} }
  p.level = idOf(call(C.playerLevel))
  if not p.level then return p end
  local ids = builtins(p)
  local materials = personal(p)
  for i = 1, math.min(8, #materials) do add(p, materials[i], true) end
  -- Weitere mögliche Gegnerbeute aus dem eigenen Fundus: Fleisch und
  -- berufsunabhängige Materialien (Stoffe). Ohne Fundpunkt keine Zeile.
  for _, id in ipairs(ids) do
    local item = ns.ProfessionRouteData.items[id]
    local low, high = idOf(field(item.mob, 1)), idOf(field(item.mob, 2))
    if item.kind == "meat" and low and high and low <= p.level + 3 and high >= p.level - 15 then
      add(p, id, true)
    end
  end
  for _, m in ipairs(ns.Materials and ns.Materials.list or {}) do
    if not m.prof then add(p, idOf(m.id), true) end
  end
  for i = 9, #materials do add(p, materials[i], true) end
  for _, id in ipairs(p.ids) do add(p, id, true) end
  return p
end

function Trials.seeds()
  if ns.inCombat() then return {} end
  return pool().ids
end

-- Wie Bridges.lua, aber kein dropInfo: das zählt die gesamte Gegnerliste.
-- Nur direkte Einzelabfragen, nie die Questie-Datenbank durchlaufen.
local function questie(p, offer)
  if #p.queries == 0 or call(C.isAddOnLoaded, "Questie") ~= true
      or call(C.rawPath, "Questie.started") ~= true then return end
  local db = call(C.rawPath, "QuestieLoader._modules.QuestieDB")
  local zones = call(C.rawPath, "QuestieLoader._modules.ZoneDB")
  local item, npc = field(db, "QueryItemSingle"), field(db, "QueryNPCSingle")
  local convert = field(zones, "GetUiMapIdByAreaId")
  if type(item) ~= "function" or type(npc) ~= "function" or type(convert) ~= "function" then return end
  local npcs, areas = 0, 0
  local function lookup(id, mob)
    npcs = npcs + 1
    local name = nameOf(call(npc, mob, "name"))
    if not name then return end
    each(call(npc, mob, "spawns"), 4, function(area, points)
      areas = areas + 1
      local map = idOf(area) and idOf(call(convert, zones, area))
      if map and not p.blocked[map] then
        for i = 1, 4 do
          local point = field(points, i)
          local x, y = number(field(point, 1)), number(field(point, 2))
          if x and y and x <= 100 and y <= 100 and x + y > 0 then
            offer({ kind = "mob", id = id, map = map, npc = name, center = false,
              mx = x / 100, my = y / 100 }, mob)
            break
          end
        end
      end
      return areas >= MAX_AREAS
    end)
  end
  for i = 1, math.min(#p.queries, MAX_ITEMS) do
    if npcs >= MAX_NPCS or areas >= MAX_AREAS then break end
    local id = p.queries[i]
    local drops = call(item, id, "npcDrops")
    if idOf(drops) then
      lookup(id, drops)
    else
      local seen, count = {}, 0
      each(drops, 12, function(_, mob)
        if idOf(mob) and not seen[mob] then
          seen[mob], count = true, count + 1
          lookup(id, mob)
        end
        return count >= 3 or npcs >= MAX_NPCS or areas >= MAX_AREAS
      end)
    end
  end
end

local sources = { own = true, ledger = true, scan = true, public = true, vendor = true }
local function price(id, at, sale, fn)
  if type(fn) == "function" then
    local ok, unit, source, stamp = pcall(fn, id, at, sale)
    if ok and number(unit) and sources[clean(source)] then
      return math.floor(unit), source, number(stamp)
    end
  end
  return nil, "none"
end

local function knownPlaces(history)
  local maps, names = {}, {}
  for i = 1, 1200 do -- 50 Sitzungen mit je 24 Plätzen
    local r = field(history, i)
    if not r then break end
    local map, zone = idOf(field(r, "map")), nameOf(field(r, "zone"))
    local key = nameOf(field(r, "key"))
    if map then maps[map] = true end
    zone = zone or (key and key:match("^([^|]+)|"))
    if zone then names[zone] = true end
  end
  return maps, names
end

function Trials.rows(at, history, origin)
  if ns.inCombat() then return {} end
  at = number(at)
  local p = pool()
  if not p.level then return {} end
  local fn = ns.Forecast and (ns.Forecast.unitReader and ns.Forecast.unitReader(at) or ns.Forecast.unit)
  local maps, names = knownPlaces(history)
  local here = idOf(field(origin, "map"))
  local candidates, seen, zones, items = {}, {}, {}, {}
  local function offer(row, mob)
    local map, id = row.map, row.id
    local key = row.kind .. ":" .. map .. ":" .. (mob or 0) .. ":" .. id
    if seen[key] then return end
    seen[key] = true
    if zones[map] == nil then
      zones[map] = nameOf(call(C.mapInfo, map)) or nameOf(call(ns.Ammo and ns.Ammo.zoneName, map)) or false
    end
    local zone = zones[map]
    if not zone or zone == tostring(map) then return end
    if not items[id] then
      local item = nameOf(call(ns.Places and ns.Places.displayName, id))
      local data = ns.ProfessionRouteData and ns.ProfessionRouteData.items
      local entry = data and data[id]
      if entry and (not item or item:find(tostring(id), 1, true)) then
        item = nameOf(entry[ns.lang == "de" and "de" or "en"]) or item
      end
      local unit, source, stamp = price(id, at, p.sales[id], fn)
      items[id] = { item = item, unit = unit, source = source, stamp = stamp }
    end
    local product = items[id]
    if not product.item then return end
    row.key, row.zone, row.name, row.item = key, zone, zone, product.item
    row.unit, row.source, row.stamp = product.unit, product.source, product.stamp
    candidates[#candidates + 1] = { row = row, known = maps[map] or names[zone] or false,
      place = row.kind .. ":" .. map .. ":" .. (mob or 0) }
  end
  for _, row in ipairs(p.centers) do offer(row) end
  questie(p, offer)

  -- Neue Gebiete zuerst. Innerhalb der Gruppe unterschiedliche Produkte
  -- und Orte, konkrete Gegner, dann Stufennähe und vorsichtiger Stückwert.
  -- Kein Vergleich von Gold pro Stunde ohne Messung.
  table.sort(candidates, function(a, b)
    if a.known ~= b.known then return not a.known end
    local x, y = a.row, b.row
    if x.center ~= y.center then return not x.center end
    local dx, dy = p.gap[x.map] or 0, p.gap[y.map] or 0
    if dx ~= dy then return dx < dy end
    if x.unit ~= y.unit then return (x.unit or -1) > (y.unit or -1) end
    if (x.map == here) ~= (y.map == here) then return x.map == here end
    return x.key < y.key
  end)
  local out, used, products, areas = {}, {}, {}, {}
  for _, known in ipairs({ false, true }) do
    for pass = 1, 3 do
      for _, c in ipairs(candidates) do
        local r = c.row
        if c.known == known and not used[c.place] and (pass >= 2 or not products[r.id])
            and (pass >= 3 or not areas[r.map]) then
          used[c.place], products[r.id], areas[r.map] = true, true, true
          out[#out + 1] = r
          if #out == MAX_ROWS then return out end
        end
      end
    end
  end
  return out
end
