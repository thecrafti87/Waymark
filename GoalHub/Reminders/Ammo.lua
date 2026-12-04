local ADDON, ns = ...

-- Munitionshändler in der Nähe: "Wo kaufe ich Pfeile oder Kugeln?" (nur für Jäger).
-- Quellen: die eigene Liste Data/Vendors.lua (selbst zusammengestellt, im Spiel ungeprüft) und, nur wenn Questie geladen ist, dessen Händler
-- zur Laufzeit (Bridges.ammoVendors; nichts davon wird gespeichert).
-- Regeln: Im Kampf wird nichts gelesen und nichts neu berechnet. Ammo.last merkt den letzten Stand; die Erinnerungsliste liest nur diesen.
-- Annahme, im Spiel prüfen: Forever nutzt die Karten-Nummern (UiMapID) von Classic Era. Passt eine Nummer nicht, hilft der Gebietsname.

local Compat = ns.Compat
local L = ns.L

local Ammo = { open = false, last = nil }
ns.Ammo = Ammo

local YARD = 0.9144 -- Meter
local MAX_DEPTH = 4 -- so viele Gebietsgrenzen weit wird gesucht, wenn im Gebiet und in den Nachbargebieten niemand ist
local MAX_LISTED = 15
local ICON = "Interface\\Icons\\INV_Ammo_Arrow_02" -- Annahme, im Spiel prüfen: dieses Symbol gibt es
local AMMO_SLOT = 0

-- Bekannte Munition, um Pfeile von Kugeln zu unterscheiden (nur Gegenstandsnummern)
local KIND_BY_ITEM = {
  [2512] = "arrows", [2515] = "arrows", [3030] = "arrows", [11285] = "arrows", [9399] = "arrows", [18042] = "arrows",
  [2516] = "bullets", [2519] = "bullets", [3033] = "bullets", [11284] = "bullets", [5568] = "bullets", [15997] = "bullets",
}

local DIRECTIONS = { "dirN", "dirNE", "dirE", "dirSE", "dirS", "dirSW", "dirW", "dirNW" }

local atan2 = math.atan2 or math.atan

local function record()
  local key = ns.charKey()
  return key and ns.db and ns.db.chars[key] or nil
end

function Ammo.isHunter()
  local rec = record()
  return type(rec) == "table" and rec.class == "HUNTER"
end

-- "A", "H" oder nil (dann zählen nur neutrale Händler)
local function side()
  local ok, value = Compat.try("UnitFactionGroup", "player")
  value = ok and Compat.str(value) or nil
  if value == "Alliance" then
    return "A"
  elseif value == "Horde" then
    return "H"
  end
  return nil
end

-- Pfeile oder Kugeln, je nach angelegter Munition; gemerkt, weil der Platz bei 0 Schuss leer sein kann
local function wantedKind()
  local rec = record()
  local ok, id = Compat.try("GetInventoryItemID", "player", AMMO_SLOT)
  id = ok and Compat.num(id) or nil
  local kind = id and KIND_BY_ITEM[id] or nil
  if rec then
    if kind and not ns.dbReadOnly then
      rec.ammoKind = kind
    end
    kind = kind or rec.ammoKind
  end
  return kind
end

local function data()
  local d = ns.VendorData
  if type(d) == "table" and type(d.zones) == "table" and type(d.list) == "table" then
    return d
  end
  return { zones = {}, list = {} }
end

-- Name eines Gebiets: vom Spiel, sonst aus der eigenen Liste
function Ammo.zoneName(map)
  local name = Compat.mapInfo(map)
  if name then
    return name
  end
  local zone = data().zones[map]
  if zone then
    return ns.lang == "de" and zone.de or zone.en
  end
  return tostring(map)
end

local function vendorName(v)
  return (ns.lang == "de" and v.de) or v.en or v.de or "?"
end
Ammo.vendorName = vendorName

