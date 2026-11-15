# Waymark 0.3.0 – Reiter „Heute“ (Abendplaner)

Verbindlicher Bauauftrag für 0.3.0. Es gelten weiter `docs/Aufbau-0.1.0.md` (Rahmen, Verbote), `docs/Aufbau-0.2.0.md` und `CLAUDE.md`. Dieses Dokument beschreibt nur, was dazukommt.

## 1. Was 0.3.0 kann

Der neue Reiter **Heute** beantwortet „Was mache ich jetzt?“. Der Spieler wählt ein Zeitbudget, Waymark stellt aus den offenen Schritten der Ziele und aus den Schätzen eine Reihenfolge zusammen, die ins Budget passt, sortiert nach Nutzen je Minute. Jeder Vorschlag lässt sich starten; ein kleines Fenster „Jetzt dran“ zeigt ihn mit Uhr. Aus der gemessenen Zeit lernt Waymark bessere Schätzwerte.

Reiter danach, in dieser Reihenfolge: **Heute**, **Schätze**, **Stand**. Das Fenster öffnet auf „Heute“.

Bewusst nicht in 0.3.0: ein eigener Richtungspfeil. Waymark kennt keine Orte (es liefert keine Quest-Orte mit). Der Pfeil kommt erst, wenn es eine Ortsquelle gibt. Stattdessen nutzt 0.3.0 für Quests die Verfolgung des Spiels (siehe Abschnitt 5).

## 2. Neue Dateien

```
Waymark/Planner.lua     Kandidaten sammeln, bewerten, Budget füllen
Waymark/Timing.lua      Schätzwerte je Art, Messung, Lernen
Waymark/Tracker.lua     kleines Fenster „Jetzt dran“
Waymark/Bridges.lua     Lesen fremder Addons zur Laufzeit (zuerst RestedXP)
```

In die `.toc` nach den `Goals`-Dateien und vor `Hub.lua`.

## 3. Gespeicherte Daten

```lua
WaymarkDB.settings.budget = 60            -- Minuten: 30, 60 oder 120
WaymarkDB.timing = { [kind] = { avg = Minuten, n = Anzahl Messungen } }
WaymarkDB.active = { key, title, kind, startedAt, char }   -- laufender Vorschlag oder nil
WaymarkDB.skipped = { [key] = <Tag als Zahl> }             -- „heute nicht“, gilt bis zum nächsten Tag
```

## 4. Timing.lua

- Vorgaben je Art in Minuten (eigene Schätzwerte, als Annahme kommentiert): quest 15, dungeon 45, craft 10, gather 20, travel 10, buy 5, sell 5, level 30, other 2.
- `ns.Timing.estimate(kind, eigenerWert)` → Minuten: eigener Wert des Schritts, sonst gelernter Durchschnitt (ab 2 Messungen), sonst Vorgabe.
- `ns.Timing.record(kind, minuten)`: gleitender Durchschnitt (neuer Wert zählt 30 %), Messungen unter 0,5 und über 240 Minuten verwerfen.
- `ns.Timing.learned()` → Liste für die Anzeige („Dungeon: bei dir im Schnitt 52 Minuten, 4 Messungen“).

## 5. Planner.lua

**Kandidaten** (jeder: `{ key, title, reason, kind, minutes, benefit, source = "goal"|"treasure"|"bridge", goalTitle, char, questID }`):

- alle Einträge aus `ns.Goals.openSteps()` für den aktuellen Charakter. Bei Zielen mit Reihenfolge (Questreihe) nur der nächste offene Schritt.
- aus `ns.Treasures.find()` für den aktuellen Charakter: Quest-Starter (kind quest, 5 Minuten, benefit 60), Ausrüstung anlegen (other, 1, 70), Rezept lernen (other, 1, 55), Material verarbeiten (craft, Schätzwert, 50), Wertvolles verkaufen (sell, Schätzwert, 30–60 nach Wert), an anderen Charakter schicken (other, 5, 40). Gleichartige kleine Schätze zu einem Kandidaten bündeln („3 Stücke anlegen“).
- Stufe unter 60: ein Kandidat „Weiter leveln“ (kind level). Ist RestedXP geladen, heißt er „Weiter leveln mit RestedXP“ und nennt, wenn lesbar, Guide und Schritt (über `ns.Bridges.restedxp()`).
- Übersprungene (`skipped` von heute) und der gerade laufende Vorschlag kommen nicht erneut.

