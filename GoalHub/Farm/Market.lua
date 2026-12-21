local ADDON, ns = ...
-- Nur für Vorschläge. Der Preishelfer übergibt Zahlen, nie Lua, Marktnamen oder Texte.
-- Das Auktionshaus, die eigenen Preise und die Bilanz vergangener Runden bleiben unberührt.
local Market = { rev = 0, MAX = 180, TTL = 86400 }
ns.FarmMarket = Market
local C = ns.Compat
local groups = { pve = true, pvp = true, rp = true, rppvp = true }
local regions = { eu = true, us = true }
local sides = { Horde = "horde", Alliance = "alliance" }

local function whole(n, maximum)
  return type(n) == "number" and n >= 1 and n <= maximum and n == math.floor(n)
end

local function decimal(text, maximum)
  if type(text) ~= "string" or #text > 10 or not text:match("^[1-9]%d*$") then return end
  local n = tonumber(text)
  if whole(n, maximum) then return n end
end

local function current()
  if ns.inCombat() or ns.dbReadOnly or not ns.db or type(ns.db.chars) ~= "table" then return end
  local rec = ns.db.chars[ns.charKey()]
  if type(rec) ~= "table" then return end
  local market = ns.Prices.marketKey()
  if type(market) ~= "string" or market:find("?",1,true) then return end
  local side = sides[market:match("|([^|]+)$")]
  if not side then return end
  local ok, value = C.try("GetCurrentRegion")
  local id = ok and C.num(value)
  -- Unbekannter Client: Region ausdrücklich wählen. Fremde Regionen nie umdeuten.
  if id and id > 0 and id ~= 1 and id ~= 3 then return end
  return rec, market, side, id == 3 and "eu" or id == 1 and "us" or nil
end

function Market.status(at)
  local rec, key, side, fixed = current()
  if not rec then return end
  local result = { key = key, faction = side, region = fixed, fixed = fixed ~= nil }
  local saved = rec.farmQuotes
  if type(saved) == "table" and saved.key == key and saved.faction == side and groups[saved.rule]
      and regions[saved.region] and (not fixed or fixed == saved.region)
      and whole(saved.stamp, 4294967295.0) and whole(saved.count, Market.MAX) and type(saved.items) == "table" then
    result.region, result.rule, result.stamp, result.count = saved.region, saved.rule, saved.stamp, saved.count
    local age = (at or time()) - saved.stamp
    result.fresh = age >= -120 and age <= Market.TTL
    if result.fresh then result.items = saved.items end
  end
  return result
end

local function quote(state, id)
  if ns.inCombat() or not whole(id,9999999) then return end
  local entry = state and state.items and state.items[id]
  if type(entry) ~= "table" or not whole(entry[1],1000000000) or not whole(entry[2],100000000) then return end
  return entry[1], state.stamp, entry[2]
end

function Market.quote(id, at)
  if ns.inCombat() then return end
  return quote(Market.status(at), id)
end

-- Ein Marktstand pro synchroner Auswertung, kein gespeicherter Leser.
function Market.reader(at)
  if ns.inCombat() then return end
  local state = Market.status(at)
  return function(id) return quote(state, id) end,
    state and state.fresh and state.stamp + Market.TTL
end

-- Die Liste wird nur auf Anforderung erzeugt. Zuerst Materialien zum Ausprobieren,
-- dann tatsächlich eingesammelte Dinge der letzten Runden, mit stabiler Reihenfolge.
function Market.request(region, rule, seeds)
  if ns.inCombat() then return nil, "combat" end
  local state = Market.status()
  if not state or not groups[rule] or not regions[region] or (state.fixed and state.region ~= region) then
    return nil, "market"
  end
  local ids, seen = {}, {}
  local function add(id)
    if #ids < Market.MAX and whole(id,9999999) and not seen[id] then
      seen[id], ids[#ids+1] = true, id
    end
  end
  for _, id in ipairs(seeds or {}) do add(id) end
  for _, s in ipairs(ns.Farm.list()) do
    if #ids >= Market.MAX then break end
    for _, item in ipairs(ns.Farm.stats(s).items) do
      if (item.count or 0) > 0 then add(item.id) end
    end
  end
  if #ids == 0 then return nil, "empty" end
  return table.concat({"GHQ1",region,rule,state.faction,table.concat(ids,",")},":"), seen, #ids
end

-- Die Anzahl und die Endmarke schützen auch vor abgeschnittenen Einfügevorgängen.
-- Der gesamte Text muss zur vorher im Spiel gewählten Anfrage passen.
function Market.accept(text, region, rule, requested, at)
  if ns.inCombat() then return nil, "combat" end
  if type(text) ~= "string" or #text > 6400 or type(requested) ~= "table" then return nil, "format" end
  local rec, key, faction, fixed = current()
  if not rec then return nil, "market" end
  local rg, rs, side, stamp, count, rows = text:match("^GHFM1:(%l+):(%l+):(%l+):(%d+):(%d+):([%d%.,]+)#$")
  if not rg then return nil, "format" end
  if not regions[rg] or not groups[rs] or rg ~= region or rs ~= rule or side ~= faction or (fixed and fixed ~= rg) then
    return nil, "market"
  end
  stamp, count = decimal(stamp,4294967295.0), decimal(count,Market.MAX)
  if not stamp or not count then return nil, "format" end
  local age = (at or time()) - stamp
  if age < -120 or age > Market.TTL then return nil, "stale" end
  local previous = rec.farmQuotes
  if type(previous) == "table" and previous.key == key and previous.faction == faction and previous.region == rg
      and previous.rule == rs and whole(previous.stamp,4294967295.0) and previous.stamp > stamp
      and previous.stamp <= (at or time()) + 120 then return nil, "older" end
  local items, n = {}, 0
  for row in (rows .. ","):gmatch("([^,]*),") do
    local id, copper, qty = row:match("^(%d+)%.(%d+)%.(%d+)$")
    id, copper, qty = decimal(id,9999999), decimal(copper,1000000000), decimal(qty,100000000)
    if not id or not copper or not qty or items[id] or n >= count then return nil, "format" end
    if not requested[id] then return nil, "request" end
    items[id], n = {copper, qty}, n+1
  end
  if n ~= count then return nil, "format" end
  rec.farmQuotes = { key=key, region=rg, rule=rs, faction=side, stamp=stamp, items=items, count=n }
  Market.rev = Market.rev + 1
  return n
end

function Market.clear()
  local rec = current()
  if not rec or not rec.farmQuotes then return false end
  rec.farmQuotes = nil
  Market.rev = Market.rev + 1
  return true
end
