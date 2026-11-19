# Waymark 0.6.0 – Meine Ziele

Verbindlicher Bauauftrag für 0.6.0. Es gelten weiter die Aufbau-Dokumente 0.1.0 bis 0.5.0 (Rahmen, Verbote, Muster) und `CLAUDE.md`. Dieses Dokument beschreibt nur, was dazukommt oder sich ändert. Plan im Vault: „Waymark – Plan Meine Ziele, To-do-Liste mit Fortschrittsbalken“.

Der Spieler trägt Ziele selbst ein, zum Beispiel „heute 100 Gold farmen“, „heute 3000 Ruf bei Donnerfels“, „Onyxia-Vorquest“ oder „10.000 Gold sparen“. Er sieht sie wie im Quest-Log in einer Leiste am Bildschirmrand, jedes Ziel mit Balken, der sich von selbst füllt.

Teil A (Daten, Ziele, Messung) und Teil B (Oberfläche) werden nacheinander gebaut. Teil B setzt Teil A voraus.

---

## Teil A: Daten, Ziel-Arten, Messung

### A1. Zwei Zeiträume

Jedes Ziel hat `span`:

- `"long"` (Langfristig): zählt den Gesamtstand, z. B. Gold auf dem Konto, Rufstufe, Berufsrang.
- `"today"` (Heute): zählt den Zuwachs seit dem Anlegen des Ziels, z. B. „+3000 Ruf“, „+100 Gold gefarmt“.

**Tag:** Ein Tag beginnt um **6 Uhr morgens Ortszeit** (Entscheidung Benni, 19.11.2026). Tagesschlüssel: `ns.dayKey(t)` = `date("%Y-%m-%d", (t or time()) - 6 * 3600)`. Neu in `Core.lua`, mit Probelauf.

Ein Heute-Ziel speichert `day`. Ist `day` nicht mehr der heutige Tagesschlüssel, ist das Ziel **abgelaufen**:

- Erreicht: es verschwindet still (bleibt im Verlauf, siehe A6).
- Nicht erreicht: es kommt in die Liste „Gestern offen“ (`WaymarkDB.carryOver`). Teil B zeigt sie mit „Wieder aufnehmen“ (neues Heute-Ziel mit gleichem Zielwert, neue Startwerte) und „Weg damit“.

Langfristige Ziele laufen nie ab.

### A2. Gespeicherte Daten

Schema bleibt 1, fehlende Felder beim Laden anlegen (`fillMissing`).

```lua
-- Ein Ziel in WaymarkDB.goals (bisherige Felder bleiben):
{
  id = "reputation",          -- Art, siehe A4
  uid = "g1700000000-3",      -- eindeutig, neu: "g" .. time() .. "-" .. Zähler
  char = "Name-Realm" | "*",
  span = "long" | "today",    -- neu; alte Ziele ohne span gelten als "long"
  day = "2026-11-19",         -- nur bei "today"
  param = ...,                -- Fraktion, Beruf, Gegenstand, Quest, Zauber, Kette ...
  target = Zahl,              -- frei wählbar (siehe A4), bei "today" der Zuwachs
  base = Zahl oder nil,       -- Startwert bei "today" (Ruf-Gesamtwert, Rang, Anzahl, Erfahrung ...)
  gained = Zahl,              -- nur Gold farmen: gezählter Zugewinn in Kupfer
  count = Zahl,               -- nur eigener Zähler
  checked = bool,             -- nur eigenes Häkchen
  text = "…",                 -- nur eigene Ziele: Text des Spielers (Nutzerinhalt, nie übersetzen)
  note = "…",                 -- freiwillige Notiz des Spielers (Nutzerinhalt)
  favorite = bool,            -- oben halten
  created = time(), doneAt = time() oder nil,
  milestones = { [25]=true, [50]=true, [75]=true },  -- schon gemeldete Schwellen
}
WaymarkDB.carryOver = { <abgelaufene, offene Heute-Ziele> }
WaymarkDB.history = { { uid, id, span, title, day, doneAt } , … }  -- höchstens 200, älteste fallen raus
WaymarkDB.raidNames = { ["Name"] = true }  -- alle je gesehenen Raid-Namen aus den Raid-IDs
WaymarkDB.chars[key].ledger = { day, gross, net, ownMail }       -- Gold heute, siehe A5
WaymarkDB.settings.goals = { bar = true, barLocked = false, barScale = 1, barAlpha = 0.9,
  barPoint = nil, longCollapsed = false, hideDone = false, milestones = true,
  celebrate = true, sound = true }
```

