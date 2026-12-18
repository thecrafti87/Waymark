local ADDON, ns = ...

-- Munitionshändler in der Nähe: "Wo kaufe ich Pfeile oder Kugeln?" (nur für Jäger).
-- Quellen, in dieser Reihenfolge: beim Besuch gemerkte Händler (Reminders/AmmoMemory.lua), die eigene Liste Data/Vendors.lua (selbst
-- zusammengestellt, im Spiel ungeprüft) und, nur wenn Questie geladen ist, dessen Händler zur Laufzeit (Bridges.ammoVendors; nichts
-- davon wird gespeichert).
-- Regeln: Im Kampf wird nichts gelesen und nichts neu berechnet. Ammo.last merkt den letzten Stand; die Erinnerungsliste liest nur diesen.
-- Annahme, im Spiel prüfen: Forever nutzt die Karten-Nummern (UiMapID) von Classic Era. Passt eine Nummer nicht, hilft der Gebietsname.

local Compat = ns.Compat
local L = ns.L

local Ammo = { last = nil }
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

Ammo.kindByItem = KIND_BY_ITEM

local DIRECTIONS = { "dirN", "dirNE", "dirE", "dirSE", "dirS", "dirSW", "dirW", "dirNW" }

local atan2 = math.atan2 or math.atan

-- Die beiden Sorten für die gezielte Händlersuche in der Farmansicht.
Ammo.supplyID = { arrows = 11285, bullets = 11284 }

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

Ammo.side = side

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
  if v.name then
    return v.name -- gemerkt: der Name, den das Spiel genannt hat (Spieldaten, nie übersetzt)
  end
  return (ns.lang == "de" and v.de) or v.en or v.de or "?"
end
Ammo.vendorName = vendorName

-- Wo steht der Spieler? Liefert die Karte der eigenen Liste und, wenn das Spiel sie nennt, die Position (0 bis 1).
-- In Höhlen und Teilkarten wird zur übergeordneten Karte gegangen.
local function playerPlace(zones)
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
local function depths(zones, start)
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

