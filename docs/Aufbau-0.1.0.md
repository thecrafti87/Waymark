# Waymark 0.1.0 – Aufbau und Bauauftrag

Dieses Dokument ist der verbindliche Auftrag für Fassung 0.1.0. Wer baut oder prüft, hält sich daran. Abweichungen nur mit Begründung im Abschlussbericht.

## 1. Was 0.1.0 kann

Ein Addon für World of Warcraft: Forever, das außerhalb des Kampfes den Besitz aller eigenen Charaktere merkt („Bestand“) und daraus „Schätze“ macht: Dinge, die der Spieler schon besitzt und nicht nutzt. Dazu eine Diagnose, die festhält, welche Schnittstellen des Spiels es wirklich gibt.

Fenster mit zwei Reitern: **Schätze** und **Bestand**. Die späteren Reiter „Heute“ und „Stand“ gibt es in 0.1.0 noch nicht und sie werden auch nicht als leere Hülle gezeigt.

## 2. Rahmen

- **Spiel:** WoW Forever, Client 1.60.1, `## Interface: 16001`. Lua 5.1. Die Schnittstelle ist modern wie Retail (`C_Container`, `C_Item`, `C_QuestLog` …), alte Globale wie `GetContainerItemInfo` oder `GetItemInfo` fehlen vermutlich. Niemand hat das für die hier genutzten Funktionen im Spiel geprüft.
- **Deshalb gilt überall:** „neu zuerst, sonst alt“ in `Compat.lua`, und jeder Lesevorgang läuft geschützt (`pcall`/`xpcall`). Fehlt eine Funktion, fällt nur dieser Teil aus und der Spieler sieht einen verständlichen Hinweis. Kein Lua-Fehler darf nach außen dringen.
- **Kampf:** Im Kampf sind viele Werte „geheim“ und dürfen nicht ausgewertet werden. Waymark liest im Kampf nichts: `InCombatLockdown()` prüfen, bei `PLAYER_REGEN_DISABLED` das Fenster schließen und anstehende Lesevorgänge bis `PLAYER_REGEN_ENABLED` aufschieben.
- **Lizenz:** „Alle Rechte vorbehalten“. Kein Code und keine Daten aus anderen Addons übernehmen, auch nicht aus dem Gedächtnis nachgebaut in erkennbarer Form. Keine fremden Bibliotheken im Addon (kein Ace3, kein LibStub). Alles selbst schreiben.
- **Fremde Addons** (RestedXP = `RXPGuides`, Questie, Auctionator) nur zur Laufzeit lesen, wenn sie geladen sind, immer in `pcall`. Ohne sie muss alles laufen.
- **Sprache:** Deutsch ist Quellsprache, Englisch vollständig dazu. Jeder sichtbare Text kommt aus `Locale.lua`. Client `deDE` → Deutsch, sonst Englisch; in den Einstellungen umstellbar („Automatisch / Deutsch / English“).
- **Selbsterklärend:** Jede Funktion hat einen Namen in Alltagssprache und einen Satz „wofür ist das“ an Ort und Stelle. Leere Zustände nennen den nächsten Schritt.
- **Nur Lua-5.1-Sprachumfang:** kein `goto`, kein `//`, keine Bit-Operatoren (`&`, `|`, `<<`, `~`), kein `table.unpack`/`table.pack`, keine Ganzzahl-Unterscheidung. `unpack`, `select`, `string.format` sind erlaubt.

## 3. Ordner

