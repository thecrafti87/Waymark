# Waymark 0.10.0 – Auktionshaus-Scan und „Was lohnt sich jetzt?“

Stand 2026-11-20. Grundlage: Vault-Notiz „Waymark – Plan Farm-Fenster und Auktionshaus-Scan“. Wunsch von Benni (19.11.2026): Waymark soll ihm sagen, womit er schnell an Gold kommt, mit einem Scan im Auktionshaus.

## 0. Quellen und Lizenz

- Gebaut wird **nur mit der öffentlichen Auktionshaus-Schnittstelle des Spiels** (`C_AuctionHouse`, dokumentiert im Warcraft Wiki). Der gesamte Code ist eigener Code.
- **Auctionator** trägt „All Rights Reserved“ und verbietet in seiner Datei `AGENTS.md`, das Addon als Vorlage zu benutzen. Waymark benutzt von Auctionator deshalb ausschließlich die **öffentliche Preis-Schnittstelle** `Auctionator.API.v1` zur Laufzeit (dafür ist sie da), nichts aus seinem Inneren. Kein Blick in den Quelltext beim Bauen.
- Dass der unten beschriebene Weg in Forever funktioniert, belegt das installierte Addon GoldScout (MIT-Lizenz, reines Forever-Addon), das denselben Weg der Spiel-Schnittstelle nutzt. Auch dessen Code wird nicht übernommen.
- Alles bleibt als „Annahme, in Forever prüfen“ gekennzeichnet, bis Benni es im Spiel getestet hat.

## 1. Der Scan (neue Datei `Waymark/Auction/Scan.lua`)

Regeln:
- **Start nur auf Klick** von Benni am offenen Auktionshaus. Kein Scan von selbst, keine Schleife im Hintergrund, keine Einstellung dafür in 0.10.0.
- Waymark **kauft, bietet, verkauft und storniert nie**.
- Im Kampf: nichts (ein laufender Scan wird pausiert und danach fortgesetzt oder, wenn das Auktionshaus zu ist, abgebrochen).

Ablauf (alles über `Compat` mit pcall):
1. Auktionshaus offen erkennen: `AUCTION_HOUSE_SHOW` / `AUCTION_HOUSE_CLOSED`, zusätzlich `PLAYER_INTERACTION_MANAGER_FRAME_SHOW/HIDE` mit `Enum.PlayerInteractionType.Auctioneer` (beide können feuern → Merker gegen Doppelung). Fenster: `AuctionHouseFrame`.
2. Knopf **„Preise scannen“** am Auktionshaus-Fenster (kleines Waymark-Feld am Rand des `AuctionHouseFrame`, wie die vorhandenen Hilfen in `Actions/Dock.lua`) und im Reiter „Gold“ (dort nur aktiv, wenn das Auktionshaus offen ist; sonst Satz „Geh zu einem Auktionator und öffne das Auktionshaus, dann kannst du hier scannen.“).
3. Nach dem Klick: `C_AuctionHouse.SendBrowseQuery` mit leerer Suche (`searchString = ""`, `sorts = {}`, `filters = {}`, `itemClassFilters = {}`), dann `C_AuctionHouse.RequestMoreBrowseResults()`, bis `C_AuctionHouse.HasFullBrowseResults()` wahr ist. Ergebnisse über `C_AuctionHouse.GetBrowseResults()`; je Zeile `itemKey.itemID`, `itemKey.itemLevel`, `itemKey.itemSuffix`, `minPrice` (Kupfer, Stückpreis), `totalQuantity`. Die Liste ist **kumulativ**: nur verarbeiten, was neu dazugekommen ist. Zeilen mit Menge 0 verwerfen. Je `itemID` zusammenführen: niedrigster Preis, Summe der Mengen.
4. Ereignisse: `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED`, `AUCTION_HOUSE_BROWSE_RESULTS_ADDED`, `AUCTION_HOUSE_BROWSE_FAILURE`. **Nur reagieren, solange der eigene Scan auf eine Antwort wartet** (der Spieler kann nebenher selbst suchen).
5. Drossel: jede Anfrage nur, wenn `C_AuctionHouse.IsThrottledMessageSystemReady()` wahr ist; sonst auf `AUCTION_HOUSE_THROTTLED_SYSTEM_READY` warten (höchstens ein Neuversuch je Sekunde). Seiten-Zeitlimit 20 s → Abbruch mit Meldung. Bei `AUCTION_HOUSE_BROWSE_FAILURE` oder Schließen des Auktionshauses: Abbruch, das bisher Gelesene bleibt als **unvollständiger Scan** gekennzeichnet und überschreibt keine vollständigen Daten.
6. **Pause, solange das Verkaufsfenster des Auktionshauses sichtbar ist** (`AuctionHouseFrame.ItemSellFrame`, `.CommoditiesSellFrame`): Dort können eigene Anfragen die Oberfläche des Spiels stören. Hinweis im Fortschritt: „Pausiert, solange du im Verkaufen-Reiter bist.“
7. Fortschritt sichtbar: „Scanne … 1.500 Gegenstände gelesen“, Knopf „Abbrechen“. Am Ende: „Fertig: 3.212 verschiedene Gegenstände, 14 Sekunden.“
8. `C_AuctionHouse.ReplicateItems` wird **nicht** benutzt.

