local ADDON, ns = ...

-- Vorräte der laufenden Farmrunde. Die Messreihe bleibt im Arbeitsspeicher, pro Vorrat höchstens
-- eine Probe je zehn Sekunden. Die Uhr der Sitzung zählt Pausen nicht mit. Keine Spielabfrage im Kampf.
local Farm, Compat, L = ns.Farm, ns.Compat, ns.L
local Supplies = {}
ns.FarmSupplies = Supplies

local WINDOW, MIN_TIME = 600, 180
local live

-- Nur wirklich beobachteten Verbrauch hochrechnen. Bei Nachschub, Platzgewinn oder einem
-- Bestandswechsel während einer Pause beginnt nur die betroffene Messreihe wieder von vorn.
local function measure(series, amount, at, interrupted)
  if type(amount) ~= "number" or amount ~= amount or amount < 0 or amount == math.huge then return nil end
  if not series or at < series.at or amount > series.amount or (interrupted and amount ~= series.amount) then
    series = { points = {} }
  end
  local points = series.points
  while points[1] and at - points[1].at > WINDOW do
    table.remove(points, 1)
  end
  local last = points[#points]
  if last and at == last.at then
    -- Mehrere Ereignisse im selben Moment (z. B. Händler zu, dann Taschen aktualisiert)
    -- bilden einen einzigen vollständigen Stand, keinen zusätzlichen Verbrauch.
    last.amount = amount
  elseif not last or at - last.at >= Farm.PROBE_SECONDS then
    points[#points + 1] = { at = at, amount = amount }
  end
  series.at, series.amount, series.seconds = at, amount, nil
  local first = points[1]
  local elapsed = at - first.at
  if amount > 0 and elapsed >= MIN_TIME and first.amount > amount then
    -- Zwei getrennte Rückgänge: ein einzelner großer Abgang ist noch kein Tempo.
    for i = 2, #points do
      if points[i].amount < first.amount and points[i].amount > amount then
        series.seconds = math.floor(amount * elapsed / (first.amount - amount))
        break
      end
    end
  end
  return series
end

local function ammunition()
  if not ns.Ammo.isHunter() then return nil end
  local kind = ns.AmmoBuyer.wantedKind()
  if not kind then return nil end
  local id, count = Compat.ammoEquipped()
  if not id then return kind end
  if id == 0 then return kind, 0, 0 end
  local class, sub = Compat.itemClass(id)
  local equipped = class == 6 and ((sub == 2 and "arrows") or (sub == 3 and "bullets")) or ns.Ammo.kindByItem[id]
  if equipped ~= kind then return kind end
  -- Je nach Client zählt der Munitionsplatz schon den gesamten Vorrat. Nie denselben Stapel
  -- zweimal zählen. Nur die angelegte Sorte, keine Bank und keine schwächeren Ersatzsorten.
  return kind, id, math.max(count, Compat.itemCount(id) or 0)
end

-- Kurz nach Rundenende oder in einer Pause ist das zuletzt gemessene Tempo
-- noch nützlich. Nur im Speicher, höchstens fünf Minuten, niemals nach Nachschub
-- oder einem Wechsel von Figur, Munition oder Waffe auf eine andere Sorte.
local recent
local function remember(data)
  local key, now = ns.charKey(), time()
  if not recent or recent.key ~= key then recent={key=key} end
  for _, name in ipairs({"ammo", "bags"}) do
    local series, prior = data[name], recent[name]
    if prior and (not series or series.amount ~= prior.amount
        or (name=="ammo" and (data.ammoID~=prior.id or data.kind~=prior.kind))) then
      recent[name] = nil
    end
    if series and series.seconds then
      recent[name] = { at=now, amount=series.amount, seconds=series.seconds,
        id=data.ammoID, kind=data.kind }
    end
  end
end

function Supplies.forPlan()
  if ns.inCombat() then return end
  local s, now = Farm.current(), time()
  local data = Supplies.current(s)
  local kind, id, count = ammunition()
  local free = Compat.freeBagSlots()
  if recent and recent.key ~= ns.charKey() then recent=nil end
  local function remaining(name, amount)
    local prior = recent and recent[name]
    if prior and (amount ~= prior.amount or now < prior.at or now-prior.at > 300
        or (name=="ammo" and (prior.id~=id or prior.kind~=kind))) then
      recent[name], prior = nil,nil
    end
    local current = data and data[name]
    if current and current.seconds and amount and current.amount>0 and amount<=current.amount
        and (name~="ammo" or (data.ammoID==id and data.kind==kind)) then
      return math.floor(1.0*current.seconds*amount/current.amount)
    end
    return prior and prior.seconds
  end
  return { free=free, bagSeconds=remaining("bags",free), ammo=count, ammoSeconds=remaining("ammo",count) }
end

local function matches(s)
  return live and live.session == s and live.id == s.id
end

local function blocked(s)
  return s.state ~= "running" or Farm.lootBlocked() or ns.Snapshot.state.bankOpen == true
end

-- Läuft im vorhandenen Farm-Takt, am Beginn der Runde und nach einem Kampf.
function Supplies.sample(s)
  if ns.inCombat() then return end
  if not s then
    live = nil
    return
  end
  if not matches(s) then
    live = { session = s, id = s.id, excluded = 0 }
  end
  local at = Farm.seconds(s)
  if blocked(s) then
    live.hold = live.hold or at
    return
  end
  local interrupted = live.hold ~= nil
  if interrupted then
    live.excluded = live.excluded + math.max(0, at - live.hold)
    live.hold = nil
  end
  at = math.max(0, at - live.excluded)
  local kind, id, count = ammunition()
  if id ~= live.ammoID or kind ~= live.kind then live.ammo = nil end
  live.kind, live.ammoID = kind, id
  live.ammo = measure(live.ammo, count, at, interrupted)
  live.bags = measure(live.bags, Compat.freeBagSlots(), at, interrupted)
  remember(live)
  if ns.FarmCoach then ns.FarmCoach.refreshSupply() end
  -- Kein Farm.changed(): Diese Anzeige ändert weder die Beute noch die Goldauswertung.
  if ns.Hub and ns.Hub.currentTab() == "farm" then ns.Hub.scheduleRefresh() end
  local tiny = ns.FarmTiny
  if tiny and tiny.ui.frame and tiny.ui.frame:IsShown() then tiny.requestRefresh() end
end

function Supplies.current(s)
  if s and s.state == "running" and matches(s) then return live end
end

-- Beide Fenster benutzen dieselbe Momentaufnahme. Auch beim Neuzeichnen im Kampf keine Spielabfrage.
function Supplies.tiles(s)
  local data = Supplies.current(s)
  local tiles = {}
  if not data then return tiles end
  local bags, ammo = data.bags, data.ammo
  local function add(kind, label, value, seconds)
    tiles[#tiles + 1] = { kind = kind, label = label, value = value or L.farmSupplyTrack, seconds = seconds, learning = value == nil }
  end
  if bags then
    local text = bags.amount == 0 and L.farmSpaceFull or nil
    if bags.seconds then
      text = bags.seconds < 60 and L.farmUnderMinute or string.format(L.farmSpaceTime, Farm.durationText(bags.seconds))
    end
    add("bags", string.format(L.farmSpaceFree, bags.amount), text, bags.amount == 0 and 0 or bags.seconds)
  end
  if ammo then
    local name = data.kind == "arrows" and L.ammoSellsArrows or L.ammoSellsBullets
    local text
    if data.ammoID == 0 then
      text = L.farmAmmoUnequipped
    elseif ammo.amount == 0 then
      text = L.farmAmmoEmpty
    elseif ammo.seconds then
      text = ammo.seconds < 60 and L.farmUnderMinute or string.format(L.farmAmmoTime, Farm.durationText(ammo.seconds))
    end
    add("ammo", string.format(L.farmAmmoLeft, name, ammo.amount), text, ammo.amount == 0 and 0 or ammo.seconds)
  end
  local first
  for _, tile in ipairs(tiles) do
    if tile.seconds and (not first or tile.seconds < first.seconds) then first = tile end
  end
  if first then first.first = true end
  return tiles
end

function Supplies.vendorEntry(s)
  local data = Supplies.current(s)
  if not data or not data.kind or ns.inCombat() then return nil end
  local vendor = ns.AmmoMemory.nearestStock(data.kind)
  local arrows = data.kind == "arrows"
  if not vendor then
    return { kind = "note", text = arrows and L.farmFindArrows or L.farmFindBullets, farmSupply = true }
  end
  local title = string.format(arrows and L.farmSeenArrows or L.farmSeenBullets, vendor.name)
  local entry = ns.Ammo.placeEntry(vendor, title, false, { generic = true })
  entry.farmSupply = true
  return entry
end

-- Farm.changed wird auch für jedes Beutestück ausgelöst. Nur Übergänge sofort behandeln.
Farm.addListener(function()
  if ns.inCombat() then return end
  local s = Farm.current()
  if not s or not matches(s) or blocked(s) ~= (live.hold ~= nil) then
    Supplies.sample(s)
  end
end)

local function refresh()
  if not ns.inCombat() then Supplies.sample(Farm.current()) end
end
ns.addHook("combatEnd", refresh)
ns.addHook("enterWorld", function(start)
  -- Bei einem Gebietswechsel läuft der Zehnsekundentakt weiter. Nur nach dem Laden
  -- des Addons braucht eine bereits laufende Runde einen ersten Messpunkt.
  if start then refresh() end
end)