```
Waymark/                 das Addon, genau so kommt es in Interface/AddOns
  Waymark.toc
  Core.lua
  Compat.lua
  Locale.lua
  Diagnose.lua
  Snapshot.lua
  Treasures/Engine.lua
  Treasures/GearUpgrade.lua
  Treasures/QuestStarter.lua
  Treasures/Recipes.lua
  Treasures/Materials.lua
  Treasures/Valuables.lua
  Hub.lua
  LICENSE.txt            Kopie der Datei aus dem Repo-Stamm
tools/                   nur Entwicklung, kommt nie ins Paket
  wow-mock.lua           nachgebaute Spiel-Schnittstelle für den Probelauf
  smoke.mjs              Probelauf
  check-lua51.mjs        Sprachumfang-Prüfung
  check-locale.mjs       Übersetzungs-Prüfung
  package.mjs            baut dist/Waymark und dist/Waymark-<Version>.zip
  install.ps1            kopiert das Addon am Windows-PC ins Spiel
package.json
docs/Aufbau-0.1.0.md     dieses Dokument
```

`.toc`: `## Interface: 16001`, `## Title: Waymark`, `## Notes` und `## Notes-deDE`, `## Version: 0.1.0`, `## Author: BeZi-Film`, `## X-License: All Rights Reserved`, `## SavedVariables: WaymarkDB`, `## OptionalDeps: RXPGuides, Questie, Auctionator`, danach die Dateien in der Reihenfolge oben (Compat und Locale vor Core ist erlaubt, wenn es der Aufbau verlangt; Reihenfolge im Abschlussbericht nennen).

Alle Dateien beginnen mit `local ADDON, ns = ...`. Es gibt genau eine Globale für das Addon: `Waymark` (zeigt auf `ns`, für Diagnose und Probelauf), dazu die gespeicherten Daten `WaymarkDB` und die Slash-Globale.

## 4. Gespeicherte Daten

```lua
WaymarkDB = {
  schema = 1,
  settings = { language = "auto", minValue = 10000, minimap = { angle = 200, hide = false } },
  chars = {
    ["Name-Realm"] = {
      name, realm, class = "HUNTER", level, faction, money,
      seen = { equipped = <Zeit>, bags = <Zeit>, bank = <Zeit oder nil>, mail = <Zeit oder nil>, professions = <Zeit>, reputations = <Zeit> },
      equipped = { [slot] = { id, link } },
      bags  = { { id, link, count, bag, slot, bound, startsQuest = <questID oder nil> }, ... },
      bank  = { ... gleicher Aufbau ... },
      mail  = { { id, link, count, mailIndex } , ... },
      professions = { { name, rank, maxRank } , ... },
      reputations = { { name, factionID, standing } , ... },
      recipesSeen = { [Berufsname] = { { name, difficulty, reagents = { { id, count } , ... } }, ... } },
    },
  },
  ignored = { ["regelId:itemID"] = true },
  diagnose = { time, build, interface, lines = { { id, status, detail } , ... } },
}
```

Zeit ist `time()`. Beim Laden fehlende Felder ergänzen, nie vorhandene Daten verwerfen. Bei unbekanntem `schema` größer als 1 nichts überschreiben und einen Hinweis zeigen.

## 5. Dateien im Einzelnen

### Compat.lua

Eine Tabelle `ns.Compat` mit Funktionen, die immer dasselbe Format liefern, egal welche Schnittstelle es gibt. Jede prüft zuerst die moderne Fassung, dann die alte, und liefert `nil` (oder leere Tabelle), wenn beides fehlt. Mindestens:

