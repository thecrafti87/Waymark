# Waymark 0.5.0 – Erinnerungen und Bewertung für alle Klassen

Verbindlicher Bauauftrag für 0.5.0. Es gelten weiter die Aufbau-Dokumente 0.1.0 bis 0.4.0 (Rahmen, Verbote) und `CLAUDE.md`. Diese Fassung hat zwei Teile.

## Teil A: Erinnerungen

### A1. Was es kann

Waymark erinnert an Dinge, die verfallen oder wieder bereit sind, über alle eigenen Charaktere. Die Erinnerungen stehen im Reiter „Heute“ ganz oben im Block **„Nicht vergessen“**, fließen als Kandidaten in die Reihenfolge ein und ergeben beim Einloggen eine einzige Chat-Zeile.

### A2. Neue Dateien

```
Waymark/Reminders/Engine.lua      Verwaltung, Liste, Kurzbericht
Waymark/Reminders/Mail.lua        Post läuft ab
Waymark/Reminders/Cooldowns.lua   Abklingzeiten der Berufe
Waymark/Reminders/Lockouts.lua    Raid-IDs
Waymark/Reminders/Upkeep.lua      Haltbarkeit, Munition
```

In die `.toc` nach den `Actions`-Dateien und vor `Hub.lua`.

### A3. Gespeicherte Daten

Je Charakter im Bestand zusätzlich: `mailExpiry = { { expiresAt = Zeit, sender = Text oder nil, hasItems = bool, money = Zahl } , … }`, `cooldowns = { { name, readyAt = Zeit } , … }`, `lockouts = { { name, resetAt = Zeit, raid = bool } , … }`. Einstellungen: `settings.reminders = { mail = true, cooldowns = true, lockouts = true, upkeep = true, loginSummary = true }`.

### A4. Engine

`ns.Reminders.register(def)`, `ns.Reminders.list()` → sortierte Liste `{ key, text, char, due = Zeit oder nil, urgent = bool, kind, minutes, benefit, forMe = bool }`, geschützt je Quelle, zwischengespeichert. Erinnerungen für den aktuellen Charakter mit `kind` und `minutes` sind Kandidaten für den Planer (`ns.Planner` nimmt sie auf, dringende mit Aufschlag); Erinnerungen für andere Charaktere stehen nur im Block „Nicht vergessen“ („Logge dich mit Nadelfein ein“). Eine Erinnerung lässt sich mit „Erledigt“ für diesen Fall wegklicken (`WaymarkDB.dismissed[key] = Zeit`, Schlüssel enthält das Fälligkeitsdatum, damit die nächste wieder erscheint).

### A5. Die Erinnerungen

- **Post läuft ab.** Am offenen Briefkasten je Brief die Restlaufzeit merken (`GetInboxHeaderInfo`: 7. Rückgabe `daysLeft`, als Annahme kommentieren) als festes Datum. Erinnern ab 3 Tagen vor Ablauf, dringend ab 1 Tag: „Post bei Nadelfein verfällt in 2 Tagen (mit Anhängen)“. Briefe ohne Anhang und ohne Geld nicht erinnern.
- **Abklingzeiten der Berufe.** Beim Öffnen des Berufsfensters Rezepte mit Abklingzeit merken (`C_TradeSkillUI.GetRecipeCooldown(recipeID)` bzw. `GetTradeSkillCooldown(i)`, geschützt) als Bereit-Zeitpunkt. Erinnern, sobald bereit: „Bei Nadelfein ist ‚X‘ wieder bereit.“ Der Rezeptname kommt aus dem Spiel.
- **Raid-IDs.** `RequestRaidInfo()` nach dem Einloggen (geschützt, nicht im Kampf), bei `UPDATE_INSTANCE_INFO` lesen (`GetNumSavedInstances`, `GetSavedInstanceInfo(i)`: Name, ID, verbleibende Sekunden, …, gesperrt, …, Raid ja/nein; als Annahme kommentieren). Keine Erinnerung, sondern Anzeige im Reiter „Stand“ je Charakter: „Diese Woche erledigt: X (frei ab Mittwoch)“. Abgelaufene Einträge fallen weg.
- **Verbrauch.** Nur aktueller Charakter, nur außerhalb des Kampfes, geprüft beim Einloggen, nach Kampfende (entprellt, höchstens einmal je Minute) und beim Händler: Haltbarkeit (`GetInventoryItemDurability(slot)`; Erinnerung, wenn ein Stück unter 20 % oder der Schnitt unter 40 % liegt) und beim Jäger Munition (`GetInventoryItemCount("player", 0)` für den Munitionsplatz, als Annahme kommentieren; Erinnerung unter 200). Planer-Kandidat `kind = "buy"`, 5 Minuten.
- **Kurzbericht beim Einloggen.** 5 Sekunden nach `PLAYER_ENTERING_WORLD` (erstes Mal je Sitzung, nicht im Kampf, sonst danach) eine Chat-Zeile, nur wenn es etwas gibt: „Waymark: 3 Schätze, 1 Brief läuft bald ab, Transmutieren ist bereit. /waymark“. Abschaltbar.

### A6. Fenster