## 2. Preisspeicher (neue Datei `Waymark/Auction/Prices.lua`)

- Je Markt (Schlüssel aus Regelsatz/Region/Fraktion – das, was `Compat` an Realm- und Fraktionsdaten schon hat; Annahme kennzeichnen) und je Gegenstand: letzter Preis, Menge, Zeitpunkt, dazu ein **kurzer Verlauf**: höchstens ein Eintrag je Tag (Tageswechsel 6 Uhr, `ns.dayKey`), höchstens 14 Tage. Speicher kompakt halten (Zahlen-Felder, keine Tabellen je Tag mit Namen); Obergrenze 20.000 Gegenstände, darüber die mit der ältesten Sichtung zuerst raus.
- Kontoweit gespeichert (nicht je Charakter).
- `Prices.get(itemID)` → Preis, Menge, Alter in Stunden, Trend (`steigt` / `fällt` / `stabil` / `unbekannt` aus dem Verlauf: Vergleich mit dem Mittel der früheren Tage, Schwelle ±10 %), Quelle.
- **Reihenfolge der Preisquellen überall in Waymark** (Farm-Sitzung, Schätze, Einkaufsliste, Tooltip): eigener Preis des Spielers → **eigener Scan** (wenn nicht älter als 7 Tage) → Auctionator (`Auctionator.API.v1.GetAuctionPriceByItemID("Waymark", id)`, in pcall, nur wenn geladen) → Händlerpreis. Die vorhandene Stelle `Compat.auctionPrice` wird zur einen gemeinsamen Preisfunktion ausgebaut, die die Quelle mitliefert; Farm-Sitzung zeigt die Quelle „Auktionshaus“ für Scan und Auctionator gleich, im Tooltip genauer („eigener Scan vor 3 Stunden“ / „Auctionator“).
- Auktionshaus-Abzug: 5 % (Faktor 0,95) als Konstante mit Kommentar „Annahme, in Forever prüfen“. Wo Waymark einen **Erlös** nennt, ist der Abzug schon drin und wird so benannt („nach 5 % Abzug“).

## 3. Neuer Reiter „Gold“ (fünfter Symbolknopf; warm/classic: fünfter Reiter)

Einleitung: „Hier siehst du, was im Auktionshaus gerade Geld bringt. Scanne die Preise am Auktionshaus, dann ordne ich, was sich für dich lohnt.“