| Funktion | modern | alt |
|---|---|---|
| `numSlots(bag)` | `C_Container.GetContainerNumSlots` | `GetContainerNumSlots` |
| `itemInfo(bag, slot)` → `{ id, link, count, quality, bound }` | `C_Container.GetContainerItemInfo` liefert Tabelle (`itemID`, `hyperlink`, `stackCount`, `quality`, `isBound`) | `GetContainerItemInfo` liefert Einzelwerte: Textur, Anzahl, gesperrt, Qualität, lesbar, plünderbar, Link, gefiltert, ohneWert, itemID, gebunden |
| `questInfo(bag, slot)` → `{ isQuestItem, questID, isActive }` | `C_Container.GetContainerItemQuestInfo` liefert Tabelle | `GetContainerItemQuestInfo` liefert Einzelwerte |
| `itemDetails(linkOderID)` → `{ name, link, quality, itemLevel, minLevel, equipLoc, sellPrice, classID, subclassID, bindType }` | `C_Item.GetItemInfo` (Einzelwerte in der bekannten Reihenfolge: name, link, quality, itemLevel, minLevel, type, subType, stackCount, equipLoc, texture, sellPrice, classID, subclassID, bindType) | `GetItemInfo` |
| `itemStats(link)` → Tabelle `ITEM_MOD_…` → Zahl | `C_Item.GetItemStats` | `GetItemStats` |
| `itemIcon(id)` | `C_Item.GetItemIconByID` | `GetItemIcon` |
| `isAddOnLoaded(name)` | `C_AddOns.IsAddOnLoaded` | `IsAddOnLoaded` |
| `setItemSearch(text)` | `C_Container.SetItemSearch` | `SetItemSearch` |
| `bankBags()` → Liste der Bank-Behälter | wenn `Enum.BagIndex.CharacterBankTab_1` existiert: alle `CharacterBankTab_N`; sonst `-1` und `5 … 4 + (NUM_BANKBAGSLOTS oder 6)` | |
| `professions()` → Liste `{ name, rank, maxRank }` | Reihenfolge: `C_SkillInfo.GetNumSkillLines`/`GetSkillLineInfo` (Rückgabe kann Tabelle oder Einzelwerte sein, beides abfangen; Kopfzeilen überspringen), sonst `GetProfessions` + `GetProfessionInfo`, sonst `GetNumSkillLines`/`GetSkillLineInfo` | |
| `reputations()` → Liste `{ name, factionID, standing }` | `C_Reputation.GetNumFactions` + `GetFactionDataByIndex` (Tabelle: `name`, `factionID`, `reaction`, `isHeader`) | `GetNumFactions` + `GetFactionInfo` |
| `tooltipLines(bag, slot)` → Liste von Textzeilen | `C_TooltipInfo.GetBagItem` (`lines[i].leftText`) | verstecktes eigenes Tooltip mit `SetBagItem` auslesen |

Dazu `ns.Compat.has(pfad)` (z. B. `"C_Container.GetContainerNumSlots"`), das gefahrlos prüft, ob es eine Funktion gibt. `itemDetails` kann `nil` liefern, wenn das Spiel den Gegenstand noch nicht geladen hat: dann merkt sich der Aufrufer das und Core stößt nach `GET_ITEM_INFO_RECEIVED` (entprellt, höchstens einmal je Sekunde) eine neue Auswertung an.

### Locale.lua

`ns.L` mit allen Texten. Aufbau: zwei Tabellen `de` und `en` mit denselben Schlüsseln, `ns.L` liefert per `__index` die aktive Sprache, bei fehlendem Schlüssel den Schlüssel selbst in eckigen Klammern (damit Lücken auffallen). `ns.setLanguage("auto"|"de"|"en")`. Platzhalter mit `string.format`.

### Core.lua

- Start bei `ADDON_LOADED` für Waymark: Daten anlegen, Sprache setzen, Slash anmelden.
- Slash: `/waymark` öffnet das Fenster. `/waymark diagnose`, `/waymark hilfe` (bzw. `help`). `/wm` nur anmelden, wenn es noch niemand belegt (vor dem Anmelden prüfen, ob `hash_SlashCmdList["/WM"]` oder eine `SLASH_…`-Globale mit dem Wert `/wm` existiert; im Zweifel nicht anmelden).
- `ns.inCombat()`, `ns.afterCombat(fn)` (führt sofort aus oder nach Kampfende).
- `ns.charKey()` → `"Name-Realm"`.
- `ns.safe(label, fn, ...)`: `xpcall` mit Fehlerspeicher `ns.lastErrors[label]`, liefert Erfolg und Ergebnis. Alle Ereignis-Behandler und Regeln laufen darüber.
- Eine Zeile im Chat beim ersten Start: Name, Version, „/waymark öffnet das Fenster“.

