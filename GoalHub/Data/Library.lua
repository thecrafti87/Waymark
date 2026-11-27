local ADDON, ns = ...

-- Zielbibliothek (0.12.0, Teil 1): fertige Ziele und Anleitungen zum Aussuchen.
-- Eigene Daten aus Classic-Wissen. Für Forever nicht im Spiel geprüft: Nummern, Orte und Wege können abweichen.
--
-- Ein Eintrag: { key, cat, title, why, side?, classes?, minLevel?, icon?, verified = false, ordered?, steps | goal }
--   key        eindeutiger Schlüssel (Text), steht bei Anleitungen als param im gespeicherten Ziel
--   cat        Kategorie (siehe Library.categories)
--   title, why Schlüssel in Locale.lua (Name und ein Satz "wofür ist das"); Texte immer über Library.titleOf / Library.whyOf holen
--   unavailable (nur Kopien aus entriesFor) Grund-Schlüssel, warum das Ziel gerade nicht geht
--   side       "Alliance" oder "Horde": nur für diese Seite (ohne Angabe: beide)
--   classes    Liste von Klassen ("WARRIOR" ...): nur für diese Klassen (ohne Angabe: alle)
--   minLevel   ab dieser Stufe sinnvoll: filtert NICHT, die Oberfläche zeigt "ab Stufe N" (tooEarly)
--   verified   false: im Spiel nicht geprüft (Anleitungen zeigen dann den Hinweis "noch nicht geprüft")
--   ordered    wahr: nur der erste offene Schritt ist dran
--   steps      Schritte einer Anleitung (Ziel-Art "guide", siehe Goals/Guide.lua):
--              { key, check, text?, hint?, needs?, kind?, estMinutes?, name? }
--              check: { "level", n } | { "item", itemID, count? } | { "quest", questID } | { "rep", factionID, standing }
--                     | { "gold", copper } | { "manual" }
--              text/hint/name: Schlüssel in Locale.lua; needs: eine weitere Prüfung (level, rep oder item), vorher ist der Schritt gesperrt
--   notYet     wahr (Stand 26.11.2026): das Ziel gibt es in Forever noch nicht (Schlachtzüge ohne Datum). Der Eintrag steht da, trägt den Grund
--              "libNotYet", lässt sich nicht hinzufügen und fällt bei "Nur Passendes" heraus. Wenn der Inhalt öffnet: das Feld hier entfernen.
--   goal       statt steps: der Eintrag legt ein normales Ziel dieser Art an { id, param, target, mode, span }
-- Feste Einträge stehen hier; erzeugte (Stufe 60, Berufe, Ruf) liefert Library.entriesFor passend zum Charakter.

local L = ns.L
local Goals = ns.Goals

local GOLD = 10000 -- Kupfer je Gold
local MAX_STANDING = 8 -- wie in Goals/Reputation.lua: 8 ist "Ehrfürchtig"
local REVERED = 7 -- "Respektvoll": bei vielen Fraktionen die Stufe der ersten großen Belohnungen
local MAX_RANK = 300 -- wie in Goals/Profession.lua

local Library = { list = {}, byKey = {} }
ns.Library = Library

-- Reihenfolge = Ablauf von den Grundlagen bis zum Raid
Library.categories = {
  { key = "basics", title = "libCatBasics", why = "libCatBasicsWhy" },
  { key = "mounts", title = "libCatMounts", why = "libCatMountsWhy" },
  { key = "professions", title = "libCatProfessions", why = "libCatProfessionsWhy" },
  { key = "keys", title = "libCatKeys", why = "libCatKeysWhy" },
  { key = "access", title = "libCatAccess", why = "libCatAccessWhy" },
  { key = "reputation", title = "libCatReputation", why = "libCatReputationWhy" },
  { key = "pvp", title = "libCatPvp", why = "libCatPvpWhy" },
  { key = "weapons", title = "libCatWeapons", why = "libCatWeaponsWhy" },
  { key = "raid", title = "libCatRaid", why = "libCatRaidWhy" },
  { key = "social", title = "libCatSocial", why = "libCatSocialWhy" }, -- 0.17.0: ganz am Ende, damit sich die Nummern der Gruppen davor nicht verschieben
}
Library.catIndex = {}
for index, category in ipairs(Library.categories) do
  Library.catIndex[category.key] = index
end