Migration beim Laden: Ziele ohne `uid` bekommen eine, ohne `span` bekommen `"long"`. Das alte Ziel „Raidbereit“ bleibt unverändert.

### A3. Engine (Goals/Engine.lua)

Erweitern, nicht ersetzen. Bisherige Funktionen (`register`, `list`, `add`, `remove`, `move`, `available`, `openSteps`, `invalidate`) bleiben mit gleichem Verhalten.

- Definition bekommt zusätzlich: `category` (Schlüssel für die Kachel in Teil B), `spans = { long = true, today = true }` (welche Zeiträume die Art kann), `icon` (Pfad eines Spiel-Symbols, z. B. `"Interface\\Icons\\INV_Misc_Coin_01"`; als Annahme kommentieren), `capture = function(goal, ctx) -> Startwert oder nil` (für „today“), `fields(ctx)` (beschreibt für Teil B die Eingaben: Liste von `{ key, kind = "faction"|"profession"|"item"|"quest"|"chain"|"spell"|"raid"|"number"|"money"|"text"|"standing"|"level", default, min, max }`), `current(goal, ctx) -> Zahl oder nil` (Live-Stand für die Anzeige im Ablauf, z. B. „Du hast gerade Freundlich 1.200 / 6.000“).
- `Goals.create(fields)` → baut aus den Eingaben ein Ziel (uid, created, span, day, base über `capture`), prüft die Werte (Zahlen ganz, > 0, ≤ Obergrenze der Art; Text höchstens 120 Zeichen, ohne Steuerzeichen und ohne `|` außer in Links), legt es an und gibt es zurück. Ungültiges → `nil, Grund-Schlüssel`.
- `Goals.update(uid, changes)` für Notiz, Favorit, Zähler, Häkchen, Zielwert.
- `Goals.byUid(uid)`, `Goals.removeUid(uid)`.
- `Goals.rollover()` → wendet A1 an. Aufruf: beim Einloggen, beim Öffnen von Fenster oder Leiste und einmal je Minute über `ns.schedule` (nur außerhalb des Kampfes).
- `Goals.list()` liefert jetzt auch `uid`, `span`, `favorite`, `note` und sortiert: Heute vor Langfristig, darin Favoriten zuerst, sonst gespeicherte Reihenfolge.
- Fortschritt bei „today“: `progress = clamp01((jetzt - base) / target)`; fällt der Wert unter `base` (z. B. Ruf verloren), zählt 0, nie negativ.
- `done` wechselt zu wahr → `doneAt` setzen, Eintrag in `history`, Haken `ns.runHooks("goalDone", goal, result)` (Teil B hängt Toast und Ton daran). Schwellen 25/50/75 % nur bei Heute-Zielen: Haken `goalMilestone(goal, result, pct)`, jede Schwelle je Ziel einmal.
- Ziele, deren Art nicht mehr registriert ist, bleiben gespeichert und werden als „gerade nicht möglich“ gezeigt, nicht gelöscht.

### A4. Die Ziel-Arten

Bestehende Arten werden erweitert, neue kommen als eigene Dateien. **Alle Zielwerte frei**, die bisherigen festen Stufen sind nur noch Vorschläge. In der `.toc` neue Dateien nach `Goals/AltLevel.lua`.

