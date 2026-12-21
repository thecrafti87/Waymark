# GoalHub 0.36.0 · Wo lohnt sich meine nächste halbe Stunde?

[English](#english) · [Preishelfer im Browser](../tools/Marktpreise.html)

**Nach dem Aktualisieren WoW einmal vollständig beenden und neu starten.** Öffne außerhalb des Kampfes **Farmen → Plätze vergleichen** oder tippe `/goalhub farm plan`. Das Ansehen startet noch keine Runde. In einer laufenden Runde erreichst du den Vergleich auch über die Empfehlung rechts oben im Feldbuch.

## In einer Minute zum Tipp

1. **Zeit wählen.** Die 15, 30 oder 60 Minuten enthalten die Anreise. Für ein anderes Zeitfenster gib 5 bis 180 Minuten ein und wähle **Planen**. Die Auswahl bleibt je Charakter gespeichert. Mit **Zeit mitlaufen lassen** zählt die Restzeit auch unterwegs. Eine neue Zeit beendet den Countdown. Die Uhr deiner Farmrunde ist davon unabhängig.
2. **Plätze vergleichen.** Oben steht deine nächste sinnvolle Aktion. In der Liste siehst du die besten drei Ergebnisse und kannst zu weiteren blättern. **Details** zeigt, was die Schätzung ausmacht. **Karte** setzt den Punkt erst auf deinen Klick. Ein zweiter Klick entfernt deinen Punkt. Vor dem Ersetzen eines fremden Punkts fragt GoalHub nach.
3. **Fehlende Wege ergänzen.** Unter **Wegzeit** gilt die einfache Strecke vom jetzigen Platz zum Ziel. Gib 1 bis 180 Minuten ein oder starte **Fahrt messen** beim Aufbruch. Bleib am Ziel 20 Sekunden. Diese Wartezeit zählt nicht mit. Kampf, Tod oder Abmeldung brechen die Messung ab. Der mittlere Wert der letzten fünf Fahrten gilt pro Richtung. Eine eigene Eingabe hat Vorrang. **Eingabe zurücksetzen** bringt die Messwerte wieder zum Vorschein.
4. **Runde starten.** Fehlt dir Erfahrung an einem Platz, schau unter **Neues testen**. Starte dort, wo du farmen willst, und sammle mindestens fünf Minuten am selben Platz. Schließe deine Runde danach ab. Ab der nächsten brauchbaren Runde am gleichen Platz siehst du auch einen Vergleich zu heutigen Preisen.

Eine geschätzte Gehzeit nutzt die Luftlinie auf derselben Karte mit 40 % Umweg. Reittier, Flug, Portale und Gelände können sie deutlich verändern. Ohne brauchbare Wegzeit bleibt der Ort sichtbar und wartet außerhalb der Rangfolge. Ein als Gebietsmitte gekennzeichneter Punkt ist nur eine Orientierung. Die Mindestmenge bei neuen Orten lässt Weg und Kosten offen. Erst deine gemessene Ausbeute ergibt einen Stundenwert.

## Beispiel aus dem Simulator

| Verfügbare Zeit | Hier bleiben, 17 G/h | Wechseln, 24 G/h und 15 Min. Anreise |
| --- | ---: | ---: |
| 30 Minuten | **8,50 G** | 6 G |
| 60 Minuten | 17 G | **18 G** |

In diesem Beispiel lohnt der Wechsel ab **52 vollen Minuten**. Bei gleicher Ausbeute empfiehlt GoalHub zu bleiben. Der seltene Stab im Beispiel bringt zusätzlich 5 G in der Bilanz. Die nächste Runde wird ohne diesen Einzelfund geschätzt. Die Zahlen sind erfunden und keine aktuellen Preise eines Realms.

## Wie sicher ist das Gold?

- **Münzen, Händler, Beute.** Die Rechnung pro Stunde zieht Ausgaben ab und trennt seltene Einzelfunde. Derselbe Gegenstand zählt nach dem Händlerverkauf nur einmal. Die ursprüngliche Bilanz bleibt erhalten.
- **Preise.** Eigene Stückpreise haben Vorrang. Für handelbare Stapelware zählen danach eindeutige eigene Verkaufsbelege innerhalb der Postfrist, die Preise aus deinem frischen AH-Scan und zuletzt öffentliche Angebote. Die AH-Gebühr fällt in der Rechnung einmal an. Bei bloßen Angeboten zählt nur der halbe Aufpreis zum Händlerwert. Rückläufer dämpfen ihn weiter. Einzelangebote und unklare Ausrüstungsvarianten liefern keine öffentliche Preisbasis.
- **Tempo.** Die gemessene Zeit enthält Pausen am Platz. GoalHub zeigt andere Spieler und Leerlauf, ohne beides noch einmal vom Gold abzuziehen. Bei genügend Runden vergleicht es die Gegner pro Stunde im aktuellen Tagesabschnitt mit anderen Zeiten. Bei auffällig schwachem Tempo empfiehlt es einen Testlauf. Das gilt auch für eine dünne Datenbasis.
- **Vorräte.** Die geschätzte Dauer bis zu vollen Taschen oder leerer Munition begrenzt die nutzbare Farmzeit. Bei unmittelbar knappen Vorräten empfiehlt GoalHub, erst Platz zu schaffen oder aufzufüllen. Nach der Runde bleibt die letzte Schätzung bei gleichem Bestand höchstens fünf Minuten erhalten. Der Vergleich verkauft nichts und setzt keine Auktion.

## Öffentliche Preise auf Wunsch

1. Wähle **Marktpreise**, prüfe Region, Realmtyp und Fraktion. Die Fraktion kommt aus WoW. Klicke **Liste markieren**, dann **Strg+C**.
2. Öffne [Marktpreise.html](../tools/Marktpreise.html) lokal im Browser. Füge die Liste mit **Strg+V** ein. Erst **Preise holen** ruft den öffentlichen Markt ab. **Code kopieren** übernimmt die Antwort.
3. Füge den vollständigen Code einschließlich des abschließenden `#` in das zweite Feld im Spiel ein. Klicke **Preise übernehmen**. Die Zahl der übernommenen Artikel und das Alter der Daten stehen oben. Mit **Preise entfernen** und Bestätigung verwirfst du diesen Stand.

Die Seite wählt den Markt nach Region, Realmtyp und Fraktion. Deine maximal 180 Gegenstandsnummern werden lokal gefiltert. Sie und dein Charaktername werden nicht an den Anbieter geschickt. Die Seite verwendet den Marktstand eine Stunde lang erneut. Lass den Tab für weitere Listen offen. Nach einem Neuladen stehen nur noch die Treffer deiner ersten Liste als Nummern, Preise und Mengen zur Verfügung. Im Spiel werden öffentliche Preise höchstens 24 Stunden ab Erfassung berücksichtigt. Sie wirken ausschließlich im Farmberater. Der Schnellverkauf, deine eigenen Preise und die AH-Scans bleiben unverändert.

Öffentliche Angebote sind Schätzungen. [Data by Umbral Market](https://umbralmarket.com/forever) · [Hinweise zur Datenquelle](https://umbralmarket.com/forever/developers)

## Beim ersten Test in WoW

- [ ] Öffne den Berater ohne aktive Runde. Wechsle zwischen 30 und 60 Minuten. Das Ansehen darf die Uhr deiner Farmrunde nicht starten.
- [ ] Wähle zwei bekannte Plätze. Ohne Wegzeit bleibt der entfernte Platz außerhalb des Vergleichs. Miss die Strecke oder gib die Minuten ein. Prüfe, ob die Nettozahl zur verbleibenden Zeit passt.
- [ ] Setze ein Ziel mit **Karte**. Entferne den Punkt mit einem zweiten Klick. Ein schon vorhandenes fremdes Ziel soll erst nach Bestätigung ersetzt werden.
- [ ] Starte eine Runde am Farmplatz und öffne den Tipp oben rechts. Bei vollen Taschen führt **Taschen prüfen** zur Übersicht. Ist der Köcher leer, führt **Händler anzeigen** zur Händlerliste. Das Öffnen der Liste kauft nichts.
- [ ] Optional vor und nach dem Import den Preis eines Materials im Schnellverkauf vergleichen. Der Import darf nur die Prognose verändern. Für die Prüfung brauchst du nichts einzustellen.

## English

**Fully quit and restart WoW after updating.** Outside combat, choose **Farming → Compare spots** or enter `/goalhub farm plan`. Opening the advisor does not start a run. During a run you can also click the tip at the top right of the field journal.

- Pick 15, 30 or 60 minutes, or enter 5–180 minutes including travel. Start the optional countdown to follow the time left. A new time budget ends the countdown. Your farming session has its own clock.
- Compare three spots per page. Open **Breakdown** to see how the estimate was calculated. A map pin needs a click. A second click removes your own pin. Replacing another pin requires confirmation.
- Use **Travel time** to enter 1–180 minutes each way or choose **Time the trip** as you leave. Stay at your destination for 20 seconds to confirm arrival. That wait is excluded. Combat, death or logging out cancels timing. A manual entry overrides the median of your last five trips in that direction. Reset the entry to use your measurements again. A walking estimate assumes a 40% detour. Spots without a usable travel time stay out of the ranking.
- **Try new spots** suggests places to explore. Zone centers are approximate. Start a run and farm for at least five minutes in the same place. Finish your run, then revisit the spot to compare results at today’s prices.
- In the simulator, staying at 17 gold per hour beats traveling 15 minutes for a spot worth 24 gold per hour until you have 52 full minutes. With an hour to spare, the second spot wins by 1 gold. These are sample numbers. A lucky drop stays in your records but is excluded from typical returns.
- The advisor includes expenses, vendor income and the estimated value of remaining loot. Your manual price takes priority. For eligible stackable goods, a valid sale receipt beats a fresh local scan, followed by public listings. Only half the premium over vendor value is counted for listings after the AH cut. Returns reduce it further. Low supplies limit farming time. If stock stays the same, the most recent estimate carries over for up to five minutes after the run. A slow time of day or uncertain data can prompt a trial run.
- For optional **Market prices**, check region, realm type and faction. Use **Select list** and **Ctrl+C**. Paste into the local [price helper](../tools/Marktpreise.html), choose **Get prices** and **Copy code**, then paste the entire result including `#` back into the second field in game. Choose **Import prices**. The browser filters up to 180 item IDs locally and reuses the market snapshot for an hour. Keep the tab open for further lists. After a reload, only matching IDs, prices and quantities from the first request are available. It sends neither your character name nor your item list. Prices expire 24 hours after collection. They do not affect your sales, price scans or custom prices.

### First in-game checks

- [ ] Switch between 30 and 60 minutes before starting a run. Viewing the plan should leave the run timer stopped.
- [ ] Use two spots you know. Check a distant spot without a travel time, then time the route or enter a duration. Check that the estimate reflects the time left to farm.
- [ ] Use **Map** to set a pin and click again to remove it. You should be asked before replacing someone else's pin.
- [ ] Start at the farming spot and open the tip at the top right. With full bags, **Check bags** opens your item list. With an empty quiver, **Show vendors** opens the vendor list without buying anything.
- [ ] Optionally compare the quick-sale price of a material before and after importing prices. Only the forecast should change. No auction is required.

[Data by Umbral Market](https://umbralmarket.com/forever) · [Price source](https://umbralmarket.com/forever/developers)

Die Tests liefen außerhalb von WoW. Der Test im Spiel ist noch offen. / Tested outside WoW. In-game verification is still pending.
