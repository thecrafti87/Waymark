# Bauauftrag 0.11.1 – Befunde der Gegenprüfung beheben

Stand: 21.11.2026. Grundlage: vier Opus-Gutachten über den Stand 0.10.1. Das Addon heißt seit 0.11.0 **GoalHub**, der Code liegt unter `GoalHub/`. Die Zeilennummern unten stammen aus 0.10.1 und können leicht verschoben sein – suche die Stelle über den genannten Funktionsnamen.

## Für alle vier Pakete

- Lies zuerst `CLAUDE.md`. Lua 5.1, Zeilenenden LF, UTF-8 ohne BOM. Im Kampf liest das Addon nichts. Unsichere Spiel-Aufrufe nur über `Compat` mit pcall. Keine fremden Addon-Dateien lesen, kein fremder Code.
- Jeder neue oder geänderte sichtbare Text bekommt im selben Zug die englische Fassung in `GoalHub/Locale.lua`. Sätze mit Werten als Muster mit Platzhaltern, nicht aus Bruchstücken.
- Neue Texte in `Locale.lua` direkt hinter einen vorhandenen Schlüssel **deines** Bereichs setzen (nicht ans Dateiende), damit die vier Pakete sich beim Zusammenführen nicht in die Quere kommen. Dasselbe gilt für neue Prüfpunkte in `tools/smoke.mjs` und Ergänzungen in `tools/wow-mock.lua`: beim vorhandenen Abschnitt deines Bereichs einfügen.
- Fasse nur die Dateien deines Pakets an (plus Locale, smoke, wow-mock wie oben). Brauchst du eine Änderung in einer fremden Datei, mach sie so klein wie möglich und nenne sie im Bericht.
- Zu jedem behobenen Fehler mindestens ein Prüfpunkt im Probelauf, der vorher fehlgeschlagen wäre.
- `.toc`-Version, `ns.version` und `CHANGELOG.md` NICHT ändern (macht die Hauptsitzung nach dem Zusammenführen).
- Gates: `npm run check` mit 0 Fehlern (dauert Minuten, Timeout 600000, im Vordergrund). Die Aussehen „warm“ und „classic“ je einzeln: `$env:GOALHUB_LOOK='warm'; node tools/smoke.mjs`, danach `$env:GOALHUB_LOOK=''`.
- Ein Commit je Paket auf deinem Zweig, Schlusszeile `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`. Nicht pushen, nicht mergen.
- Bericht: je Punkt „behoben / anders gelöst (wie) / nicht gemacht (warum)“, Gate-Zahlen, Commit-Hash, was nur außerhalb des Spiels geprüft ist. Ehrlich.

## Paket A – Ziele, Leiste, Planer, Erinnerungen

Dateien: `Goals/*.lua` außer `Goals/GoldFarm.lua`, `GoalBar.lua`, `GoalWizard.lua`, `Planner.lua`, `Tracker.lua`, `Reminders/*.lua`.

