local ADDON, ns = ...

-- "Beruf skillen" (Reiter Heute): je Beruf, den der eingeloggte Charakter hat (Kürschnerei, Lederverarbeitung, Kochen, Angeln), eine Karte mit dem besten
-- nächsten Schritt aus Professions/Route.lua. Dazu der Satz für den Schritt "Nächster Schritt" im Berufsziel (Goals/Profession.lua).
-- Gelesen wird nur Gespeichertes (Berufsrang, Stufe, Fraktion, gemerkte Rezepte) und die aktuelle Karte (nie im Kampf).
-- 0.23.0: Unter jeder Karte stehen die Orte direkt als Zeilen (Art "place", Places.lua): der nächste Trainer, bei einem Rezept vom Händler dieser Händler,
-- bei einem Angel- oder Kürschnerschritt das Gebiet (Kartenpunkt = Gebietsmitte), bei einer Zutat vom Händler der Händler. Höchstens drei je Karte.

local Compat = ns.Compat
local L = ns.L
local Hub = ns.Hub
local Route = ns.ProfessionRoute

local Today = {}
ns.RouteToday = Today

-- Annahme, im Spiel prüfen: diese Symbole gibt es
local ICONS = {
  fishing = "Interface\\Icons\\Trade_Fishing",
  skinning = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01",
  cooking = "Interface\\Icons\\INV_Misc_Food_15",
  leatherworking = "Interface\\Icons\\Trade_LeatherWorking",
}
local ORDER = { "fishing", "skinning", "cooking", "leatherworking" }
local SRC_KEYS = { trainer = "routeSrcTrainer", vendor = "routeSrcVendor", quest = "routeSrcQuest" }
local TIER_KEYS = { journeyman = "routeTierJourneyman", expert = "routeTierExpert", artisan = "routeTierArtisan" }

local function german()
  return ns.lang == "de"
end

local function pick(entry)
  return german() and entry.de or entry.en or entry.de or "?"
end

local function zoneName(map)
  local zone = ns.VendorData and ns.VendorData.zones and ns.VendorData.zones[map]
  return zone and pick(zone) or tostring(map)
end

