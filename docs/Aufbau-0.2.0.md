# Waymark 0.2.0 – Reiter „Stand“ mit Zielen

Verbindlicher Bauauftrag für 0.2.0. Es gelten weiter alle Regeln aus `docs/Aufbau-0.1.0.md` (Abschnitt 2 „Rahmen“ und Abschnitt 8 „Verbote“) und aus `CLAUDE.md`. Dieses Dokument beschreibt nur, was dazukommt oder sich ändert.

## 1. Was 0.2.0 kann

Der neue Reiter **Stand** beantwortet „Wo stehe ich, was fehlt?“. Der Spieler wählt Ziele, Waymark zeigt je Ziel einen Balken und die Liste „das fehlt noch“. Der bisherige Reiter „Bestand“ geht im Reiter „Stand“ auf (Abschnitt „Deine Charaktere“). Reiter danach: **Schätze**, **Stand**.

Jeder offene Schritt eines Ziels trägt schon die Angaben, die der Abendplaner in 0.3.0 braucht (Art des Schritts, geschätzte Minuten, Nutzen).

## 2. Neue Dateien

```
Waymark/Goals/Engine.lua       Verwaltung der Ziele
Waymark/Goals/RaidReady.lua    Ziel „Raidbereit“
Waymark/Goals/Profession.lua   Ziel „Beruf ausbauen“
Waymark/Goals/Gold.lua         Ziel „Gold sparen“
Waymark/Goals/Reputation.lua   Ziel „Ruf verbessern“
Waymark/Goals/AltLevel.lua     Ziel „Twink nachziehen“
```

In die `.toc` nach den `Treasures`-Dateien und vor `Hub.lua` eintragen. `tools/package.mjs` und die Prüfungen müssen den neuen Ordner mit erfassen.

## 3. Gespeicherte Daten

Ergänzen (Schema bleibt 1, fehlende Felder beim Laden anlegen):

```lua
WaymarkDB.goals = {
  -- Liste der gewählten Ziele, Reihenfolge = Reihenfolge im Fenster
  { id = "raidready", char = "Name-Realm" },
  { id = "profession", char = "Name-Realm", param = "Lederverarbeitung", target = 300 },
  { id = "gold", char = "*", target = 10000000 },          -- "*" = ganzes Konto, Kupfer
  { id = "reputation", char = "Name-Realm", param = <factionID>, target = <standing 1..8> },
  { id = "altlevel", char = "Name-Realm", target = 60 },
}
WaymarkDB.settings.goalsSeeded = true   -- einmaliger Startvorschlag ist erfolgt
```

Im Bestand je Charakter zusätzlich speichern (Snapshot.lua): `questsDone = { [questID] = true }` nur für die Quest-Nummern, nach denen ein Ziel fragt (über `ns.Goals.wantedQuests()`), sowie bei `reputations` zusätzlich `value`, `min`, `max` (Fortschritt innerhalb der Stufe), wenn lesbar.

## 4. Goals/Engine.lua

- `ns.Goals.register(def)` mit `def = { id, order, titleKey, explainKey, scope = "char"|"account", options = function(ctx) → Liste wählbarer Ausprägungen, evaluate = function(goal, ctx) → Ergebnis, wantedQuests = optionale Liste }`.
- Ergebnis von `evaluate`: `{ title, progress = 0…1, done = bool, summary, steps = { … }, note = optionaler Hinweis-Schlüssel, unavailable = optionaler Grund-Schlüssel }`.
- Schritt: `{ key, title, done, detail, hint, kind = "quest"|"dungeon"|"craft"|"gather"|"travel"|"buy"|"sell"|"level"|"other", estMinutes = Zahl oder nil, benefit = 0…100 }`. `hint` nennt in einem Satz, was zu tun ist.
- `ns.Goals.list()` → gewählte Ziele mit Ergebnis (geschützt ausgewertet, zwischengespeichert bis `ns.Goals.invalidate()`; Snapshot und Sprachwechsel rufen `invalidate` auf). Wirft ein Ziel einen Fehler, bekommt nur dieses Ziel den Zustand „gerade nicht möglich“.
- `ns.Goals.add(goal)`, `remove(index)`, `move(index, richtung)`, `available(ctx)` (alle wählbaren Ziele mit ihren Ausprägungen; schon gewählte nicht doppelt anbieten).
- `ns.Goals.openSteps()` → alle offenen Schritte aller Ziele als flache Liste mit Verweis aufs Ziel (für 0.3.0).
- Ziele gelten je Charakter. Ausgewertet wird aus dem gespeicherten Bestand, damit auch Ziele anderer Charaktere sichtbar sind (mit Alter der Daten). Im Kampf: nichts lesen, Zwischenspeicher zurückgeben.
- Startvorschlag: Beim ersten Öffnen von „Stand“ ohne gewählte Ziele einmalig (`goalsSeeded`) das Ziel „Raidbereit“ für den aktuellen Charakter anlegen und das im Fenster in einem Satz sagen. Danach nie wieder von selbst etwas anlegen.