local function add(entry)
  entry.verified = entry.verified == true
  Library.list[#Library.list + 1] = entry
  Library.byKey[entry.key] = entry
end

---------------------------------------------------------------------------
-- Feste Einträge
---------------------------------------------------------------------------

-- Stufe und Gold (0.15.0: mehr Zwischenstufen; ohne heikle Nummern, nur Gold und Stufe)
add({ key = "gold10", cat = "basics", title = "libGold10", why = "libGold10Why",
  goal = { id = "gold", target = 10 * GOLD, span = "long" } })
add({ key = "gold50", cat = "basics", title = "libGold50", why = "libGold50Why",
  goal = { id = "gold", target = 50 * GOLD, span = "long" } })
add({ key = "gold100", cat = "basics", title = "libGold100", why = "libGold100Why",
  goal = { id = "gold", target = 100 * GOLD, span = "long" } })
add({ key = "gold500", cat = "basics", title = "libGold500", why = "libGold500Why",
  goal = { id = "gold", target = 500 * GOLD, span = "long" } })
add({ key = "gold1000", cat = "basics", title = "libGold1000", why = "libGold1000Why",
  goal = { id = "gold", target = 1000 * GOLD, span = "long" } })
add({ key = "gold2000", cat = "basics", title = "libGold2000", why = "libGold2000Why",
  goal = { id = "gold", target = 2000 * GOLD, span = "long" } })
add({ key = "gold5000", cat = "basics", title = "libGold5000", why = "libGold5000Why",
  goal = { id = "gold", target = 5000 * GOLD, span = "long" } })
add({ key = "level20", cat = "basics", titleFmt = "libLevelTitle", argText = "20", why = "libLevelStepWhy",
  goal = { id = "level", target = 20, span = "long" } })
add({ key = "level30", cat = "basics", titleFmt = "libLevelTitle", argText = "30", why = "libLevelStepWhy",
  goal = { id = "level", target = 30, span = "long" } })
add({ key = "level40", cat = "basics", titleFmt = "libLevelTitle", argText = "40", why = "libLevelStepWhy",
  goal = { id = "level", target = 40, span = "long" } })
add({ key = "level50", cat = "basics", titleFmt = "libLevelTitle", argText = "50", why = "libLevelStepWhy",
  goal = { id = "level", target = 50, span = "long" } })

-- Grundlagen zum Abhaken (0.15.0)
add({ key = "basic_hearth", cat = "basics", title = "libBasicHearth", why = "libBasicHearthWhy", ordered = true, steps = {
  { key = "set", check = { "manual" }, text = "libBasicHearthSet", kind = "travel" },
} })
add({ key = "basic_flight", cat = "basics", title = "libBasicFlight", why = "libBasicFlightWhy", ordered = true, steps = {
  { key = "learn", check = { "manual" }, text = "libBasicFlightLearn", kind = "travel" },
} })
add({ key = "basic_bags", cat = "basics", title = "libBasicBags", why = "libBasicBagsWhy", ordered = true, steps = {
  { key = "get", check = { "manual" }, text = "libBasicBagsGet", kind = "buy" },
} })
add({ key = "basic_talents", cat = "basics", title = "libBasicTalents", why = "libBasicTalentsWhy", ordered = true, steps = {
  { key = "level", check = { "level", 10 }, kind = "level" },
  { key = "spend", check = { "manual" }, text = "libBasicTalentsSpend", needs = { "level", 10 }, kind = "other" },
} })
add({ key = "basic_dungeon", cat = "basics", title = "libBasicDungeon", why = "libBasicDungeonWhy", ordered = true, steps = {
  { key = "group", check = { "manual" }, text = "libBasicDungeonGroup", kind = "dungeon" },
  { key = "clear", check = { "manual" }, text = "libBasicDungeonDo", kind = "dungeon" },
} })

-- Gemeinsam spielen (0.17.0): soziale Ziele, gezählt ab dem Anlegen (Goals/Social.lua)
add({ key = "soc_guild", cat = "social", title = "libSocGuild", why = "libSocGuildWhy",
  goal = { id = "social", param = "guild", target = 1, span = "long" } })
add({ key = "soc_friends5", cat = "social", titleFmt = "libSocFriendsT", argText = "5", why = "libSocFriendsWhy",
  goal = { id = "social", param = "friends", target = 5, span = "long" } })
add({ key = "soc_friends10", cat = "social", titleFmt = "libSocFriendsT", argText = "10", why = "libSocFriendsWhy",
  goal = { id = "social", param = "friends", target = 10, span = "long" } })
add({ key = "soc_trade3", cat = "social", titleFmt = "libSocTradesT", argText = "3", why = "libSocTradesWhy",
  goal = { id = "social", param = "trades", target = 3, span = "long" } })
add({ key = "soc_trade10", cat = "social", titleFmt = "libSocTradesT", argText = "10", why = "libSocTradesWhy",
  goal = { id = "social", param = "trades", target = 10, span = "long" } })
add({ key = "soc_group3", cat = "social", title = "libSocGroup", why = "libSocGroupWhy",
  goal = { id = "social", param = "groups", target = 3, span = "long" } })
add({ key = "soc_boss5", cat = "social", title = "libSocBoss", why = "libSocBossWhy",
  goal = { id = "social", param = "bosses", target = 5, span = "long" } })
add({ key = "soc_emote10", cat = "social", title = "libSocEmote", why = "libSocEmoteWhy",
  goal = { id = "social", param = "emotes", target = 10, span = "long" } })

-- Reittiere
add({ key = "mount40", cat = "mounts", title = "libMount40", why = "libMount40Why", ordered = true, steps = {
  { key = "level", check = { "level", 40 }, kind = "level" },
  { key = "learn", check = { "manual" }, text = "libMount40Learn", needs = { "level", 40 }, kind = "buy" },
  { key = "buy", check = { "manual" }, text = "libMount40Buy", hint = "libMountClassHint", needs = { "level", 40 }, kind = "buy" },
} })
add({ key = "mount60", cat = "mounts", title = "libMount60", why = "libMount60Why", ordered = true, steps = {
  { key = "level", check = { "level", 60 }, kind = "level" },
  { key = "learn", check = { "manual" }, text = "libMount60Learn", needs = { "level", 60 }, kind = "buy" },
  { key = "buy", check = { "manual" }, text = "libMount60Buy", hint = "libMountClassHint", needs = { "level", 60 }, kind = "buy" },
} })

-- Klassen-Reittiere (0.15.0): Anleitungen, die Klassenquests sind von Hand abzuhaken
add({ key = "mount_warlock40", cat = "mounts", title = "libMountWarlock40", why = "libMountClass40Why", classes = { "WARLOCK" }, minLevel = 40, ordered = true, steps = {
  { key = "level", check = { "level", 40 }, kind = "level" },
  { key = "quest", check = { "manual" }, text = "libMountClassQuest", needs = { "level", 40 }, kind = "quest" },
  { key = "do", check = { "manual" }, text = "libMountClassDo", needs = { "level", 40 }, kind = "quest" },
  { key = "learn", check = { "manual" }, text = "libMountClassLearn", needs = { "level", 40 }, kind = "buy" },
} })
add({ key = "mount_warlock60", cat = "mounts", title = "libMountWarlock60", why = "libMountClass60Why", classes = { "WARLOCK" }, minLevel = 60, ordered = true, steps = {
  { key = "level", check = { "level", 60 }, kind = "level" },
  { key = "quest", check = { "manual" }, text = "libMountClassQuest", needs = { "level", 60 }, kind = "quest" },
  { key = "do", check = { "manual" }, text = "libMountClassDo", needs = { "level", 60 }, kind = "quest" },
  { key = "learn", check = { "manual" }, text = "libMountClassLearn", needs = { "level", 60 }, kind = "buy" },
} })
add({ key = "mount_paladin40", cat = "mounts", title = "libMountPaladin40", why = "libMountClass40Why", classes = { "PALADIN" }, minLevel = 40, ordered = true, steps = {
  { key = "level", check = { "level", 40 }, kind = "level" },
  { key = "quest", check = { "manual" }, text = "libMountClassQuest", needs = { "level", 40 }, kind = "quest" },
  { key = "do", check = { "manual" }, text = "libMountClassDo", needs = { "level", 40 }, kind = "quest" },
  { key = "learn", check = { "manual" }, text = "libMountClassLearn", needs = { "level", 40 }, kind = "buy" },
} })
add({ key = "mount_paladin60", cat = "mounts", title = "libMountPaladin60", why = "libMountClass60Why", classes = { "PALADIN" }, minLevel = 60, ordered = true, steps = {
  { key = "level", check = { "level", 60 }, kind = "level" },
  { key = "quest", check = { "manual" }, text = "libMountClassQuest", needs = { "level", 60 }, kind = "quest" },
  { key = "do", check = { "manual" }, text = "libMountClassDo", needs = { "level", 60 }, kind = "quest" },
  { key = "learn", check = { "manual" }, text = "libMountClassLearn", needs = { "level", 60 }, kind = "buy" },
} })

-- Berufe zum Abhaken (0.15.0); die Berufsziele je Beruf liefert Library.entriesFor passend zum Charakter
add({ key = "prof_pick", cat = "professions", title = "libProfPick", why = "libProfPickWhy", ordered = true, steps = {
  { key = "learn", check = { "manual" }, text = "libProfPickLearn", kind = "craft" },
} })
add({ key = "prof_firstaid", cat = "professions", title = "libProfFirstAid", why = "libProfFirstAidWhy", ordered = true, steps = {
  { key = "learn", check = { "manual" }, text = "libProfFirstAidLearn", kind = "craft" },
  { key = "use", check = { "manual" }, text = "libProfFirstAidUse", kind = "craft" },
} })
add({ key = "prof_cooking", cat = "professions", title = "libProfCooking", why = "libProfCookingWhy", ordered = true, steps = {
  { key = "learn", check = { "manual" }, text = "libProfCookingLearn", kind = "craft" },
  { key = "use", check = { "manual" }, text = "libProfCookingUse", kind = "craft" },
} })
add({ key = "prof_fishing", cat = "professions", title = "libProfFishing", why = "libProfFishingWhy", ordered = true, steps = {
  { key = "learn", check = { "manual" }, text = "libProfFishingLearn", kind = "gather" },
  { key = "use", check = { "manual" }, text = "libProfFishingUse", kind = "gather" },
} })
add({ key = "prof_ranks", cat = "professions", title = "libProfRanks", why = "libProfRanksWhy", ordered = true, steps = {
  { key = "journey", check = { "manual" }, text = "libProfRankJourney", kind = "craft" },
  { key = "expert", check = { "manual" }, text = "libProfRankExpert", kind = "craft" },
  { key = "artisan", check = { "manual" }, text = "libProfRankArtisan", kind = "craft" },
} })

-- Dungeon-Schlüssel: ein Gegenstand je Eintrag, die Nummer ist Classic-Wissen. Die Locale-Schlüssel stehen ausgeschrieben da
-- (nicht aus Bruchstücken gebaut), damit check-locale sie als benutzt erkennt.
add({ key = "key_brd", cat = "keys", title = "libKeyBrd", why = "libKeyBrdWhy", minLevel = 48, steps = {
  { key = "have", check = { "item", 11000 }, name = "libKeyBrd", hint = "libKeyBrdHint", kind = "other" } } })
add({ key = "key_scholo", cat = "keys", title = "libKeyScholo", why = "libKeyScholoWhy", minLevel = 55, steps = {
  { key = "have", check = { "item", 13704 }, name = "libKeyScholo", hint = "libKeyScholoHint", kind = "other" } } })
add({ key = "key_strat", cat = "keys", title = "libKeyStrat", why = "libKeyStratWhy", minLevel = 55, steps = {
  { key = "have", check = { "item", 12382 }, name = "libKeyStrat", hint = "libKeyStratHint", kind = "other" } } })
add({ key = "key_dm", cat = "keys", title = "libKeyDm", why = "libKeyDmWhy", minLevel = 55, steps = {
  { key = "have", check = { "item", 18249 }, name = "libKeyDm", hint = "libKeyDmHint", kind = "other" } } })
add({ key = "key_ubrs", cat = "keys", title = "libKeyUbrs", why = "libKeyUbrsWhy", minLevel = 55, steps = {
  { key = "have", check = { "item", 12344 }, name = "libKeyUbrs", hint = "libKeyUbrsHint", kind = "other" } } })
add({ key = "key_zf", cat = "keys", title = "libKeyZf", why = "libKeyZfWhy", minLevel = 42, steps = {
  { key = "have", check = { "item", 9240 }, name = "libKeyZf", hint = "libKeyZfHint", kind = "other" } } })
add({ key = "key_mara", cat = "keys", title = "libKeyMara", why = "libKeyMaraWhy", minLevel = 45, steps = {
  { key = "have", check = { "item", 17191 }, name = "libKeyMara", hint = "libKeyMaraHint", kind = "other" } } })
add({ key = "key_gnomer", cat = "keys", title = "libKeyGnomer", why = "libKeyGnomerWhy", minLevel = 28, steps = {
  { key = "have", check = { "item", 6893 }, name = "libKeyGnomer", hint = "libKeyGnomerHint", kind = "other" } } })
add({ key = "key_sm", cat = "keys", title = "libKeySm", why = "libKeySmWhy", minLevel = 32, steps = {
  { key = "have", check = { "item", 7146 }, name = "libKeySm", hint = "libKeySmHint", kind = "other" } } })

-- Raid-Zugänge: die Questreihen liegen in Goals/QuestChain.lua, der Eintrag legt dafür ein normales Ziel an
add({ key = "acc_onyxia_horde", cat = "access", title = "libAccOnyxia", why = "libAccOnyxiaWhy", side = "Horde",
  goal = { id = "questchain", param = "onyxia_horde", span = "long" } })
add({ key = "acc_onyxia_alliance", cat = "access", title = "libAccOnyxia", why = "libAccOnyxiaWhy", side = "Alliance",
  goal = { id = "questchain", param = "onyxia_alliance", span = "long" } })
add({ key = "acc_mc", notYet = true, cat = "access", title = "libAccMc", why = "libAccMcWhy",
  goal = { id = "questchain", param = "moltencore", span = "long" } })
add({ key = "acc_bwl", notYet = true, cat = "access", title = "libAccBwl", why = "libAccBwlWhy",
  goal = { id = "questchain", param = "blackwinglair", span = "long" } })
-- Annahme, im Spiel prüfen: 529 ist die Argentumdämmerung, Stufe 6 ist "Wohlwollend" (Stufen 1 bis 8)
add({ key = "acc_naxx", notYet = true, cat = "access", title = "libAccNaxx", why = "libAccNaxxWhy", steps = {
  { key = "level", check = { "level", 60 }, kind = "level" },
  { key = "rep", check = { "rep", 529, 6 }, kind = "other" },
  { key = "unlock", check = { "manual" }, text = "libAccNaxxOpen", needs = { "rep", 529, 6 }, kind = "other" },
} })

add({ key = "acc_zg", notYet = true, cat = "access", title = "libAccZg", why = "libAccZgWhy", ordered = true, steps = {
  { key = "level", check = { "level", 60 }, kind = "level" },
  { key = "group", check = { "manual" }, text = "libAccZgGroup", needs = { "level", 60 }, kind = "dungeon" },
} })

-- Besondere Waffen: ein Gegenstand je Eintrag
add({ key = "wpn_thunderfury", notYet = true, cat = "weapons", title = "libWpnThunderfury", why = "libWpnThunderfuryWhy", minLevel = 60, steps = {
  { key = "have", check = { "item", 19019 }, name = "libWpnThunderfury", hint = "libWpnThunderfuryHint", kind = "other" } } })
add({ key = "wpn_sulfuras", notYet = true, cat = "weapons", title = "libWpnSulfuras", why = "libWpnSulfurasWhy", minLevel = 60, steps = {
  { key = "have", check = { "item", 17182 }, name = "libWpnSulfuras", hint = "libWpnSulfurasHint", kind = "other" } } })
add({ key = "wpn_benediction", notYet = true, cat = "weapons", title = "libWpnBenediction", why = "libWpnBenedictionWhy", classes = { "PRIEST" }, minLevel = 60, steps = {
  { key = "have", check = { "item", 18608 }, name = "libWpnBenediction", hint = "libWpnBenedictionHint", kind = "other" } } })
add({ key = "wpn_rhokdelar", notYet = true, cat = "weapons", title = "libWpnRhokdelar", why = "libWpnRhokdelarWhy", classes = { "HUNTER" }, minLevel = 60, steps = {
  { key = "have", check = { "item", 18713 }, name = "libWpnRhokdelar", hint = "libWpnRhokdelarHint", kind = "other" } } })
add({ key = "wpn_quelserrar", cat = "weapons", title = "libWpnQuelserrar", why = "libWpnQuelserrarWhy", classes = { "WARRIOR", "PALADIN" }, minLevel = 60, steps = {
  { key = "have", check = { "item", 18348 }, name = "libWpnQuelserrar", hint = "libWpnQuelserrarHint", kind = "other" } } })

add({ key = "wpn_ashkandi", notYet = true, cat = "weapons", title = "libWpnAshkandi", why = "libWpnAshkandiWhy", minLevel = 60, steps = {
  { key = "have", check = { "item", 19364 }, name = "libWpnAshkandi", hint = "libWpnAshkandiHint", kind = "other" } } })
add({ key = "wpn_reaper", cat = "weapons", title = "libWpnReaper", why = "libWpnReaperWhy", minLevel = 60, steps = {
  { key = "have", check = { "item", 12784 }, name = "libWpnReaper", hint = "libWpnReaperHint", kind = "craft" } } })

-- Raid
add({ key = "raid_ready", cat = "raid", title = "libRaidReady", why = "libRaidReadyWhy",
  goal = { id = "raidready", span = "long" } })

-- Vorräte für den Raid (Ziel-Art Gegenstände; die Nummern sind Classic-Wissen) und Vorbereitung zum Abhaken (0.15.0)
add({ key = "raid_group", cat = "raid", title = "libRaidGroup", why = "libRaidGroupWhy", ordered = true, steps = {
  { key = "ask", check = { "manual" }, text = "libRaidGroupAsk", kind = "other" },
  { key = "plan", check = { "manual" }, text = "libRaidGroupPlan", kind = "other" },
} })
add({ key = "raid_resist", cat = "raid", title = "libRaidResist", why = "libRaidResistWhy", ordered = true, steps = {
  { key = "find", check = { "manual" }, text = "libRaidResistFind", kind = "other" },
  { key = "get", check = { "manual" }, text = "libRaidResistGet", kind = "buy" },
} })
-- Raid-Vorrat (0.16.1): legt ein Ziel "supply" mit den Vorschlägen des Ereignisses für diese Rolle an (Goals/Supply.lua); danach lässt es sich im Fenster Raid-Vorrat ändern
add({ key = "supply_onyxia_tank", cat = "raid", titleFmt = "libSupplyTank", argKey = "calOnyxia", why = "libSupplyWhy", goal = { id = "supply", event = "onyxia", role = "tank" } })
add({ key = "supply_onyxia_healer", cat = "raid", titleFmt = "libSupplyHealer", argKey = "calOnyxia", why = "libSupplyWhy", goal = { id = "supply", event = "onyxia", role = "healer" } })
add({ key = "supply_onyxia_dps", cat = "raid", titleFmt = "libSupplyDps", argKey = "calOnyxia", why = "libSupplyWhy", goal = { id = "supply", event = "onyxia", role = "dps" } })
add({ key = "stock_titans", cat = "raid", titleFmt = "libStockTitle", argKey = "libStockTitans", why = "libStockWhy",
  goal = { id = "items", param = 13510, target = 3, span = "long" } })
add({ key = "stock_wisdom", cat = "raid", titleFmt = "libStockTitle", argKey = "libStockWisdom", why = "libStockWhy",
  goal = { id = "items", param = 13511, target = 3, span = "long" } })
add({ key = "stock_power", cat = "raid", titleFmt = "libStockTitle", argKey = "libStockPower", why = "libStockWhy",
  goal = { id = "items", param = 13512, target = 3, span = "long" } })
add({ key = "stock_mongoose", cat = "raid", titleFmt = "libStockTitle", argKey = "libStockMongoose", why = "libStockWhy",
  goal = { id = "items", param = 13452, target = 10, span = "long" } })
add({ key = "stock_heal", cat = "raid", titleFmt = "libStockTitle", argKey = "libStockHeal", why = "libStockWhy",
  goal = { id = "items", param = 13446, target = 20, span = "long" } })
add({ key = "stock_mana", cat = "raid", titleFmt = "libStockTitle", argKey = "libStockMana", why = "libStockWhy",
  goal = { id = "items", param = 13444, target = 20, span = "long" } })
add({ key = "stock_fire", cat = "raid", titleFmt = "libStockTitle", argKey = "libStockFire", why = "libStockWhy",
  goal = { id = "items", param = 13457, target = 10, span = "long" } })
add({ key = "stock_nature", cat = "raid", titleFmt = "libStockTitle", argKey = "libStockNature", why = "libStockWhy",
  goal = { id = "items", param = 13458, target = 10, span = "long" } })
add({ key = "stock_action", cat = "raid", titleFmt = "libStockTitle", argKey = "libStockAction", why = "libStockWhy",
  goal = { id = "items", param = 5634, target = 10, span = "long" } })
add({ key = "stock_sapper", cat = "raid", titleFmt = "libStockTitle", argKey = "libStockSapper", why = "libStockWhy",
  goal = { id = "items", param = 10646, target = 10, span = "long" } })

-- PvP (Ehre zählt nur heute: die Ziel-Art "honor" kann nur "heute")
add({ key = "pvp_wins3", cat = "pvp", title = "libPvpWins3", why = "libPvpWins3Why",
  goal = { id = "honor", target = 3, span = "today" } })
add({ key = "pvp_wins5", cat = "pvp", title = "libPvpWins5", why = "libPvpWins3Why",
  goal = { id = "honor", target = 5, span = "today" } })
add({ key = "pvp_wins10", cat = "pvp", title = "libPvpWins10", why = "libPvpWins3Why",
  goal = { id = "honor", target = 10, span = "today" } })
add({ key = "pvp_first", cat = "pvp", title = "libPvpFirst", why = "libPvpFirstWhy", ordered = true, steps = {
  { key = "queue", check = { "manual" }, text = "libPvpFirstQueue", kind = "other" },
  { key = "play", check = { "manual" }, text = "libPvpFirstPlay", kind = "other" },
} })

---------------------------------------------------------------------------
-- Texte
---------------------------------------------------------------------------

-- Der Name eines Eintrags in der gewählten Sprache. Erzeugte Einträge haben titleFmt (Muster) und argKey (Schlüssel) oder argText (Text).
function Library.titleOf(entry)
  if entry.titleFmt then
    local arg = entry.argKey and L[entry.argKey] or entry.argText or ""
    return string.format(L[entry.titleFmt], arg)
  end
  return L[entry.title]
end

-- Der Satz "wofür ist das" eines Eintrags in der gewählten Sprache
function Library.whyOf(entry)
  return L[entry.why]
end

---------------------------------------------------------------------------
-- Passende Einträge
---------------------------------------------------------------------------

local function sideOf(rec)
  local side = type(rec) == "table" and rec.faction or nil
  if side == "Alliance" or side == "Horde" then
    return side
  end
  return nil
end

-- Passt der Eintrag zu Seite und Klasse des Charakters? Ist etwas davon unbekannt, wird danach nicht gefiltert.
local function fits(entry, rec)
  local side = sideOf(rec)
  if entry.side and side and entry.side ~= side then
    return false
  end
  local class = type(rec) == "table" and type(rec.class) == "string" and rec.class or nil
  if entry.classes and class then
    local found = false
    for _, name in ipairs(entry.classes) do
      if name == class then
        found = true
      end
    end
    if not found then
      return false
    end
  end
  return true
end
Library.fits = fits

local function standingOf(rec, factionID)
  for _, faction in ipairs(type(rec.reputations) == "table" and rec.reputations or {}) do
    if type(faction) == "table" and faction.factionID == factionID and type(faction.standing) == "number" then
      return faction.standing
    end
  end
  return nil
end

-- Die erzeugten Einträge für den aktuellen Charakter (Stufe 60, Berufe, Ruf), je Kategorie in einer Liste
local function generated(rec)
  local out = { basics = {}, professions = {}, reputation = {}, pvp = {} }
  if type(rec) ~= "table" then
    return out
  end
  if type(rec.level) == "number" and rec.level < 60 then
    out.basics[#out.basics + 1] = { key = "level60", cat = "basics", title = "libLevel60", why = "libLevel60Why", verified = false,
      goal = { id = "level", target = 60, span = "long" } }
  end
  for _, profession in ipairs(type(rec.professions) == "table" and rec.professions or {}) do
    if type(profession) == "table" and type(profession.name) == "string" and type(profession.rank) == "number" and profession.rank < MAX_RANK then
      local base = tostring(profession.id or profession.name)
      -- 0.15.0: Zwischenziele auf dem Weg: erst 150, dann 225, dann 300 (nur die, die noch vor dir liegen)
      if profession.rank < 150 then
        out.professions[#out.professions + 1] = {
          key = "prof150_" .. base, cat = "professions", titleFmt = "libProf150Title", argText = profession.name, why = "libProfStepWhy",
          verified = false, goal = { id = "profession", param = profession.name, target = 150, span = "long" },
        }
      end
      if profession.rank < 225 then
        out.professions[#out.professions + 1] = {
          key = "prof225_" .. base, cat = "professions", titleFmt = "libProf225Title", argText = profession.name, why = "libProfStepWhy",
          verified = false, goal = { id = "profession", param = profession.name, target = 225, span = "long" },
        }
      end
      out.professions[#out.professions + 1] = {
        key = "prof_" .. base, cat = "professions", titleFmt = "libProfTitle",
        argText = profession.name, why = "libProfWhy", verified = false,
        goal = { id = "profession", param = profession.name, target = MAX_RANK, span = "long" },
      }
    end
  end
  local side = sideOf(rec)
  for _, faction in ipairs(ns.Factions and ns.Factions.list or {}) do
    -- noLibrary: bei dieser Fraktion ist "Ehrfürchtig" kein sinnvolles Ziel (der Weg ist im Assistenten von Hand wählbar)
    if not faction.noLibrary and not faction.notYet and (faction.side == nil or side == nil or faction.side == side) then
      local standing = standingOf(rec, faction.id)
      if standing == nil or standing < MAX_STANDING then
        local isPvp = faction.group == "pvp"
        local bucket = isPvp and out.pvp or out.reputation
        -- 0.15.0: Belohnungsstufe "Respektvoll" (7) als Zwischenziel, außer bei den Schlachtfeld-Fraktionen
        if not isPvp and (standing == nil or standing < REVERED) then
          bucket[#bucket + 1] = {
            key = "rep7_" .. faction.id, cat = "reputation", titleFmt = "libRepTierTitle", argKey = faction.name,
            why = "libRepTierWhy", verified = false,
            goal = { id = "reputation", param = faction.id, target = REVERED, mode = "standing", span = "long" },
          }
        end
        bucket[#bucket + 1] = {
          key = "rep_" .. faction.id, cat = isPvp and "pvp" or "reputation", titleFmt = "libRepTitle", argKey = faction.name,
          why = isPvp and "libRepPvpWhy" or "libRepWhy", verified = false,
          goal = { id = "reputation", param = faction.id, target = MAX_STANDING, mode = "standing", span = "long" },
        }
      end
    end
  end
  return out
end

-- Geht das Ziel zu diesem Eintrag gerade nicht? Liefert den Grund-Schlüssel (Locale) oder nil. Prüft vorab, was Library.add später prüft
-- (Goals.offer, bei Ruf auch ob der Ruf gelesen wurde), damit die Oberfläche nie etwas anbietet, das dann einen Fehler gibt.
-- Ein Duplikat zählt hier nicht: das zeigt der Stand "added". Im Kampf wird nichts geprüft.
local function unavailableReason(entry, ctx)
  if entry.notYet then
    return "libNotYet"
  end
  if ns.inCombat() then
    return nil
  end
  local rec = ctx.me
  if type(rec) ~= "table" or not ctx.myKey then
    return "reasonGoalNoData"
  end
  local id, span = "guide", "long"
  if entry.goal then
    id, span = entry.goal.id, entry.goal.span or "long"
  end
  local ok, reason = Goals.offer(id, span, ctx)
  if not ok then
    return reason or "goalErrKind"
  end
  if id == "reputation" then
    local present = false
    for _, faction in ipairs(type(rec.reputations) == "table" and rec.reputations or {}) do
      if type(faction) == "table" and faction.factionID == entry.goal.param then
        present = true
      end
    end
    if not present then
      -- Eine noch nicht getroffene Fraktion geht nur, wenn das Lesen des Rufs für diesen Charakter geklappt hat (wie in Goals/Reputation.lua)
      local read = type(rec.seen) == "table" and rec.seen.reputations ~= nil and type(rec.reputations) == "table" and #rec.reputations > 0
      if not read then
        return "reasonGoalNoRep"
      end
    end
  end
  return nil
end

-- Ein Stufen-Ziel, das der Charakter schon erreicht hat (0.15.0): es wird nicht mehr angeboten, es gäbe nichts zu tun
local function reached(entry, rec)
  local goal = entry.goal
  return goal ~= nil and goal.id == "level" and type(rec) == "table" and type(rec.level) == "number" and rec.level >= goal.target
end

-- Alle Einträge, die zum aktuellen Charakter passen: feste und erzeugte, nach Kategorie geordnet (erst die festen, dann die erzeugten).
-- Seite und Klasse filtern; minLevel filtert nicht, sondern setzt tooEarly = true (der Charakter hat die Stufe noch nicht).
-- Geht das Ziel gerade nicht, trägt der Eintrag unavailable = Grund-Schlüssel (Library.add würde es ablehnen).
-- Die Einträge sind Kopien der festen Einträge, ihre Felder darf die Oberfläche lesen, nicht ändern.
function Library.entriesFor(ctx)
  ctx = ctx or Goals.buildContext()
  local rec = ctx.me
  local extra = generated(rec)
  local out = {}
  for _, category in ipairs(Library.categories) do
    local picked = {}
    for _, entry in ipairs(Library.list) do
      if entry.cat == category.key and fits(entry, rec) and not reached(entry, rec) then
        picked[#picked + 1] = entry
      end
    end
    for _, entry in ipairs(extra[category.key] or {}) do
      picked[#picked + 1] = entry
    end
    for _, entry in ipairs(picked) do
      local copy = {}
      for field, value in pairs(entry) do
        copy[field] = value
      end
      if entry.minLevel and type(rec) == "table" and type(rec.level) == "number" and rec.level < entry.minLevel then
        copy.tooEarly = true
      end
      copy.unavailable = unavailableReason(entry, ctx)
      out[#out + 1] = copy
    end
  end
  return out
end

-- Ein Eintrag zu diesem Schlüssel (fest oder erzeugt), oder nil
local function findEntry(key, ctx)
  if type(key) ~= "string" then
    return nil
  end
  if Library.byKey[key] then
    return Library.byKey[key]
  end
  local rec = ctx and ctx.me
  for _, list in pairs(generated(rec)) do
    for _, entry in ipairs(list) do
      if entry.key == key then
        return entry
      end
    end
  end
  return nil
end

-- Der Name des Eintrags in der gewählten Sprache (fest oder erzeugt), oder nil, wenn es ihn nicht gibt (0.15.0, für die Vorschau beim Teilen)
function Library.titleForKey(key, ctx)
  local entry = findEntry(key, ctx)
  return entry and Library.titleOf(entry) or nil
end

-- Das Ziel, das der Eintrag anlegt: { id, span, param, target, mode } (ohne Charakter)
local function wantedGoal(entry)
  if entry.steps then
    return { id = "guide", span = "long", param = entry.key }
  end
  local goal = entry.goal
  local param, lib = goal.param, nil
  if goal.id == "supply" then
    param = Library.titleOf(entry) -- der Name des Vorrats ist der Titel des Eintrags (in der Sprache von jetzt)
    lib = entry.key -- erkannt wird er am Schlüssel, nicht am Namen (nach einem Sprachwechsel entsteht so kein Doppel)
  end
  return { id = goal.id, span = goal.span or "long", param = param, target = goal.target, mode = goal.mode, event = goal.event, role = goal.role, lib = lib }
end

---------------------------------------------------------------------------
-- Anlegen, Stand, Vorschau
---------------------------------------------------------------------------

-- Legt das Ziel zu einem Eintrag für den aktuellen Charakter an. Liefert das Ziel oder nil und einen Fehler-Schlüssel
-- (goalErrDuplicate, wenn es das schon gibt; goalErrParam bei unbekanntem Eintrag oder falscher Seite/Klasse).
function Library.add(key, ctx, dryRun)
  ctx = ctx or Goals.buildContext()
  local entry = findEntry(key, ctx)
  if not entry or not fits(entry, ctx.me) then
    return nil, "goalErrParam"
  end
  if entry.notYet then
    return nil, "libNotYet"
  end
  local fields = wantedGoal(entry)
  fields.char = ctx.myKey
  fields.dryRun = dryRun == true or nil -- 0.15.0: nur prüfen, nichts anlegen (Vorschau beim Einlesen geteilter Ziele)
  return Goals.create(fields)
end

-- Der Schlüssel des Eintrags, der genau dieses Ziel anlegt, oder nil (0.15.0, fürs Teilen: ein Bibliotheks-Ziel geht über seinen kurzen
-- Schlüssel). Kontoweite Ziele (char "*") und Ziele eines anderen Charakters gehören nicht dazu.
function Library.keyForGoal(goal, ctx)
  if type(goal) ~= "table" or goal.char == "*" or ns.inCombat() then
    return nil
  end
  ctx = ctx or Goals.buildContext()
  local function matches(entry)
    local want = wantedGoal(entry)
    if want.id ~= goal.id or want.span ~= goal.span or want.param ~= goal.param then
      return false
    end
    if want.target ~= nil and want.target ~= goal.target then
      return false
    end
    return want.mode == nil or want.mode == goal.mode
  end
  for _, entry in ipairs(Library.list) do
    if matches(entry) then
      return entry.key
    end
  end
  for _, list in pairs(generated(ctx.me)) do
    for _, entry in ipairs(list) do
      -- Berufsziele gehen über die Berufsnummer (siehe Share.lua), nicht über einen Schlüssel: der hängt am Rang dieses Charakters
      if entry.goal.id ~= "profession" and matches(entry) then
        return entry.key
      end
    end
  end
  return nil
end

-- Wie steht es um diesen Eintrag für den aktuellen Charakter? "open" (noch kein Ziel), "added" (es gibt ein Ziel dafür) oder
-- "done" (das Ziel ist erreicht). Für einen unbekannten Eintrag nil.
function Library.state(key, ctx)
  ctx = ctx or Goals.buildContext()
  local entry = findEntry(key, ctx)
  if not entry then
    return nil
  end
  local want = wantedGoal(entry)
  local today = ns.dayKey()
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == want.id and goal.char == ctx.myKey and (goal.param == want.param or (want.lib ~= nil and goal.lib == want.lib))
      and goal.span == want.span and (want.target == nil or goal.target == want.target)
      and (goal.span ~= "today" or goal.day == today) then
      local done = goal.doneAt ~= nil
      for _, shown in ipairs(Goals.list()) do
        if shown.goal == goal then
          done = shown.result.done == true
        end
      end
      return done and "done" or "added"
    end
  end
  return "open"
end

-- Was der Eintrag bedeutet, ohne ein Ziel anzulegen (für die Vorschau in der Oberfläche):
-- { key, cat, kind = "steps" | "goal", title, why, minLevel, tooEarly, verified, ordered,
--   steps = { { key, title, hint, detail, done, blocked, manual, later } } und done, total   (bei Anleitungen)
--   explain, measure                                                                        (bei Zielen: was die Art misst)
-- Liest den Bestand des aktuellen Charakters; im Kampf liefert die Funktion nil und "goalErrCombat".
function Library.preview(key, ctx)
  if ns.inCombat() then
    return nil, "goalErrCombat"
  end
  ctx = ctx or Goals.buildContext()
  local entry = findEntry(key, ctx)
  if not entry then
    return nil, "goalErrParam"
  end
  local rec = ctx.me
  local out = {
    key = entry.key, cat = entry.cat, title = Library.titleOf(entry), why = Library.whyOf(entry), minLevel = entry.minLevel,
    verified = entry.verified == true, ordered = entry.ordered == true,
    tooEarly = (entry.minLevel and type(rec) == "table" and type(rec.level) == "number" and rec.level < entry.minLevel) or nil,
  }
  if entry.steps then
    out.kind = "steps"
    out.steps, out.done, out.total = Goals.guideSteps(entry, rec, nil)
  else
    out.kind = "goal"
    local def = Goals.defs[entry.goal.id]
    if def then
      out.measure = L[def.titleKey]
      out.explain = L[def.explainKey]
    end
  end
  return out
end