local function join(parts)
  local out = {}
  for i = 1, 5 do -- feste Länge: Lücken (nil) mitten in der Liste sind erlaubt
    local part = parts[i]
    if part and part ~= "" then
      out[#out + 1] = part
    end
  end
  return table.concat(out, " ")
end

local function cityList(maps)
  local names = {}
  for _, map in ipairs(maps or {}) do
    names[#names + 1] = zoneName(map)
  end
  return table.concat(names, ", ")
end

local function matsText(mats)
  local parts = {}
  for _, m in ipairs(mats or {}) do
    local item = ns.ProfessionRouteData.items[m.id]
    parts[#parts + 1] = string.format("%dx %s", m.count, item and pick(item) or tostring(m.id))
  end
  return table.concat(parts, ", ")
end

-- Der Trainerhinweis als Satz (leer, wenn keiner nötig ist)
local function trainText(train)
  if not train then
    return ""
  end
  local tier = L[TIER_KEYS[train.tier]]
  local cities = cityList(train.maps)
  local text = string.format(train.state == "blocked" and L.routeTrainBlocked or L.routeTrainSoon, train.cap, tier, cities)
  if train.levelMissing then
    text = text .. " " .. string.format(L.routeNeedLevel, train.needLevel)
  end
  if train.needBook then
    text = text .. " " .. L.routeNeedBook
  elseif train.needQuest then
    text = text .. " " .. L.routeNeedQuest
  end
  return text
end

local function stepName(step)
  return step.kind == "zone" and zoneName(step.map) or (step.de and pick(step) or step.name)
end

-- Hauptsatz und Begründung zu einem Ergebnis von Route.next: (where, reason)
function Today.sentence(r)
  if r.done then
    return L.routeDone, ""
  end
  local step, why = r.step, r.why
  local where, reason
  if why.key == "routeFishZone" or why.key == "routeFishZoneHigh" then
    where = string.format(L[why.key], zoneName(step.map), step.from, step.to, why.vals.left)
  elseif why.key == "routeSkinZone" or why.key == "routeSkinZoneLimited" then
    where = string.format(L[why.key], step.mobNeed, zoneName(step.map), step.mob[1], step.mob[2])
    reason = L.routeSkinRule
  elseif why.key == "routeCraftOrange" or why.key == "routeCraftYellow" then
    where = string.format(L[why.key], stepName(step))
    reason = step.mats and string.format(L.routeMats, matsText(step.mats)) or nil
  elseif why.key == "routeLearnOrange" or why.key == "routeLearnYellow" then
    where = string.format(L[why.key], stepName(step), L[SRC_KEYS[step.src] or "routeSrcTrainer"])
    reason = step.mats and string.format(L.routeMats, matsText(step.mats)) or nil
  else
    where = L.routeOpen
  end
  local alts = {}
  for _, a in ipairs(r.alts or {}) do
    alts[#alts + 1] = stepName(a)
  end
  -- 0.22.0: ein Rezept vom Händler bekommt einen eigenen Satz (nicht nur das Wort im Hauptsatz); die Stadt des Trainers steht in trainText
  local vendor = (step.src == "vendor" and (why.key == "routeLearnOrange" or why.key == "routeLearnYellow")) and L.routeAtVendor or nil
  return where, join({ reason, vendor, #alts > 0 and string.format(L.routeAlts, table.concat(alts, ", ")) or nil, trainText(r.train) })
end

-- Der Charakter und sein Eintrag: nil im Kampf oder ohne gespeicherten Charakter
local function myRecord()
  if ns.inCombat() or not ns.db then
    return nil
  end
  local key = ns.charKey()
  return key and ns.db.chars and ns.db.chars[key] or nil
end

-- Die Antwort der Logik für einen Beruf (Name, Nummer oder Schlüssel) des eingeloggten Charakters; nil, wenn es keine gibt
function Today.resultFor(beruf)
  local rec = myRecord()
  if not rec then
    return nil
  end
  local ctx = Route.contextFor(rec, beruf, Compat.bestMap and Compat.bestMap() or nil)
  if not ctx then
    return nil
  end
  local r = Route.next(beruf, ctx)
  return r
end

local function professionName(rec, key)
  for _, p in ipairs(rec.professions or {}) do
    if Route.keyOf(p.id) == key or Route.keyOf(p.name) == key then
      return p.name
    end
  end
  return nil
end

local function entryFor(rec, key, r)
  local where, reason = Today.sentence(r)
  local entry = {
    kind = "gold", icon = ICONS[key], today = true, which = "route", subLines = 3, routeKey = key,
    title = string.format(L.routeTitle, professionName(rec, key) or key, r.rank),
    where = where, reason = reason, cardSub = join({ where, reason }),
    tip = { string.format(L.routeTitle, professionName(rec, key) or key, r.rank), where, reason ~= "" and reason or nil, L.routeTipWhy },
  }
  return entry
end

-- Die Orte zu einem Schritt als Zeilen (höchstens drei): Gebiet beim Angeln und Kürschnern, sonst Rezept-Trainer oder Rezept-Händler, sonst der Händler
-- einer Zutat, und beim Trainerhinweis die Trainer des Berufs
local function placeEntries(rec, key, r)
  local Places = ns.Places
  if not Places or not r.step then
    return {}
  end
  local step, why = r.step, r.why or {}
  local out = {}
  if r.train and r.train.state == "blocked" then
    out = Places.trainerEntries(key, professionName(rec, key)) -- am Rangende geht es nicht weiter, bevor man trainiert hat: der Trainer zuerst
  end
  if #out > 0 then
    return out
  end
  if step.kind == "zone" then
    out = Places.zoneEntries(step.map, key == "fishing" and L.placeAreaFish or L.placeAreaSkin)
  elseif why.key == "routeLearnOrange" or why.key == "routeLearnYellow" then
    if step.src == "vendor" then
      out = Places.recipeEntries(step)
    elseif step.src == "trainer" then
      out = Places.trainerEntries(key, professionName(rec, key))
    end
  else
    for _, m in ipairs(step.mats or {}) do
      local item = ns.ProfessionRouteData.items[m.id]
      if item and item.kind == "vendor" then
        out = Places.vendorEntries(m.id)
        break
      end
    end
  end
  if #out == 0 and r.train then
    out = Places.trainerEntries(key, professionName(rec, key))
  end
  -- Farmspots (Professions/Spots.lua): die drei besten Gebiete für den Rang, ohne das Gebiet, das der Schritt schon zeigt
  if ns.Spots then
    local skip = step.kind == "zone" and #out > 0 and step.map or nil
    for _, spot in ipairs(ns.Spots.entries(key, professionName(rec, key), r.rank, rec.level, skip)) do
      out[#out + 1] = spot
    end
  end
  return out
end

-- Der Abschnitt im Reiter Heute: nur, wenn der Charakter einen der vier Berufe hat
function Today.collect(entries)
  local rec = myRecord()
  if not rec then
    return
  end
  local cards, assumed, unknownFaction = {}, false, false
  for _, key in ipairs(ORDER) do
    if professionName(rec, key) then
      local r = Today.resultFor(key)
      if r then
        cards[#cards + 1] = entryFor(rec, key, r)
        cards[#cards].places = placeEntries(rec, key, r)
        assumed = assumed or r.assumed == true
        unknownFaction = unknownFaction or r.factionUnknown == true
      end
    end
  end
  if #cards == 0 then
    return
  end
  entries[#entries + 1] = { kind = "heading", tone = "green", text = Hub.headingText(L.routeHead, L.routeHeadCaps) }
  Hub.explainNote(entries, L.routeExplain)
  local shown = false
  for _, entry in ipairs(cards) do
    entries[#entries + 1] = entry
    for _, place in ipairs(entry.places or {}) do
      entries[#entries + 1] = place
      shown = true
    end
    entry.places = nil
  end
  if shown then
    entries[#entries + 1] = { kind = "note", text = L.placeUnchecked }
  end
  local note = join({ assumed and L.routeAssumed or nil, unknownFaction and L.routeFactionUnknown or nil })
  if note ~= "" then
    entries[#entries + 1] = { kind = "note", text = note }
  end
end

-- Für das Berufsziel: der Satz "Nächster Schritt" (nur für den eingeloggten Charakter), sonst nil
function Today.hint(beruf)
  local r = Today.resultFor(beruf)
  if not r then
    return nil
  end
  local where = Today.sentence(r)
  return where
end
