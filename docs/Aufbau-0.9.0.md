# Waymark 0.9.0 – Farm-Sitzung: Gold pro Stunde und Beute mit Wert

Stand 2026-11-20. Grundlage: Vault-Notiz „Waymark – Plan Farm-Fenster und Auktionshaus-Scan“ (dort noch als 0.7.0 geführt). Wunsch von Benni (19.11.2026): in einem eigenen Fenster sehen, wie viel Gold er in der Sitzung schon gefarmt hat.

Nur eigener Code. Das Vorbild FarmLog wird nicht gelesen und nicht kopiert, nur die Idee.

## 1. Was gebaut wird (Pflicht)

### 1.1 Sitzung
- Neue Datei `Waymark/Farm/Session.lua` (+ Eintrag in der .toc): Sitzung **starten, pausieren, fortsetzen, beenden** mit Stoppuhr. Zustand je Charakter in den gespeicherten Daten, überlebt /reload und Ausloggen (läuft die Sitzung beim Ausloggen, gilt sie beim Einloggen als pausiert, mit Hinweis „Sitzung pausiert seit dem Ausloggen – Fortsetzen?“).
- Befehl `/wm farm` (öffnet den Reiter, startet nichts von selbst), `/wm farm start|pause|stop`. Tastenbelegung „Farm-Sitzung starten/pausieren“ in `Bindings.xml`.
- Einstellung (Standard aus): „Sitzung startet von selbst beim Betreten einer Instanz und pausiert beim Verlassen“ mit Satz „wofür“.
- Benannte Sitzungen: beim Beenden Name vorschlagen („<Zone> · <Datum>“), umbenennen, fortsetzen, löschen (mit Rückfrage). Höchstens 50 gespeicherte Sitzungen je Charakter, älteste zuerst raus (vorher im Hinweis sagen). Nutzerinhalte (Namen) nie übersetzen.

### 1.2 Was gezählt wird
- **Münzen** (aufgehobenes Gold) und **Verkauf beim Händler**: aus der vorhandenen Messung in `Goals/GoldFarm.lua` (PLAYER_MONEY-Differenz, Post von eigenen Charakteren zählt nicht). Nicht doppelt bauen: GoldFarm bekommt eine kleine Meldestelle (`GoldFarm.addListener(fn)` → Betrag, Art „loot“/„vendor“/„other“), die Sitzung hängt sich daran. Ausgaben (Reparatur, Kauf) werden getrennt als „Ausgaben“ geführt und nicht abgezogen, außer die Einstellung „Ausgaben abziehen“ ist an (Standard aus).
- **Beute:** Gegenstände über die Chatmeldung `CHAT_MSG_LOOT`. Muster aus den Textbausteinen des Spiels bauen (`LOOT_ITEM_SELF`, `LOOT_ITEM_SELF_MULTIPLE`, `LOOT_ITEM_PUSHED_SELF`, `LOOT_ITEM_PUSHED_SELF_MULTIPLE`, `LOOT_ITEM_CREATED_SELF…`), damit es in jeder Sprache geht; nur eigene Beute. Annahme kennzeichnen. **Im Kampf wird nichts ausgewertet:** Meldungen im Kampf nur als Rohtext in eine Warteschlange (höchstens 200), Auswertung nach Kampfende; ist der Text ein geheimer Wert (Compat-Prüfung wie überall), verwerfen und zählen („%d Meldungen im Kampf nicht lesbar“).
- **Wert der Beute** je Gegenstand in dieser Reihenfolge: eigener Preis (vom Spieler gesetzt) → Auctionator (`Compat.auctionPrice`, nur wenn geladen) → Händlerpreis (`Compat.itemDetails`). Die Quelle wird je Zeile gemerkt und gezeigt. Gegenstände ohne Verkaufswert zählen 0. Gebundene Quest-Gegenstände zählen 0.
- **Ignorierliste:** Rechtsklick auf eine Zeile → „Nicht mitzählen“; Liste in den Einstellungen des Reiters einsehbar und zurücksetzbar.
- **Eigener Preis:** Rechtsklick → „Eigenen Preis setzen“ (kleines Eingabefeld Gold/Silber/Kupfer), gilt für alle Sitzungen dieses Kontos.

