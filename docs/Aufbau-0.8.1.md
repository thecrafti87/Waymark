# Waymark 0.8.1 – „Kann weg“: Quest-Gegenstände, die du nicht mehr brauchst

Stand 2026-11-20. Wunsch von Benni: „eine Funktion, die mir anzeigt, welche Gegenstände ich in meinem Inventar nicht mehr benötige, weil beispielsweise die Quest abgeschlossen wurde. Oder die Quest nicht mehr im Log ist.“

## 1. Was angezeigt wird

Neue Schatz-Regel `Treasures/Obsolete.lua` (Muster: `Treasures/QuestStarter.lua`), Titel „Kann weg“, Satz „wofür“: „Quest-Gegenstände in deinen Taschen, deren Quest erledigt ist oder nicht mehr in deinem Questlog steht. Wegwerfen oder verkaufen machst du selbst.“

Jeder Fund nennt einen Grund in einer von drei Stufen (je eigener Text, de + en, Muster mit Platzhaltern):

| Stufe | Wann | Grund-Text (de) |
|---|---|---|
| sicher | Waymark kennt die Quest zum Gegenstand, und sie ist abgeschlossen (`Compat.questDone(id) == true`) | „Quest „%s“ ist abgeschlossen.“ |
| sicher | Waymark kennt die Quest, sie ist nicht abgeschlossen und nicht mehr im Log (abgebrochen) | „Quest „%s“ ist nicht mehr in deinem Questlog.“ |
| vermutlich | Quest-Gegenstand, zu dem keine Quest im Log passt und den Waymark keiner Quest zuordnen kann | „Gehört zu keiner Quest in deinem Log. Prüf kurz, ob du ihn noch abgeben musst.“ |

Nicht als Fund:
- Gegenstände, die eine Quest starten (`item.startsQuest`) – das ist schon die Regel „Quest-Starter“.
- Gegenstände, die zu einer Quest im Log gehören (siehe 2).
- Gegenstände, die nicht als Quest-Gegenstand gelten (`item.isQuestItem ~= true` und Gegenstandsklasse nicht „Quest“ (classID 12) – Klasse über `Compat.itemDetails`, falls dort vorhanden, sonst nur `isQuestItem`).

Aktion: „Zeigen“ (wie bei den anderen Funden, öffnet die Taschen-Suche bzw. markiert den Platz) und „Ausblenden“. **Waymark löscht oder verkauft nie selbst etwas.** Ist der Gegenstand verkaufbar (Verkaufspreis > 0), steht im Grund zusätzlich „Beim Händler verkaufen bringt %s.“; die bestehende Händler-Hilfe „Plunder verkaufen“ (`Actions/Merchant.lua`) bezieht diese Funde in 0.8.1 **nicht** ein, sie werden nur angezeigt.

Bewertung (`score`): niedrig (z. B. 20), damit sie im Planer unter „Schnell erledigt“ landen und nichts Wichtiges verdrängen. `minutes` 1.

## 2. Wie Waymark erkennt, dass ein Gegenstand zu einer Quest im Log gehört

Das Spiel sagt beim Taschenlesen nur `isQuestItem`, aber nicht, zu welcher Quest. Darum drei eigene Wege, außerhalb des Kampfes:

1. **Ziele der Quests im Log:** Für jede Quest im Log (`C_QuestLog.GetNumQuestLogEntries`, `C_QuestLog.GetInfo(i)` → questID, nicht `isHeader`) die Ziele lesen (`C_QuestLog.GetQuestObjectives(questID)` → `text`, `type == "item"`; Rückfall `GetQuestLogLeaderBoard`). Passt der Gegenstandsname an den Anfang eines Zieltexts („Wolfsfleisch: 3/8“ → Name vor dem Doppelpunkt, Vergleich ohne Groß/klein), gehört er zu dieser Quest.
2. **Quest-Gegenstand zum Benutzen:** `GetQuestLogSpecialItemInfo(logIndex)` bzw. `C_QuestLog.GetQuestLogSpecialItemInfo` → Link → Gegenstand-ID; gehört zu dieser Quest.
3. **Gedächtnis:** Jede Zuordnung aus 1 und 2 merkt Waymark sich je Charakter in den gespeicherten Daten (`db.chars[key].questItems[itemID] = questID`, höchstens 300 Einträge, älteste zuerst raus). So weiß Waymark später, zu welcher Quest ein Gegenstand gehörte, auch wenn die Quest schon abgegeben ist. Zusätzlich bei `QUEST_TURNED_IN` (questID) und `QUEST_REMOVED` nichts löschen, nur `Treasures.invalidate()` auslösen, damit die Liste neu gerechnet wird.

Optional zur Laufzeit, nur lesen: Ist **Questie** geladen und nutzbar, darf über dessen Datenbank die Quest zu einem Gegenstand nachgeschlagen werden (wie in `Bridges.lua` für andere Addons; kein Questie-Code ins Repo). Ohne Questie läuft alles, nur mit mehr „vermutlich“-Funden. Wenn die Questie-Schnittstelle unsicher ist: weglassen und im Bericht sagen.

Alle API-Aufrufe über `Compat` mit pcall, Namen als „Annahme, in Forever prüfen“ kommentieren. Im Kampf nichts lesen (wie überall).

## 3. Anzeige

- Reiter „Schätze“: eigener Abschnitt „Kann weg“ (Buch: farbiger Abschnittsbalken in Grau/Rot-Braun; warm/classic: normale Überschrift) mit Anzahl. Leerer Zustand: „Nichts gefunden – alle Quest-Gegenstände in deinen Taschen gehören zu Quests in deinem Log.“
- Tooltip-Zusatzzeile (bestehende `Actions/Tooltip.lua`): bei so einem Gegenstand „Waymark: kann weg – <Grund>“ (nur Stufe „sicher“).
- Einstellung im Menü „…“ unter Schätze/Hilfen: Schalter „Kann weg“ (Standard an) mit dem Satz aus Abschnitt 1.

## 4. Übersetzung, Version, Prüfungen

- Alle Texte de + en in `Locale.lua`.
- Version 0.8.1 in `.toc` und `ns.version`. CHANGELOG macht ein anderer Schritt.
- Mock: Quest-Log mit Zielen, Spezial-Gegenstand, `QUEST_TURNED_IN`, abgeschlossene Quests steuerbar.
- Smoke: Gegenstand passt zu Ziel einer Log-Quest → kein Fund, Zuordnung gemerkt; Quest abgegeben → Fund „sicher, abgeschlossen“; Quest abgebrochen → Fund „nicht mehr im Log“; unbekannter Quest-Gegenstand → „vermutlich“; Quest-Starter → kein Fund; Spezial-Gegenstand einer Log-Quest → kein Fund; Gedächtnis kappt bei 300; im Kampf nichts gelesen; Schalter aus → keine Funde; Variante nothing ohne C_QuestLog → kein Fehler. Alle drei Aussehen grün.
- Spiegel: Reiter Schätze mit Abschnitt „Kann weg“ (Buch).
