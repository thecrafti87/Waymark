# Changelog

Versionen im Schema 0.M.P. Neueste oben.

## 0.5.0 – 15.11.2026

- Block „Nicht vergessen“ im Reiter „Heute“: Post läuft bald ab, Abklingzeit eines Berufs ist wieder bereit, Haltbarkeit niedrig, wenig Munition.
- Raid-IDs und Abklingzeiten je Charakter im Reiter „Stand“; Kurzbericht beim Einloggen, abschaltbar.
- Ausrüstungs-Bewertung für alle neun Klassen mit 18 Rollen. Die Gewichte sind eigene, einfache Faustwerte.
- Wahlweise die Bewertung aus Pawn, wenn installiert; standardmäßig aus. Die Schnittstelle zu Pawn ist nur vermutet, nicht geprüft.
- Nur außerhalb des Spiels geprüft (18328 Prüfpunkte, 0 Fehler). Im Spiel noch nicht getestet.

## 0.4.0 – 15.11.2026

- Hilfen dort, wo der Spieler steht: beim Händler „Plunder verkaufen“ und „Kaufen“ für Dinge von der Einkaufsliste; am Briefkasten „In den Brief legen“ für eigene Charaktere, abschicken tut immer der Spieler.
- An der Bank eine Mitnehm-Liste; Einkaufsliste im Reiter „Schätze“; Zusatzzeilen im Gegenstands-Tooltip; Hinweis bei neuem Schatz.
- Eigenes Einstellungs-Feld mit Ankreuzfeldern, jede Hilfe einzeln abschaltbar.
- Nichts im Spiel verändert sich ohne Klick des Spielers, nichts im Kampf. Jede verändernde Handlung läuft durch einen Wächter (Fenster offen, gleiche Sitzung, gleicher Charakter, kein Kampf, kein anderes Fenster offen).
- Bewusst nicht gebaut: Komfort-Funktionen wie in Leatrix Plus (schnelles Plündern, automatisch reparieren, Quests automatisch annehmen).
- Nur außerhalb des Spiels geprüft. Im Spiel noch nicht getestet.

## 0.3.0 – 15.11.2026

- Das Fenster öffnet auf dem Reiter „Heute“. Zeitbudget 30 Minuten, 60 Minuten oder 2 Stunden.
- Reihenfolge aus Zielen und Schätzen, nach Nutzen je Minute; Block „Schnell erledigt“; Liste „Passt heute nicht mehr hinein“.
- Kleines Fenster „Jetzt dran“ mit laufender Zeit.
- Waymark lernt aus gemessenen Zeiten, misst aber nur nach Bestätigung („Sieht erledigt aus. Stimmt das?“).
- „Heute nicht“ blendet bis zum nächsten Tag aus.
- Unter Stufe 60 die Zeile „Weiter leveln mit RestedXP“. RestedXP wird nur gelesen, nie verändert.
- Kein eigener Richtungspfeil, weil Waymark keine Orte mitliefert; für Quests wird die Verfolgung des Spiels genutzt.
- Nur außerhalb des Spiels geprüft. Im Spiel noch nicht getestet.

## 0.2.0 – 15.11.2026

- Reiter „Stand“ ersetzt „Bestand“.
- Ziele als Karten mit Balken und der Liste „das fehlt noch“: Raidbereit, Beruf ausbauen, Gold sparen, Ruf verbessern, Twink nachziehen.
- Raidbereit: Stufe 60, Zugang zu Onyxia über das Drakefire-Amulett bzw. die Questreihe, Ausrüstung je Platz nach Faustregel, Berufe.
- Ziele hinzufügen, verschieben und entfernen; einmaliger Startvorschlag „Raidbereit“.
- Abschnitt „Deine Charaktere“ mit dem Gold aller Charaktere auf diesem Realm und in dieser Fraktion.
- Die Quest-Nummern der Onyxia-Reihe stammen aus Classic-Wissen und sind für Forever ungeprüft. Questnamen werden im Spiel nachgeschlagen.
- Nur außerhalb des Spiels geprüft. Im Spiel noch nicht getestet.

## 0.1.0 – 15.11.2026

- Fenster mit den Reitern „Schätze“ und „Bestand“.
- Befehle `/waymark`, `/waymark diagnose` und `/waymark hilfe`; `/wm` als Kurzbefehl, sofern frei.
- Knopf an der Minikarte; Deutsch und Englisch, umstellbar.
- Bestand je Charakter: Stufe, Gold, Ausrüstung, Taschen, Bank, Post, Berufe, Ruf und Rezepte, jeweils mit Alter der Daten.
- Fünf Schatz-Regeln: bessere Ausrüstung (auch für andere eigene Charaktere), Gegenstände für noch nicht angenommene Quests, lernbare Rezepte, Material für Berufssprünge, Wertvolles zum Verkaufen.
- Jeder Fund mit einer Begründung und dem Ort; „Zeigen“ öffnet die Taschen-Suche, Funde lassen sich ausblenden.
- Diagnose der Spiel-Schnittstellen, Ergebnis in den gespeicherten Daten. Im Kampf liest Waymark nichts; das Fenster bleibt zu.
- Nur außerhalb des Spiels geprüft (2513 Prüfpunkte, 0 Fehler). Im Spiel noch nicht getestet.

## 0.0.1 – 15.11.2026

- Projekt angelegt: README, Lizenz, Regeln für die Arbeit am Projekt. Noch kein Addon-Code.
