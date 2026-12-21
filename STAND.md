# Stand Waymark (im Spiel: GoalHub) – 21.12.2026

Ziel: WoW-Addon für World of Warcraft: Forever (Interface 16001), das Ziele, Farmrunden und Taschen in einem Fenster bündelt.
Version: 0.36.0 im getrennten Prüfzweig `codex/gold-farmberater`. In WoW Forever bleibt 0.35.1 installiert. Die 134 Dateien der Testfassung sind als ZIP und in einem leeren Testordner geprüft.
Zweige: `main` und `feat/0.7.0-modern-warm` auf GitHub mit 0.35.0, letztes Release v0.30.0 (Vorabversion). ZIP nur über PowerShell bauen.

## Läuft
- 0.36.0 vergleicht Farmplätze nach Ertrag im eigenen Zeitbudget, inkl. Weg, Kosten, Glücksfunden und freiwilligem Import über `tools/Marktpreise.html`. Gesamtprüfung bestanden (159.403 Prüfpunkte, 0 Fehler). Farmtests und Simulator bestanden, im Spiel ungeprüft.
- 0.35.1 korrigiert die Suche nach der genauen Ausrüstungsvariante. Der echte Verkaufstest ist noch offen.

## Nächste Schritte
- Nach Freigabe `codex/gold-farmberater` in `codex/handel` übernehmen und 0.36.0 installieren. WoW ganz neu starten und `/goalhub farm plan` mit zwei Zielen, Reise, Vorräten und Preisimport testen. Prüfliste in `docs/Farmberater.md`.
1. Außerhalb des Kampfs `/reload`, dann am AH die runenverzierten Lederarmschienen in „Schnell verkaufen“ prüfen. Erscheinen Menge 1, Stückpreis und „Einstellen und weiter“? Post, eigene Auktionen und `/goalhub handel` ebenfalls testen.
2. Benni testet die Klippen-Hilfe: Taste belegen, mit Begleiter tief springen, „Merken“, wiederkommen.
3. `/goalhub diagnose` ansehen: `auction:sell` (Funktionen, Kupfer, Fehlercode), `pet:cliff`, `rep:gains` (`currencies` über 0 heißt: Marken sind eine Währung), `rep:offer`.

## Offen für Benni
- Freigabe zur Übernahme und Installation von 0.36.0 steht aus.
- In 0.35.0 kam bei der Ausrüstungssuche keine Antwort. Live-Test der Korrektur offen. Kein neues GitHub-Release angelegt.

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
- Ausrüstung ab 0.35.1 über SendSearchQuery mit dem genauen Taschenschlüssel suchen. Antworten anderer Varianten und unklare Schlüssel sperren. Keine automatische Auktion beim Prüfen.
- 0.36.0: Öffentliche Angebote über `tools/Marktpreise.html` nur auf Wunsch für den Berater, höchstens 24 Stunden. Kein Einfluss auf Auktionen. Wege je Richtung und Charakter. Unbekannte Wege bleiben außerhalb der Rangfolge.
- Ältere Entscheidungen: Vault, `20 Apps/Waymark/Waymark.md`.

## Prüfbefehle
- Alles: `npm run check` (Lua 5.1, sechs Sprachen, Probelauf und Farmtests). Gezielt: `npm run check:farm` und `node tools/simulator/selbsttest.mjs`.
- Einzelner Ablauf: `WM_ONLY=<Name des Ablaufs> node tools/smoke.mjs`
- Paket: `npm run package`, ins Spiel kopieren: `powershell -File tools\install.ps1`, bei neuen Dateien WoW neu starten
