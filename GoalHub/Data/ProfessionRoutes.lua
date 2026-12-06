local ADDON, ns = ...

-- Skillrouten für Kürschnerei, Lederverarbeitung, Kochen und Angeln (WoW Classic / Forever, Rang 1 bis 300).
-- Datenherkunft: EIGENE ZUSAMMENSTELLUNG aus dem Gedächtnis des Autors und aus Spielregeln, Stand 2026-12-06.
--   Nichts ist aus einem Leitfaden, einer Webseite oder einem fremden Addon abgeschrieben (Lizenz: Alle Rechte vorbehalten).
-- Was belegt ist: nur die Regeln des Spiels, nämlich
--   Kürschnerei: Gegnerstufe x 5 (ein Tier der Stufe S gibt Fertigkeitspunkte, solange der Rang unter 5 x S liegt),
--   Rezeptfarben orange, gelb, grün, grau (orange ab dem Lernrang, danach gelb, grün, grau),
--   Trainer-Stufen Lehrling bis 75, Geselle bis 150, Experte bis 225, Fachmann bis 300.
-- Was NICHT belegt ist: alles Übrige. Jeder Eintrag trägt "sicher = true/false". "false" heißt: aus dem Gedächtnis,
--   Zahl oder Ort kann abweichen (Gebiets-Rangbänder beim Angeln, Tierstufen je Gebiet, Rezeptgrenzen, Zutatenmengen, Fundorte).
--   Die Logik behandelt "false" als Annahme und die Oberfläche soll das kenntlich machen. Alle Einträge im Spiel ungeprüft.
-- Format: nur Nummern und Zahlen (Gebiet = uiMapID wie in Data/Vendors.lua, Gegenstand = Item-Nummer, Rang, Stufe).
--   Fertige Sätze stehen hier nicht; sie bildet die Oberfläche aus Mustern.
--   Namen von Rezepten (de/en) sind Schlüssel zum Abgleich mit dem Rezept-Speicher (recipesSeen), keine Anzeigetexte.
-- Fraktion f: "A" Allianz, "H" Horde, "N" beide.

local TIERS = {
  -- Trainer-Stufen. cap = höchster Rang dieser Stufe, from = ab diesem Rang lernbar, level = nötige Charakterstufe.
  { id = "apprentice", cap = 75, from = 1, level = 5, sicher = false },
  { id = "journeyman", cap = 150, from = 50, level = 10, sicher = true },
  { id = "expert", cap = 225, from = 125, level = 20, sicher = true },
  { id = "artisan", cap = 300, from = 200, level = 35, sicher = true },
}

-- Hauptstädte je Fraktion (uiMapID): dort stehen die Berufstrainer. Dass jeder Beruf in jeder Stadt einen Trainer hat,
-- ist nicht belegt (sicher = false); Angeln und Kochen haben in allen sechs Hauptstädten einen, Leder/Kürschnerei nicht überall.
local CITIES = {
  A = { 1453, 1455, 1457 },
  H = { 1454, 1456, 1458 },
}