| id | Datei | Zeiträume | Eingabe | Messung |
|---|---|---|---|---|
| `gold` | Gold.lua (erweitern) | long | Betrag in Gold (1–1.000.000), Charakter oder Konto | wie bisher, Kontostand |
| `goldfarm` | Goals/GoldFarm.lua (neu) | today | Betrag in Gold (1–100.000) | `gained` aus A5 |
| `reputation` | Reputation.lua (erweitern) | long, today | Fraktion; long: Ziel-Stufe (Freundlich … Ehrfürchtig) **oder** Punkte bis zum Ende einer Stufe; today: Punkte (1–100.000) | Gesamtwert, siehe unten |
| `profession` | Profession.lua (erweitern) | long, today | Beruf; long: Rang (bis 300, Annahme Forever-Obergrenze, als Annahme kommentieren); today: +Punkte | Rang |
| `level` | Goals/Level.lua (neu) | long, today | long: Stufe (2–60); today: +Stufen (1–59) oder +Prozent Erfahrung (1–1000) | `UnitLevel`, `UnitXP`, `UnitXPMax` (Gesamt = Stufe × 100 + Prozent der Stufe) |
| `altlevel` | AltLevel.lua (bleibt) | long | wie bisher, Zielstufe frei | wie bisher |
| `items` | Goals/Items.lua (neu) | long, today | Gegenstand + Anzahl (1–10.000); long: „besitzen“; today: „+N dazubekommen“ | Summe über Taschen, Bank und Post des Charakters aus dem Bestand; Bank unbekannt → Hinweis „Öffne einmal deine Bank, dann zähle ich sie mit“ |
| `questchain` | Goals/QuestChain.lua (neu) | long | Kette aus fester Liste | erledigte Quests der Kette über `questsDone` |
| `quest` | Goals/Quest.lua (neu) | long, today | eine Quest aus dem aktuellen Quest-Log (Nummer + Titel zur Anzeige) | erledigt, wenn `questsDone[id]` |
| `spell` | Goals/Spell.lua (neu) | long | Zauber oder Fähigkeit aus dem Zauberbuch-Link oder als Nummer | `IsPlayerSpell(id)` bzw. `IsSpellKnown(id)` |
| `honor` | Goals/Honor.lua (neu) | today | ehrenhafte Siege (1–1000) | `GetPVPSessionStats()` erster Wert; **Annahme, im Spiel prüfen**. Fehlt die Schnittstelle → Art nicht anbieten |
| `raid` | Goals/Raid.lua (neu) | long | Raid aus `WaymarkDB.raidNames` | erledigt, wenn der Charakter eine gültige Raid-ID mit dem Namen hat (Daten aus 0.5.0); sonst offen „frei ab …“ |
| `counter` | Goals/Free.lua (neu) | long, today | Text + Zielzahl (1–100.000) | `count`, nur von Hand (+/−) |
| `check` | Goals/Free.lua (neu) | long, today | Text | `checked`, nur von Hand |
| `raidready` | RaidReady.lua (bleibt) | long | wie bisher | wie bisher |

Einzelheiten:

- **Ruf:** Gemessen wird der **Gesamtwert** (`value` aus dem Bestand, bei beiden Schnittstellen absolut über alle Stufen). Für „today“: `base` = Gesamtwert beim Anlegen, Fortschritt = Differenz. Bei Stufenwechsel stimmt das so. Für „long“ mit Ziel-Stufe: Fortschritt aus Stufe und Anteil in der Stufe (bisheriges Verhalten); mit Punkten: Ziel = Gesamtwert. Anzeige immer in der gewohnten Form „Wohlwollend 3.400 / 12.000“ (Teil B). Fraktionen ohne lesbaren Wert: „today“ nicht anbieten, „long“ nur nach Stufe.
- **Schwellen des Rufs** in eine eigene Tabelle mit Kommentar „Classic-Wissen, Annahme für Forever“: Hasserfüllt bis Neutral je 3000, Freundlich 6000, Wohlwollend 12000, Respektvoll 21000, Ehrfürchtig 999.
- **Gegenstände wählen** (Teil B): aus dem eigenen Bestand nach Name suchen, Link aus dem Chat (Umschalt-Klick) oder Gegenstand auf das Feld ziehen. Teil A braucht nur `param = itemID` und den Namen zur Anzeige zur Laufzeit über `Compat.itemDetails`.
- **Questketten** in `Goals/QuestChain.lua` als eigene Daten: `onyxia_horde`, `onyxia_alliance` (die Listen aus `RaidReady.lua` hierher verschieben und dort nutzen, nicht doppelt halten), `moltencore` (eine Quest 7848), `blackwinglair` (eine Quest 7761). Alle Nummern **Classic-Wissen, für Forever nicht geprüft**, so kommentieren. Fraktion beachten. Titel zur Laufzeit über `Compat.questTitle`, sonst „Schritt N der Questreihe“. Schritte wie bei Raidbereit (nur der nächste ist dran, spätere eingeklappt). Die Quest-Nummern melden sich über `wantedQuests`.
- **Einzelne Quest:** `wantedQuests` liefert die Nummern aller gewählten Quests. Für die Auswahl braucht Teil B die Liste des Quest-Logs: neu `Compat.questLog()` → `{ { questID, title, isComplete } }` über `C_QuestLog.GetNumQuestLogEntries` und `C_QuestLog.GetInfo(i)` (Kopfzeilen auslassen), alt `GetNumQuestLogEntries`/`GetQuestLogTitle`. Nicht im Kampf.
- **Zauber:** Fehlt `IsPlayerSpell` und `IsSpellKnown` → Art nicht anbieten. Name über `C_Spell.GetSpellInfo` bzw. `GetSpellInfo`.
- **Erfahrung:** Wert im Bestand ergänzen: `rec.xp`, `rec.xpMax` in `readers.basics` (geschützt, geheime Werte beachten) und `PLAYER_XP_UPDATE` → `Snapshot.request("basics")`.
- **Raid-Namen:** Beim Lesen der Raid-IDs (0.5.0) jeden Namen in `WaymarkDB.raidNames` merken.
- **Ehre:** Annahme kommentieren; für „today“ `base` = Wert beim Anlegen. Liefert die Schnittstelle in Forever nichts, sagt das Ziel „gerade nicht möglich“.
- **Startvorschläge in der Eingabe** (Teil B): Gold sparen 1.000/5.000/10.000; Gold farmen 50/100/250; Ruf heute 1.000/3.000; Beruf heute +5/+15; Stufe heute +1.

