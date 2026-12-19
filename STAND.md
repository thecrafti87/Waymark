# Stand Waymark (im Spiel: GoalHub) – 19.12.2026

Ziel: WoW-Addon für World of Warcraft: Forever (Interface 16001), das Ziele, Farmrunden und Taschen in einem Fenster bündelt.
Version: 0.30.0 ist im Spiel installiert (Marken beim Schlachtfeld-Ruf, Ruf-Ziel mit einem Klick), Spieltest offen. Ruf-Rechner und Würfelzahlen aus 0.29.0 hat Benni am 18.12.2026 im Spiel gesehen, ob die Zahlen stimmen, ist nicht bestätigt.
Zweig: `feat/0.7.0-modern-warm` (Hauptordner) und `main` stehen auf 0.30.0, beide auf GitHub. Das Repo ist seit 19.12.2026 öffentlich, Release v0.30.0 (Vorabversion) mit ZIP: https://github.com/thecrafti87/Waymark/releases/tag/v0.30.0. ZIP immer über PowerShell bauen (`npm run package`), in Git Bash entsteht keine echte ZIP-Datei.

## Läuft
- Nichts.

## Nächste Schritte
1. Benni testet 0.30.0: ein Schlachtfeld spielen (Frage nach dem Ziel), dieselben Marken zweimal abgeben (Klammer „mit Marken“).
2. Danach `/goalhub diagnose` ansehen: `rep:gains` (`currencies` über 0 heißt: Marken sind eine Währung, dann fehlt die Rechnung noch), `rep:offer`, `bg:runs`, `loot:rolls`.

## Offen für Benni
- Nichts.

## Entscheidungen
- Startwerte je Match sind Richtwerte aus Spielerberichten (Alteractal 900, Warsongschlucht 70, Arathibecken 80), keine amtlichen Werte. Darkspear-Inseln: kein Wert bekannt, also keine Matchzahl vor dem ersten eigenen Match.
- Unter 3 eigenen Matches steht „Schätzung“ dabei.
- Kampf-Ausnahme (Benni, 18.12.2026, über die Zentrale: „Ja, beides ok“): Nur der Würfelzähler darf im Kampf lesen, sonst liest GoalHub dort nichts.
- Ruf-Rechner: Gemessenes geht vor. Einziger fester Wert ist die Holzschlundfeste (5 Federn oder 5 Perlen = 50 Ruf, wow-pro.com), als Schätzung gekennzeichnet.
- Würfelzähler: bei zwei gleichen Gegenständen „?“ statt raten.
- Marken: nur gemessener Ruf (zwei gleiche Abgaben außerhalb des Schlachtfelds), kein Richtwert. Nur Marken in den Taschen, die beste Abgabe, nie mehrere addiert.
- Ruf-Ziel-Frage: einmal je Charakter und Fraktion, Ziel ist immer Ehrfürchtig.
- Ältere Entscheidungen: Vault, `20 Apps/Waymark/Waymark.md`.

## Prüfbefehle
- Alles: `npm run check` (Lua-Syntax, sechs Sprachen, Probelauf; dauert mehrere Minuten)
- Einzelner Ablauf: `WM_ONLY=<Name des Ablaufs> node tools/smoke.mjs`
- Paket: `npm run package`, ins Spiel kopieren: `powershell -File tools\install.ps1`, danach `/reload`