### Diagnose.lua

`ns.Diagnose.run()` prüft eine Liste von Punkten und liefert je Punkt `status` = `"open"`, `"missing"` oder `"secret"` und einen kurzen `detail`-Text. Punkte mindestens: jede in Compat genutzte Funktion (modern und alt getrennt), Bank-Behälter mit Platzzahl (nur wenn Bank offen, sonst „Bank ist zu“), Post (`GetInboxNumItems`), `GetSavedInstanceInfo`, `C_RaidLocks`, `ToggleLegacySystemUI`, alle Globale-Namen, die mit `C_Legacy` oder `C_Camp` beginnen (nur Namen der Namensräume und ihrer Funktionen auflisten), `C_Secrets`, `WOW_PROJECT_ID`, `GetBuildInfo()`. Für jedes der drei fremden Addons: geladen ja/nein und, wenn ja, ob die erwartete Globale existiert (`RXPGuides`, `RXPCData`, `QuestieLoader`, `Auctionator.API.v1.GetAuctionPriceByItemID`), bei Tabellen nur die Namen der obersten Schlüssel (höchstens 40), keine Inhalte.

„secret“: Wenn es `issecretvalue` gibt, einen gelesenen Wert damit prüfen. Nie mit einem möglicherweise geheimen Wert rechnen oder vergleichen.

Ergebnis nach `WaymarkDB.diagnose` schreiben und im Chat eine Zusammenfassung zeigen („12 offen, 3 fehlen. Details stehen nach /reload in der Datei WaymarkDB.“). Im Kampf: nicht ausführen, Hinweis zeigen.

### Snapshot.lua

Hält den Bestand des aktuellen Charakters aktuell. Abschnitte einzeln und geschützt lesen: Grunddaten, Ausrüstung (Plätze 1–19 über `GetInventoryItemLink`/`GetInventoryItemID`), Taschen (0 bis `NUM_BAG_SLOTS` oder 4), Bank (nur während sie offen ist), Post (nur am offenen Briefkasten: `GetInboxNumItems`, `GetInboxHeaderInfo`, `GetInboxItem`, `GetInboxItemLink`, bis `ATTACHMENTS_MAX_RECEIVE` oder 16 Anhänge), Berufe, Ruf.

Ereignisse: `PLAYER_ENTERING_WORLD`, `BAG_UPDATE_DELAYED`, `PLAYER_EQUIPMENT_CHANGED`, `PLAYER_MONEY`, `PLAYER_LEVEL_UP`, `BANKFRAME_OPENED`, `PLAYERBANKSLOTS_CHANGED`, `BANKFRAME_CLOSED`, `MAIL_INBOX_UPDATE`, `MAIL_SHOW`, `MAIL_CLOSED`, `SKILL_LINES_CHANGED`, `UPDATE_FACTION`, `TRADE_SKILL_SHOW`, `TRADE_SKILL_LIST_UPDATE`. Ereignisse, die es in Forever vielleicht nicht gibt, mit `pcall(frame.RegisterEvent, frame, name)` anmelden. Häufige Ereignisse entprellen (0,5 s über `C_Timer.After`, sonst über `OnUpdate`). Im Kampf nur vormerken.

`recipesSeen`: Wenn der Spieler ein Berufsfenster öffnet, die Rezepte merken, die noch Fertigkeit bringen, samt Zutaten. Zwei Wege, geschützt: modern `C_TradeSkillUI.GetAllRecipeIDs`, `C_TradeSkillUI.GetRecipeInfo` (`learned`, `relativeDifficulty`, `name`), `C_TradeSkillUI.GetRecipeSchematic(recipeID, false)` (`reagentSlotSchematics[i].reagents[1].itemID`, `quantityRequired`); alt `GetNumTradeSkills`, `GetTradeSkillInfo(i)` (Name, Art: „optimal“/„medium“/„easy“/„trivial“/„header“), `GetTradeSkillNumReagents(i)`, `GetTradeSkillReagentInfo(i, j)`, `GetTradeSkillReagentItemLink(i, j)`. Schwierigkeit einheitlich als `"orange"`, `"yellow"`, `"green"`, `"gray"` speichern. Geht keiner der Wege, bleibt `recipesSeen` leer und die Regel „Material“ erklärt, was fehlt.