## 5. Die Ziele

### RaidReady – „Raidbereit“

Vier Blöcke, je mit eigenem Anteil am Balken:

1. **Stufe 60** (25 %). Schritt offen, solange `level < 60`: `kind = "level"`.
2. **Zugang zu Onyxia** (25 %). Erfüllt, wenn das Drakefire-Amulett (Gegenstand 16309) in Taschen oder Bank liegt. Sonst die Questreihe als Schritte, je nach Fraktion, geprüft über `questsDone`:
   - Horde: 4903, 4941, 4974, 6566, 6567, 6568, 6569, 6570, 6584, 6582, 6583, 6585, 6601, 6602.
   - Allianz: 4182, 4183, 4184, 4185, 4186, 4223, 4224, 4241, 4242, 4264, 4282, 4322, 6402, 6403, 6501, 6502.
   - Diese Nummern stammen aus Classic-Wissen und sind für Forever **nicht geprüft**: im Code als „Annahme, im Spiel prüfen“ kommentieren. Questnamen nie mitliefern; den Namen zur Laufzeit über `Compat.questTitle(id)` holen, sonst „Schritt N der Questreihe“. Sind alle Nummern der Reihe im Spiel unbekannt (kein Titel lesbar und keine erledigt), die Reihe nicht als Schritte zeigen, sondern einen einzigen Schritt „Drakefire-Amulett besorgen“ mit dem ehrlichen Hinweis, dass Waymark die Questreihe in dieser Spielfassung nicht kennt.
   - Nur der nächste offene Schritt ist „dran“; die späteren stehen eingeklappt als „danach noch N Schritte“.
3. **Ausrüstung** (30 %). Je Ausrüstungsplatz (Kopf, Hals, Schultern, Rücken, Brust, Handgelenke, Hände, Taille, Beine, Füße, zwei Ringe, zwei Schmuck, Waffe, Distanz/Nebenhand je nach Klasse) ein Urteil: „leer“, „schwach“ (Qualität unter selten oder Gegenstandsstufe unter 52) oder „in Ordnung“. Die Schwellen sind eigene, einfache Faustregeln: als Annahme kommentieren und im Fenster ehrlich „Faustregel“ nennen. Anteil = Plätze in Ordnung / alle Plätze. Offene Schritte: je schwachem oder leerem Platz einer, `kind = "dungeon"`, ohne Angabe, woher das Stück kommt (das weiß Waymark nicht). Liegt laut „Schätze“ schon eine Verbesserung für den Platz in Tasche oder Bank, sagt der Schritt das („liegt schon in deiner Bank“) und ist `kind = "other"` mit `estMinutes = 1`.
4. **Berufe** (20 %). Je gespeichertem Hauptberuf `rank / 300`. Offen, solange unter 300: `kind = "craft"`. Ohne Berufe: Block entfällt, die anderen Anteile werden hochgerechnet.

### Profession – „Beruf ausbauen“

Ausprägungen: je gespeichertem Beruf des Charakters, Zielwerte 150, 225, 300 (nur Werte über dem aktuellen Rang). Fortschritt `rank / target`. Ein offener Schritt mit dem, was Waymark weiß: Gibt es gemerkte Rezepte in Orange oder Gelb mit vorhandenem Material (Regel „Material“), nennt der Schritt das erste davon; sonst der Hinweis, das Berufsfenster zu öffnen.

### Gold – „Gold sparen“

Ausprägungen: 100, 500, 1 000 Gold, für „diesen Charakter“ oder „das ganze Konto“. Fortschritt = vorhandenes Gold / Ziel. Offene Schritte: Liegt laut „Schätze“ Wertvolles zum Verkaufen bereit, ein Schritt „Verkaufe, was in Schätze steht: zusammen etwa X“ (`kind = "sell"`). Sonst kein Schritt, nur der Stand.

### Reputation – „Ruf verbessern“

Ausprägungen: je gespeicherter Fraktion des Charakters die nächsthöhere Stufe bis „Ehrfürchtig“. Fortschritt aus `standing` und, wenn lesbar, `value/min/max`. Kein Wissen, wie man den Ruf bekommt: ein Schritt ohne `estMinutes`, der das ehrlich sagt.

### AltLevel – „Twink nachziehen“

Ausprägungen: je anderem gespeichertem Charakter unter Stufe 60 die Ziele 20, 40, 60 (nur über der aktuellen Stufe). Fortschritt `level / target`. Ein Schritt `kind = "level"`.