ns.ProfessionRouteData = {
  checked = false, -- im Spiel ungeprüft
  tiers = TIERS,
  -- Beruf -> Fertigkeitsnummer (skillLine) und Namen; die Nummer ist sprachunabhängig, die Namen sind der Rückfall
  professions = {
    skinning = { skill = 393, de = "Kürschnerei", en = "Skinning", secondary = false, sicher = true },
    leatherworking = { skill = 165, de = "Lederverarbeitung", en = "Leatherworking", secondary = false, sicher = true },
    cooking = { skill = 185, de = "Kochkunst", en = "Cooking", alias = { "Kochen" }, secondary = true, sicher = true },
    fishing = { skill = 356, de = "Angeln", en = "Fishing", secondary = true, sicher = true },
  },
  -- Trainer: Städte je Fraktion, ob die Stufe ein Buch oder eine Quest braucht (book/quest: Gegenstands- oder Fragenummer, 0 = unbekannt)
  trainers = {
    fishing = {
      cities = CITIES, sicher = false,
      -- Experte (Rang 150 bis 225): der Trainer verlangt das Buch "Expert Fishing"; Herkunft des Buchs ist nicht belegt
      needBook = { expert = true }, sicher_book = false,
    },
    cooking = { cities = CITIES, sicher = false, needQuest = { expert = true }, sicher_quest = false },
    skinning = { cities = CITIES, sicher = false },
    leatherworking = { cities = CITIES, sicher = false },
  },

  -- Angeln: je Gebiet das Rangband, in dem es sich zum Üben eignet (from = ab diesem Rang fängt man dort etwas,
  -- to = darüber lohnt es kaum noch), dazu der Stufenbereich des Gebiets. Alle Bänder sind Annahmen (sicher = false),
  -- die Stufenbereiche (lvl) sind verbreitetes Wissen.
  fishingZones = {
    { map = 1429, f = "A", from = 1, to = 75, lvl = { 1, 10 }, sicher = false }, -- Wald von Elwynn
    { map = 1426, f = "A", from = 1, to = 75, lvl = { 1, 10 }, sicher = false }, -- Dun Morogh
    { map = 1438, f = "A", from = 1, to = 75, lvl = { 1, 10 }, sicher = false }, -- Teldrassil
    { map = 1411, f = "H", from = 1, to = 75, lvl = { 1, 10 }, sicher = false }, -- Durotar
    { map = 1412, f = "H", from = 1, to = 75, lvl = { 1, 10 }, sicher = false }, -- Mulgore
    { map = 1420, f = "H", from = 1, to = 75, lvl = { 1, 10 }, sicher = false }, -- Tirisfal
    { map = 1436, f = "A", from = 25, to = 100, lvl = { 10, 20 }, sicher = false }, -- Westfall
    { map = 1432, f = "A", from = 25, to = 100, lvl = { 10, 20 }, sicher = false }, -- Loch Modan
    { map = 1439, f = "A", from = 25, to = 100, lvl = { 10, 20 }, sicher = false }, -- Dunkelküste
    { map = 1413, f = "H", from = 25, to = 100, lvl = { 10, 25 }, sicher = false }, -- Brachland
    { map = 1421, f = "H", from = 25, to = 100, lvl = { 10, 20 }, sicher = false }, -- Silberwald
    { map = 1433, f = "A", from = 75, to = 150, lvl = { 15, 25 }, sicher = false }, -- Rotkammgebirge
    { map = 1431, f = "A", from = 75, to = 150, lvl = { 18, 30 }, sicher = false }, -- Dämmerwald
    { map = 1437, f = "A", from = 75, to = 150, lvl = { 20, 30 }, sicher = false }, -- Sumpfland
    { map = 1440, f = "N", from = 75, to = 150, lvl = { 18, 30 }, sicher = false }, -- Eschental
    { map = 1424, f = "N", from = 75, to = 150, lvl = { 20, 30 }, sicher = false }, -- Vorgebirge des Hügellands
    { map = 1445, f = "N", from = 100, to = 175, lvl = { 35, 45 }, sicher = false }, -- Düstermarschen
    { map = 1434, f = "N", from = 150, to = 225, lvl = { 30, 45 }, sicher = false }, -- Schlingendorntal
    { map = 1417, f = "N", from = 150, to = 225, lvl = { 30, 40 }, sicher = false }, -- Arathihochland
    { map = 1443, f = "N", from = 150, to = 225, lvl = { 30, 40 }, sicher = false }, -- Desolace
    { map = 1444, f = "N", from = 175, to = 250, lvl = { 40, 50 }, sicher = false }, -- Feralas
    { map = 1446, f = "N", from = 175, to = 250, lvl = { 40, 50 }, sicher = false }, -- Tanaris
    { map = 1425, f = "N", from = 175, to = 250, lvl = { 40, 50 }, sicher = false }, -- Hinterland
    { map = 1449, f = "N", from = 225, to = 300, lvl = { 48, 55 }, sicher = false }, -- Krater von Un'Goro
    { map = 1447, f = "N", from = 225, to = 300, lvl = { 45, 55 }, sicher = false }, -- Azshara
    { map = 1452, f = "N", from = 225, to = 300, lvl = { 53, 60 }, sicher = false }, -- Winterquell
    { map = 1451, f = "N", from = 225, to = 300, lvl = { 55, 60 }, sicher = false }, -- Silithus
  },

  -- Kürschnerei: Gebiete mit Tierstufen (mob = niedrigste und höchste Stufe der Tiere dort), lvl = Stufenbereich des Gebiets.
  -- Die Regel Gegnerstufe x 5 ist belegt, die Tierstufen je Gebiet sind es nicht (sicher = false).
  skinningRule = { factor = 5, sicher = true },
  skinningZones = {
    { map = 1429, f = "A", mob = { 1, 8 }, lvl = { 1, 10 }, sicher = false }, -- Wald von Elwynn
    { map = 1426, f = "A", mob = { 1, 9 }, lvl = { 1, 10 }, sicher = false }, -- Dun Morogh
    { map = 1438, f = "A", mob = { 1, 9 }, lvl = { 1, 10 }, sicher = false }, -- Teldrassil
    { map = 1411, f = "H", mob = { 1, 9 }, lvl = { 1, 10 }, sicher = false }, -- Durotar
    { map = 1412, f = "H", mob = { 1, 9 }, lvl = { 1, 10 }, sicher = false }, -- Mulgore
    { map = 1420, f = "H", mob = { 1, 9 }, lvl = { 1, 10 }, sicher = false }, -- Tirisfal
    { map = 1436, f = "A", mob = { 9, 18 }, lvl = { 10, 20 }, sicher = false }, -- Westfall
    { map = 1432, f = "A", mob = { 10, 18 }, lvl = { 10, 20 }, sicher = false }, -- Loch Modan
    { map = 1439, f = "A", mob = { 10, 20 }, lvl = { 10, 20 }, sicher = false }, -- Dunkelküste
    { map = 1413, f = "H", mob = { 10, 25 }, lvl = { 10, 25 }, sicher = false }, -- Brachland
    { map = 1421, f = "H", mob = { 10, 20 }, lvl = { 10, 20 }, sicher = false }, -- Silberwald
    { map = 1433, f = "A", mob = { 14, 25 }, lvl = { 15, 25 }, sicher = false }, -- Rotkammgebirge
    { map = 1431, f = "A", mob = { 18, 30 }, lvl = { 18, 30 }, sicher = false }, -- Dämmerwald
    { map = 1437, f = "A", mob = { 20, 30 }, lvl = { 20, 30 }, sicher = false }, -- Sumpfland
    { map = 1424, f = "N", mob = { 20, 30 }, lvl = { 20, 30 }, sicher = false }, -- Vorgebirge des Hügellands
    { map = 1440, f = "N", mob = { 18, 30 }, lvl = { 18, 30 }, sicher = false }, -- Eschental
    { map = 1442, f = "N", mob = { 15, 27 }, lvl = { 15, 27 }, sicher = false }, -- Steinkrallengebirge
    { map = 1417, f = "N", mob = { 30, 40 }, lvl = { 30, 40 }, sicher = false }, -- Arathihochland
    { map = 1443, f = "N", mob = { 30, 40 }, lvl = { 30, 40 }, sicher = false }, -- Desolace
    { map = 1434, f = "N", mob = { 30, 45 }, lvl = { 30, 45 }, sicher = false }, -- Schlingendorntal
    { map = 1441, f = "N", mob = { 25, 35 }, lvl = { 25, 35 }, sicher = false }, -- Tausend Nadeln
    { map = 1418, f = "N", mob = { 35, 45 }, lvl = { 35, 45 }, sicher = false }, -- Ödland
    { map = 1445, f = "N", mob = { 35, 45 }, lvl = { 35, 45 }, sicher = false }, -- Düstermarschen
    { map = 1444, f = "N", mob = { 40, 50 }, lvl = { 40, 50 }, sicher = false }, -- Feralas
    { map = 1446, f = "N", mob = { 40, 50 }, lvl = { 40, 50 }, sicher = false }, -- Tanaris
    { map = 1425, f = "N", mob = { 40, 50 }, lvl = { 40, 50 }, sicher = false }, -- Hinterland
    { map = 1449, f = "N", mob = { 48, 55 }, lvl = { 48, 55 }, sicher = false }, -- Krater von Un'Goro
    { map = 1448, f = "N", mob = { 48, 55 }, lvl = { 48, 55 }, sicher = false }, -- Teufelswald
    { map = 1452, f = "N", mob = { 53, 60 }, lvl = { 53, 60 }, sicher = false }, -- Winterquell
    { map = 1451, f = "N", mob = { 55, 60 }, lvl = { 55, 60 }, sicher = false }, -- Silithus
    { map = 1423, f = "N", mob = { 53, 60 }, lvl = { 53, 60 }, sicher = false }, -- Östliche Pestländer
  },

  -- Gegenstände (Zutaten und Ergebnisse): kind = "skin" (Leder und Felle vom Kürschnern; mob = Tierstufen),
  -- "meat" (Fleisch von Tieren; mob), "fish" (geangelt; zones = Gebiete), "vendor" (beim Händler)
  items = {
    [2318] = { en = "Light Leather", de = "Leichtes Leder", kind = "skin", mob = { 1, 15 }, sicher = true },
    [2319] = { en = "Medium Leather", de = "Mittleres Leder", kind = "skin", mob = { 10, 25 }, sicher = true },
    [4234] = { en = "Heavy Leather", de = "Schweres Leder", kind = "skin", mob = { 20, 35 }, sicher = true },
    [4304] = { en = "Thick Leather", de = "Dickes Leder", kind = "skin", mob = { 30, 50 }, sicher = true },
    [8170] = { en = "Rugged Leather", de = "Unbehandeltes Leder", kind = "skin", mob = { 40, 60 }, sicher = true },
    [783] = { en = "Light Hide", de = "Leichte Haut", kind = "skin", mob = { 1, 12 }, sicher = true },
    [4232] = { en = "Medium Hide", de = "Mittlere Haut", kind = "skin", mob = { 15, 28 }, sicher = true },
    [4235] = { en = "Heavy Hide", de = "Schwere Haut", kind = "skin", mob = { 25, 40 }, sicher = true },
    [8169] = { en = "Thick Hide", de = "Dicke Haut", kind = "skin", mob = { 35, 55 }, sicher = true },
    [2320] = { en = "Coarse Thread", de = "Grober Faden", kind = "vendor", sicher = true },
    [2321] = { en = "Fine Thread", de = "Feiner Faden", kind = "vendor", sicher = true },
    [4291] = { en = "Silken Thread", de = "Seidenfaden", kind = "vendor", sicher = true },
    [769] = { en = "Chunk of Boar Meat", de = "Stück Eberfleisch", kind = "meat", mob = { 1, 12 }, sicher = true },
    [2672] = { en = "Stringy Wolf Meat", de = "Sehniges Wolfsfleisch", kind = "meat", mob = { 1, 12 }, sicher = true },
    [2673] = { en = "Coyote Meat", de = "Kojotenfleisch", kind = "meat", mob = { 1, 12 }, sicher = true },
    [3173] = { en = "Bear Meat", de = "Bärenfleisch", kind = "meat", mob = { 10, 25 }, sicher = false },
    [3667] = { en = "Tender Crocolisk Meat", de = "Zartes Krokilisk-Fleisch", kind = "meat", mob = { 15, 40 }, sicher = false },
    [12208] = { en = "Tender Wolf Meat", de = "Zartes Wolfsfleisch", kind = "meat", mob = { 35, 55 }, sicher = false },
    [5503] = { en = "Clam Meat", de = "Muschelfleisch", kind = "fish", zones = { 1413, 1439 }, sicher = false },
    [6303] = { en = "Raw Slitherskin Mackerel", de = "Rohe Glitschhautmakrele", kind = "fish", zones = { 1429, 1411, 1426, 1412 }, sicher = false },
    [6289] = { en = "Raw Longjaw Mud Snapper", de = "Roher Langkieferschnapper", kind = "fish", zones = { 1436, 1432, 1413 }, sicher = false },
    [6362] = { en = "Raw Rockscale Cod", de = "Roher Felsschuppenkabeljau", kind = "fish", zones = { 1433, 1431, 1437 }, sicher = false },
    [4603] = { en = "Raw Spotted Yellowtail", de = "Rohe Gelbschwanzmakrele", kind = "fish", zones = { 1434, 1446 }, sicher = false },
  },

  -- Kochen und Lederverarbeitung: Rezepte. learn = Rang, ab dem es orange ist, yellow/green/gray = Rang, ab dem es gelb/grün/grau ist.
  -- src: "trainer", "vendor" (Rezept beim Händler), "quest", "drop". mats: { id = Gegenstand, count = Menge }.
  -- Alle Grenzen und Mengen sind Annahmen aus dem Gedächtnis (sicher = false); die Farbfolge selbst ist belegt.
  recipes = {
    cooking = {
      { en = "Roasted Boar Meat", de = "Gebratenes Eberfleisch", learn = 1, yellow = 45, green = 65, gray = 85, src = "trainer", mats = { { id = 769, count = 1 } }, sicher = false },
      { en = "Charred Wolf Meat", de = "Verkohltes Wolfsfleisch", learn = 1, yellow = 45, green = 65, gray = 85, src = "trainer", mats = { { id = 2672, count = 1 } }, sicher = false },
      { en = "Coyote Steak", de = "Kojotensteak", learn = 50, yellow = 80, green = 100, gray = 120, src = "trainer", mats = { { id = 2673, count = 1 } }, sicher = false },
      { en = "Boiled Clams", de = "Gekochte Muscheln", learn = 50, yellow = 80, green = 100, gray = 120, src = "trainer", mats = { { id = 5503, count = 1 } }, sicher = false },
      { en = "Slitherskin Mackerel", de = "Glitschhautmakrele", learn = 1, yellow = 45, green = 65, gray = 85, src = "trainer", mats = { { id = 6303, count = 1 } }, sicher = false },
      { en = "Smoked Bear Meat", de = "Geräuchertes Bärenfleisch", learn = 40, yellow = 70, green = 90, gray = 110, src = "trainer", mats = { { id = 3173, count = 1 } }, sicher = false },
      { en = "Longjaw Mud Snapper", de = "Langkieferschnapper", learn = 50, yellow = 80, green = 100, gray = 120, src = "trainer", mats = { { id = 6289, count = 1 } }, sicher = false },
      { en = "Heavy Crocolisk Stew", de = "Schwerer Krokiliskeintopf", learn = 150, yellow = 170, green = 190, gray = 210, src = "vendor", mats = { { id = 3667, count = 1 } }, sicher = false },
      { en = "Rockscale Cod", de = "Felsschuppenkabeljau", learn = 90, yellow = 115, green = 135, gray = 155, src = "trainer", mats = { { id = 6362, count = 1 } }, sicher = false },
      { en = "Spotted Yellowtail", de = "Gelbschwanzmakrele", learn = 150, yellow = 170, green = 190, gray = 210, src = "trainer", mats = { { id = 4603, count = 1 } }, sicher = false },
      { en = "Tender Wolf Steak", de = "Zartes Wolfssteak", learn = 225, yellow = 235, green = 255, gray = 275, src = "vendor", mats = { { id = 12208, count = 1 } }, sicher = false },
    },
    leatherworking = {
      { en = "Handstitched Leather Bracers", de = "Handgenähte Lederarmschienen", learn = 1, yellow = 55, green = 80, gray = 105, src = "trainer", mats = { { id = 2318, count = 2 } }, sicher = false },
      { en = "Light Armor Kit", de = "Leichtes Rüstungsset", learn = 1, yellow = 40, green = 60, gray = 80, src = "trainer", mats = { { id = 2318, count = 1 } }, sicher = false },
      { en = "Handstitched Leather Boots", de = "Handgenähte Lederstiefel", learn = 1, yellow = 45, green = 70, gray = 95, src = "trainer", mats = { { id = 2318, count = 2 } }, sicher = false },
      { en = "Embossed Leather Vest", de = "Geprägte Lederweste", learn = 40, yellow = 70, green = 95, gray = 120, src = "trainer", mats = { { id = 2318, count = 4 }, { id = 2320, count = 2 } }, sicher = false },
      { en = "Medium Armor Kit", de = "Mittleres Rüstungsset", learn = 100, yellow = 115, green = 130, gray = 145, src = "trainer", mats = { { id = 2319, count = 4 } }, sicher = false },
      { en = "Fine Leather Belt", de = "Feiner Ledergürtel", learn = 90, yellow = 120, green = 145, gray = 170, src = "trainer", mats = { { id = 2319, count = 4 }, { id = 2321, count = 2 } }, sicher = false },
      { en = "Dark Leather Boots", de = "Dunkle Lederstiefel", learn = 100, yellow = 125, green = 150, gray = 175, src = "trainer", mats = { { id = 2319, count = 5 }, { id = 2321, count = 2 } }, sicher = false },
      { en = "Heavy Armor Kit", de = "Schweres Rüstungsset", learn = 150, yellow = 165, green = 180, gray = 195, src = "trainer", mats = { { id = 4234, count = 5 } }, sicher = false },
      { en = "Barbaric Harness", de = "Barbarisches Geschirr", learn = 150, yellow = 175, green = 200, gray = 225, src = "trainer", mats = { { id = 4234, count = 8 }, { id = 4291, count = 2 } }, sicher = false },
      { en = "Thick Armor Kit", de = "Dickes Rüstungsset", learn = 200, yellow = 215, green = 230, gray = 245, src = "trainer", mats = { { id = 4304, count = 5 } }, sicher = false },
      { en = "Rugged Armor Kit", de = "Unbehandeltes Rüstungsset", learn = 250, yellow = 265, green = 280, gray = 295, src = "trainer", mats = { { id = 8170, count = 5 } }, sicher = false },
    },
  },
}