Jeder Abschnitt setzt `seen.<abschnitt>`. Nach jeder Änderung `ns.Treasures.invalidate()`.

### Treasures/Engine.lua

- `ns.Treasures.register(rule)` mit `rule = { id, order, titleKey, explainKey, run = function(ctx) → Liste von Funden }`.
- `ctx` enthält: `me` (Bestand des aktuellen Charakters), `chars` (alle), `settings`, Hilfen `ctx.eachItem(char, fn)` über Taschen, Bank und Post mit Ortsangabe.
- Fund: `{ rule, itemID, link, icon, title, reason, where = { char, container = "bags"|"bank"|"mail", bag, slot }, score = 0…100, canShow = <true nur bei aktuellem Charakter und Taschen> }`.
- `ns.Treasures.find()` führt alle Regeln geschützt aus, filtert Ausgeblendete (`WaymarkDB.ignored`), sortiert nach `score` absteigend und liefert zusätzlich je Regel einen Zustand: `ok`, `empty` oder `unavailable` mit Grund-Schlüssel (für die Hinweise im Fenster). Ergebnis zwischenspeichern bis `invalidate()`.

### Die fünf Regeln

1. **GearUpgrade** – bessere Ausrüstung, die schon in Tasche oder Bank des aktuellen Charakters liegt. Nur tragbar: passende Rüstungs- und Waffenart für die Klasse (eigene Tabelle, aus Classic angenommen und so im Code kommentiert), `minLevel` ≤ Stufe. Bewertung: für Jäger eine eigene, einfache Gewichtung (Beweglichkeit 1,0; Angriffskraft und Distanzangriffskraft 0,45; Ausdauer 0,4; Intelligenz 0,15; Stärke 0,1; kritische Trefferwertung und Trefferwertung je 0,6; bei Waffen zusätzlich der Schaden pro Sekunde), für alle anderen Klassen die Gegenstandsstufe als grobe Schätzung. Vergleich mit dem angelegten Gegenstand am selben Platz; bei Doppelplätzen (Ringe, Schmuck, Einhandwaffen) mit dem schwächeren. Der Grund-Satz sagt ehrlich, welche Art Bewertung es war („einfache Bewertung für Jäger“ oder „grobe Schätzung nach Gegenstandsstufe“). Zusätzlich für andere eigene Charaktere: ungebundene Gegenstände, die ein anderer eigener Charakter tragen kann und die nach derselben Bewertung besser sind als dessen gespeicherte Ausrüstung („schick das an …“).
2. **QuestStarter** – Gegenstände, die eine Quest starten, die noch nicht angenommen ist (`startsQuest` gesetzt). Braucht kein Questie.
3. **Recipes** – Rezepte (Gegenstandsklasse „Rezept“, `classID` 9 bzw. `Enum.ItemClass.Recipe`) in Tasche, Bank oder Post. Beim aktuellen Charakter in den Taschen: über die Tooltip-Zeilen prüfen, ob schon bekannt (`ITEM_SPELL_KNOWN`); bekannte nicht melden. Für andere eigene Charaktere mit passendem Beruf: als Hinweis melden mit dem ehrlichen Zusatz, dass Waymark nicht weiß, ob der andere Charakter es schon kennt. Die Zuordnung Rezept-Unterart → Beruf über den Berufsnamen im Tooltip oder die Unterart-Bezeichnung des Spiels, nicht über eine mitgelieferte Liste.
4. **Materials** – aus `recipesSeen`: Rezepte in Orange oder Gelb, für die alle Zutaten in Taschen und Bank liegen. Fund je Beruf: „Du kannst N-mal ‚X‘ herstellen, das bringt Fertigkeit.“ Ohne gemerkte Rezepte: Zustand `unavailable` mit dem Hinweis „Öffne einmal dein Berufsfenster“.
5. **Valuables** – Wertvolles zum Verkaufen, nur ungebundene Gegenstände. Preis: Auctionator, wenn geladen (`Auctionator.API.v1.GetAuctionPriceByItemID("Waymark", itemID)`, geschützt), sonst Händlerpreis. Melden, wenn Preis × Anzahl ≥ `settings.minValue` (Kupfer, Vorgabe 1 Gold). Graue Gegenstände zu einem einzigen Fund „Plunder verkaufen: zusammen X“ bündeln. Ohne Auctionator ein Hinweis im Reiter, dass mit Auctionator Auktionspreise dazukämen.