- **Kopf:** Stand der Preise („Preise von heute, 14:32“ / „Preise sind 3 Tage alt – neuer Scan lohnt sich“ / „Noch kein Scan“) und der Knopf „Preise scannen“ (siehe 1.2). Leerer Zustand ohne Scan: was zu tun ist, in einem Satz, plus – wenn Auctionator geladen ist – „Bis dahin rechne ich mit den Preisen aus Auctionator.“
- **Abschnitt „Das hast du schon“** (grün): Gegenstände in Taschen und Bank (und bei den eigenen Charakteren, soweit Waymark sie kennt), die im Auktionshaus mehr bringen als beim Händler, sortiert nach Gesamterlös: Symbol, Name, Anzahl, Ort, Stückpreis, Erlös nach Abzug, Trend-Pfeil, Angebot („nur 3 im Angebot“ / „viel Angebot“). Knopf „Im Auktionshaus suchen“ (trägt den Namen in die Suche ein, wenn das Auktionshaus offen ist – nur wenn das mit der Spiel-Schnittstelle sicher geht: `C_AuctionHouse.SendBrowseQuery` mit dem Namen als Suchtext; sonst Knopf weglassen und im Bericht nennen). Einstellen macht immer der Spieler.
- **Abschnitt „Das kannst du farmen“** (blau): Rohstoffe, die zu Bennis Sammelberufen und Stufe passen (Kräuterkunde, Bergbau, Kürschnerei – Berufsdaten aus `Snapshot`), nach Stückpreis mit Angebot und Trend. Dafür braucht Waymark eine **eigene kleine Liste** von Rohstoffen mit Beruf und nötiger Fertigkeit (`Waymark/Auction/Materials.lua`): nur Gegenstandsnummer, Beruf, Fertigkeitsstufe; selbst zusammengestellt aus allgemein bekanntem Classic-Wissen, als „Schätzung, in Forever prüfen“ gekennzeichnet; Namen kommen aus dem Spiel. 30–40 Einträge reichen (gängige Kräuter, Erze/Barren, Leder, Stoffe). Kein Gold-pro-Stunde ohne eigene Messung.
- **Abschnitt „Aus deinen Farm-Sitzungen“** (ocker): je früherer Farm-Sitzung (aus 0.9.x) der Wert der damaligen Beute **zu heutigen Preisen** und daraus Gold pro Stunde, mit Zuversicht („aus 1 Sitzung, 25 Minuten – grobe Schätzung“ / „aus 3 Sitzungen, 2 h 10 min“), sortiert nach Gold pro Stunde, gruppiert nach Gebiet (Gebietsdaten aus 0.9.2, sonst Sitzungsname). Leerer Zustand: „Starte im Reiter Farmen eine Sitzung, dann rechne ich hier aus, was dir welche Runde bringt.“
- Alle Zeilen als Karten wie in den anderen Reitern (Symbol im Rahmen, Text bricht um, Geld mit Münzsymbolen aus 0.9.2).
- Jede Zahl mit Tooltip „woher kommt das“ (Preisquelle, Alter, Abzug).

## 4. Verbindungen
- **Schätze / „Wertvolles“** (`Treasures/Valuables.lua`), **Einkaufsliste**, **Farm-Sitzung**, **Gegenstands-Tooltip**: nutzen die gemeinsame Preisfunktion (2). Sonst keine Änderung am Verhalten.
- **Abendplaner:** kein neuer Vorschlag in 0.10.0.

## 5. Regeln
- de + en für jeden Text, Muster mit Platzhaltern. Farbzahlen nur in Theme.lua. Alle drei Aussehen. Jede Funktion mit Satz „wofür“.
- Version 0.10.0. CHANGELOG macht ein anderer Schritt.
- Neuer Diagnose-Abschnitt in `/wm diagnose`: welche der Auktionshaus-Funktionen und Ereignisse es gibt.

## 6. Prüfungen
- Mock: `C_AuctionHouse` mit seitenweisen, kumulativen Ergebnissen, Drossel an/aus, Fehler, Schließen mitten im Scan, Verkaufsfenster sichtbar, fremde Suche des Spielers während des Scans; `Auctionator.API.v1` an/aus/wirft Fehler.
- Smoke: Scan vollständig; Abbruch → unvollständig, alte Daten bleiben; Drossel wartet; Zeitlimit; Pause im Verkaufen-Reiter; fremde Suche stört nicht; Preisreihenfolge der Quellen; Verlauf 14 Tage, ein Eintrag je Tag, Trend; Kappung 20.000; Reiter Gold in allen Zuständen (kein Scan, alt, frisch, ohne Berufe, ohne Sitzungen); Erlös nach Abzug; im Kampf nichts; Variante nothing ohne `C_AuctionHouse` → Reiter sagt, dass der Scan in diesem Spiel nicht geht, kein Fehler. Alle drei Aussehen grün.
- Spiegel: Reiter Gold (leer, nach Scan), Scan-Fortschritt, Feld am Auktionshaus.