1. **Erreichtes Ziel meldet sich nie wieder** (`Goals/Engine.lua`, `track`, ~320–338; `Goals.update` ~960–1000): `announced` zurücksetzen, sobald ein Ziel nicht mehr erreicht ist, und wenn sich der Zielwert ändert. Fälle: Raid-Ziel nach dem Reset, Gold ausgegeben und wieder erreicht, Zielwert angehoben.
2. **Raid-Ziel hängt am Schalter „Raid-IDs“** (`Reminders/Lockouts.lua` ~21 und ~49, `Goals/Raid.lua`): Raid-IDs und Raid-Namen immer lesen, solange mindestens ein Raid-Ziel besteht; der Schalter steuert nur die Anzeige der Erinnerung.
3. **Raid-Ziel nach einem Boss geschafft** (`Goals/Raid.lua` `lockoutOf`): Aus `GetSavedInstanceInfo` Anzahl der Bosse und besiegte Bosse lesen (über `Compat`). Geschafft erst, wenn alle Bosse besiegt sind; Fortschritt als „3 von 8 Bossen“. Liefert das Spiel die Zahlen nicht, gilt wie bisher „im Raid gewesen“, und der Text sagt das auch so.
4. **Ein Tagesbeginn überall**: `Planner.today` (~88–97), `Reminders/Upkeep.lua` ~64 und `Reminders/Mail.lua` ~54 auf `ns.dayKey()` (6 Uhr) umstellen. Der Schlüssel der Post-Erinnerung darf nicht von einer bei jedem Öffnen neu gerechneten Zeit abhängen.
5. **Alte Post zählt als „heute gesammelt“** (`Goals/Items.lua`): Bei Heute-Zielen den Startwert neu setzen, wenn der Briefkasten nach dem Anlegen des Ziels zum ersten Mal gelesen wird (nur der Post-Anteil).
6. **Tageswechsel bleibt nach einem Fehler stehen** (`Goals/Engine.lua` ~1220–1229): `Goals.rollover()` geschützt aufrufen, `ticking` in jedem Fall zurücksetzen.
7. **„Gestern offen“ falsch, wenn Leiste und Meldungen aus sind**: vor dem Logout und vor dem Tageswechsel einmal neu auswerten, wenn es offene Heute-Ziele gibt.
8. **Kontoweite Ziele („*“) im Verlauf mit roher Kennung** (~1065–1072): Titel aus der Definition bilden.
9. **Komma beim Gold** (`GoalWizard.lua` ~306, ~377; `GoalBar.lua` ~189–211): „2,5“ oder „2.5“ nicht still zu 25 machen. Eingabe mit Komma/Punkt ablehnen und im Fehlertext sagen, wie es geht („Nur ganze Goldbeträge, zum Beispiel 25“).
10. **Kleinere Auswertungsfehler**: Stufen-Ziel auf Höchststufe nicht anbieten (`Goals/Level.lua`); Ruf-Zielstufe ≤ aktueller Stufe ablehnen (`Goals/Reputation.lua` validate); Berufs-Ziel nicht am übersetzten Namen festmachen, sondern an einer sprachunabhängigen Kennung, mit Übernahme vorhandener Ziele (`Goals/Profession.lua`); `RaidReady.hasItem` (~128–137) auch angelegte Gegenstände prüfen.
11. **„Weg damit“ ohne Rückfrage** (`GoalBar.lua` ~733–747): dieselbe Rückfrage in allen drei Aussehen.
12. **Rückfrage nennt das Ziel nicht** (`GoalBar.lua` ~213): Titel des Ziels in die Rückfrage.
13. **Schon erreichte Ziele anlegen**: Im letzten Schritt des Assistenten Hinweis „Das hast du schon erreicht“ und das Anlegen sperren bzw. bei Gold den Bestand nennen.
14. **Assistent zeigt bei „Gold farmen“ das ganze Vermögen** (`GoalWizard.lua` ~330): stattdessen „Heute bisher: +X“.
15. **Fehlertexte und Schalter**: `goalErrMin` nennt den Mindestwert; der Hinweis „Gestern offen“ hängt nicht mehr am Schalter „Zwischenstände“; „Alle fortsetzen“ meldet, wenn etwas nicht ging.
16. **Nachlesen**: `GoalWizard.lua` wurde vom Gutachter nur teilweise gelesen (Fensteraufbau ab ~1441, Auswahlliste, Verlinkung). Lies die Datei ganz und behebe eindeutige Fehler im selben Stil; Unklares nur melden.

## Paket B – Gold, Farm-Sitzung, Auktionshaus

Dateien: `Farm/*.lua`, `Goals/GoldFarm.lua`, `Auction/*.lua`, `Actions/Merchant.lua`, `Actions/Mail.lua`.