Angelegte Gegenstände und Gegenstände, die Regel 1 als Verbesserung meldet, tauchen in Regel 5 nicht auf.

### Hub.lua

- Fenster `WaymarkHubFrame`, verschiebbar, schließt mit Esc (`UISpecialFrames`), merkt seine Position. Vorlagen des Spiels nur über `pcall(CreateFrame, …)` nutzen und bei Fehlschlag auf ein schlichtes eigenes Fenster (Hintergrund-Textur, eigene Schaltflächen) zurückfallen.
- Kopfzeile: Titel, Version klein, Menü „…“ mit: Sprache, Mindestwert für „Wertvolles“, „Ausgeblendete wieder zeigen“, „Diagnose ausführen“.
- Reiter **Schätze**: oben ein Satz, wofür der Reiter ist. Darunter die Funde als Liste: Symbol, Titel, Grund, Ort („Tasche 2, Platz 5“, „Bank“, „Post von Twinkname“), Schaltfläche „Zeigen“ (nur wenn `canShow`: öffnet die Taschen und setzt die Taschen-Suche auf den Gegenstandsnamen; erneutes Drücken oder Schließen des Fensters leert die Suche), Schaltfläche „Ausblenden“ mit Erklärung im Tooltip. Tooltip des Gegenstands beim Überfahren. Unter der Liste die Hinweise der Regeln, die nichts liefern konnten, jeweils mit nächstem Schritt.
- Leerer Zustand, je nach Lage: „Öffne einmal deine Bank und deinen Briefkasten, dann kenne ich alles, was du besitzt.“ oder „Nichts gefunden. Dein Besitz ist gut genutzt.“
- Reiter **Bestand**: je Charakter eine Zeile mit Stufe, Klasse, Gold und dem Alter der Daten je Abschnitt in Alltagssprache („Bank: vor 3 Tagen“, „Bank: noch nie geöffnet“). Schaltfläche „Diesen Charakter vergessen“ mit Rückfrage.
- Kleiner Knopf an der Minikarte, eigener Code, verschiebbar, mit Tooltip („Waymark öffnen“). In den Einstellungen abschaltbar.
- Im Kampf öffnet das Fenster nicht und zeigt stattdessen eine Chat-Zeile („Waymark ruht im Kampf.“).
- Lange Listen: einfache Scroll-Liste mit wiederverwendeten Zeilen oder ein `ScrollFrame` mit Inhalts-Frame; höchstens 200 Funde anzeigen.

## 6. Prüfen ohne Spiel

`package.json` mit `"type": "module"` und einziger Entwicklungs-Abhängigkeit `fengari` (Lua in JavaScript, nur für den Probelauf, kommt nie ins Paket). Befehle:

- `npm run check` = alle folgenden nacheinander, Abbruch beim ersten Fehler, am Ende eine Zeile mit der Zahl der Prüfpunkte.
- `check-lua51.mjs`: findet verbotenen Sprachumfang (siehe Abschnitt 2) in `Waymark/**/*.lua`, Kommentare und Zeichenketten ausgenommen.
- `check-locale.mjs`: jeder Schlüssel in `de` auch in `en` und umgekehrt; jeder im Code benutzte `L.schluessel`/`L["schluessel"]` existiert; kein ungenutzter Schlüssel.
- `smoke.mjs`: lädt die Dateien in `.toc`-Reihenfolge gegen `tools/wow-mock.lua` und spielt Abläufe durch, jeweils in **zwei Varianten** (nur moderne Schnittstelle / nur alte Schnittstelle), dazu eine dritte Variante „fast nichts vorhanden“. Der Mock stellt Lua-5.1-Globale bereit (`unpack`, `strsplit`-artige Helfer nur, wenn der Code sie nutzt) und zählt jeden Lua-Fehler.

Pflicht-Abläufe im Probelauf:

1. Start, erstes Einloggen: Daten angelegt, Bestand mit Taschen und Ausrüstung gefüllt.
2. Bank öffnen, Post öffnen: Abschnitte gefüllt, `seen` gesetzt.
3. Jede der fünf Regeln findet einen vorbereiteten Fund und meldet einen vorbereiteten Nicht-Fund nicht (z. B. bekanntes Rezept, gebundener wertvoller Gegenstand, schlechtere Ausrüstung, bereits angenommene Quest).
4. Zweiter Charakter: Funde über Charaktere hinweg.
5. Ausblenden und wieder zeigen.
6. Kampf: Ereignisse im Kampf lesen nichts, Fenster öffnet nicht, nach Kampfende wird nachgeholt.
7. Fehlende Teile: ohne Auctionator, ohne Bankdaten, ohne Berufsfenster, mit `itemDetails` = `nil` (Gegenstand noch nicht geladen, später nachgeliefert).
8. Variante „fast nichts vorhanden“: Laden und `/waymark`, `/waymark diagnose` ohne einen einzigen Lua-Fehler; Diagnose meldet „fehlt“.
9. Ein geheimer Wert im Mock (Objekt, das bei Vergleich oder Rechnen einen Fehler wirft) darf in keinem Ablauf einen Fehler auslösen.
10. Fenster: Aufbau der Liste mit 0, 1 und 250 Funden ohne Fehler (der Mock bildet `CreateFrame` so weit nach, wie der Code es braucht).
11. Beide Sprachen einmal durchschalten, kein Text in eckigen Klammern.

`package.mjs`: kopiert `Waymark/` nach `dist/Waymark/` und baut `dist/Waymark-<Version>.zip` (Version aus der `.toc`; `zip` benutzen, sonst `tar -a`, sonst nur den Ordner und ein Hinweis). Prüft, dass `.toc`-Version, `ns.version` und der oberste Eintrag in `CHANGELOG.md` zusammenpassen.

`install.ps1`: kopiert `Waymark/` nach `S:\BlizzardGames\World of Warcraft\_forever_\Interface\AddOns\Waymark` (Pfad als Parameter überschreibbar), meldet verständlich, wenn der Ordner fehlt.

## 7. Abnahme

- `npm run check` läuft ohne Fehler durch.
- Kein Text außerhalb von `Locale.lua`, beide Sprachen vollständig.
- Kein Lesevorgang im Kampf, kein ungeschützter Aufruf einer Spiel-Funktion, deren Vorhandensein unsicher ist.
- Nichts aus fremden Addons kopiert, keine fremde Bibliothek im Ordner `Waymark/`.
- Im Code steht an jeder Stelle, die auf einer Annahme über Forever beruht, ein kurzer Kommentar „Annahme, im Spiel prüfen“.

## 8. Verbote für den Bau

Keine Git-Commits, kein Push. Keine Änderungen außerhalb dieses Projekts. Keine weiteren Abhängigkeiten außer `fengari`. Nichts aus dem Netz laden außer `npm install`. `README.md`, `LICENSE.txt` im Stamm, `CLAUDE.md` und dieses Dokument nicht ändern; `CHANGELOG.md` nicht ändern (das macht ein anderer Schritt).
