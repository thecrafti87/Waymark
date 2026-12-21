local ADDON, ns = ...
-- Ein Zeitbudget für alle Plätze. Anreise kostet Zeit, kein pauschal geratenes Gold.
-- Weder der Inhalt der Taschen noch die bisherigen Erlöse sind künftiger Gewinn.
local Farm, Market, Journey = ns.Farm, ns.FarmMarket, ns.Journey
local Coach = { DEFAULT = 30, MIN = 5, MAX = 180 }
ns.FarmCoach = Coach

-- Freiwillige Restzeit, unabhängig vom Starten und Beenden einer Farmrunde.
-- Kein gespeicherter Timer und keine Hintergrundaktionen, wenn das Fenster zu ist.
local deadline
local function character()
  local chars = ns.db and ns.db.chars
  local rec = type(chars) == "table" and chars[ns.charKey()]
  if type(rec) == "table" then return rec end
end

local function valid(n)
  return type(n) == "number" and n >= Coach.MIN and n <= Coach.MAX and n == math.floor(n)
end

function Coach.minutes()
  if ns.inCombat() then return Coach.DEFAULT end
  local rec = character()
  return rec and valid(rec.farmPlanMinutes) and rec.farmPlanMinutes or Coach.DEFAULT
end

function Coach.setMinutes(n)
  if ns.inCombat() or not valid(n) or ns.dbReadOnly then return false end
  local rec = character()
  if not rec then return false end
  deadline = nil
  rec.farmPlanMinutes = n
  return true
end

function Coach.countdown()
  if ns.inCombat() then return end
  if deadline then deadline = nil else deadline = time()+Coach.minutes()*60 end
  Coach.invalidate()
end

-- Volle Minuten, ab denen der Wechsel *mehr* bringt. Ein Gleichstand ist
-- kein Grund zu reisen. Statt der gerundeten Anzeige die Rohwerte vergleichen.
function Coach.breakEven(here, there, trip, limit)
  if not trip or trip <= 0 or there <= 0 or there <= here or limit == 0 then return nil end
  local point = 1.0 * there * trip / (there - here)
  if limit then
    -- Nach Verbrauch des Vorrats steigt der Ertrag hier nicht mehr. Die Reise
    -- braucht keine Pfeile: erst die Zeit am Ziel wird auf denselben Vorrat gedeckelt.
    point = math.min(point, trip + 1.0 * limit * here / there)
  end
  return math.floor(math.max(trip,point) / 60) + 1
end

local function better(a, b)
  if a.net ~= b.net then
    if a.net == nil then return false end
    if b.net == nil then return true end
    return a.net > b.net
  end
  if a.here ~= b.here then return a.here end
  if a.row.perHour ~= b.row.perHour then return a.row.perHour > b.row.perHour end
  if a.row.seconds ~= b.row.seconds then return a.row.seconds > b.row.seconds end
  return a.row.key < b.row.key
end

local function slot(row, seconds, travel, limit)
  local trip, source, samples = travel(row)
  local potential = trip and math.max(0, seconds - trip)
  local work = limit and potential and math.min(limit,potential) or potential
  return {
    row = row, trip = trip, source = source, samples = samples, here = source == "here",
    capped = work ~= potential, work = work,
    net = potential and potential>0 and math.floor(1.0 * row.perHour * work / 3600) or nil,
    uncertain = row.confidence == "low" or row.slower == true or source == "distance"
      or (source == "learned" and samples < 2) or (row.publicCount or 0) > 0,
  }
end