-- Gemerkte Händler vor der eigenen Liste vor Questie (nur zur Laufzeit); vergessene bleiben aus
local function allVendors()
  local memory = ns.AmmoMemory
  local seen = memory and memory.seen() or {}
  local out, byID = {}, {}
  local function add(v)
    if byID[v.id] or (memory and memory.isForgotten(v.id)) then
      return
    end
    byID[v.id] = true
    local own = seen[v.id]
    if own then
      -- der Eintrag aus Liste oder Questie, ergänzt um das im Spiel Gesehene
      out[#out + 1] = {
        id = v.id, name = own.name, map = own.map, mapName = own.mapName, x = own.x, y = own.y, arrows = own.arrows, bullets = own.bullets,
        f = (v.f == "N" or (own.A and own.H)) and "N" or (own.A and "A") or "H", confirmed = true, listMap = v.map,
      }
    else
      out[#out + 1] = v
    end
  end
  for _, v in ipairs(data().list) do
    add(v)
  end
  local extra = ns.Bridges and ns.Bridges.ammoVendors and ns.Bridges.ammoVendors()
  for _, v in ipairs(extra or {}) do
    add(v)
  end
  local rest = {}
  for id in pairs(seen) do
    if not byID[id] then
      rest[#rest + 1] = id
    end
  end
  table.sort(rest)
  for _, id in ipairs(rest) do
    local own = seen[id]
    if own.A or own.H then
      add({ id = id })
    end
  end
  return out
end

-- Wie viele Händler kennt GoalHub, wie viele davon im Spiel bestätigt?
function Ammo.counts()
  local known, confirmed = 0, 0
  for _, v in ipairs(allVendors()) do
    known = known + 1
    if v.confirmed then
      confirmed = confirmed + 1
    end
  end
  return known, confirmed
end

-- Die Gebiete der eigenen Liste, ergänzt um Karten gemerkter Händler, die sie nicht kennt (Höhlen, neue Gebiete): diese hängen an
-- ihrer übergeordneten Karte, falls die Liste sie kennt. Gemerkte Händler bekommen "area" = ihr Gebiet in diesem Netz.
local function zoneGraph(vendors)
  local zones = {}
  for map, zone in pairs(data().zones) do
    zones[map] = zone
  end
  local function link(map, other)
    local zone, n = zones[map], {}
    for _, id in ipairs(zone.n or {}) do
      n[#n + 1] = id
    end
    n[#n + 1] = other
    zones[map] = { de = zone.de, en = zone.en, n = n }
  end
  for _, v in ipairs(vendors) do
    if v.confirmed then
      local zoneMap = zones[v.map] and v.map or nil
      local name, parent = Compat.mapInfo(v.map)
      name = name or v.mapName
      if not zoneMap and name then
        for id, zone in pairs(zones) do
          if zone.de == name or zone.en == name then
            zoneMap = id
            break
          end
        end
      end
      if not zoneMap and v.listMap and zones[v.listMap] then
        zoneMap = v.listMap -- unbekannte Karte, aber der Händler steht in der eigenen Liste: dessen Gebiet gilt
      end
      if not zoneMap then
        zoneMap = v.map
        zones[zoneMap] = { de = name, en = name, n = {} }
        if parent and zones[parent] then
          link(zoneMap, parent)
          link(parent, zoneMap)
        end
      end
      v.area = zoneMap
    end
  end
  return zones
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

-- Misst eine Liste von Orten gegen die Position des Spielers (0.23.0: gemeinsam für Munition, Trainer und Händler, siehe Places.lua).
-- vendors: Einträge { id, name | de/en, map, x, y (0 bis 100), f, confirmed, mapName, mitte }; accept(v) sagt, ob einer in Frage kommt;
-- decorate(row, v) trägt weitere Felder in die Zeile ein. Liefert { list (nächster zuerst), nearest, zone, noPlace }.
function Ammo.measure(vendors, accept, decorate)
  local zones = zoneGraph(vendors)
  -- zuerst nur die eigene Liste: eine gelernte Teilkarte (Höhle) darf das umgebende Gebiet nicht verdrängen
  local zone, gameMap, px, py = playerPlace(data().zones)
  if not zone then
    zone, gameMap, px, py = playerPlace(zones)
  end
  -- die Karte, auf der der Spieler wirklich steht: gemerkte Händler darauf werden dort gemessen
  local here = Compat.bestMap()
  local hx, hy
  if here then
    hx, hy = Compat.mapPositionOn(here)
  end
  local result = { list = {}, nearest = nil, zone = zone }
  if not zone then
    result.noPlace = true
    return result
  end
  local near = depths(zones, zone)
  local found, lowest = {}, nil
  for _, v in ipairs(vendors) do
    local onHere = v.confirmed and v.map == here
    local depth = onHere and 0 or near[v.area or v.map]
    if depth and accept(v) and type(v.x) == "number" and type(v.y) == "number" then
      -- Die eigene Liste nutzt ihre Kartennummern (im eigenen Gebiet gilt die des Spiels); gemerkte tragen schon die echte
      local map = (not v.confirmed and v.map == zone) and gameMap or v.map
      local zoneName = Ammo.zoneName(map)
      if zoneName == tostring(map) and v.mapName then
        zoneName = v.mapName
      end
      local row = {
        id = v.id, name = vendorName(v), map = map, x = v.x / 100, y = v.y / 100,
        depth = depth, zone = zoneName, questie = v.questie, confirmed = v.confirmed, mitte = v.mitte,
      }
      if decorate then
        decorate(row, v)
      end
      -- gemessen wird nur auf derselben Karte (sonst passen die Koordinaten nicht zusammen)
      local fromX, fromY, on = px, py, gameMap
      if onHere then
        fromX, fromY, on = hx, hy, here
      end
      if depth == 0 and fromX and fromY and map == on then
        local width, height = Compat.mapWorldSize(on)
        -- ohne Kartengröße zählt das Seitenverhältnis der Karten (3:2); dann gibt es eine Richtung, aber keine Meter
        local dx, dy = (row.x - fromX) * (width or 1.5), (row.y - fromY) * (height or 1)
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

local function compute()
  local mine, kind = side(), wantedKind()
  return Ammo.measure(allVendors(), function(v)
    return (v.f == "N" or (mine ~= nil and v.f == mine)) and (not kind or v[kind] == true)
  end, function(row, v)
    row.arrows, row.bullets = v.arrows, v.bullets
  end)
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

-- Spielkoordinaten wie auf der Karte im Spiel: "52.3, 21.0" (eine Nachkommastelle)
function Ammo.coordText(row)
  return string.format("%.1f, %.1f", row.x * 100, row.y * 100)
end

-- "Brachland (52.3, 21.0)": Gebiet mit Koordinaten, damit man den Händler auch ohne Kartenpunkt findet
function Ammo.placeText(row)
  if row.mitte then
    return string.format("%s (%s)", row.zone, L.placeMid) -- nur das Gebiet ist bekannt, nicht die genaue Stelle
  end
  return string.format("%s (%s)", row.zone, Ammo.coordText(row))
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

Ammo.wayText = wayText

-- Der Satz hinter der Erinnerung und im Chat (oder nil)
function Ammo.sentence(result)
  local row = result and result.nearest
  if not row then
    return nil
  end
  if row.meters then
    return string.format(L.ammoNearestMeters, row.name, Ammo.placeText(row), row.meters, L[row.direction])
  end
  if row.direction then
    return string.format(L.ammoNearestDirection, row.name, Ammo.placeText(row), L[row.direction])
  end
  if row.depth == 0 then
    return string.format(L.ammoNearestHere, row.name, Ammo.placeText(row))
  end
  return string.format(L.ammoNearestZone, row.name, Ammo.placeText(row))
end

local function ref(row)
  return { kind = row.refKind or "vendor", id = row.id }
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

-- Eine kompakte Zeile je Händler (Art "place"): Name, Gebiet mit Koordinaten, Weg und Sortiment stehen gleich da, ohne Klick und ohne Tooltip.
-- Der Kartenpunkt ist ein kleiner Knopf in der Zeile; Rechtsklick vergisst den Händler (Hinweis darunter in der Liste).
-- o (0.23.0, Trainer und Händler außer Munition): { sells = Zusatztext rechts, icon, tip = weitere Tooltipzeilen, ammo = false }
local function placeEntry(row, title, nearest, o)
  o = o or {}
  local state = Ammo.buttonState(row)
  local sells = o.sells or (not o.generic and sellsText(row)) or nil
  local where = { Ammo.placeText(row) }
  where[#where + 1] = wayText(row)
  local line = table.concat(where, " · ")
  -- nur das Gute steht in der Zeile ("im Spiel bestätigt"); "noch nicht bestätigt" ist der Normalfall und steht im Tooltip
  local tail = row.confirmed and (" · " .. L.ammoConfirmed) or ""
  local tip = { title, line, sells, row.confirmed and L.ammoConfirmed or L.ammoUnconfirmed }
  if row.questie then
    tip[#tip + 1] = L.ammoFromQuestie
  end
  if row.mitte then
    tip[#tip + 1] = L.placeTipMid
  end
  tip[#tip + 1] = state and L.ammoCardWhy or L.ammoNoPoint
  local entry = {
    kind = "place", icon = o.icon or ICON, title = title, where = line .. (sells and (" · " .. sells) or "") .. tail, reason = "",
    cardSub = line .. tail, cardValue = sells or "", highlight = nearest == true, tip = tip,
  }
  if o.generic then
    entry.placeRow = true -- Trainer, Händler und Gebiete aus Places.lua: kein Rechtsklick-Vergessen
  else
    entry.ammo, entry.vendor, entry.vendorName = true, row.id, row.name
    tip[#tip + 1] = L.ammoForgetHint
  end
  if state then
    entry.action = function()
      Ammo.toggle(row)
    end
    entry.actionText, entry.actionTip, entry.actionDisabled = state.text, state.tip, not state.enabled
  end
  return entry
end
Ammo.placeEntry = placeEntry

-- Zeichnet eine Händlerzeile (Hub.fillRow ruft das für Art "place" auf): zwei Zeilen, Sortiment rechts (Dunkel) oder am Zeilenende, Kartenknopf klein
function Ammo.fill(row, entry)
  local Theme, Hub = ns.Theme, ns.Hub
  row.icon:Show()
  row.icon:SetTexture(entry.icon or ICON)
  Hub.placeButtons(row, "default")
  row.title:SetText(entry.title) -- Name aus dem Spiel
  row.where:SetText(entry.where or "")
  row.reason:SetText("")
  local hasButton = entry.action ~= nil
  local width = hasButton and 340 or 440
  row.title:SetWidth(width)
  row.where:SetWidth(width)
  pcall(row.where.SetMaxLines, row.where, 1)
  if Theme.book() then
    row.cardValue, row.cardSub, row.cardValueW = entry.cardValue, entry.cardSub, 130
  end -- ohne Buch-Aussehen steht das Sortiment am Ende der zweiten Zeile (entry.where)
  if hasButton then
    row.show:ClearAllPoints()
    row.show:SetWidth(120)
    row.show:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.show.goalhubOffset = 0
    Hub.kit.setButtonText(row.show, entry.actionText)
    row.show:Show()
    if entry.actionDisabled then
      ns.Compat.callMethod(row.show, "SetEnabled", false)
    end
  end
  row.hideMode = "place"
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
  if ns.AmmoBuyer and ns.AmmoBuyer.enabled() then
    entries[#entries + 1] = { kind = "note", text = L.ammoAutoNote } -- der Händlerbesuch füllt den Köcher von selbst
  end
  if result.noPlace then
    entries[#entries + 1] = { kind = "note", text = L.ammoNoPlace }
    return
  end
  local nearest = result.nearest
  if not nearest then
    entries[#entries + 1] = { kind = "note", text = L.ammoNone }
    return
  end
  entries[#entries + 1] = placeEntry(nearest, string.format(
    -- "Nächster" nur mit gemessener Entfernung: ohne Position und in anderen Gebieten weiß niemand, wer wirklich der nächste ist
    nearest.distance and L.ammoCardNearest or (nearest.depth == 0 and L.ammoCardHere or L.ammoCardNear), nearest.name), true)
  -- 0.22.0: alle weiteren Händler stehen gleich darunter (keine Schaltfläche "Alle zeigen" mehr)
  for i = 2, math.min(#result.list, MAX_LISTED + 1) do
    entries[#entries + 1] = placeEntry(result.list[i], result.list[i].name, false)
  end
  if not Ammo.buttonState(nearest) then
    entries[#entries + 1] = { kind = "note", text = L.ammoNoPoint } -- ohne Kartenfunktion: der Grund steht in der Liste, nicht nur im Tooltip
  end
  entries[#entries + 1] = { kind = "note", text = L.ammoForgetHint .. " " .. L.ammoUnchecked }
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
  ns.print(string.format(L.ammoCount, Ammo.counts()))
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