### 1.3 Anzeige
- **Neuer Reiter „Farmen“** im Hauptfenster (vierter Symbolknopf im Buch, Symbol Spitzhacke/Beutel; warm/classic: vierter Reiter). Seitenüberschrift „Farmen“, Einleitung: „Hier misst du, wie viel Gold dir eine Farm-Runde bringt. Starte eine Sitzung, farme, und sieh Gold pro Stunde und deine Beute mit Wert.“
  - Leerer Zustand: großer Knopf „Sitzung starten“ und ein Satz, was dann passiert.
  - Läuft eine Sitzung: oben groß „Gefarmt: 63 G 40 S · 41 G pro Stunde · 1 h 32 min“, darunter drei Kacheln: Münzen, Wert der Beute, Verkauf beim Händler. Knöpfe „Pause“/„Weiter“, „Beenden“.
  - Abschnitt „Beute“ (Karten wie in den anderen Listen): Symbol im Rahmen in Qualitätsfarbe, Name, Anzahl, Wert, Preisquelle als kleines Wort („Händler“, „Auktionshaus“, „eigener Preis“) – nicht nur als Farbe. Sortiert nach Wert. Filter-Knöpfe nach Qualität (alle / ab grün / ab blau) und „Graues ausblenden“.
  - Abschnitt „Frühere Sitzungen“: Name, Ort, Datum, Dauer, Gold pro Stunde; Klick zeigt die Sitzung; Knöpfe „Fortsetzen“, „Umbenennen“, „Löschen“. Schalter „Diese Sitzung / Alle zusammen“.
- **Kleines Fenster „Farm-Sitzung“** (wie „Jetzt dran“: dunkler Grund, verschiebbar, einklappbar, merkbar): zeigt während einer Sitzung „41 G/h · 63 G · 1:32“ und einen Pause-Knopf. Einstellung „Kleines Fenster zeigen“ (Standard an). Im Kampf bleibt es sichtbar, aktualisiert aber nur die Uhr (keine Spielwerte lesen).
- **Leiste „Meine Ziele“:** unverändert, außer Punkt 1.4.

### 1.4 Verbindung zu den Zielen
- Ziel „Gold farmen“ (`Goals/GoldFarm.lua`): neue Option beim Anlegen und im Rechtsklick-Menü „Beute zählt mit ihrem Wert, auch wenn noch nicht verkauft“ (Standard aus = nur echtes Gold). Ist sie an, zählt der Beutewert laufender und heutiger Sitzungen dazu; wird die Beute später beim Händler verkauft, darf sie nicht doppelt zählen (Beutewert der Sitzung wird um den Verkaufserlös derselben Gegenstände gemindert; einfache, erklärte Regel: „verkaufte Stücke zählen als Gold, nicht mehr als Beute“).
- Abendplaner (`Planner.lua`): kein neuer Vorschlag in 0.9.0.

## 2. Nicht in 0.9.0 (Kür, später)
Erfahrung/Ruf/Ehre pro Stunde, Sammelberufe je Stunde, Gegner zählen, Verbrauch abziehen, Sitzungsvergleich, TSM/Auctioneer als Preisquelle, eigener Auktionshaus-Scan (das ist 0.10.0).

## 3. Regeln
- Im Kampf nichts lesen (siehe 1.2). Uhr läuft über Zeitdifferenzen, nicht über OnUpdate je Bild (Aktualisierung höchstens einmal je Sekunde, nur wenn Fenster sichtbar).
- Alle Texte de + en in `Locale.lua`, Muster mit Platzhaltern (`'{0} G pro Stunde'`-Stil des Projekts), Geldbeträge über die vorhandene Geld-Formatierung.
- Aussehen: nur Theme-/Skin-Bausteine, alle drei Aussehen (Buch, warm, classic). Schrift auf Pergament dunkel, auf dunklem Grund hell (Rollen aus 0.8.1).
- Jede Einstellung mit Satz „wofür“. Ungeprüftes kennzeichnen (Textbausteine der Beute, Instanz-Erkennung `IsInInstance`, Zonenname `GetRealZoneText`).
- Speicher: Beuteliste je Sitzung höchstens 300 verschiedene Gegenstände (Rest als „Sonstiges“ summiert).

## 4. Prüfungen
- Mock: `CHAT_MSG_LOOT` mit deutschen und englischen Textbausteinen, Geldereignisse, Zeit steuerbar, Instanz betreten/verlassen, Auctionator an/aus.
- Smoke: starten/pausieren/fortsetzen/beenden; Gold pro Stunde stimmt (Pause zählt nicht); Beute einzeln und mehrfach; Wertquelle in richtiger Reihenfolge; eigener Preis; Ignorierliste; Kampf: Meldungen warten und werden danach gezählt, geheimer Text verworfen; /reload mitten in der Sitzung; Ausloggen = pausiert; 50 Sitzungen gekappt; Ziel „Gold farmen“ mit und ohne Beutewert, kein Doppelzählen nach Verkauf; Autostart in Instanz; Variante nothing ohne die APIs → kein Fehler, Reiter sagt, was fehlt. Alle drei Aussehen grün.
- Spiegel: Reiter Farmen (leer, laufend mit Beute, frühere Sitzungen), kleines Fenster.

## 5. Version
0.9.0 in `.toc` und `ns.version`. CHANGELOG macht ein anderer Schritt.