**Bewertung:** `wert = benefit / minutes`. Schritte von Zielen, die weiter oben in der Zielliste stehen, bekommen einen Aufschlag (erstes Ziel ×1,3, zweites ×1,15). Kandidaten mit 1–2 Minuten („Kleinkram“) kommen immer zuerst, gebündelt als Block „Schnell erledigt“.

**Budget füllen:** nach Wert absteigend einsortieren, solange die Summe ≤ Budget ist. Was nicht mehr passt, kommt in die Liste „Passt heute nicht mehr hinein“ mit Grund („dauert etwa 45 Minuten“). Passt gar nichts (z. B. nur ein Dungeon bei 30 Minuten), das sagen und das nächstgrößere Budget vorschlagen. „Weiter leveln“ füllt als letzter Eintrag die Restzeit auf, wenn mindestens 10 Minuten übrig sind.

**Ergebnis:** `ns.Planner.plan()` → `{ budget, used, quick = {…}, items = {…}, rest = {…}, empty = Grund-Schlüssel oder nil }`, zwischengespeichert bis `invalidate()` (ausgelöst von Goals, Treasures, Budgetwechsel, Start/Ende eines Vorschlags, Sprachwechsel). Im Kampf: Zwischenspeicher zurückgeben, nichts lesen.

**Starten und Beenden:**
- `ns.Planner.start(key)`: setzt `WaymarkDB.active`, zeigt den Tracker. Für Kandidaten mit `questID`: geschützt versuchen, die Quest vom Spiel verfolgen zu lassen (`C_SuperTrack.SetSuperTrackedQuestID`, sonst `C_QuestLog.AddQuestWatch`; nur wenn die Quest im Log ist). Als Annahme kommentieren.
- `ns.Planner.finish(done)`: misst die Zeit (`time() - startedAt`, in Minuten) und ruft bei `done = true` `ns.Timing.record`. Abbrechen misst nicht.
- Selbst erkennen: Ist der laufende Vorschlag nach einer Neuauswertung nicht mehr offen (Schritt erledigt, Schatz verschwunden), gilt er als erledigt und wird gemessen. Eine Chat-Zeile sagt das.
- Ein Vorschlag läuft über Ausloggen hinweg weiter; nach mehr als 4 Stunden ohne Abschluss wird er ohne Messung beendet.
- `ns.Planner.skip(key)`: „heute nicht“.

## 6. Bridges.lua

`ns.Bridges.restedxp()` → `nil`, wenn RestedXP nicht geladen ist, sonst `{ loaded = true, guide = Name oder nil, step = Zahl oder nil }`. Alles geschützt, nichts verändern, nur lesen. Die Namen der Stellen, an denen RestedXP seinen Stand hält, sind **nicht geprüft** (vermutet: globale Tabelle `RXPGuides` mit `currentGuide.name` oder `currentGuide.displayName`, gespeicherte Daten `RXPCData.currentStep`): mehrere Wege nacheinander versuchen, jeden als Annahme kommentieren. Lässt sich nichts lesen, bleibt es bei `{ loaded = true }`. Die Diagnose nutzt dieselbe Funktion und hält fest, welcher Weg geklappt hat.

## 7. Tracker.lua

Kleines, verschiebbares Fenster „Jetzt dran“ (etwa 260 × 70), Position gemerkt: Titel des Vorschlags, laufende Zeit in Minuten, Schaltflächen „Erledigt“ und „Abbrechen“, Klick auf den Titel öffnet das Hauptfenster. Es bleibt im Kampf sichtbar, liest dort aber nichts und rechnet nur mit `time()`. Die Zeitanzeige aktualisiert höchstens alle 10 Sekunden. In den Einstellungen abschaltbar („Kleines Fenster ‚Jetzt dran‘ zeigen“); ohne Tracker läuft die Messung trotzdem.