1. **Eine einzige Bewertungsfunktion** in `Auction/Prices.lua` (z. B. `Prices.value(itemID)` → Stückwert, Quelle, Alter): eigener Preis (wie eingegeben) → sonst graue Qualität immer Händlerpreis → sonst `max(Marktpreis × 0,95, Händlerpreis)`, Marktpreis = eigener Scan (höchstens 7 Tage) vor Auctionator. `Farm/Session.lua` `lookup` (~498–518), `Auction/Page.lua` (`haveEntries` ~157, `farmEntries` ~232, `todayUnit` ~270–288) und das kleine Fenster nutzen nur noch diese Funktion. Farmfenster und Gold-Seite müssen für dieselbe Sitzung denselben Wert zeigen (Prüfpunkt). `sessionValue` berücksichtigt Ausgaben wie das Farmfenster.
2. **Rückkauf trifft die falsche Sitzung** (`Farm/Session.lua` `reconcileSales` ~937–957, `Farm.onMoney` ~970–1015): Den Rückkauf bei der Sitzung abziehen, in der der Verkauf stand (dort, wo `sold` zurückgesetzt wird), nicht pauschal bei der laufenden. Prüfpunkte für beide Beispiele: (A) Verkauf in Sitzung A, Rückkauf in B → „Alle zusammen“ unverändert richtig; (B) Rückkauf von etwas vor B Verkauftem senkt B nicht.
3. **„Gold farmen“ im Modus Beute zählt AH-Verkäufe und Handel doppelt** (`Goals/GoldFarm.lua` classify ~39–47, process ~385–396): Gegenstände, die ins Auktionshaus gestellt oder im Handel weggegeben werden, aus der offenen Beute nehmen (Taschen vorher/nachher wie beim Händler). Der spätere Erlös zählt dann einmal als Gold.
4. **Scan nimmt die billigste Variante** (`Auction/Scan.lua` ~215–235): Je Gegenstand den Mindestpreis der Variante mit der größten Menge speichern, nicht den kleinsten über alle Varianten. Grenze im Code-Kommentar und im Hilfetext nennen: Ein einzelnes Lockangebot innerhalb einer Variante erkennt der Scan nicht.
5. **Gold an eigene Twinks gilt als Ausgabe** (`Goals/GoldFarm.lua` ~385–396): Gold per Post an bekannte eigene Charaktere nicht als Ausgabe zählen (spiegelbildlich zur Regel für eingehende Post). Hilfetext anpassen.
6. **Preiseingabe** (`Farm.parsePrice` ~1476–1494): „12,5g“ → 12 G 50 S, „1.000“ bzw. „1000“ → 1000 Gold; „0“ ist ein gültiger Preis; den eigenen Preis löscht man über einen eigenen Knopf „Eigenen Preis entfernen“. Hinweis- und Fehlertext nennen dieselbe Schreibweise.
7. **Scan bricht beim Verkaufen ab** (`Auction/Scan.lua` ~333): Während der Pause im Verkaufen-Reiter und in den ersten 3 Sekunden nach dem Öffnen des Auktionshauses keine „fremde Suche“ werten; `SendSearchQuery` und `SearchForFavorites` lösen keinen Abbruch aus, nur ein fremdes `SendBrowseQuery`.
8. **Eingefrorene Preise, unklare Quelle** (`Farm/Session.lua` ~586, ~615–624): Quelle genau speichern (eigener Preis / eigener Scan / Auctionator / Händler) und so anzeigen; Knopf „Preise neu berechnen“ für eine Sitzung, mit einem Satz, was er tut.
9. **Beute aus dem Kampf geht bei Pause verloren** (`drain` ~733–750): nach dem Zeitpunkt der Beute entscheiden, nicht nach dem Zustand am Kampfende.
10. **Rückkauf-Eintrag ohne Preis schluckt Ausgaben** (`takeBuyback` ~163–197): ohne Preis kein Rückkauf.
11. **Vorhandener Bestand zählt als Beute** (`Farm/Session.lua` ~913–936): Bestand beim Start der Sitzung merken; nur was darüber hinaus verkauft wird, zählt als Sitzungsverkauf.
12. **Kleines Fenster: Menge und Wert passen nicht** (`Farm/Tiny.lua` ~603): „8 verkauft, 2 übrig“ statt „×10“ neben dem Restwert; bei „Gold / Stunde“ steht sichtbar „geschätzt“, wenn Beutewert enthalten ist.
13. **Leistung**: `Prices.maintain` höchstens einmal am Tag und über mehrere Bilder verteilt; `commit` in Scheiben; Sitzungswerte der Gold-Seite zwischenspeichern (Zwischenspeicher bei Preisänderung leeren).
14. `Auction/Materials.lua` wurde nicht geprüft: einmal lesen, eindeutige Fehler beheben.

