# Stand Waymark (im Spiel: GoalHub) – 21.12.2026

Ziel: WoW-Addon für World of Warcraft: Forever (Interface 16001), das Ziele, Farmrunden und Taschen in einem Fenster bündelt.
Version: 0.35.0 ist in WoW Forever installiert und bündelt 0.33 (Verkaufsregeln und Bilanz), 0.34 (Marktbeobachtung) und 0.35 (Farmberater). Spieltest offen.
Zweige: `main` und `feat/0.7.0-modern-warm` auf GitHub mit 0.35.0, letztes Release v0.30.0 (Vorabversion). ZIP nur über PowerShell bauen.

## Läuft
- Fertig. Alle 453 Abläufe in 18 parallelen Gruppen fehlerfrei, Lua 5.1 und sechs Sprachen geprüft. Alle 128 Dateien im Spielordner abgeglichen.

## Nächste Schritte
1. Im Spiel WoW neu starten. Post öffnen, im AH Preise scannen, eigene Auktionen öffnen und `/goalhub handel` prüfen. Bei „Schnell verkaufen“ einen günstigen Posten mit Mindestbestand testen.
2. Benni testet die Klippen-Hilfe: Taste belegen, mit Begleiter tief springen, „Merken“, wiederkommen.
3. `/goalhub diagnose` ansehen: `auction:sell` (Funktionen, Kupfer, Fehlercode), `pet:cliff`, `rep:gains` (`currencies` über 0 heißt: Marken sind eine Währung), `rep:offer`.

## Offen für Benni
- Spieltest von 0.35.0 steht aus. Kein neues GitHub-Release angelegt.

## Entscheidungen
- Startwerte je Match sind Richtwerte aus Spielerberichten (Alteractal 900, Warsongschlucht 70, Arathibecken 80), keine amtlichen Werte. Darkspear-Inseln: kein Wert bekannt, also keine Matchzahl vor dem ersten eigenen Match.
- Unter 3 eigenen Matches steht „Schätzung“ dabei.
- Kampf-Ausnahme (Benni, 18.12.2026, über die Zentrale: „Ja, beides ok“): Nur der Würfelzähler darf im Kampf lesen, sonst liest GoalHub dort nichts.
- Ruf-Rechner: Gemessenes geht vor. Einziger fester Wert ist die Holzschlundfeste (5 Federn oder 5 Perlen = 50 Ruf, wow-pro.com), als Schätzung gekennzeichnet.
- Würfelzähler: bei zwei gleichen Gegenständen „?“ statt raten.
- Marken: nur gemessener Ruf (zwei gleiche Abgaben außerhalb des Schlachtfelds), kein Richtwert. Nur Marken in den Taschen, die beste Abgabe, nie mehrere addiert.
- Ruf-Ziel-Frage: einmal je Charakter und Fraktion, Ziel ist immer Ehrfürchtig.
- Klippen-Hilfe: Addons dürfen keine Zauber auslösen, darum eine Taste (sicherer Knopf). Nie PetAbandon oder PetDismiss. Im Kampf gibt die Taste das Tier nicht frei.
- Begleiter brauchen in Forever kein Futter (Benni, 19.12.2026): keine Futter- oder Zufriedenheitshilfe bauen.
- Schnell verkaufen (Benni, 20.12.2026): GoalHub darf einstellen, aber nur einen Posten je Klick oder Tastendruck. Kaufen und Bieten nie. Was unter den Verkaufsschutz fällt, kommt nicht in die Liste.
- Handelszentrale: Schnäppchen ab 50 % und 10 Silber Abstand nach Gebühr. Drei frühere Scan-Tage desselben Wegs, aktueller Scan höchstens 60 Minuten alt. Verkäufe nur aus erkennbaren AH-Briefen, maximal 500 Belege. Farmprognosen sind Schätzungen.
- Ausrüstung: Suche mit Stufe und Zusatz 0 (so verlangt es SendSellSearchQuery), gezählt wird nur die eigene Variante.
- Ältere Entscheidungen: Vault, `20 Apps/Waymark/Waymark.md`.

## Prüfbefehle
- Alles: `npm run check` (Lua-Syntax, sechs Sprachen, Probelauf; dauert mehrere Minuten)
- Einzelner Ablauf: `WM_ONLY=<Name des Ablaufs> node tools/smoke.mjs`
- Paket: `npm run package`, ins Spiel kopieren: `powershell -File tools\install.ps1`, bei neuen Dateien WoW neu starten
