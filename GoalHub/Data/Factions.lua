local ADDON, ns = ...

-- Fraktionen mit Ruf und die Wege, den Ruf zu bekommen.
-- Eigene Daten aus Classic-Wissen. Für Forever nicht im Spiel geprüft: Nummern und Wege können abweichen.
-- Jeder Eintrag: id (Fraktionsnummer), side ("Alliance", "Horde" oder nil für beide), group (city, neutral, raid, pvp, other),
-- name (Schlüssel in Locale.lua), ways (Schlüssel der Wege in Locale.lua), startsLow (true: man beginnt mit schlechtem Ruf),
-- noLibrary (true: die Zielbibliothek erzeugt dafür kein "Ehrfürchtig bei ..."; im Assistenten von Hand bleibt die Fraktion wählbar).
-- Namen und Wege stehen nur als Schlüssel hier, die Texte (Deutsch und Englisch) in Locale.lua.

local L = ns.L

local Factions = { list = {}, byId = {} }
ns.Factions = Factions

local CITY = { "facWayCityQuests", "facWayCityCloth" }
local STEAM = { "facWaySteamQuests", "facWaySteamPirates" }

-- notYet (0.15.0, Stand 26.11.2026): die Fraktion gibt es in Forever noch nicht (der Schlachtzug dazu ist ohne Datum); die Zielbibliothek erzeugt dafür nichts
local function add(id, side, group, name, ways, startsLow, noLibrary, notYet)
  local entry = { id = id, side = side, group = group, name = name, ways = ways, startsLow = startsLow or nil, noLibrary = noLibrary or nil, notYet = notYet or nil }
  Factions.list[#Factions.list + 1] = entry
  Factions.byId[id] = entry
end

-- Hauptstädte und ihre Verbündeten, Allianz
add(72, "Alliance", "city", "facName72", CITY)
add(47, "Alliance", "city", "facName47", CITY)
add(69, "Alliance", "city", "facName69", CITY)
add(54, "Alliance", "city", "facName54", CITY)
-- Hauptstädte und ihre Verbündeten, Horde
add(76, "Horde", "city", "facName76", CITY)
add(81, "Horde", "city", "facName81", CITY)
add(68, "Horde", "city", "facName68", CITY)
add(530, "Horde", "city", "facName530", CITY)
-- Dampfdruckkartell (neutral)
add(21, nil, "neutral", "facName21", STEAM)
add(577, nil, "neutral", "facName577", STEAM)
add(369, nil, "neutral", "facName369", STEAM)
add(470, nil, "neutral", "facName470", STEAM)
-- Weitere neutrale Fraktionen
add(529, nil, "neutral", "facName529", { "facWayDawnKill", "facWayDawnDungeons", "facWayDawnQuests" })
add(576, nil, "neutral", "facName576", { "facWayTimbermawKill", "facWayTimbermawTurnIn" }, true)
add(609, nil, "neutral", "facName609", { "facWayCenarionQuests", "facWayCenarionScrolls", "facWayCenarionAq" })
add(59, nil, "neutral", "facName59", { "facWayThoriumStart", "facWayThoriumBlackrock" })
-- Schlachtzug
add(749, nil, "raid", "facName749", { "facWayHydraxQuests", "facWayHydraxCore" }, nil, nil, true)
add(270, nil, "raid", "facName270", { "facWayZandalarKill", "facWayZandalarCoins" }, nil, nil, true)
add(910, nil, "raid", "facName910", { "facWayBroodAq", "facWayBroodInsignia" }, true, nil, true)
-- Sonstige
add(589, "Alliance", "other", "facName589", { "facWayWintersaber" })
add(909, nil, "other", "facName909", { "facWayDarkmoonGoods", "facWayDarkmoonCards" })
add(349, nil, "other", "facName349", { "facWayRavenholdtKill", "facWayRavenholdtCrates" })
add(87, nil, "other", "facName87", { "facWayBloodsail" }, true, true)
add(809, nil, "other", "facName809", { "facWayShendralar" })
add(92, nil, "other", "facName92", { "facWayGelkis" }, true, true)
add(93, nil, "other", "facName93", { "facWayMagram" }, true, true)
-- Schlachtfelder
add(730, "Alliance", "pvp", "facName730", { "facWayAlterac" })
add(729, "Horde", "pvp", "facName729", { "facWayAlterac" })
add(890, "Alliance", "pvp", "facName890", { "facWayWarsong" })
add(889, "Horde", "pvp", "facName889", { "facWayWarsong" })
add(509, "Alliance", "pvp", "facName509", { "facWayArathi" })
add(510, "Horde", "pvp", "facName510", { "facWayArathi" })
add(2799, "Alliance", "pvp", "facName2799", { "facWayDarkspear" })
add(2798, "Horde", "pvp", "facName2798", { "facWayDarkspear" })

-- Ruf-Rechner (0.28.0, Goals/RepGains.lua): zwei freie Felder je Fraktion, beide nur dort gesetzt, wo es einen Beleg gibt. Alles andere misst GoalHub selbst.
--   killCap: die Stufe (1 bis 8), ab der Gegner keinen Ruf mehr geben. Ab dort rechnet die Gegnerzahl nicht weiter.
--   guide: ein fester Richtwert für eine wiederholbare Abgabe: gain = Ruf je Abgabe, routes = die gleichwertigen Wege (je Weg die abzugebenden Gegenstände).
--          Er gilt nur als Schätzung, bis GoalHub zwei gleiche Abgaben selbst gemessen hat.
-- Quelle: wow-pro.com, Stand Dez. 2026 (Holzschlundfeste: 5 Federn oder 5 Perlen geben 50 Ruf; Gegner geben bis Respektvoll Ruf).
-- Für Forever nicht im Spiel geprüft.
local function extra(id, fields)
  local entry = Factions.byId[id]
  if entry then
    for key, value in pairs(fields) do
      entry[key] = value
    end
  end
end

extra(576, {
  killCap = 7,
  guide = { gain = 50, routes = { { items = { { id = 21377, count = 5 } } }, { items = { { id = 21383, count = 5 } } } } },
})

-- Name der Fraktion in der gewählten Sprache
function Factions.name(entry)
  return L[entry.name]
end

-- Die Wege als Texte in der gewählten Sprache; bei schlechtem Start steht der Hinweis darauf vorn
function Factions.wayTexts(entry)
  local out = {}
  if entry.startsLow then
    out[#out + 1] = L.facStartsLow
  end
  for _, key in ipairs(entry.ways) do
    out[#out + 1] = L[key]
  end
  return out
end