## Paket C – Schätze, „Kann weg“, Hilfen, Fundament

Dateien: `Treasures/*.lua`, `Snapshot.lua`, `Compat.lua`, `Actions/Dock.lua`, `Actions/Shopping.lua`, `Actions/Bank.lua`, `Actions/Tooltip.lua`.

1. **„Kann weg“ sagt zu oft „sicher“** (`Treasures/Obsolete.lua` ~39–56, ~83): „sicher“ nur, wenn die Quest als abgeschlossen gilt UND nicht wiederholbar/täglich ist UND keine andere Quest im Log den Gegenstand als Ziel führt. „Nicht mehr im Log“ (abgebrochen) und alles mit Folgequest-Vorbehalt kommt unter „Bitte prüfen“ und bekommt keinen Verkaufswert in der Summe. Leeres Questlog direkt nach dem Login nicht glauben (`Snapshot.lua` ~417–421): erst nach `QUEST_LOG_UPDATE` oder kurzer Wartezeit.
2. **Falsche Rüstungsart** (`Treasures/GearUpgrade.lua` ~274–280): Die Rüstungsart-Regel gilt immer. Bei Wert 0 gegen 0 gewinnt nie die leichtere Rüstungsart; Stücke ohne für die Rolle passende Werte werden nicht empfohlen.
3. **Ringe, Schmuck, zwei Waffen** (~427–440): jeden Platz nur einmal vergeben; „Einzigartig anlegbar“ beachten; in Schutz-Rollen den Schildplatz nie durch eine Waffe ersetzen.
4. **Einkaufsliste überschreibt andere Charaktere** (`Actions/Shopping.lua` ~112–130): Eintrag je Charakter und Gegenstand, mit Übernahme vorhandener Einträge (dem Charakter zuordnen, der sie zuletzt gesehen hat, sonst dem aktuellen). Die Obergrenze gilt je Charakter.
5. **Schließen-Knopf im Dock bleibt tot** (`Actions/Dock.lua` ~472–476, ~546): in `Dock.open` wieder einschalten. Prüfpunkt: zweimal öffnen und schließen.
6. **Plunder-Summe zu hoch** (`Treasures/Valuables.lua` ~36–43): nur Taschen zählen; Materialien, die die Material-Regel zum Behalten meldet, nicht zugleich zum Verkauf anbieten.
7. **Bank und Reagenzientasche** (`Compat.lua` ~356–375, `Snapshot.lua` ~153): Taschennummern aus `Enum.BagIndex` nehmen, wenn vorhanden; `Snapshot` und `Compat.bagCounts` müssen dieselben Taschen lesen.
8. **Tooltip rechnet beim Überfahren alles neu** (`Actions/Tooltip.lua` ~148–155): Funde nach einem Taschen-Update einmal zeitversetzt berechnen, im Tooltip nur nachschlagen; keine Zeilen in Vergleichs-Tooltips.
9. **Rezepte** (`Treasures/Recipes.lua` ~124–137): `done[item.id]` setzen, wenn ein Rezept schon bekannt ist; Zeile „Erfordert Stufe“ und rote Tooltip-Zeilen auswerten → „noch nicht lernbar“ statt „lernbar“.
10. **Quest-Starter**: Hinweis weicher fassen („Startet eine Quest – prüfe, ob du sie annehmen kannst“), solange Stufe/Klasse/Fraktion nicht geprüft werden.
11. **Alte Daten der Nebencharaktere**: Alter des Schnappschusses anzeigen („Stand: vor 12 Tagen“); älter als 14 Tage → „bitte prüfen“.
12. **„Mitnehmen“ an der Bank** (`Actions/Bank.lua` ~22–39): bei Materialien alle Stapel holen; Plunder erscheint nicht im Bank-Dock.
13. **`HookScript` im Dock** (`Actions/Dock.lua` ~521): auf `hooksecurefunc` umstellen, wenn das an der Stelle geht; sonst mit Begründung kommentieren.
14. **Text „als Jäger“** (`Locale.lua` `gearWorthless`, benutzt in `GearUpgrade.lua` ~353): Platzhalter für die Klasse des Charakters, in beiden Sprachen.