### A5. Gold farmen messen (Goals/GoldFarm.lua)

- Zählt nur für den **aktuellen** Charakter.
- Bei `PLAYER_MONEY` (und einmal nach Kampfende, falls im Kampf etwas kam): `GetMoney()` lesen, Differenz zum letzten bekannten Stand `lastMoney`. Im Kampf nichts lesen, nach dem Kampf nachholen (`ns.afterCombat`). Beim Einloggen nur `lastMoney` setzen, nichts zählen.
- Positive Differenz = Einnahme. Davon abziehen, was als **Post von eigenen Charakteren** erkannt wurde (Entscheidung Benni: zählt nicht). Erkennung: `hooksecurefunc` auf `TakeInboxMoney(index)` und `AutoLootMailItem(index)`. Vor dem Nehmen `GetInboxHeaderInfo(index)` lesen (Absender = 3. Wert, Geld = 5. Wert; **Annahme, im Spiel prüfen**). Ist der Absender ein eigener Charakter (Name ohne Realm gleich einem Charakter in `WaymarkDB.chars` desselben Realms, oder mit Realm gleich), merkt Waymark den Betrag als `pendingOwnMail` mit Zeitstempel. Die nächste positive Differenz innerhalb von 5 Sekunden wird um höchstens diesen Betrag gekürzt. Verkäufe aus dem Auktionshaus (Absender ist das Auktionshaus) zählen mit.
- Negative Differenz = Ausgabe, zählt nicht gegen das Farm-Ziel (der Balken sinkt nie durch Reparieren).
- `ledger` je Charakter und Tag: `gross` (Einnahmen ohne eigene Post), `net` (Kontostand jetzt − Kontostand beim ersten Lesen des Tages), `ownMail` (abgezogene eigene Post). Neuer Tag → `ledger` neu.
- Jedes offene `goldfarm`-Ziel des Charakters bekommt die gezählte Einnahme auf `gained`. Ein Ziel, das um 21 Uhr angelegt wird, zählt erst ab 21 Uhr.
- Handel mit eigenen Charakteren lässt sich nicht sicher erkennen und zählt mit; im Code und im Bericht so benennen.
- Auswertung: `progress = gained / target`, Zusammenfassung „63 g von 100 g heute gefarmt“, darunter klein „netto heute: +41 g“ aus `ledger.net`. Schritt wie bei Gold: Wertvolles aus „Schätze“ verkaufen.

### A6. Befehle

