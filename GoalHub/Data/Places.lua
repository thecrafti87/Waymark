local ADDON, ns = ...

-- Berufstrainer und Händler für Handwerkswaren in den Hauptstädten (Schritt 2 der Ortsdaten, Version 0.23.0).
-- Datenherkunft: EIGENE ZUSAMMENSTELLUNG aus allgemeinem Spielwissen, Stand 2026-12-07. Nichts ist aus Questie, Wowhead, RestedXP
--   oder einer anderen Datenbank abgeschrieben (Lizenz: Alle Rechte vorbehalten).
-- Was hier steht und was nicht:
--   * Der Autor kennt, in welcher Hauptstadt es einen Lehrer oder Händler gibt, aber NICHT sicher dessen Namen, Nummer oder genaue Stelle.
--     Darum hat jeder Eintrag "mitte = true" (der Ort ist die Stadtmitte, x = y = 50) und keine NPC-Nummer. Die Anzeige sagt das ("Stadtmitte").
--   * Namen und Koordinaten bekommt GoalHub vom Spiel: Öffnest du ein Händler- oder Trainerfenster, merkt sich GoalHub den NPC mit
--     Ort (Places.lua, kontoweit). Gemerkte Einträge gelten als "im Spiel bestätigt" und ersetzen den Stadtmitte-Eintrag desselben Gebiets.
--   * Lehrer für Lederverarbeitung und Kürschnerei sind nur für Sturmwind, Orgrimmar, Donnerfels und Darnassus eingetragen; für
--     Eisenschmiede und Unterstadt ist es nicht sicher genug. Angeln und Kochen: alle sechs Hauptstädte.
--   * Rezepthändler (Rezepte mit src = "vendor" in Data/ProfessionRoutes.lua) sind NICHT eingetragen: Name und Ort sind nicht sicher bekannt.
--     Sie kommen nur aus dem, was GoalHub im Spiel gesehen hat.
--   * Sammel- und Angelgebiete stehen schon in Data/ProfessionRoutes.lua (fishingZones, skinningZones) und werden von dort gelesen.
-- Format wie Data/Vendors.lua: map = Karten-Nummer (uiMapID), x/y in Prozent, f = "A" Allianz, "H" Horde, "N" beide.
-- prof = Beruf-Schlüssel wie in Data/ProfessionRoutes.lua; items = Gegenstandsnummern, die der Händler führt.
-- Alle Einträge im Spiel ungeprüft (sicher = false).

local CITIES = {
  { map = 1453, f = "A" }, -- Sturmwind
  { map = 1455, f = "A" }, -- Eisenschmiede
  { map = 1457, f = "A" }, -- Darnassus
  { map = 1454, f = "H" }, -- Orgrimmar
  { map = 1456, f = "H" }, -- Donnerfels
  { map = 1458, f = "H" }, -- Unterstadt
}
-- Städte, in denen es (nach Wissen des Autors, ungeprüft) Lehrer für Lederverarbeitung und Kürschnerei gibt
local LEATHER_CITIES = { [1453] = true, [1457] = true, [1454] = true, [1456] = true }

local trainers, vendors = {}, {}
for _, city in ipairs(CITIES) do
  for _, prof in ipairs({ "cooking", "fishing", "leatherworking", "skinning" }) do
    local leather = prof == "leatherworking" or prof == "skinning"
    if not leather or LEATHER_CITIES[city.map] then
      trainers[#trainers + 1] = { prof = prof, map = city.map, x = 50, y = 50, f = city.f, mitte = true, sicher = false }
    end
  end
  -- Grober Faden, Feiner Faden, Seidenfaden (Handwerkswaren-Händler): in jeder Hauptstadt, Stelle unbekannt
  vendors[#vendors + 1] = { map = city.map, x = 50, y = 50, f = city.f, mitte = true, items = { 2320, 2321, 4291 }, sicher = false }
end

ns.PlaceData = {
  checked = false, -- im Spiel ungeprüft
  trainers = trainers,
  vendors = vendors,
}
