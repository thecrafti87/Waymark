local ADDON, ns = ...

-- Kalender und Vorschlagsliste für den Raid-Vorrat (0.16.1). Eigene, kleine Daten; nichts davon kommt aus einer fremden Liste.
-- Stand der Termine: offizielle Ankündigung, recherchiert am 26.11.2026. Offiziell bestätigt ist nur das Datum der drei Raids und, für
-- Onyxia, dass Feuerwiderstand hilft. ALLES andere (Heiltränke, Elixiere, Fläschchen, Mengen) ist "üblich in Raids, Annahme" aus
-- Classic-Wissen und steht deshalb überall mit verified = false. Gegenstandsnummern: im Spiel per GetItemInfo prüfen; kennt das Spiel eine
-- Nummer nicht, lässt die Oberfläche die Zeile weg (Supply.lua / SupplyWindow.lua), geraten wird nie.
-- Ein Ereignis: { key, title (Schlüssel in Locale.lua), size (Spieler), date = { Jahr, Monat, Tag } | later = true, verified = false }
-- Ein Vorschlag: { id, prof (Beruf, der es herstellt), why (Satz "warum", Schlüssel), events = { [Ereignis] = true } (ohne Angabe: jeder),
--   roles = { tank = Menge, healer = Menge, dps = Menge } (vorbelegte Mengen je Rolle; fehlt die Rolle, gehört es nicht dazu),
--   official = true (laut Ankündigung), optional = true (nicht vorab angehakt), verified = false }

local L = ns.L

local Calendar = { events = {}, byKey = {}, items = {}, byItem = {} }
ns.Calendar = Calendar

Calendar.ROLES = { "tank", "healer", "dps" }
Calendar.ROLE_KEYS = { tank = "supRoleTank", healer = "supRoleHealer", dps = "supRoleDps" }