## 8. Fenster (Hub.lua)

Reiter **Heute**, von oben nach unten:

1. Ein Satz, wofür der Reiter ist.
2. Zeitbudget als drei Schaltflächen „30 Minuten“, „60 Minuten“, „2 Stunden“, die gewählte hervorgehoben.
3. Läuft gerade ein Vorschlag: ein Kasten „Jetzt dran“ mit Zeit und denselben Schaltflächen wie im Tracker.
4. Block **„Schnell erledigt“** (falls vorhanden) mit den Kleinigkeiten.
5. **Die Reihenfolge:** nummerierte Zeilen mit Titel, einem Satz „warum jetzt“ (Ziel oder Schatz), geschätzten Minuten und den Schaltflächen „Los“ und „Heute nicht“. Darunter „Zusammen etwa 55 von 60 Minuten.“
6. Eingeklappt **„Passt heute nicht mehr hinein“** mit Grund je Zeile.
7. Klein am Ende: „So schätze ich die Zeit“ mit den gelernten Werten, damit klar ist, woher die Minuten kommen.

Leere Zustände: kein Ziel gewählt und keine Schätze → „Wähle im Reiter ‚Stand‘ ein Ziel, dann plane ich deinen Abend.“ mit Schaltfläche dorthin; alles erledigt → „Für heute ist nichts offen.“; Daten fehlen (Bank, Post, Berufsfenster nie geöffnet) → der passende nächste Schritt wie in „Schätze“.

Minuten immer als ganze Zahl, Mehrzahl und Einzahl in beiden Sprachen richtig. Geschätzte Zeiten heißen überall „etwa“.

## 9. Prüfen ohne Spiel

Bisherige Prüfpunkte bleiben. Neue Abläufe (Varianten „modern“ und „alt“, wo sinnvoll „nothing“):

1. Budget 30/60/120: Summe der Reihenfolge nie über dem Budget; größere Budgets enthalten mindestens so viel wie kleinere; Reihenfolge nach Wert; Aufschlag für das oberste Ziel wirkt.
2. Kleinkram steht im Block „Schnell erledigt“ und wird gebündelt.
3. Nichts passt → Hinweis mit nächstgrößerem Budget. „Weiter leveln“ füllt Restzeit ab 10 Minuten, darunter nicht; bei Stufe 60 gar nicht.
4. Questreihe: nur der nächste offene Schritt ist Kandidat.
5. Start, Erledigt, Abbrechen, „Heute nicht“ (gilt bis zum nächsten Tag, danach wieder da); selbst erkanntes Erledigen misst die Zeit; über 4 Stunden wird ohne Messung beendet; laufender Vorschlag überlebt ein Neuladen.
6. Lernen: Vorgabe → nach zwei Messungen der Durchschnitt; Ausreißer werden verworfen; die Schätzung im Plan ändert sich.
7. RestedXP: nicht geladen; geladen ohne lesbaren Stand; geladen mit Stand über jeden der vermuteten Wege; RestedXP-Tabelle wirft beim Lesen einen Fehler → kein Lua-Fehler.
8. Quest verfolgen: Funktion fehlt, wirft Fehler, Quest nicht im Log → kein Lua-Fehler.
9. Kampf und geheime Werte in allen neuen Abläufen; Tracker rechnet im Kampf weiter, liest aber nichts (Lesezähler des Mocks bleibt gleich).
10. Fenster: Reiter „Heute“ mit leerem Plan, mit 3 und mit 40 Kandidaten, Budget umschalten, „Los“/„Heute nicht“ klicken, Tracker bedienen, in allen drei Varianten, beide Sprachen, keine unbekannten Methoden.

Version auf 0.3.0 in `.toc` und `ns.version`. `CHANGELOG.md` nicht ändern.

## 10. Abnahme

Wie bisher: `npm run check` ohne Fehler, kein Text außerhalb von `Locale.lua`, kein Lesen im Kampf, jede Annahme markiert, nichts aus fremden Addons, RestedXP wird nur gelesen und nie verändert.
