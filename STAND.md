# Stand Waymark (im Spiel: GoalHub) – 18.12.2026

Ziel: WoW-Addon für World of Warcraft: Forever (Interface 16001), das Ziele, Farmrunden und Taschen in einem Fenster bündelt.
Version: 0.27.0 ist im Spiel installiert (Spieltest offen).
Zweig: `feat/0.7.0-modern-warm` (Hauptordner, 0.26.0). 0.27.0 liegt auf `claude/av-bis-ehrfuerchtig` (eigener Worktree) und ist noch nicht zusammengeführt.

## Läuft
- Nichts. Fertig: 0.27.0 „noch ca. X AVs/Matches bis Ehrfürchtig“ direkt am Ruf-Ziel, für Alteractal, Warsongschlucht, Arathibecken und Darkspear-Inseln.

## Nächste Schritte
1. 0.27.0: Benni testet im Spiel, danach zusammenführen (Okay von Benni).
2. 0.28.0: Ruf-Rechner für alle anderen Fraktionen (Wunsch von Benni, 18.12.2026), ebenfalls direkt am Ziel:
   - Gegner: „noch ca. X Gegner“, gemessen je Gegnerart. Geben Gegner nur bis zu einer Stufe Ruf, rechnet die Zeile nur bis dorthin.
   - Abgaben: „noch X Stück“, auf ganze Abgaben aufgerundet, abzüglich Taschenbestand.
   - Gemessenes geht vor festen Werten. Feste Werte nur mit Quelle, sonst „Schätzung“ oder weglassen.
   - Einmalige Quests und Rufboni nicht in den Schnitt mischen.
3. 0.29.0: Beutewürfe (Wunsch von Benni, 18.12.2026): live im Würfelfenster des Spiels zwei Zahlen, wie viele „Bedarf“ und wie viele „Gier“ gewählt haben. Beim Draufzeigen die Namen.
   - Geht voraussichtlich live: Forever meldet die Wahl über `C_LootHistory` (Ereignisse `START_LOOT_ROLL`, `LOOT_HISTORY_UPDATE_DROP`). Laut ihren Projektseiten nutzen das schon Group Loot Forever und Undrath Loot Rolls. Im eigenen Spiel ungeprüft. Keinen Code von dort übernehmen.
   - Zu klären: Würfe laufen oft im Kampf, GoalHub liest im Kampf aber nichts. Ausnahme nur für den Würfelzähler braucht Bennis Okay.

## Offen für Benni
- 0.26.0 und 0.27.0 im Spiel testen.
- Okay, 0.27.0 in den Hauptzweig zusammenzuführen (nur lokal, kein Push).
- 0.29.0: Darf der Würfelzähler als einzige Ausnahme auch im Kampf lesen?

## Entscheidungen
- Startwerte je Match sind Richtwerte aus Spielerberichten (Alteractal 900, Warsongschlucht 70, Arathibecken 80), keine amtlichen Werte. Darkspear-Inseln: kein Wert bekannt, also keine Matchzahl vor dem ersten eigenen Match.
- Unter 3 eigenen Matches steht „Schätzung“ dabei.
- Ältere Entscheidungen: Vault, `20 Apps/Waymark/Waymark.md`.

## Prüfbefehle
- Alles: `npm run check` (Lua-Syntax, sechs Sprachen, Probelauf; dauert mehrere Minuten)
- Einzelner Ablauf: `WM_ONLY=<Name des Ablaufs> node tools/smoke.mjs`
- Paket: `npm run package`, ins Spiel kopieren: `powershell -File tools\install.ps1`, danach `/reload`
