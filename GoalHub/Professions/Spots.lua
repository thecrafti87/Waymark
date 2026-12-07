local ADDON, ns = ...

-- Farmspots fürs Berufe-Leveln (0.23.0): je Beruf die drei besten Gebiete für den aktuellen Rang, der nächste zuerst.
-- Keine eigene Datenliste: die Spots werden aus Data/ProfessionRoutes.lua abgeleitet (Gebiete mit Tierstufen und Angelbändern, Zutaten
-- der Rezepte mit Fundorten). Der Kartenpunkt ist die Gebietsmitte (die Daten kennen keine genaueren Stellen, alles ungeprüft, sicher = false).
-- Kürschnerei und Lederverarbeitung: Gebiete mit Tieren, deren Stufe x 5 über dem Rang liegt (bei Leder: deren Leder die Rezepte brauchen).
-- Angeln: Gebiete, deren Rangband den Rang einschließt. Kochen: Gebiete mit dem Fleisch oder Fisch der Rezepte, die zum Rang passen.
-- Gebiete, deren Stufe mehr als 3 Stufen über der des Charakters liegt, bleiben aus (zu gefährlich). Im Kampf: nichts.

local L = ns.L
local Places = ns.Places
local Ammo = ns.Ammo

local Spots = {}
ns.Spots = Spots

local DANGER = 3 -- so viele Stufen über dem Charakter sind noch in Ordnung
local ICON = "Interface\\Icons\\INV_Misc_Map_01" -- Annahme, im Spiel prüfen: dieses Symbol gibt es

local function data()
  return ns.ProfessionRouteData
end

local function overlap(a, b)
  return a and b and a[1] <= b[2] and b[1] <= a[2]
end

local function inList(list, value)
  for _, v in ipairs(list or {}) do
    if v == value then
      return true
    end
  end
  return false
end

local function itemName(id)
  return ns.Supply and ns.Supply.itemName(id) or tostring(id)
end

-- Zutaten (Gegenstandsnummern) der Rezepte, die zum Rang passen (ab dem Lernrang bis kurz vor grau)
local function wantedItems(key, rank)
  local out = {}
  for _, recipe in ipairs(data().recipes[key] or {}) do
    if recipe.learn <= rank + 10 and rank < recipe.gray then
      for _, m in ipairs(recipe.mats or {}) do
        out[m.id] = true
      end
    end
  end
  return out
end

local function fits(zone, level)
  return type(level) ~= "number" or not zone.lvl or zone.lvl[1] <= level + DANGER
end

-- Kandidaten: { { zone = Eintrag, items = { Gegenstandsnummern } } } je Gebiet (ohne doppelte Gebiete)
local function candidates(key, rank, level)
  local d = data()
  local byMap, order = {}, {}
  local function add(zone, itemID)
    if not fits(zone, level) then
      return
    end
    local c = byMap[zone.map]
    if not c then
      c = { zone = zone, items = {} }
      byMap[zone.map] = c
      order[#order + 1] = c
    end
    if itemID and not inList(c.items, itemID) and #c.items < 2 then
      c.items[#c.items + 1] = itemID
    end
  end
  local function skinning(itemKinds, wanted)
    for _, zone in ipairs(d.skinningZones) do
      if zone.mob[2] * d.skinningRule.factor > rank then
        local any = false
        for id, item in pairs(d.items) do
          if itemKinds[item.kind] and item.mob and overlap(item.mob, zone.mob) and (not wanted or wanted[id]) then
            add(zone, id)
            any = true
          end
        end
        if not any and not wanted then
          add(zone, nil)
        end
      end
    end
  end
  if key == "skinning" then
    skinning({ skin = true }, nil)
  elseif key == "leatherworking" then
    skinning({ skin = true }, wantedItems(key, rank))
  elseif key == "fishing" then
    for _, zone in ipairs(d.fishingZones) do
      if zone.from <= rank and rank <= zone.to then
        local any = false
        for id, item in pairs(d.items) do
          if item.kind == "fish" and inList(item.zones, zone.map) then
            add(zone, id)
            any = true
          end
        end
        if not any then
          add(zone, nil)
        end
      end
    end
  elseif key == "cooking" then
    local wanted = wantedItems(key, rank)
    for id in pairs(wanted) do
      local item = d.items[id]
      if item and item.kind == "meat" then
        for _, zone in ipairs(d.skinningZones) do
          if overlap(item.mob, zone.mob) then
            add(zone, id)
          end
        end
      elseif item and item.kind == "fish" then
        for _, zone in ipairs(d.fishingZones) do
          if inList(item.zones, zone.map) then
            add(zone, id)
          end
        end
      end
    end
  end
  return order
end

-- Die Zeilen (Art "place") der besten Spots: höchstens drei, der nächste zuerst; skipMap = ein Gebiet, das schon als Zeile darüber steht
function Spots.entries(key, profName, rank, level, skipMap)
  if ns.inCombat() or not Places or type(rank) ~= "number" or not data() then
    return {}
  end
  local list = candidates(key, rank, level)
  local cands, gets = {}, {}
  for _, c in ipairs(list) do
    if c.zone.map ~= skipMap then
      local id = "spot:" .. key .. ":" .. c.zone.map
      cands[#cands + 1] = { id = id, name = string.format(L.spotTitle, profName or key), map = c.zone.map, x = 50, y = 50, f = c.zone.f or "N", mitte = true }
      local names = {}
      for _, itemID in ipairs(c.items) do
        names[#names + 1] = itemName(itemID)
      end
      local lvl = c.zone.lvl or { 1, 60 }
      gets[id] = #names > 0 and string.format(L.spotGets, table.concat(names, ", "), lvl[1], lvl[2]) or string.format(L.spotLevel, lvl[1], lvl[2])
    end
  end
  local result = Places.measure(cands)
  local out = {}
  for index, row in ipairs(result.list) do
    out[#out + 1] = Ammo.placeEntry(row, row.name, index == 1, { generic = true, sells = gets[row.id], icon = ICON })
  end
  return out
end

-- Wie viele Spots kennt die Liste für diesen Beruf, Rang und diese Fraktion (ohne Entfernung)? Für Diagnose und Tests.
function Spots.count(key, rank, level, faction)
  local n = 0
  for _, c in ipairs(candidates(key, rank, level)) do
    if c.zone.f == "N" or c.zone.f == faction then
      n = n + 1
    end
  end
  return n
end
