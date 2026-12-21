local ADDON, ns = ...

-- Vergleiche dieselbe Spielzeit. Keine Zuordnung von AH-Post zu einer bestimmten
-- Sitzung: aus Briefen kommt nur ein Erfahrungswert je Gegenstand.
local Farm, Prices = ns.Farm, ns.Prices
local Advisor = {}
ns.Advisor = Advisor

local function estimate(id, byItem)
  local unit, src, _, info = Prices.value(id)
  if info.pending then return 0, false end
  if src == "own" or src == "vendor" or src == "none" then return unit, false end
  local vendor = info.vendor or 0
  -- Ein Scan-Preis für alle Ausrüstungsvarianten wäre irreführend.
  if src ~= "scan" or not info.details or (info.details.stackCount or 1) <= 1 then
    return vendor, false
  end
  local history = byItem[id]
  if not history then return unit, false end
  local n = history.sold + history.returned
  if n == 0 then return unit, false end
  -- Ein Erfolg als Startwert dämpft einzelne Rückläufer. Ein letzter niedriger
  -- Abschluss begrenzt den Preis, ein hoher treibt die Prognose nie hinauf.
  if history.lastPrice and history.lastPrice > 0 then
    unit = math.min(unit, Prices.net(history.lastPrice, 1))
  end
  return vendor + math.max(0, unit - vendor) * ((history.sold + 1) / (n + 1)), true
end

function Advisor.rank()
  local zones, cache, out = {}, {}, {}
  if ns.inCombat() then return out end
  local byItem = {}
  for _, row in ipairs(ns.Ledger.list()) do byItem[row.id] = row end
  for _, s in ipairs(Farm.list()) do
    local current = {}
    for _, z in ipairs(Farm.zones(s)) do
      if z.name and z.seconds > 0 then
        local r = zones[z.name] or { name = z.name, seconds = 0, runs = 0, cash = 0, loot = 0, weighted = 0, items = {} }
        zones[z.name], current[z.name] = r, r
        r.seconds, r.runs, r.cash = r.seconds + z.seconds, r.runs + 1, r.cash + z.value
      end
    end
    for _, item in ipairs(Farm.stats(s).items) do
      local id = item.id
      local entry = s.loot[id]
      if item.count > 0 and item.net > 0 then
        for zone, n in pairs(entry.zones or {}) do
          local r = current[zone]
          if r and n > 0 then
            -- Farm.zones enthält den alten Beutewert. Exakt dessen Rundung umkehren.
            r.cash = r.cash - math.floor(n * (item.net / item.count) * item.unit)
            local left = math.max(0, item.net - (entry.soldPaid or 0))
            if left > 0 then
              if not cache[id] then cache[id] = {estimate(id, byItem)} end
              local value = n * (left / item.count) * cache[id][1]
              r.loot = r.loot + value
              if cache[id][2] and not r.items[id] then r.weighted = r.weighted + 1 end
              r.items[id] = (r.items[id] or 0) + value
              if r.items[id] > (r.best or 0) then
                r.best, r.top = r.items[id], item.name or tostring(id)
              end
            end
          end
        end
      end
    end
  end
  for _, r in pairs(zones) do
    if r.seconds >= 300 then
      r.perHour = math.floor((r.cash + r.loot) / r.seconds * 3600)
      r.cashHour = math.floor(r.cash / r.seconds * 3600)
      out[#out + 1] = r
    end
  end
  table.sort(out, function(a,b)
    if a.perHour == b.perHour then return a.name < b.name end
    return a.perHour > b.perHour
  end)
  return out
end