-- Die Liste wird weder auf drei Plätze noch auf bekannte Anreisen begrenzt.
-- Die erste Seite zeigt die besten drei, für weitere kann man Wege eintragen.
function Coach.plan(minutes, rows, origin, at, supply, remaining)
  if ns.inCombat() or not valid(minutes) then return nil end
  local seconds = remaining and math.min(minutes*60, math.max(0,remaining)) or minutes*60
  local result = { minutes = math.ceil(seconds/60), duration = minutes, seconds = seconds, at = at,
    countdown = remaining ~= nil, origin = origin, list = {}, unknown = 0, tooFar = 0 }
  local limit
  if supply then
    if supply.free==0 or supply.ammo==0 then limit=0 end
    for _,field in ipairs({"bagSeconds","ammoSeconds"}) do
      local n=supply[field]
      if type(n)=="number" and n>=0 then limit=math.min(limit or n,n) end
    end
  end
  result.limit = limit
  local travel = #rows > 0 and Journey.reader(origin)
  for _, row in ipairs(rows) do
    local entry = slot(row, seconds, travel, limit)
    result.list[#result.list+1] = entry
    if entry.here and entry.net ~= nil then result.here = entry end
    if not entry.trip then result.unknown = result.unknown + 1
    elseif entry.trip >= seconds then result.tooFar = result.tooFar + 1 end
  end
  table.sort(result.list, better)
  local here, best = result.here, result.list[1]
  if best and best.net ~= nil then result.best = best end
  if here then
    for _, entry in ipairs(result.list) do
      if not entry.here then
        entry.delta = entry.net and entry.net - here.net or nil
        entry.breakEven = Coach.breakEven(here.row.perHour, entry.row.perHour, entry.trip,limit)
        if entry.breakEven and (not result.nextSwitch or entry.breakEven < result.nextSwitch.breakEven) then
          result.nextSwitch = entry
        end
      end
    end
  end

  -- Freier Platz und Munition sind praktische Grenzen. Volle Taschen bedeuten
  -- nur "Platz schaffen": kein Verkauf und keine Wertschätzung auf Verdacht.
  result.supply = supply
  if seconds == 0 then
    result.decision = "over"
  elseif supply and (supply.free == 0 or (supply.bagSeconds and supply.bagSeconds <= 120)) then
    result.decision = "sell"
  elseif supply and (supply.ammo == 0 or (supply.ammoSeconds and supply.ammoSeconds <= 120)) then
    result.decision = "ammo"
  elseif not best then
    result.decision = "new"
  elseif not origin then
    result.decision = "locate"
  elseif not result.best then
    result.decision = result.unknown > 0 and "measure" or "far"
  elseif best.net <= 0 then
    result.decision = "weak"
  elseif best.here then
    result.decision = "stay"
  elseif not here then
    result.decision = "target" -- kein "mehr" ohne lokalen Vergleich
  elseif best.uncertain or here.uncertain then
    result.decision = "test"
  else
    result.decision = "switch"
  end
  return result
end

-- Die Restzeit und Vorräte sind live. Die teurere Bestandsaufnahme höchstens
-- alle fünf Sekunden nach neuer Beute, beim Öffnen und bei Marktwechsel sofort.
local cache
function Coach.refreshSupply()
  if cache then cache.plan = nil end
end
function Coach.invalidate()
  cache = nil
end
ns.Prices.addListener(Coach.invalidate)
ns.addHook("mailUpdated", Coach.invalidate)
ns.addHook("language", Coach.invalidate)
ns.addHook("combatEnd", Coach.invalidate)

local function observations(at, force)
  local key, market = ns.charKey(), ns.Prices.marketKey()
  if cache and cache.key == key and cache.market == market and at >= cache.time
      and (not force or (cache.time == at and cache.rev == Farm.rev))
      and at - cache.time < 20 and (at - cache.time < 5 or cache.rev == Farm.rev)
      and cache.public == Market.rev and (not cache.expires or at <= cache.expires) then
    return cache
  end
  local rows, expires = ns.Forecast.rows(at)
  cache = { key = key, market = market, time = at, rev = Farm.rev, public = Market.rev,
    rows = rows, expires = expires }
  return cache
end

function Coach.current(force)
  if ns.inCombat() then return nil end
  local at = time() -- nur außerhalb des Kampfes
  local data = observations(at, force)
  local minutes = Coach.minutes()
  local current = Farm.current()
  if not data.plan or data.plan.duration ~= minutes or data.travel ~= Journey.rev or data.plan.at ~= at
      or data.session ~= current or data.state ~= (current and current.state) then
    data.session, data.state = current, current and current.state
    data.plan = Coach.plan(minutes, data.rows, Journey.origin(), at, ns.FarmSupplies.forPlan(), deadline and deadline-at)
    data.travel = Journey.rev
  end
  return data.plan
end

function Coach.trials()
  if ns.inCombat() then return {} end
  local at = time()
  local data = observations(at)
  if not data.trials then data.trials = ns.FarmTrials.rows(at, data.rows, Journey.origin()) end
  return data.trials
end

-- Vergleich am selben Ort und zu denselben heutigen Preisen. Kein Rückschluss
-- von einem einzelnen verkauften Fund auf die Geschwindigkeit der nächsten Runde.
-- Nur beim bewussten Öffnen der Details rechnen, ohne einen zweiten Datenbestand.
local function hasVisit(s, key)
  -- Seltener Platz in einer alten Runde: die Post und fremde Artikel nicht
  -- noch einmal für jeden übersprungenen Eintrag auswerten.
  if type(s.spots) ~= "table" then return s.spots == nil end
  for _, spot in ipairs(s.spots) do
    if type(spot) == "table" and spot.k == key and type(spot.secs) == "number" and spot.secs>0 then return true end
  end
  return false
end

function Coach.review(key)
  if ns.inCombat() then return nil end
  local at, last, before = time(), nil, {}
  for _, s in ipairs(Farm.list()) do
    if s.state == "ended" and hasVisit(s,key) then
      if not last then
        for _, r in ipairs(ns.Forecast.rows(at, {s})) do
          if r.key == key then last = r break end
        end
      else
        before[#before+1] = s
      end
    end
  end
  if not last then return nil end
  for _, r in ipairs(ns.Forecast.rows(at, before)) do
    if r.key == key then return { last = last.perHour, typical = r.perHour, delta = last.perHour - r.perHour } end
  end
end
