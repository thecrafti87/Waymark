local ADDON, ns = ...

-- Rohstoffe für "Das kannst du farmen" (0.10.0): eine kleine, selbst zusammengestellte Liste. Je Eintrag nur Gegenstandsnummer, Beruf und
-- die Fertigkeit, ab der man den Rohstoff sammeln kann. Die Namen kommen aus dem Spiel.
-- SCHÄTZUNG, in Forever prüfen: Nummern und Fertigkeitsstufen stammen aus allgemein bekanntem Classic-Wissen, nicht aus dem Spiel gelesen.
-- Beruf nil = kein Beruf nötig (Stoffe fallen bei Humanoiden).

local Materials = {}
ns.Materials = Materials

Materials.list = {
  -- Kräuterkunde
  { id = 2447, prof = "herbalism", skill = 1 }, -- Friedensblume
  { id = 765, prof = "herbalism", skill = 1 }, -- Silberblatt
  { id = 2449, prof = "herbalism", skill = 15 }, -- Erdwurzel
  { id = 785, prof = "herbalism", skill = 50 }, -- Maguskönigskraut
  { id = 2450, prof = "herbalism", skill = 70 }, -- Wilddorn
  { id = 2453, prof = "herbalism", skill = 100 }, -- Beulengras
  { id = 3356, prof = "herbalism", skill = 125 }, -- Königsblut
  { id = 3357, prof = "herbalism", skill = 150 }, -- Lebenswurz
  { id = 3818, prof = "herbalism", skill = 160 }, -- Blassblatt
  { id = 3821, prof = "herbalism", skill = 170 }, -- Golddorn
  { id = 3358, prof = "herbalism", skill = 185 }, -- Khadgars Schnurrbart
  { id = 4625, prof = "herbalism", skill = 205 }, -- Feuerblüte
  { id = 8831, prof = "herbalism", skill = 210 }, -- Lila Lotus
  { id = 8836, prof = "herbalism", skill = 220 }, -- Arthas' Tränen
  { id = 8838, prof = "herbalism", skill = 230 }, -- Sonnengras
  { id = 8846, prof = "herbalism", skill = 250 }, -- Gromsblut
  { id = 13464, prof = "herbalism", skill = 260 }, -- Goldener Sansam
  { id = 13463, prof = "herbalism", skill = 270 }, -- Traumblatt
  { id = 13465, prof = "herbalism", skill = 280 }, -- Bergsilbersalbei
  { id = 13466, prof = "herbalism", skill = 285 }, -- Pestblüte
  { id = 13467, prof = "herbalism", skill = 290 }, -- Eiskappe
  -- Bergbau
  { id = 2770, prof = "mining", skill = 1 }, -- Kupfererz
  { id = 2771, prof = "mining", skill = 65 }, -- Zinnerz
  { id = 2775, prof = "mining", skill = 75 }, -- Silbererz
  { id = 2772, prof = "mining", skill = 125 }, -- Eisenerz
  { id = 2776, prof = "mining", skill = 155 }, -- Golderz
  { id = 3858, prof = "mining", skill = 175 }, -- Mithrilerz
  { id = 7911, prof = "mining", skill = 230 }, -- Echtsilbererz
  { id = 10620, prof = "mining", skill = 245 }, -- Thoriumerz
  -- Kürschnerei
  { id = 2318, prof = "skinning", skill = 1 }, -- Leichtes Leder
  { id = 2319, prof = "skinning", skill = 100 }, -- Mittleres Leder
  { id = 4234, prof = "skinning", skill = 150 }, -- Schweres Leder
  { id = 4304, prof = "skinning", skill = 200 }, -- Robustes Leder
  { id = 8170, prof = "skinning", skill = 250 }, -- Grobes Leder
  -- Stoffe (kein Beruf)
  { id = 2589, prof = nil, skill = 0 }, -- Leinenstoff
  { id = 2592, prof = nil, skill = 0 }, -- Wollstoff
  { id = 4306, prof = nil, skill = 0 }, -- Seidenstoff
  { id = 4338, prof = nil, skill = 0 }, -- Magestoff
  { id = 14047, prof = nil, skill = 0 }, -- Runenstoff
}

-- Annahme, in Forever prüfen: die Nummern dieser Fertigkeiten (skillLineID) aus Classic-Wissen
local SKILL_IDS = { [182] = "herbalism", [186] = "mining", [393] = "skinning" }
-- Namen (Deutsch und Englisch), falls das Spiel keine Fertigkeitsnummer nennt
local NAMES = {
  ["Kräuterkunde"] = "herbalism", Herbalism = "herbalism",
  Bergbau = "mining", Mining = "mining",
  ["Kürschnerei"] = "skinning", Skinning = "skinning",
}

-- 0.17.1: dieselben Namen in den neuen Sprachen. Annahme, im Spiel prüfen: so heißen die Berufe im Spiel in dieser Sprache (die Nummer gilt zuerst)
local NAMES_MORE = {
  Herboristerie = "herbalism", Minage = "mining", ["Dépeçage"] = "skinning", -- Französisch
  ["Herboristería"] = "herbalism", ["Minería"] = "mining", Desuello = "skinning", -- Spanisch
  ["Травничество"] = "herbalism", ["Горное дело"] = "mining", ["Снятие шкур"] = "skinning", -- Russisch
  Herborismo = "herbalism", ["Mineração"] = "mining", Esfolamento = "skinning", -- Portugiesisch
}

Materials.PROFESSION_KEYS = { herbalism = "goldProfHerbalism", mining = "goldProfMining", skinning = "goldProfSkinning" }

-- Welcher Sammelberuf ist das ("herbalism", "mining", "skinning") oder nil? Eintrag wie in rec.professions: { name, rank, id }
function Materials.professionOf(entry)
  if type(entry) ~= "table" then
    return nil
  end
  if type(entry.id) == "number" and SKILL_IDS[entry.id] then
    return SKILL_IDS[entry.id]
  end
  return type(entry.name) == "string" and (NAMES[entry.name] or NAMES_MORE[entry.name]) or nil
end