-- Wo steht der Spieler? Liefert die Karte der eigenen Liste und, wenn das Spiel sie nennt, die Position (0 bis 1).
-- In Höhlen und Teilkarten wird zur übergeordneten Karte gegangen.
local function playerPlace()
  local zones = data().zones
  local map = Compat.bestMap()
  local zone
  for _ = 1, 4 do
    if not map then
      break
    end
    if zones[map] then
      zone = map
      break
    end
    local name, parent = Compat.mapInfo(map)
    if name then
      for id, entry in pairs(zones) do
        if entry.de == name or entry.en == name then
          zone = id
          break
        end
      end
    end
    if zone then
      break
    end
    map = parent
  end
  if not zone then
    -- ohne Karten-Funktionen: der Gebietsname des Spiels
    local name = Compat.zoneName()
    for id, entry in pairs(zones) do
      if name and (entry.de == name or entry.en == name) then
        return id, id
      end
    end
    return nil
  end
  -- map ist die Karte des Spiels, zone die Nummer in der eigenen Liste (meist dieselbe)
  local x, y = Compat.mapPositionOn(map)
  return zone, map, x, y
end

-- Abstand jedes Gebiets vom eigenen in Grenzübertritten: { [map] = 0, 1, 2 ... }
local function depths(start)
  local zones = data().zones
  local out, queue = { [start] = 0 }, { start }
  local head = 1
  while queue[head] do
    local map = queue[head]
    head = head + 1
    local zone = zones[map]
    if zone and out[map] < MAX_DEPTH then
      for _, other in ipairs(zone.n or {}) do
        if not out[other] then
          out[other] = out[map] + 1
          queue[#queue + 1] = other
        end
      end
    end
  end
  return out
end

-- Eigene Liste plus (nur zur Laufzeit) Questie; eigene Einträge gehen vor
local function allVendors()
  local out, seen = {}, {}
  for _, v in ipairs(data().list) do
    out[#out + 1] = v
    seen[v.id] = true
  end
  local extra = ns.Bridges and ns.Bridges.ammoVendors and ns.Bridges.ammoVendors()
  for _, v in ipairs(extra or {}) do
    if not seen[v.id] then
      out[#out + 1] = v
    end
  end
  return out
end

local function directionKey(dx, dy)
  -- dx nach Osten, dy nach Süden (wie die Karten-Koordinaten)
  local degrees = math.deg(atan2(dx, -dy)) % 360
  return DIRECTIONS[math.floor((degrees + 22.5) / 45) % 8 + 1]
end

local function roundMeters(value)
  return math.max(10, math.floor(value / 10 + 0.5) * 10)
end

local function better(a, b)
  if a.depth ~= b.depth then
    return a.depth < b.depth
  end
  if a.distance and b.distance and a.distance ~= b.distance then
    return a.distance < b.distance
  end
  if (a.distance ~= nil) ~= (b.distance ~= nil) then
    return a.distance ~= nil
  end
  if a.zone ~= b.zone then
    return a.zone < b.zone
  end
  return a.name < b.name
end

local function compute()
  local zone, gameMap, px, py = playerPlace()
  local result = { list = {}, nearest = nil, zone = zone }
  if not zone then
    result.noPlace = true
    return result
  end
  local near = depths(zone)
  local mine, kind = side(), wantedKind()
  local width, height = Compat.mapWorldSize(gameMap)
  local found, lowest = {}, nil
  for _, v in ipairs(allVendors()) do
    local depth = near[v.map]
    local usable = v.f == "N" or (mine ~= nil and v.f == mine)
    local fits = not kind or v[kind] == true
    if depth and usable and fits and type(v.x) == "number" and type(v.y) == "number" then
      local row = {
        id = v.id, name = vendorName(v), map = v.map == zone and gameMap or v.map, x = v.x / 100, y = v.y / 100,
        depth = depth, zone = Ammo.zoneName(v.map == zone and gameMap or v.map), arrows = v.arrows, bullets = v.bullets, questie = v.questie,
      }
      if depth == 0 and px and py then
        -- ohne Kartengröße zählt das Seitenverhältnis der Karten (3:2); dann gibt es eine Richtung, aber keine Meter
        local dx, dy = (row.x - px) * (width or 1.5), (row.y - py) * (height or 1)
        row.distance = math.sqrt(dx * dx + dy * dy)
        row.direction = directionKey(dx, dy)
        if width and height then
          row.meters = roundMeters(row.distance * YARD)
        end
      end
      found[#found + 1] = row
      lowest = (not lowest or depth < lowest) and depth or lowest
    end
  end
  -- Gezeigt werden das eigene Gebiet und die Nachbargebiete; ist dort niemand, die nächsten weiter weg
  local limit = lowest and math.max(1, lowest) or 1
  for _, row in ipairs(found) do
    if row.depth <= limit then
      result.list[#result.list + 1] = row
    end
  end
  table.sort(result.list, better)
  result.nearest = result.list[1]
  return result
end

-- Liest Position und Händler neu. Im Kampf und für andere Klassen: nichts (liefert nil).
function Ammo.refresh()
  if ns.inCombat() then
    return nil
  end
  if not Ammo.isHunter() then
    Ammo.last = nil
    return nil
  end
  local before = Ammo.sentence(Ammo.last)
  local ok, result = ns.safe("ammo:compute", compute)
  Ammo.last = ok and result or nil
  -- Die Erinnerung trägt den Satz mit: hat er sich geändert, wird die Liste neu gebaut (sonst widerspräche sie der Karte darunter)
  if ns.Upkeep and ns.Upkeep.ammoLow() and Ammo.sentence(Ammo.last) ~= before then
    ns.Reminders.invalidate()
  end
  return Ammo.last
end

-- "etwa 340 Meter Nordosten", "Richtung Nordosten" oder "im Gebiet Brachland" ... als eigener Satzteil für die Karten
local function wayText(row)
  if row.meters then
    return string.format(L.ammoWayMeters, row.meters, L[row.direction])
  end
  if row.direction then
    return string.format(L.ammoWayDirection, L[row.direction])
  end
  return nil
end

-- Der Satz hinter der Erinnerung und im Chat (oder nil)
function Ammo.sentence(result)
  local row = result and result.nearest
  if not row then
    return nil
  end
  if row.meters then
    return string.format(L.ammoNearestMeters, row.name, row.zone, row.meters, L[row.direction])
  end
  if row.direction then
    return string.format(L.ammoNearestDirection, row.name, row.zone, L[row.direction])
  end
  if row.depth == 0 then
    return string.format(L.ammoNearestHere, row.name, row.zone)
  end
  return string.format(L.ammoNearestZone, row.name, row.zone)
end

local function ref(row)
  return { kind = "vendor", id = row.id }
end

-- Zustand des Knopfes "Auf Karte zeigen" zu einem Händler; nil, wenn die Spielfassung keinen Kartenpunkt kann
function Ammo.buttonState(row)
  if not row or not ns.Waypoint or not ns.Waypoint.available() then
    return nil
  end
  return ns.Waypoint.buttonState(ref(row), true)
end

-- Erster Klick setzt den Kartenpunkt, zweiter entfernt den eigenen
function Ammo.toggle(row)
  if not row or not ns.Waypoint then
    return
  end
  if ns.Waypoint.isOwn(ref(row)) then
    ns.Waypoint.clear()
  else
    local ok, key = ns.Waypoint.set(row.map, row.x, row.y, row.name, ref(row))
    if not ok and key and key ~= "ask" then
      ns.print(L[key])
    end
  end
  if ns.Hub and ns.Hub.refresh then
    ns.Hub.refresh()
  end
end

local function sellsText(row)
  if row.arrows and row.bullets then
    return L.ammoSellsBoth
  end
  return row.arrows and L.ammoSellsArrows or L.ammoSellsBullets
end

local function card(row, title)
  local parts = { row.zone }
  parts[#parts + 1] = wayText(row)
  parts[#parts + 1] = sellsText(row)
  if row.questie then
    parts[#parts + 1] = L.ammoFromQuestie
  end
  local where = table.concat(parts, " · ")
  local state = Ammo.buttonState(row)
  local why = state and L.ammoCardWhy or L.ammoNoPoint
  local entry = {
    kind = "gold", icon = ICON, ammo = true, vendor = row.id, title = title, where = where, reason = why, cardSub = where,
    subLines = 2, tip = { title, where, why },
  }
  if state then
    entry.action = function()
      Ammo.toggle(row)
    end
    entry.actionText, entry.actionTip, entry.actionDisabled = state.text, state.tip, not state.enabled
  end
  return entry
end

-- Der Abschnitt "Munition kaufen" (Reiter Heute und Stand). Nur für Jäger, nie im Kampf.
function Ammo.entries(entries)
  if ns.inCombat() or not Ammo.isHunter() then
    return
  end
  local result = Ammo.refresh()
  if not result then
    return
  end
  entries[#entries + 1] = { kind = "heading", tone = "ochre", text = ns.Hub.headingText(L.ammoHeading, L.ammoHeadingCaps), ammo = true }
  ns.Hub.explainNote(entries, L.ammoExplain)
  if result.noPlace then
    entries[#entries + 1] = { kind = "note", text = L.ammoNoPlace }
    return
  end
  local nearest = result.nearest
  if not nearest then
    entries[#entries + 1] = { kind = "note", text = L.ammoNone }
    return
  end
  entries[#entries + 1] = card(nearest, string.format(
    -- "Nächster" nur mit gemessener Entfernung: ohne Position und in anderen Gebieten weiß niemand, wer wirklich der nächste ist
    nearest.distance and L.ammoCardNearest or (nearest.depth == 0 and L.ammoCardHere or L.ammoCardNear), nearest.name))
  local others = math.min(#result.list - 1, MAX_LISTED)
  if others > 0 then
    local title = string.format(L.ammoAllTitle, others)
    entries[#entries + 1] = {
      kind = "gold", icon = ICON, ammo = true, ammoAll = true, title = title, where = L.ammoAllWhy, reason = "", cardSub = L.ammoAllWhy,
      tip = { title, L.ammoAllWhy },
      action = function()
        Ammo.open = not Ammo.open
        ns.Hub.refresh()
      end,
      actionText = Ammo.open and L.ammoBtnLess or L.ammoBtnAll, actionTip = L.ammoAllWhy,
    }
    if Ammo.open then
      for i = 2, others + 1 do
        entries[#entries + 1] = card(result.list[i], result.list[i].name)
      end
    end
  end
  entries[#entries + 1] = { kind = "note", text = L.ammoUnchecked }
end

-- /goalhub munition | ammo
function Ammo.command()
  if ns.inCombat() then
    ns.print(L.ammoCombat)
    return
  end
  if not Ammo.isHunter() then
    ns.print(L.ammoOnlyHunter)
    return
  end
  local result = Ammo.refresh()
  if not result or result.noPlace then
    ns.print(L.ammoNoPlace)
    return
  end
  local row = result.nearest
  if not row then
    ns.print(L.ammoNone)
    return
  end
  ns.print(Ammo.sentence(result))
  if not (ns.Waypoint and ns.Waypoint.available()) then
    ns.print(L.ammoNoPoint)
    return
  end
  -- Liegt ein Punkt auf der Karte, den GoalHub nicht gesetzt hat, fragt das Hauptfenster vor dem Ersetzen: dafür muss es offen sein
  if ns.Waypoint.needsConfirm() and ns.Hub and ns.Hub.show then
    ns.Hub.show()
  end
  -- der Befehl setzt immer (kein Umschalten): "ask" heißt, das Fenster fragt wegen eines eigenen Punkts des Spielers
  local ok, key = ns.Waypoint.set(row.map, row.x, row.y, row.name, ref(row))
  if not ok and key == "ask" then
    ns.print(L.ammoAsk)
  elseif not ok and key then
    ns.print(L[key])
  elseif ok and ns.Hub and ns.Hub.refresh then
    ns.Hub.refresh() -- der Knopf an der Karte heißt jetzt "Kartenpunkt entfernen"
  end
end