Reiter „Heute“: Block „Nicht vergessen“ über „Schnell erledigt“, dringende zuerst und hervorgehoben, je Zeile „Erledigt“. Reiter „Stand“, Abschnitt „Deine Charaktere“: je Charakter zusätzlich die Zeile zu Raid-IDs und Abklingzeiten. Einstellungen: Abschnitt „Erinnerungen“ mit den fünf Schaltern, je mit einem Satz.

## Teil B: Bewertung für alle Klassen

### B1. Was es kann

„Bessere Ausrüstung“ bewertet nicht mehr nur den Jäger mit eigener Gewichtung. Jede Klasse bekommt mindestens eine eigene, einfache Gewichtung; wo eine Klasse sehr verschiedene Aufgaben hat, wählt der Spieler („Wofür bewertest du?“). Ist Pawn installiert, kann Waymark stattdessen dessen Bewertung nutzen.

### B2. Umsetzung

- Neue Datei `Waymark/Treasures/Weights.lua` mit den Gewichtungen als Daten: je Klasse eine oder mehrere **Rollen** (`id`, `nameKey`, Gewichte je Wert, ob Waffenschaden zählt). Mindestens: Krieger (Schaden, Schutz), Paladin (Heilung, Schutz, Schaden), Jäger (wie bisher), Schurke, Priester (Heilung, Schaden), Schamane (Heilung, Zauberschaden, Nahkampf), Magier, Hexenmeister, Druide (Heilung, Zauberschaden, Katze, Bär). Die Zahlen sind eigene, einfache Faustwerte: im Kopf der Datei und im Fenster ehrlich so benennen, als „Annahme, im Spiel prüfen“ kommentieren. Nichts aus anderen Addons oder von Webseiten übernehmen.
- Die gewählte Rolle je Charakter in `WaymarkDB.chars[key].role`; Vorgabe ist die erste Rolle der Klasse. Auswahl im Reiter „Stand“ beim Charakter („Bewertung: Heilung – ändern“) und im Einstellungs-Feld.
- `GearUpgrade.lua` nutzt für jede Klasse die Gewichtung; der Vergleich nach Gegenstandsstufe bleibt nur als Rückfall (beide Stücke Bewertung 0, Werte nicht lesbar). Alle Regeln aus 0.1.0 gelten für alle Klassen (leichtere Rüstungsart nur bei 15 % mehr, wertloses angelegtes Stück, leerer Platz, bestes Stück je Platz).
- Der Grund-Satz nennt die Rolle („einfache Bewertung für Heilung“).
- Für andere eigene Charaktere gilt deren gespeicherte Rolle.
- **Pawn-Brücke** in `Bridges.lua`: `ns.Bridges.pawn()` → `nil` oder `{ loaded = true, value = function(link) → Zahl oder nil }`. Die Funktionsnamen von Pawn sind **nicht geprüft** (vermutet: `PawnGetItemData(link)` und `PawnGetSingleValueFromItem(item, scaleName)` mit der aktiven Skala; mehrere Wege geschützt versuchen, als Annahme kommentieren). Einstellung „Bewertung von Pawn nutzen, wenn installiert“ (Vorgabe aus). Liefert Pawn für einen der beiden Gegenstände nichts, gilt für diesen Vergleich Waymarks eigene Bewertung. Die Diagnose hält fest, ob die Brücke etwas liefert.
- „Raidbereit“ bleibt bei seinen Faustregeln für „schwach“.

## Prüfen ohne Spiel

Bisherige Prüfpunkte bleiben. Neue Abläufe (Varianten „modern“, „alt“, wo sinnvoll „nothing“):

1. Post: Restlaufzeit wird zum festen Datum; Erinnerung ab 3 Tagen, dringend ab 1 Tag, nach Ablauf weg; leerer Brief nie; anderer Charakter.
2. Abklingzeit: gemerkt, „bereit“ nach Zeitablauf, verschwindet nach erneutem Benutzen.
3. Raid-IDs: gelesen, im Reiter „Stand“ sichtbar, fallen nach dem Zurücksetzen weg.
4. Verbrauch: Schwellen für Haltbarkeit und Munition, nur außerhalb des Kampfes, höchstens einmal je Minute.
5. Kurzbericht: nur einmal je Sitzung, nur wenn es etwas gibt, abschaltbar, im Kampf verschoben.
6. Wegklicken gilt nur für diesen Fall; die nächste Fälligkeit erscheint wieder.
7. Planer nimmt Erinnerungen auf, dringende zuerst; Erinnerungen anderer Charaktere sind keine Kandidaten.
8. Gewichtung: je Klasse und Rolle mindestens ein Fund und ein Nicht-Fund (z. B. Heiler-Stück für Schutz-Krieger kein Fund); Rollenwechsel ändert die Funde; anderer Charakter mit eigener Rolle; Rückfall auf Gegenstandsstufe nur in den genannten Fällen.
9. Pawn: nicht geladen; geladen und liefert Werte; liefert nur für ein Stück etwas; wirft Fehler; Einstellung aus.
10. Schalter aus → Quelle tut nichts. Kampf, geheime Werte, fehlende Schnittstellen in allen neuen Abläufen; Fenster in allen drei Varianten; beide Sprachen; keine unbekannten Methoden.

Version auf 0.5.0. `CHANGELOG.md` nicht ändern.
