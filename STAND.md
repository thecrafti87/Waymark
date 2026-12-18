# Stand Waymark (im Spiel: GoalHub) – 18.12.2026

Ziel: WoW-Addon für World of Warcraft: Forever (Interface 16001), das Ziele, Farmrunden und Taschen in einem Fenster bündelt.
Version: 0.27.0 ist im Spiel installiert (Spieltest offen).
Zweig: `feat/0.7.0-modern-warm` (Hauptordner, 0.27.0 zusammengeführt am 18.12.2026, nicht gepusht). 0.28.0 entsteht auf `claude/ruf-rechner` (Worktree `av-bis-ehrfuerchtig`).

## Läuft
- 0.28.0: Ruf-Rechner für alle anderen Fraktionen (Umsetzung läuft).

## Nächste Schritte
1. 0.27.0: Benni testet im Spiel.
2. 0.28.0: Ruf-Rechner für alle anderen Fraktionen (Wunsch von Benni, 18.12.2026), ebenfalls direkt am Ziel:
   - Gegner: „noch ca. X Gegner“, gemessen je Gegnerart. Geben Gegner nur bis zu einer Stufe Ruf, rechnet die Zeile nur bis dorthin.
   - Abgaben: „noch X Stück“, auf ganze Abgaben aufgerundet, abzüglich Taschenbestand.
   - Gemessenes geht vor festen Werten. Feste Werte nur mit Quelle, sonst „Schätzung“ oder weglassen.
   - Einmalige Quests und Rufboni nicht in den Schnitt mischen.
3. 0.29.0: Beutewürfe (Wunsch von Benni, 18.12.2026): live im Würfelfenster des Spiels zwei Zahlen, wie viele „Bedarf“ und wie viele „Gier“ gewählt haben. Beim Draufzeigen die Namen.
   - Geht voraussichtlich live: `C_LootHistory.GetSortedInfoForDrop(encounterID, lootListKey)` liefert je Spieler Name und Wahl (0/1 Bedarf, 3 Gier, 4 offen, 5 Passen), Ereignis `LOOT_HISTORY_UPDATE_DROP`. Würfelfenster des Spiels: `GroupLootFrame` (im Spiel prüfen).
   - Offen: Die Zuordnung Würfelfenster (rollID) zu Beute ist nirgends beschrieben, bei zwei gleichen Gegenständen nicht raten. Chatmeldungen können in Instanzen im Kampf geheim sein, dann nach dem Kampf nachlesen. Keinen fremden Code übernehmen.
   - Kampf-Ausnahme: Benni hat am 18.12.2026 über die Zentrale zugestimmt („Ja, beides ok“). Sie gilt nur für das Mitlesen der Beutewürfe. Sonst liest GoalHub im Kampf weiter nichts.

## Offen für Benni
- 0.26.0 und 0.27.0 im Spiel testen.

## Entscheidungen
- Startwerte je Match sind Richtwerte aus Spielerberichten (Alteractal 900, Warsongschlucht 70, Arathibecken 80), keine amtlichen Werte. Darkspear-Inseln: kein Wert bekannt, also keine Matchzahl vor dem ersten eigenen Match.
- Unter 3 eigenen Matches steht „Schätzung“ dabei.
- Ältere Entscheidungen: Vault, `20 Apps/Waymark/Waymark.md`.

## Prüfbefehle
- Alles: `npm run check` (Lua-Syntax, sechs Sprachen, Probelauf; dauert mehrere Minuten)
- Einzelner Ablauf: `WM_ONLY=<Name des Ablaufs> node tools/smoke.mjs`
- Paket: `npm run package`, ins Spiel kopieren: `powershell -File tools\install.ps1`, danach `/reload`