## Paket D – Hauptfenster, Baukasten, Texte

Dateien: `Hub.lua`, `Skin.lua`, `Theme.lua`, `Character.lua`, und `Locale.lua` für die Begriffe (Punkt 12–14).

1. **Das Kreuz nur noch für Entfernen** (`Hub.lua` ~1256–1262): „Heute nicht“ bekommt ein eigenes Symbol (neues Symbol in `Skin.paintSymbol`, z. B. Mond oder Uhr) mit Tooltip „Heute nicht mehr vorschlagen. Morgen ist es wieder da.“ Je Zeilenart immer dieselbe Knopfform, unabhängig davon, ob daneben ein zweiter Knopf steht.
2. **„Nein, läuft noch“** (~1166, ~1259, ~1787, ~1877): Textknopf ohne Kreuz, eigener Tooltip („Der Vorschlag läuft weiter, die Zeit zählt weiter.“).
3. **Notiz eines Ziels im Zauberbuch unsichtbar** (~1001–1021, ~1369): mit „ · “ an die Zweitzeile hängen und vollständig in den Tooltip der Karte.
4. **Falscher Knopftext nach Sprachwechsel** (~2183, OnHide ~3309): Fall `"switch"` ergänzen, `confirmStart` in OnHide leeren.
5. **Reiter-Reihenfolge** (~3149–3163): eine einzige Liste für alle drei Aussehen, in der Reihenfolge des Zauberbuchs.
6. **Einleitung wird abgeschnitten** (~3167): Höhe nach gemessenem Text, keine feste Grenze von drei Zeilen; lange Einleitungen zusätzlich kürzen.
7. **Einstellungsfenster 1120 breit** (~2552): auf zwei Spalten umbauen oder auf die Breite von `UIParent` begrenzen; `SetClampedToScreen(true)` für alle Fenster des Baukastens.
8. **Zweittext berührt den Balken** (~1367, ~1397): 4 px Abstand.
9. **Abgeschnittene Knopftexte** (`Theme.lua` ~1097; feste Breiten im Einstellungsfenster): Breite nach `GetStringWidth` mit Mindestbreite; passt es nicht, voller Text im Tooltip.
10. **Abschnittsbänder** (`Skin.lua` ~1345, ~1379): Beschriftung endet am Zähler bzw. am „?“, nicht an einem festen Wert.
11. **Linke Seite voll** (`Character.lua` ~351–415, Pfeile ~133): höchstens zwei Buff-Zeilen oder kleinere Abstände, 12 px Luft am Seitenende; Pfeile innerhalb der Innenfläche.
12. **Tooltip „Ausblenden“ verweist auf „…“** (`Locale.lua` `tipHide`): „in den Einstellungen (Zahnrad oben rechts)“.
13. **Einheitliche Begriffe in `Locale.lua`** (beide Sprachen): „Questlog“; „Berufsfenster“; „Gold pro Stunde“ ausgeschrieben, wo Platz ist, sonst „Gold/Std.“ (EN „Gold per hour“ / „Gold/h“); Mengen als „×%d“; Geldbeispiele im Hinweis und in der Fehlermeldung gleich („12 G 50 S“); das Addon spricht nie als „ich“, sondern nennt sich „GoalHub“ oder formuliert ohne Subjekt.
14. **Englisch glätten**: „Doing now“ → „Current task“; „running just now“ → „just started“; „XP buff food runs out in %s“ → „Food XP buff runs out in %s“; „for example the access to Onyxia“ ohne „the“; „Here you set it up and the messages“ neu fassen.
15. **„0 S“ in Geldbeträgen** (`Theme.lua` `moneyText` ~1719): Stellen mit null weglassen („12 G 5 K“).
16. **„?“-Knöpfe hören dauerhaft auf Mausklicks** (`Skin.lua` ~733): `GLOBAL_MOUSE_DOWN` nur registrieren, solange der Tooltip angeheftet ist.
17. **Klick auf einen Ausrüstungsplatz** (`Character.lua` ~147): zum Fund unter „Schätze“ rollen und ihn kurz hervorheben, wie `Hub.showGoal`.