`/wm ziel` und `/wm goal` öffnen den Eingabe-Ablauf (Teil B), `/wm ziele` und `/wm goals` schalten die Leiste ein und aus. Die Hilfe (`showHelp`) nennt beide. Bis Teil B fertig ist, öffnen beide Befehle den Reiter „Stand“.

### A7. Prüfen ohne Spiel (Teil A)

Bisherige Prüfpunkte bleiben. Neue Abläufe in den Varianten „modern“ und „alt“ (wo sinnvoll „nothing“):

1. `ns.dayKey`: 05:59 gehört zum Vortag, 06:00 zum neuen Tag; Monats- und Jahreswechsel.
2. Rollover: erreichtes Heute-Ziel verschwindet, offenes landet in `carryOver`, langfristiges bleibt; Wiederaufnahme erzeugt neue Startwerte.
3. Migration: alte Ziele ohne `uid` und `span` laufen weiter wie in 0.5.0.
4. Gold farmen: Beute, Händlerverkauf, Auktionshaus-Post zählen; Reparatur senkt nicht; Post von eigenem Charakter (mit und ohne Realm im Namen) zählt nicht; Post von Fremden zählt; Einnahme im Kampf wird nach dem Kampf gezählt; Login zählt nichts; zwei Ziele zählen beide; Ziel ab 21 Uhr zählt nur danach; Tageswechsel setzt `ledger` neu.
5. Ruf heute: Zuwachs innerhalb der Stufe und über einen Stufenwechsel; Verlust ergibt 0, nie negativ; Fraktion ohne Wert → „today“ nicht angeboten.
6. Beruf, Stufe, Erfahrung, Gegenstände (Taschen + Bank + Post; Bank unbekannt → Hinweis), Questkette (Horde, Allianz, unbekannte Nummern), einzelne Quest, Zauber, Ehre (vorhanden / fehlt), Raid (frei / erledigt), Zähler, Häkchen: je ein offener und ein erreichter Fall, je Zeitraum.
7. `create` lehnt ab: Zahl 0, negativ, Bruch, über Obergrenze, zu langer Text, Steuerzeichen; nimmt gültige an.
8. Haken: `goalDone` genau einmal je Ziel; Schwellen 25/50/75 je einmal, nur bei Heute-Zielen.
9. Eine Art wirft einen Fehler → nur dieses Ziel „gerade nicht möglich“.
10. Kampf, geheime Werte, fehlende Schnittstellen in allen neuen Abläufen; beide Sprachen; keine unbekannten Methoden im Mock.

---

## Teil B: Oberfläche

### B1. Eingabe-Ablauf (Waymark/GoalWizard.lua, neu)

Eigenes Fenster (kein `UIDropDownMenu`, keine Blizzard-Vorlagen außer den einfachen Knopf- und Eingabefeld-Vorlagen, die schon im Projekt genutzt werden). Öffnen über „Ziel hinzufügen“ im Reiter „Stand“, über den Knopf „+“ in der Leiste und über `/wm ziel`. Drei Schritte, oben „Schritt 1 von 3“, unten „Zurück“, „Weiter“ bzw. „Ziel anlegen“ und „Abbrechen“:

1. **Was willst du erreichen?** Kacheln je Kategorie mit Symbol, Name und einem Satz, wofür sie ist: Gold, Ruf, Beruf, Stufe, Gegenstände, Quests und Zugänge, Fähigkeit, Ehre, Raid, Eigenes Ziel. Kategorien, deren Arten gerade nichts anbieten (z. B. Ehre ohne Schnittstelle), stehen ausgegraut mit Grund im Tooltip.
2. **Wie viel?** Die Felder aus `fields(ctx)`, vorbelegt. Fraktion, Beruf, Quest, Kette, Raid: eigene Auswahlliste mit Suche, die beobachtete Fraktion bzw. der höchste Beruf oben. Gegenstand: Suchfeld über den eigenen Bestand, Umschalt-Klick auf einen Gegenstand fügt ihn ein, solange das Feld den Fokus hat (`hooksecurefunc("ChatEdit_InsertLink", …)` bzw. `HandleModifiedItemClick`, **Annahme, im Spiel prüfen**), Gegenstand auf das Feld ziehen (`GetCursorInfo`, dann `ClearCursor`). Zahlen: Eingabefeld nur Ziffern, dazu die Vorschlags-Knöpfe aus A4. Sofort darunter der Live-Stand: „Du hast gerade Freundlich 1.200 / 6.000“, „Du hast 14 davon (Taschen 9, Bank 5)“.
3. **Für wann?** Zwei große Knöpfe „Heute“ (Satz: „zählt, was du ab jetzt bis morgen früh 6 Uhr schaffst“) und „Langfristig“ („zählt deinen Gesamtstand, ohne Ablaufdatum“). Nur die Zeiträume, die die Art kann. Vorbelegt: „Heute“ bei Zuwachs-Eingaben, sonst „Langfristig“. Darunter das Ziel als Satz zur Kontrolle („Heute 3.000 Ruf bei Donnerfels sammeln“) und optional ein Feld „Notiz“.

