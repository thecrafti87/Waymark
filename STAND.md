# Stand Waymark (im Spiel: GoalHub) – 18.12.2026

Ziel: WoW-Addon für World of Warcraft: Forever (Interface 16001), das Ziele, Farmrunden und Taschen in einem Fenster bündelt.
Version: 0.29.0 ist im Spiel installiert. Benni hat am 18.12.2026 (über die Zentrale) bestätigt, dass er den Ruf-Rechner und die Zahlen am Bedarf- und Gier-Knopf im Spiel gesehen hat. Ob die Zahlen stimmen, ist nicht bestätigt.
Zweig: `feat/0.7.0-modern-warm` (Hauptordner), 0.29.0 zusammengeführt und am 19.12.2026 auf GitHub gepusht (privates Repo). `main` ist dort seit dem 19.12.2026 auf demselben Stand.

## Läuft
- Nichts.

## Nächste Schritte
1. Noch offen im Spiel: Stimmen die Zahlen (AV nach einem Match, Gegner, Abgaben)? Zählt Bedarf/Gier auch im Kampf? Hilfe: `/goalhub diagnose`, Zeilen `bg:runs`, `rep:gains`, `loot:rolls`.

## Offen für Benni
- Nichts.

## Entscheidungen
- Startwerte je Match sind Richtwerte aus Spielerberichten (Alteractal 900, Warsongschlucht 70, Arathibecken 80), keine amtlichen Werte. Darkspear-Inseln: kein Wert bekannt, also keine Matchzahl vor dem ersten eigenen Match.
- Unter 3 eigenen Matches steht „Schätzung“ dabei.
- Kampf-Ausnahme (Benni, 18.12.2026, über die Zentrale: „Ja, beides ok“): Nur der Würfelzähler darf im Kampf lesen, sonst liest GoalHub dort nichts.
- Ruf-Rechner: Gemessenes geht vor. Einziger fester Wert ist die Holzschlundfeste (5 Federn oder 5 Perlen = 50 Ruf, wow-pro.com), als Schätzung gekennzeichnet.
- Würfelzähler: bei zwei gleichen Gegenständen „?“ statt raten.
- Ältere Entscheidungen: Vault, `20 Apps/Waymark/Waymark.md`.

## Prüfbefehle
- Alles: `npm run check` (Lua-Syntax, sechs Sprachen, Probelauf; dauert mehrere Minuten)
- Einzelner Ablauf: `WM_ONLY=<Name des Ablaufs> node tools/smoke.mjs`
- Paket: `npm run package`, ins Spiel kopieren: `powershell -File tools\install.ps1`, danach `/reload`