local function addEvent(event)
  event.verified = false
  Calendar.events[#Calendar.events + 1] = event
  Calendar.byKey[event.key] = event
end

-- Mit Datum (offiziell angekündigt, 09.12.2026)
addEvent({ key = "onyxia", title = "calOnyxia", size = 40, date = { 2026, 12, 9 } })
addEvent({ key = "hyjal", title = "calHyjal", size = 20, date = { 2026, 12, 9 } })
addEvent({ key = "barrow", title = "calBarrow", size = 10, date = { 2026, 12, 9 } })
-- Später, ohne Datum: nur als "kommt später" angezeigt, nie mit Vorschlägen
addEvent({ key = "mc", title = "calMc", size = 40, later = true })
addEvent({ key = "bwl", title = "calBwl", size = 40, later = true })
addEvent({ key = "zg", title = "calZg", size = 20, later = true })
addEvent({ key = "aq", title = "calAq", size = 40, later = true })
addEvent({ key = "naxx", title = "calNaxx", size = 40, later = true })

local function addItem(item)
  item.verified = false
  Calendar.items[#Calendar.items + 1] = item
  Calendar.byItem[item.id] = item
end

local ONYXIA = { onyxia = true }

addItem({ id = 13457, prof = "alchemy", why = "supWhyFire", events = ONYXIA, official = true, roles = { tank = 5, healer = 5, dps = 5 } }) -- Großer Feuerschutztrank
addItem({ id = 13446, prof = "alchemy", why = "supWhyHeal", roles = { tank = 5, healer = 3, dps = 5 } }) -- Erheblicher Heiltrank
addItem({ id = 13444, prof = "alchemy", why = "supWhyMana", roles = { healer = 5, dps = 3 } }) -- Erheblicher Manatrank
addItem({ id = 14530, prof = "firstaid", why = "supWhyBandage", roles = { tank = 10, healer = 5, dps = 5 } }) -- Schwerer Runenstoffverband
addItem({ id = 13452, prof = "alchemy", why = "supWhyMongoose", roles = { dps = 2 } }) -- Elixier des Mungos
addItem({ id = 13454, prof = "alchemy", why = "supWhyArcane", roles = { dps = 2 } }) -- Großes Arkanelixier
addItem({ id = 13445, prof = "alchemy", why = "supWhyDefense", roles = { tank = 2 } }) -- Elixier der überragenden Verteidigung
addItem({ id = 13510, prof = "alchemy", why = "supWhyFlask", roles = { tank = 1 } }) -- Fläschchen der Titanen
addItem({ id = 13511, prof = "alchemy", why = "supWhyFlask", roles = { healer = 1 } }) -- Fläschchen der destillierten Weisheit
addItem({ id = 13512, prof = "alchemy", why = "supWhyFlask", roles = { dps = 1 } }) -- Fläschchen der obersten Macht
-- Neue Fläschchen in Forever (Alchemie 300; Zutaten und Wirkung unbekannt): nur zur Auswahl, nie vorab angehakt
addItem({ id = 274273, prof = "alchemy", why = "supWhyNatural", optional = true, roles = { tank = 1, healer = 1, dps = 1 } })
addItem({ id = 274274, prof = "alchemy", why = "supWhyNatural", optional = true, roles = { tank = 1, healer = 1, dps = 1 } })
addItem({ id = 274275, prof = "alchemy", why = "supWhyNatural", optional = true, roles = { tank = 1, healer = 1, dps = 1 } })
addItem({ id = 274276, prof = "alchemy", why = "supWhyNatural", optional = true, roles = { tank = 1, healer = 1, dps = 1 } })

Calendar.PROF_KEYS = { alchemy = "supProfAlchemy", firstaid = "supProfFirstAid" }

---------------------------------------------------------------------------
-- Abfragen
---------------------------------------------------------------------------

local function dayNumber(stamp)
  return ns.Prices and ns.Prices.dayNumber and ns.Prices.dayNumber(stamp) or 0
end

-- Wie viele Tage bis zum Ereignis? Ganze Zahl (0 = heute, negativ = vorbei) oder nil ohne Datum (kommt später, unbekanntes Ereignis).
function Calendar.daysUntil(key, stamp)
  local event = Calendar.byKey[key]
  if not event or not event.date or not (ns.Prices and ns.Prices.daysFromCivil) then
    return nil
  end
  stamp = stamp or ((type(time) == "function") and time() or 0)
  return ns.Prices.daysFromCivil(event.date[1], event.date[2], event.date[3]) - dayNumber(stamp)
end

-- Die Ereignisse mit Datum, die noch nicht vorbei sind (heute zählt), das nächste zuerst
function Calendar.upcoming(stamp)
  local out = {}
  for index, event in ipairs(Calendar.events) do
    local days = Calendar.daysUntil(event.key, stamp)
    if days and days >= 0 then
      out[#out + 1] = { event = event, days = days, index = index }
    end
  end
  table.sort(out, function(a, b)
    if a.days ~= b.days then
      return a.days < b.days
    end
    return a.index < b.index
  end)
  return out
end

-- "9. Dezember" / "9 December" (Monatsnamen stehen in Locale.lua als kommagetrennte Liste)
function Calendar.dateText(key)
  local event = Calendar.byKey[key]
  if not event or not event.date then
    return nil
  end
  local names = {}
  for name in string.gmatch(L.calMonths, "[^,]+") do
    names[#names + 1] = name
  end
  return string.format(L.calDateFmt, event.date[3], names[event.date[2]] or tostring(event.date[2]))
end

-- "heute", "morgen", "in 12 Tagen"
function Calendar.inText(days)
  if days <= 0 then
    return L.calToday
  elseif days == 1 then
    return L.calTomorrow
  end
  return string.format(L.calInDays, days)
end

function Calendar.titleOf(key)
  local event = Calendar.byKey[key]
  return event and L[event.title] or nil
end

-- Der Vorschlag zu einer Gegenstandsnummer oder nil
function Calendar.itemInfo(id)
  return Calendar.byItem[id]
end

-- Die vorgeschlagenen Gegenstände für ein Ereignis (key; nil = allgemeiner Vorrat ohne Termin) und eine Rolle: Liste { id, qty, prof, why, optional, official }.
-- Ein Ereignis "kommt später" liefert keine Vorschläge.
function Calendar.suggestions(key, role)
  local event = key and Calendar.byKey[key] or nil
  if event and event.later then
    return {}
  end
  local out = {}
  for _, item in ipairs(Calendar.items) do
    local forEvent = (not item.events) or (key ~= nil and item.events[key] == true)
    if key == nil and item.events then
      forEvent = false -- ohne Ereignis nur das, was überall üblich ist
    end
    local qty = item.roles and item.roles[role]
    if forEvent and qty then
      out[#out + 1] = { id = item.id, qty = qty, prof = item.prof, why = item.why, optional = item.optional == true, official = item.official == true }
    end
  end
  return out
end