Fehler aus `create` stehen rot unter dem Feld in einem verständlichen Satz. Im Kampf schließt sich der Ablauf nicht, Knöpfe bleiben aber aus („Im Kampf geht das nicht, gleich wieder“).

Vorlagen oben in Schritt 1 als kleine Knöpfe: **„Farmabend“** (springt zu Gold farmen 100 g heute) und **„Raidvorbereitung“** (legt nach Rückfrage „Raidbereit“ und die Onyxia-Kette der eigenen Fraktion an).

### B2. Leiste „Meine Ziele“ (Waymark/GoalBar.lua, neu)

- Eigenes Fenster, standardmäßig am rechten Bildschirmrand, oben 300 Punkte unter dem oberen Rand, 260 Punkte breit. **Nicht an den Quest-Verfolger des Spiels hängen** (Gefahr von Fehlern bei geschützten Fenstern); verschiebbar (Position in `settings.goals.barPoint`), sperrbar, Größe und Deckkraft aus den Einstellungen.
- Aufbau wie das Quest-Log des Spiels: Kopfzeile „Meine Ziele“ mit Knöpfen „+“ (Ziel hinzufügen), Einklappen (auf eine schmale Leiste mit Symbolen und Prozent je Ziel) und Schließen. Darunter Abschnitt **„Heute“**, dann **„Langfristig“** (einklappbar, gemerkt in `longCollapsed`).
- Je Ziel: Titel (Nutzertexte mit `translate`-Hinweis im Code als Nutzerinhalt kennzeichnen, nie durch `L` schicken), schmaler Balken mit Farbe (offen gelb, erreicht grün), Zahl rechts („2.100 / 3.000“, Ruf als „Wohlwollend 3.400 / 12.000“, Gold mit `ns.formatMoney`). Darunter grau der nächste offene Schritt, wenn es einen gibt („Schritt 3 von 7: …“), bei Gold farmen „netto heute: +41 g“.
- Zähler-Ziele: kleine Knöpfe „−“ und „+“ an der Zeile. Häkchen-Ziele: Kästchen an der Zeile.
- Klick auf ein Ziel öffnet das Hauptfenster im Reiter „Stand“ an dieser Karte. Rechtsklick: kleines Menü (eigenes Feld) mit „Favorit“, „Notiz“, „Zielwert ändern“, „Entfernen“ (mit Rückfrage).
- Erreichte Ziele grün, rutschen im Abschnitt nach unten; mit `hideDone` ausgeblendet.
- „Gestern offen“ (aus `carryOver`) als eigener Abschnitt oben, nur wenn es etwas gibt, je Ziel „Wieder aufnehmen“ und „Weg damit“, dazu „Alle wieder aufnehmen“.
- Leerer Zustand: „Noch keine Ziele. Mit „+“ legst du eins an, zum Beispiel „heute 100 Gold farmen“.“
- **Im Kampf:** Die Leiste bleibt sichtbar, rechnet aber nicht neu; nach dem Kampf einmal aktualisieren. Aktualisieren höchstens einmal je Sekunde (entprellt über `ns.schedule`), ausgelöst durch `Goals.invalidate`.

### B3. Meldungen