## 6. Fenster (Hub.lua)

- Reiter: **Schätze**, **Stand**. „Bestand“ entfällt als eigener Reiter.
- Reiter **Stand**, von oben nach unten:
  1. Ein Satz, wofür der Reiter ist.
  2. **Deine Ziele:** je Ziel eine Karte mit Titel, Charakter (wenn nicht der aktuelle), Balken mit Prozent, Zusammenfassung in einem Satz. Klick klappt die Schritte auf: erledigte abgehakt und blass, der nächste offene hervorgehoben mit seinem Hinweis-Satz. An der Karte kleine Schaltflächen „nach oben“, „nach unten“, „entfernen“ (mit Rückfrage), jeweils mit Tooltip.
  3. Schaltfläche **„Ziel hinzufügen“**: öffnet eine Auswahl (eigenes Feld, kein UIDropDownMenu) mit den wählbaren Zielen, je mit einem Satz Erklärung; danach bei Bedarf die Ausprägung (Beruf, Fraktion, Betrag, Charakter).
  4. **Deine Charaktere:** der Inhalt des bisherigen Reiters „Bestand“, zusätzlich oben eine Zeile „Gold auf allen Charakteren zusammen: X“.
- Leerer Zustand ohne Ziele: „Du hast noch kein Ziel gewählt. Mit einem Ziel zeige ich dir, was dir dafür noch fehlt.“ plus die Schaltfläche.
- Daten eines anderen Charakters, die älter als 7 Tage sind: Hinweis an der Karte („Stand von vor 9 Tagen – logge dich mit Nadelfein ein, dann stimmt es wieder“).
- Der Reiter scrollt als Ganzes (Mausrad und sichtbarer Schieberegler wie in „Schätze“). Die Liste baut sich aus wiederverwendeten Zeilen auf; aufgeklappte Karten ändern die Höhe.
- Alle neuen Texte in `Locale.lua`, Deutsch und Englisch. Geldbeträge über `ns.formatMoney`.

## 7. Prüfen ohne Spiel

`npm run check` muss weiter durchlaufen, alle bisherigen Prüfpunkte bleiben bestehen. Neue Abläufe im Probelauf, in den Varianten „modern“ und „alt“ (und wo sinnvoll „nothing“):

1. Startvorschlag: einmalig „Raidbereit“, nach Entfernen kein erneutes Anlegen.
2. Raidbereit: je Block ein Fall „erfüllt“ und „offen“; Amulett in der Bank erfüllt den Zugang; Horde- und Allianz-Reihe; alle Quest-Nummern unbekannt → ein einzelner ehrlicher Schritt; Ausrüstung leer/schwach/in Ordnung; Verbesserung liegt schon in der Bank; ohne Berufe werden die Anteile hochgerechnet; Balken nie unter 0 oder über 1.
3. Beruf, Gold (Charakter und Konto), Ruf, Twink: je ein erfülltes und ein offenes Ziel; Ziel über dem Erreichbaren wird nicht angeboten.
4. Ziele hinzufügen, verschieben, entfernen; dasselbe Ziel nicht doppelt; gespeicherte Ziele überleben ein Neuladen; ein Ziel für einen vergessenen Charakter verschwindet sauber.
5. Ziel eines anderen Charakters aus gespeicherten Daten, mit Alters-Hinweis ab 7 Tagen.
6. Ein Ziel wirft einen Fehler → nur dieses Ziel „gerade nicht möglich“, die anderen bleiben.
7. Kampf, geheime Werte, fehlende Schnittstellen (keine Berufe lesbar, kein Ruf lesbar, `IsQuestFlaggedCompleted` fehlt): kein Lua-Fehler, verständlicher Hinweis.
8. Fenster: Reiter „Stand“ mit 0, 1 und 12 Zielen, Karten auf- und zuklappen, Auswahl „Ziel hinzufügen“ durchklicken, in allen drei Varianten; beide Sprachen ohne Text in eckigen Klammern; die Methodenliste des Mocks meldet keine unbekannten Methoden.
9. `openSteps()` liefert für jeden offenen Schritt `kind` und `benefit`.

Version: `.toc` und `ns.version` auf 0.2.0. `CHANGELOG.md` nicht ändern (macht ein anderer Schritt); `npm run package` darf deshalb wegen der Versionsprüfung fehlschlagen, das im Bericht nennen.

## 8. Abnahme

Wie in 0.1.0: `npm run check` ohne Fehler, kein Text außerhalb von `Locale.lua`, kein Lesen im Kampf, jede Annahme über Forever als „Annahme, im Spiel prüfen“ markiert, nichts aus fremden Addons.