- `goalDone`: Toast in der Bildschirmmitte über `Actions/Toast.lua` („Ziel erreicht: 100 g heute gefarmt“), wenn `celebrate`; Ton (`PlaySound` mit einem Klang des Spiels, geschützt, Annahme kommentieren), wenn `sound`.
- `goalMilestone`: eine Chatzeile „Waymark: Heute 3.000 Ruf bei Donnerfels – 50 % geschafft“, wenn `milestones`.
- Nach dem Laden mit Zielen aus „Gestern offen“: eine Chatzeile „Waymark: 2 Ziele von gestern sind noch offen. /wm ziele“.

### B4. Reiter „Stand“ (Hub.lua)

- „Ziel hinzufügen“ öffnet jetzt den Ablauf aus B1 (die alte Auswahlliste fällt weg).
- Über den Karten: Suchfeld „Ziele durchsuchen“ (filtert nach Titel und Notiz) und Kästchen „Erledigte ausblenden“ (`hideDone`, dieselbe Einstellung wie die Leiste).
- Karten zeigen zusätzlich: Zeitraum als kleine Marke („Heute“ / „Langfristig“), Favoriten-Stern, Notiz. Schritte wie bisher.
- Abschnitt „Gestern offen“ wie in der Leiste.

### B5. Einstellungen und Tastenbelegung

- Einstellungs-Feld: neuer Abschnitt „Meine Ziele“ mit: Leiste zeigen, Leiste sperren, Größe (Schieberegler 0,7–1,5), Deckkraft (0,3–1), Erledigte ausblenden, Fortschritt im Chat melden (25/50/75 %), Toast bei erreichtem Ziel, Ton bei erreichtem Ziel, „Leiste an den Ausgangsort zurücksetzen“. Jeder Punkt mit einem Satz, wofür er ist.
- Neue Datei `Waymark/Bindings.xml` mit zwei Tastenbelegungen: „Waymark öffnen“ und „Leiste Meine Ziele ein/aus“, Überschrift „Waymark“. Texte über globale `BINDING_HEADER_WAYMARK`, `BINDING_NAME_…` aus `Locale.lua` setzen. `tools/package.mjs` und die Prüfungen müssen `Bindings.xml` mitnehmen.
- Minikarten-Knopf: Tooltip nennt zusätzlich „Umschalt-Klick: Leiste Meine Ziele ein/aus“, und Umschalt-Klick tut das.

### B6. Texte

Alle neuen Texte in `Locale.lua`, Deutsch und Englisch, `npm run check:locale` ohne Lücken. Zusammengesetzte Sätze als Muster mit Platzhaltern. Nutzerinhalte (eigene Zieltexte, Notizen, Namen von Fraktionen, Gegenständen, Quests aus dem Spiel) nie übersetzen.

### B7. Prüfen ohne Spiel (Teil B)

1. Ablauf: alle Kategorien durchklicken bis „Ziel anlegen“, in den Varianten „modern“, „alt“, „nothing“; Zurück/Weiter; Fehlertexte bei ungültigen Zahlen; Gegenstand per Link einfügen; Live-Stand erscheint; Vorlagen „Farmabend“ und „Raidvorbereitung“.
2. Leiste mit 0, 1, 12 Zielen; Einklappen; „Langfristig“ einklappen; Zähler +/−; Häkchen; Rechtsklick-Menü; „Gestern offen“ mit Wiederaufnahme; erledigte ausblenden; Position merken und zurücksetzen.
3. Im Kampf: keine Neuberechnung, nach dem Kampf eine; höchstens eine Aktualisierung je Sekunde.
4. Toast, Ton, Chatzeilen je abschaltbar.
5. Reiter „Stand“: Suche, Filter, Marken, Notiz.
6. Tastenbelegung und Minikarten-Umschalt-Klick.
7. Beide Sprachen ohne Text in eckigen Klammern; keine unbekannten Methoden im Mock.

---

## Version und Abnahme

Version in `.toc` und `ns.version` auf **0.6.0**. `CHANGELOG.md` nicht ändern (macht ein anderer Schritt). `npm run check` ohne Fehler; kein Text außerhalb von `Locale.lua`; kein Lesen im Kampf; jede Annahme über Forever als „Annahme, im Spiel prüfen“ markiert; nichts aus fremden Addons (auch nicht aus Forever Goal Tracker oder FarmLog, obwohl MIT – Entscheidung Benni 19.11.2026: nur eigener Code).
