# Changelog

Versionen im Schema 0.M.P. Neueste oben.

Bis 0.10.1 hieß das Addon Waymark.

## 0.38.0 – 27.12.2026 – Gold-Zähler und Farmberater zusammen

- Diese Fassung vereint „Verdientes Gold“ (0.37.0) und den Farmberater (0.36.0). Beide Punkte stehen unten im Einzelnen.
- Neu im Spiel ist damit **Farmen → Plätze vergleichen**: Welcher Farmplatz lohnt sich in der Zeit, die du hast?
- Nur außerhalb des Spiels geprüft. Wegen neuer Addon-Dateien WoW einmal vollständig neu starten, `/reload` reicht nicht.

## 0.37.0 – 27.12.2026 – Wie viel Gold hat mein Charakter schon verdient?

- Neu ganz oben im Reiter **Gold**: „Verdientes Gold“ zählt alles Gold, das dieser Charakter einnimmt, auch ohne Farm-Sitzung. Getrennt nach Beute, Quests, Händler sowie Post und Auktionshaus. Ausgaben werden nicht abgezogen, Rückkäufe beim Händler schon.
- Der Zähler gehört zum Charakter und bleibt, auch wenn alte Farm-Sitzungen wegfallen oder du sie löschst. Post von deinen eigenen Charakteren zählt nicht. Unverkaufte Beute zählt erst nach dem Verkauf.
- Zum Start übernimmt GoalHub einmal das Gold aus deinen gespeicherten Farm-Sitzungen und zeigt an, wie viel das ist. Alles andere von früher lässt sich nicht nachholen. „Gezählt seit“ nennt den Beginn.
- Nur außerhalb des Spiels geprüft. Ob das Spiel Quest-Gold wie erwartet meldet, zeigt `/goalhub diagnose` in der Zeile `gold:life`. Lässt es sich nicht zuordnen, steht es unter Beute.
- Der Farmberater 0.36.0 ist hier nicht enthalten.

## 0.36.0 – 21.12.2026 – Welcher Farmplatz lohnt sich jetzt?

- Unter **Farmen → Plätze vergleichen** oder `/goalhub farm plan` wählst du 5 bis 180 Minuten. GoalHub vergleicht den erwarteten Ertrag nach Anreise und Ausgaben und zeigt, ab wann ein Wechsel mehr bringen würde. Der Tipp bleibt während der Runde sichtbar. Auf Wunsch läuft die Zeit mit.
- **Details** trennen Münzen, Händlererlöse, übrige Beute, Kosten und Glücksfunde. Die letzte Runde lässt sich mit früheren vergleichen. Bei genügend Beobachtungen siehst du auch dein Tempo zur aktuellen Tageszeit. Volle Taschen oder knappe Munition haben Vorrang.
- **Wegzeit** merkt sich die Dauer je Richtung. Du kannst sie eintippen oder unterwegs messen. Fehlt die Zeit, bleibt der Platz sichtbar. **Neues testen** schlägt weitere Gebiete vor. Eine Markierung setzt du selbst.
- **Marktpreise** ergänzt auf Wunsch eigene Verkäufe und Scans um öffentliche Forever-Angebote über [den lokalen Preishelfer](tools/Marktpreise.html). Die Schätzungen gelten höchstens 24 Stunden und ändern keine Auktionen. [Data by Umbral Market](https://umbralmarket.com/forever).
- Im Simulator geprüft. Der Test in WoW Forever ist offen. Wegen neuer Addon-Dateien bitte nach der Installation WoW vollständig neu starten.

## 0.35.1 – 21.12.2026 – Ausrüstung in „Schnell verkaufen“

- GoalHub fragt den Preis für die genaue Ausrüstung in der Tasche ab, einschließlich Gegenstandsstufe und Zusatz. Damit entfällt die pauschale Suche, die bei den Lederarmschienen wiederholt auf „Nochmal prüfen“ zurückfiel.
- Bei unklarer Variante oder ausschließlich fremden Treffern bleibt der Verkauf gesperrt. Wechselt die Ausrüstung während einer Rückfrage, prüft GoalHub den neuen Posten separat. „Nochmal prüfen“ stellt nichts ein. Ein Verkaufsklick stellt höchstens ein Ausrüstungsteil ein.
- Mit drei gleichen Armschienen und einer weiteren Variante im Simulator geprüft. Der Test im Spiel steht aus.

## 0.35.0 – 21.12.2026 – Farmberater und Handelszentrale

- Die drei Ausbaustufen 0.33 bis 0.35 kommen zusammen. Die Handelszentrale öffnet sich am AH, aus „Schnell verkaufen“ oder mit `/goalhub handel`.
- Der Farmberater vergleicht eigene Runden ab fünf Minuten je Gebiet und zeigt einen Tipp für 30 Minuten. Er trennt direktes Gold von geschätzter Beute. Rückläufer und niedrigere Verkaufspreise mindern den Schätzwert. Eigene Preise haben Vorrang. Unklare Ausrüstungsvarianten zählen zum Händlerpreis.
- Alle drei Stufen sind außerhalb des Spiels geprüft. Postbelege, eigene AH-Angebote und das Einstellen müssen in Forever noch bestätigt werden.

## 0.34.0 – 21.12.2026 – Schnäppchen, Unterbietungen und Alarme

- Schnäppchen starten bei mindestens 50 % Rabatt und 10 Silber Abstand je Stück nach angenommener Gebühr. Beide Grenzen sind einstellbar. Vergleich mit dem unteren Median aus mindestens drei früheren Scan-Tagen derselben Art innerhalb von 14 Tagen. Nur Scans der letzten Stunde und mindestens drei Stück im Markt zählen. Das ist keine Zusage für die verfügbare Menge zum angezeigten Preis.
- „Unterboten“ vergleicht geladene eigene Sofortkäufe mit dem Scan. Bei beiden Listen erscheinen bis zu 100 Treffer. Ausrüstung mit möglichen Varianten bleibt außen vor.
- Ein Preisalarm pro Ware meldet beim Scan neu erreichte Ober- oder Untergrenzen. Wieder verkäufliche Waren nach einem Preissturz erscheinen ebenfalls unter „Preisalarme“. Keine Käufe, Gebote oder Abbrüche.

## 0.33.0 – 21.12.2026 – Verkaufsregeln und Verkaufsbilanz

- „Verkaufsregeln“ steuert Bestand, maximale Menge je Posten, Preis und Laufzeit je Gruppe oder Gegenstand. Eigene Werte ersetzen nur die gewählten Gruppenwerte. Für einen Gegenstand kannst du den Mindestpreis und die Ausnahme direkt setzen. Der Verkaufsschutz bleibt aktiv.
- Die Bilanz zählt erkannte Verkäufe und Rückläufer aus bis zu 500 Belegen je Charakter und Markt. Ab drei Rückläufern in Folge hebt sie Ladenhüter hervor. Die letzte Stückpreisanzeige setzt einen eindeutigen Beleg voraus. Gebühren sind abgezogen, verlorene Kautionen fehlen. Ohne eindeutige Nummer bleiben Verkäufe getrennt nach Name. Identische Briefe mit ähnlichem Ablaufzeitpunkt können zu niedrig gezählt werden.

## 0.32.0 – 20.12.2026 – Schnell verkaufen am Auktionshaus

- Neuer Knopf „Schnell verkaufen“ im Kasten „GoalHub: Preise“ am Auktionshaus (oder `/goalhub verkaufen`): eine fertige Verkaufsliste aus deinen Taschen. Menge, Preis und Dauer sind ausgefüllt. Ein Klick stellt genau einen Posten ein und holt den nächsten.
- Das geht auch mit einer Taste: Tastenbelegung des Spiels, Gruppe GoalHub, „Nächsten Posten einstellen“.
- „Was verkaufe ich?“: Du wählst, welche Gruppen GoalHub anbietet. An sind Stoffe, Kräuter, Erze, Leder, andere Handwerkswaren, Rezepte und grüne Ausrüstung. Aus sind blaue und epische Ausrüstung, Verbrauchsgüter und alles andere. Einzelne Gegenstände stellst du auf „immer“ oder „nie“, auch mit eigenem Mindestpreis.
- Verkaufsschutz: Was zu wenig bringt, kommt gar nicht erst in die Liste. Geprüft werden dein Mindestpreis, der Händlerpreis (nach Abzug mindestens 20 % mehr), der übliche Preis aus deinen Scans (mindestens 70 %) und der ganze Posten (mindestens 10 Silber). Die Grenzen kannst du ändern. Vor dem Einstellen prüft GoalHub noch einmal mit dem Preis von jetzt.
- „Nicht dabei“ zeigt die ausgelassenen Gegenstände mit Grund. Gebundene, graue und Quest-Gegenstände bietet GoalHub nie an; was ein Vorrat oder ein Ziel braucht, bleibt bei dir.
- Voraussetzung ist ein frischer Preis-Scan. GoalHub stellt nur auf deinen Klick ein. Kaufen und bieten tut es weiterhin nie.
- Nur außerhalb des Spiels geprüft. `/goalhub diagnose` zeigt in der Zeile `auction:sell`, ob das Spiel alle nötigen Funktionen anbietet.

## 0.31.0 – 19.12.2026 – Klippen-Hilfe für Jäger

- Springst du mit Begleiter von einer Klippe, läuft er sonst den langen Weg außen herum und zieht Gegner. Dafür gibt es jetzt eine Taste: Sie gibt dein Tier frei, ruft es zurück oder belebt es wieder, wenn es tot ist. Im Kampf gibt sie es nicht frei.
- Die Taste belegst du einmal selbst: Tastenbelegung des Spiels, Gruppe GoalHub, „Begleiter freigeben oder rufen“.
- Klippen merken: Nach einem tiefen Sprung mit Begleiter fragt GoalHub, ob es die Absprungstelle merken soll. Kommst du mit Begleiter wieder in die Nähe, steht dort „Klippe voraus“ und die Taste.
- Nach der Landung erinnert dich GoalHub, wenn dein Tier noch weg ist.
- GoalHub kennt keine Höhe. Der Hinweis kann deshalb auch unten am Fuß einer Klippe kommen. „Stelle vergessen“ löscht sie wieder.
- `/goalhub klippe` zeigt den Zustand; „merken“, „weg“, „an“ oder „aus“ dahinter steuert die Hilfe. Im Aussehen „Veredelt“ gibt es dafür auch einen Schalter unter „Erinnerungen & Hilfen“.
- Nur außerhalb des Spiels geprüft. `/goalhub diagnose` zeigt in der Zeile `pet:cliff`, ob das Spiel Zauber, Sturz und Position meldet.

## 0.30.0 – 19.12.2026 – Marken zählen mit, Ruf-Ziel mit einem Klick

- Beim Schlachtfeld-Ruf rechnet GoalHub jetzt die Marken in deinen Taschen mit: „noch ca. 42 AVs bis Ehrfürchtig (mit Marken 38)“. Reichen sie ganz, steht dort „genug Marken in den Taschen“ und wie viele Abgaben es noch sind. Der Tooltip zeigt die Rechnung.
- Wie viel Ruf eine Abgabe bringt, misst GoalHub selbst: Gib dieselben Marken zweimal außerhalb des Schlachtfelds ab, jeweils mit kurzem Abstand. Gibt es mehrere Abgaben, zählt die mit dem meisten Ruf, nie alle zusammen. Marken aus künftigen Matches sind nicht eingerechnet.
- Ruf-Ziel mit einem Klick: Nach einem Schlachtfeld, nach 10 gemessenen Ruf-Gegnern oder nach zwei gleichen Abgaben fragt GoalHub einmal je Fraktion, ob es das Ziel bis Ehrfürchtig anlegen soll. Danach steht die Zahl in deiner Leiste. Im Kampf und im Schlachtfeld bleibt die Frage zu und kommt danach.
- Abschalten kannst du die Frage im Aussehen „Veredelt“ unter Einstellungen, „Erinnerungen & Hilfen“, „Ruf-Ziel vorschlagen“. Alle Texte gibt es in allen sechs Sprachen.
- Nur außerhalb des Spiels geprüft. Offen ist vor allem, ob Marken in Forever Gegenstände sind. Sind sie eine Währung, rechnet GoalHub sie noch nicht mit; `/goalhub diagnose` zeigt das in der Zeile `rep:gains` bei `currencies`.

## 0.29.0 – 18.12.2026 – Wie viele würfeln Bedarf, wie viele Gier?

- Am Würfelfenster des Spiels steht jetzt am Bedarf-Knopf und am Gier-Knopf eine kleine Zahl: so viele aus deiner Gruppe haben das schon gewählt. Mit der Maus auf dem Knopf siehst du die Namen, dazu wer gepasst und wer noch nicht gewählt hat.
- Das geht auch im Kampf. Dafür liest GoalHub nur die Würfelliste und die Würfelfenster des Spiels, sonst weiterhin nichts. Hält das Spiel die Werte im Kampf zurück, steht keine Zahl da, und GoalHub liest nach dem Kampf neu.
- Werden zwei gleiche Gegenstände gleichzeitig ausgewürfelt und GoalHub kann sie nicht sicher trennen, steht ein „?“ statt einer falschen Zahl da.
- Neu: `/goalhub wurf` (auch `/gh loot`, `/gh roll`) zeigt die letzten fünf Würfe dieser Sitzung mit Namen. Ein- und ausschalten kannst du den Würfelzähler im Aussehen „Veredelt“ unter Einstellungen, „Erinnerungen & Hilfen“. Alle Texte gibt es in allen sechs Sprachen.
- Nur außerhalb des Spiels geprüft. Ob Forever die Wahl der anderen live meldet und die Würfelfenster so heißen wie angenommen, steht noch aus. `/goalhub diagnose` zeigt in der Zeile `loot:rolls`, woran es liegt.

## 0.28.0 – 18.12.2026 – Ruf-Rechner: wie viele Gegner oder Abgaben noch fehlen?

- Hast du ein Ruf-Ziel (außer bei den Schlachtfeldern), steht dort, wo sonst die Restzeit steht, zum Beispiel „noch ca. 299 Gegner bis Freundlich“ oder „noch 108× Eisenerz bis Freundlich“. Die Zahl erscheint in der Leiste, im Fenster, im Tooltip und beim Teilen, dort mit dem aktuellen Ruf und der Rechnung dahinter.
- GoalHub misst selbst. Gegner: Nach jedem Kampf rechnet es aus, wie viel Ruf dazugekommen ist und für wie viele Gegner, und merkt sich je Fraktion die letzten 20 Kämpfe. Abgaben: Gibst du dieselbe Quest mit denselben Gegenständen zum zweiten Mal ab, merkt sich GoalHub, wie viel Ruf eine Abgabe bringt und was dafür nötig ist. Einmalige Quests zeigt es nie an. Was in deinen Taschen liegt, wird abgezogen; reicht es schon, steht dort „genug in den Taschen: noch N Abgaben“.
- Im Kampf liest GoalHub nichts: Es zählt nur die Ereignisse und liest den Ruf erst kurz nach dem Kampf. Ist die Zahl der Ereignisse unklar (zum Beispiel eine zweite Fraktion fällt gleichzeitig), wirft GoalHub den Kampf lieber weg, als zu raten. In Schlachtfeldern wird nicht gemessen.
- Bis zu 10 gemessenen Gegnern steht „(Schätzung)“ dabei. Ohne Messung bleibt die Restzeit stehen; der Tooltip sagt dann, dass GoalHub die Zahl nach den ersten Gegnern oder zwei gleichen Abgaben kennt.
- Holzschlundfeste: Dort gibt ein fester Richtwert 50 Ruf für 5 Federn oder 5 Perlen (aus Spielerseiten, wow-pro.com, Stand Dez. 2026, kein amtlicher Wert); eigene Messungen gehen vor. Gegner geben dort nur bis Respektvoll Ruf, darüber rechnet GoalHub nur mit Abgaben und sagt das im Tooltip.
- Neu: `/goalhub ruf` (auch `/gh rep`, `/goalhub reputation`) zeigt je Ruf-Ziel eine Zeile mit Stufe und Kurztext. Hast du noch kein Ziel, steht dort, wie du eins anlegst. Alle Texte gibt es in allen sechs Sprachen.
- Nur außerhalb des Spiels geprüft. Ob das Spiel die Ruf-Ereignisse im Kampf und das Abgabefenster der Quests (Gegenstände und Quest-Nummer) so liefert wie angenommen, steht noch aus.

## 0.27.0 – 18.12.2026 – Wie viele Schlachtfelder noch bis Ehrfürchtig?

- Hast du ein Ruf-Ziel für Alteractal, Warsongschlucht, Arathibecken oder die neuen Darkspear-Inseln, steht dort, wo sonst die Restzeit steht, zum Beispiel „noch ca. 42 AVs bis Ehrfürchtig“. Beim Alteractal zählt GoalHub AVs, bei den anderen „Matches“. Die Zahl erscheint in der Leiste, im Fenster und im Tooltip, dort mit dem aktuellen Ruf und der Rechnung dahinter.
- GoalHub misst selbst: Es merkt sich deinen Ruf beim Betreten eines Schlachtfelds und rechnet beim Verlassen aus, wie viel Ruf das Match gebracht hat. Gerechnet wird mit dem Schnitt deiner letzten 10 Matches je Schlachtfeld. Ein /reload mitten im Match schadet nicht, im Kampf liest GoalHub nichts.
- Bis du drei eigene Matches hast, ist die Zahl eine Schätzung und steht mit „(Schätzung)“ da. Bis zum ersten Match nimmt GoalHub einen groben Richtwert: Alteractal 900 Ruf, Warsongschlucht 70, Arathibecken 80. Das sind Richtwerte aus Spielerberichten und eigenen Schätzungen, keine amtlichen Werte. Für die Darkspear-Inseln gibt es keinen Richtwert: Dort steht bis zum ersten Match nur, wie viel Ruf noch fehlt.
- Ruf aus abgegebenen Marken ist nicht eingerechnet; damit geht es schneller. Nach jedem Match schreibt GoalHub eine Zeile in den Chat.
- Neu: `/goalhub av` (auch `/gh bg`) zeigt je Schlachtfeld deiner Seite eine Zeile mit Ruf und fehlenden Matches. Hast du noch kein Ziel dafür, steht darunter, wie du eins anlegst. Die beiden Darkspear-Fraktionen lassen sich jetzt als Ziel wählen. Alle Texte gibt es in allen sechs Sprachen.
- Nur außerhalb des Spiels geprüft. Ob das Spiel den Ruf beim Betreten und Verlassen eines Schlachtfelds wie erwartet liefert, steht noch aus.

## 0.26.0 – 16.12.2026 – Veredelt als Feldbuch und neue Farmansicht

- Die fünf Reiter haben im Standardaussehen „Veredelt“ eine gemeinsame Kopfzeile mit Symbolen und lesbaren Namen. Ziele, Einstellungen und Nebenfenster greifen die Farben von Tannengrün, Pergament und Messing auf. Die anderen drei Aussehen bleiben wählbar.
- Während einer Farmrunde siehst du die geschätzte Goldrate nach Kosten, die Änderung im Geldbeutel und den Wert unverkaufter Beute getrennt. Beuteliste, Vorräte und der optionale Weg zum Händler stehen nebeneinander. In der Pause siehst du Einnahmen und Ausgaben.
- Bei einem besonders wertvollen Einzelfund kannst du die Stundenrate zum Vergleich ohne ein Exemplar anzeigen. Die Beuteliste und die Gesamtsumme bleiben gleich.
- Im kleinen Farmfenster siehst du die Rate, die Laufzeit und die voraussichtliche Restzeit deiner Vorräte. „Details“ öffnet die ausführliche Ansicht, „Groß“ führt zurück zu „Farmen“.
- Die neue Darstellung ist im Simulator geprüft. Der Test in WoW Forever steht aus.

## 0.25.0 – 15.12.2026 – Wie lange kann ich noch farmen?

- In „Farmen“ und im kleinen Farmfenster siehst du während der Runde freie Taschenplätze und als Jäger den Vorrat deiner angelegten Munition. Nach mindestens drei Minuten und zwei Rückgängen pro Wert erscheint die geschätzte Restzeit.
- Im Reiter „Farmen“ siehst du den nächsten besuchten Händler, bei dem du den Gezackten Pfeil oder die entsprechenden Kugeln für Stufe 40 gesehen hast. Du kannst ihn auf der Karte markieren.
- Im Kampf bleibt der letzte Stand stehen. Die Schätzung und die Händlererkennung sind nur außerhalb des Spiels geprüft.

## 0.24.1 – 15.12.2026 – Automatischer Munitionskauf ab Stufe 40

- GoalHub kauft nur die beste nutzbare Munition, die mindestens Stufe 40 erfordert. Bei gleicher benötigter Stufe und Gegenstandsstufe hat „Gezackter Pfeil“ Vorrang.
- Hat der Händler nur schwächere Sorten oder reicht das Budget für die beste Sorte nicht, bleibt das Gold bei dir. Angefangene Stapel anderer Sorten bleiben unberührt.
- Nur außerhalb des Spiels geprüft.

## 0.24.0 – 09.12.2026 – Woher deine Erfahrung kommt

- Unter dem Erfahrungsbalken im Charakter-Reiter steht jetzt, woher deine Erfahrung kommt: Quests, Kills, Entdecken und Sonstiges, jeweils in Prozent.
- Beim Draufzeigen siehst du die genauen Zahlen, einmal insgesamt und einmal für diese Sitzung, und seit wann GoalHub mitzählt. Gezählt wird ab dieser Fassung.
- Kill-Erfahrung zählt erst nach dem Kampf: Im Kampf liest GoalHub nichts.
- Die Charakterseite ist an ein paar Stellen etwas enger gesetzt, damit alles Platz hat.
- `/gh diagnose` nennt die Summen.
- Nur außerhalb des Spiels geprüft.

## 0.23.0 – 07.12.2026 – Trainer, Händler und Farmspots fürs Berufe-Leveln

- Bei „Beruf skillen“ stehen jetzt direkt darunter: der Trainer, bei Rezepten vom Händler der Händler, und die drei besten Farmspots für deinen aktuellen Rang (Kürschnerei, Angeln, Kochen, Lederverarbeitung), passend zu Stufe und Fraktion, der nächste zuerst. Jede Zeile hat einen kleinen Kartenknopf, um den Punkt auf der Karte zu setzen.
- Beim Besorgen und in der Sammel- und Bastelliste steht bei Dingen, die ein bekannter Händler verkauft, der Händler mit Ort direkt in der Zeile.
- GoalHub lernt im Spiel: Jeder Händler und Trainer, dessen Fenster du öffnest, wird kontoweit mit Name und genauem Ort gemerkt und gilt dann als „im Spiel bestätigt“. Mit Questie kommen weitere Händler dazu.
- Ehrlich gesagt: Ohne Besuch kennt GoalHub Trainer und Handwerkswaren-Händler nur als Stadt (Kartenpunkt Stadtmitte) und Farmspots nur als Gebiet (Kartenpunkt Gebietsmitte). Rezepthändler kommen nur aus deinen Besuchen.
- `/gh diagnose` zählt bekannte und gemerkte Trainer und Händler.
- Nur außerhalb des Spiels geprüft.

## 0.22.0 – 07.12.2026 – Direkte Listen statt Klicks

- Munitionshändler stehen als kompakte Liste da, alle auf einmal: Name, Gebiet mit Koordinaten, Entfernung und Richtung, was er verkauft. Der nächste steht oben und ist hervorgehoben. Der Kartenpunkt ist nur noch ein kleiner Knopf in der Zeile; der Knopf „Alle zeigen“ ist weg.
- Die Erinnerung „Munition“ nennt Gebiet und Koordinaten des nächsten Händlers.
- Von Anfang an offen: „Später“ im Plan, die Schritte der ersten drei Ziele im Reiter Stand, alle Farmplätze und Sitzungen im Reiter Gold. Zuklappen geht weiter.
- Mehr steht direkt in der Zeile statt im Tooltip: der Weg beim Besorgen als ganzer Satz, die Position eines Farmplatzes, bei Beruf skillen ein Hinweis, wenn ein Händler das Rezept verkauft. Hinweise stehen bei jedem offenen Ziel-Schritt, nicht nur beim nächsten.
- Nur außerhalb des Spiels geprüft.

## 0.21.1 – 07.12.2026 – Sammel- und Bastelliste direkt im Reiter Heute

- Im Reiter Heute steht unter „Besorgen“ jetzt die Karte „Neue Sammel- und Bastelliste“ mit dem Knopf „Liste anlegen“. Bisher fand man die Liste nur über „Ziel hinzufügen“ im Reiter Stand.
- Nur außerhalb des Spiels geprüft.

## 0.21.0 – 06.12.2026 – Flüstern in Farben

- Neu: Flüstern in Farben. Jede Person, die dir flüstert oder der du flüsterst, bekommt eine eigene, feste Farbe für den Nachrichtentext (auch Battle.net). So siehst du sofort, wer schreibt. Der Name selbst bleibt in der üblichen Farbe.
- Im Kampf und bei gesperrten Werten bleibt jede Nachricht unverändert. Links in der Nachricht bleiben anklickbar.
- Abschaltbar unter Einstellungen → „Erinnerungen & Hilfen“ → „Flüstern in Farben“ (nur im Aussehen „Veredelt“, im klassischen Menü fehlt der Platz).
- Der Knopf an der Sammel- und Bastelliste heißt jetzt „Liste bearbeiten“ statt „Vorrat bearbeiten“.
- Nur außerhalb des Spiels geprüft. Im Spiel ungeprüft: ob Forever den Chat-Filter wie Retail anbietet.

## 0.20.0 – 06.12.2026 – Sammel- und Bastelliste, Beruf skillen, Munition automatisch kaufen

- Neu: „Sammel- und Bastelliste“ (Kachel im Ziel-Assistenten, früher „Raid-Vorrat“). Du stellst ein Ziel aus Einträgen zusammen, zum Beispiel 30× Elementarerde sammeln oder 4× Großer Naturschutztrank herstellen.
  - Beim Herstellen rechnet GoalHub die Zutaten aus, auch für Zwischenprodukte (bis zwei Ebenen tief), und zeigt Bestand über alle Charaktere und was noch fehlt.
  - Die Rezepte kommen aus deinem eigenen Berufsfenster (einmal öffnen genügt, auch auf Twinks). Kennt GoalHub ein Rezept nicht, trägst du die Zutaten von Hand ein; das geht dem Berufsfenster vor.
  - Gegenstände fügst du per Umschalt-Klick, Nummer oder Namenssuche hinzu. Die Suche findet, was du besitzt oder was in deinen Rezepten vorkommt. Ziehen aus der Tasche geht noch nicht.
  - Der Raid-Teil (Anlass, Rolle) bleibt über den Knopf „Für einen Raid“ erhalten. Alte Raid-Vorräte laufen weiter.
- Neu: „Beruf skillen“ im Reiter Heute und als nächster Schritt im Berufsziel, für Kürschnerei, Lederverarbeitung, Kochen und Angeln. GoalHub nennt, wo und womit du jetzt am besten steigerst, dazu zwei Alternativen, den Kartenpunkt und rechtzeitig den nächsten Trainer.
  - Die Routen sind selbst zusammengestellt aus Spielregeln und eigenem Wissen, nicht aus Datenbanken übernommen. Gebiete, Tierstufen und Rezeptgrenzen sind Annahmen und als „im Spiel nicht geprüft“ gekennzeichnet.
- Neu: Jäger kaufen beim Händler von selbst Munition. GoalHub füllt Köcher oder Munitionsbeutel mit der besten Munition, die du benutzen kannst.
  - Nie im Kampf, höchstens 10 Gold je Besuch (einstellbar), nie mehr als 20 % deines Geldes, und mindestens 50 Silber bleiben übrig (einstellbar).
  - Abschaltbar in den Einstellungen unter „Erinnerungen & Hilfen“ (nur im Aussehen „Veredelt“). Die Diagnose zeigt, was beim letzten Besuch passiert ist.
- Nur außerhalb des Spiels geprüft. Im Spiel ungeprüft: Umschalt-Klick ins Suchfeld, Rezepte aus echten Berufsfenstern, alle Skillrouten-Daten, der Kauf selbst (Waffen- und Taschenarten, Kaufmengen).

## 0.19.1 – 04.12.2026 – Händler beim Besuch merken

- Öffnest du das Fenster eines Händlers, der Pfeile oder Kugeln verkauft, merkt GoalHub ihn sich mit Ort und Munitionsart. So füllt sich die lückenhafte Händlerliste von selbst. Gemerkt wird für alle Charaktere des Kontos, die Meldung im Chat bekommen nur Jäger.
- Selbst besuchte Händler gelten als „im Spiel bestätigt“ und gehen der mitgelieferten Liste und Questie vor.
- Ein falscher Händler lässt sich per Rechtsklick in „Munition kaufen“ vergessen (mit Rückfrage). Er erscheint erst wieder, wenn du ihn besuchst.
- Die Diagnose nennt, wie viele Händler bekannt und wie viele davon bestätigt sind.
- Im Kampf liest GoalHub nichts. Nur außerhalb des Spiels geprüft.

## 0.19.0 – 04.12.2026 – Munitionshändler in der Nähe

- Jäger sehen jetzt, wo sie Munition kaufen können: der nächste Händler mit Gebiet, ungefährer Entfernung und Himmelsrichtung. Ein Klick auf „Auf Karte zeigen“ setzt den Kartenpunkt.
- Im Reiter Stand gibt es den Abschnitt „Munition kaufen“ mit dem nächsten Händler und allen weiteren im Gebiet und in den Nachbargebieten, die nächsten zuerst. Ist die Munition knapp, steht der Händler auch im Reiter Heute und in der Erinnerung.
- Befehl `/goalhub munition` (englisch `/goalhub ammo`): nennt den nächsten Händler im Chat und setzt den Kartenpunkt.
- Nur für Jäger und nur Händler der eigenen Fraktion, dazu neutrale.
- Die Händlerliste ist selbst zusammengestellt und noch lückenhaft (46 Händler; es fehlen u. a. Orgrimmar, Eisenschmiede und das Brachland). Ist Questie installiert, ergänzt GoalHub fehlende Händler im Spiel aus dessen Daten.
- Nur außerhalb des Spiels geprüft. Im Spiel ungeprüft: Koordinaten der Händler, Kartengrößen für die Entfernung, das Lesen aus Questie.

## 0.18.0 – 04.12.2026 – Neues Aussehen „Veredelt“ und Simulator

- Neues Aussehen „Veredelt“ ist jetzt Standard: Pergament, Gold und Leder, Reiter als Lesezeichen, die Zeitwahl steht in der Titelzeile, rote Knöpfe nur für den wichtigsten Schritt.
- Die Einstellungen liegen auf zwei Lesezeichen („Fenster & Bewertung“, „Erinnerungen & Hilfen“). Unter jeder Einstellung steht ein Satz, wofür sie ist. Statt Häkchen gibt es Rauten.
- „Dunkel“, „Modern warm“ und „Klassisch“ bleiben in den Einstellungen wählbar. Wer bisher „Dunkel“ hatte, bekommt einmal „Veredelt“ und kann zurückwechseln.
- Für die Entwicklung: Der Simulator gleicht jetzt echten Screenshots aus dem Spiel (`npm run spiegel:vergleich`) und lässt sich im Browser durchklicken (`npm run simulator`): Reiter, Knöpfe, Abschnitte, Tooltips, Aussehen, Sprache, Befehle, Kampf-Zustand.
- Nur außerhalb des Spiels geprüft. Im Spiel ungeprüft: die Rauten-Grafiken, echte Schriftbreiten und Fensterhöhen, die kyrillische Schrift im neuen Aussehen.

## 0.17.2 – 27.11.2026 – Schnellerer Auktionshaus-Scan

- Schnell-Scan im Auktionshaus: GoalHub holt alle Angebote in einem Zug, in wenigen Sekunden statt Minuten. Das Spiel erlaubt das nur alle 15 Minuten. Dazwischen, oder wenn es in dieser Spielfassung nicht geht, scannt GoalHub wie bisher Seite für Seite. Am Knopf steht vorher, welcher Weg gilt. Abschaltbar in den Einstellungen („Schnell-Scan benutzen, wenn möglich“).
- Der Scan Seite für Seite ist schneller: GoalHub prüft zehnmal je Sekunde, ob das Spiel die nächste Anfrage erlaubt, und baut die Anzeige nicht mehr nach jeder Seite neu.
- Nach jedem Scan steht im Chat, wie lange er brauchte und wie viel davon Warten war.
- Preis im Schnell-Scan: einzelne Lockangebote weit unter dem Markt werden gedämpft. Es gilt der billigste Preis, hinter dem mindestens 3 Prozent der Menge stehen.
- Preistrends werden nur aus Scans desselben Wegs gebildet. Nach dem ersten Schnell-Scan gibt es deshalb erst ab dem zweiten Tag wieder einen Trend.
- Nur außerhalb des Spiels geprüft (91.246 Prüfpunkte, 0 Fehler). Ob der Schnell-Scan in Forever funktioniert, zeigt erst das Spiel. Wenn nicht, bleibt alles wie vorher, nur der Seiten-Scan ist schneller.

## 0.17.1 – 27.11.2026 – Vier weitere Sprachen

- Vier neue Sprachen: Französisch, Spanisch, Russisch und Portugiesisch (Brasilien). Jede hat 2.151 Texte, alle vollständig.
- „Automatisch“ nimmt die Sprache des Spiels, also auch mexikanisches Spanisch und europäisches Portugiesisch. Fehlt ein Text, erscheint er auf Englisch.
- Sprachwahl in den Einstellungen: ein Knopf „Sprache: Deutsch ›“ öffnet eine Liste mit den Namen der Sprachen.
- Die neuen Sprachen sind maschinell übersetzt und nicht von Muttersprachlern geprüft. Schiefe Sätze bitte über „Fehler melden“ schicken.
- Preise im Farm-Fenster lassen sich mit den Münzkürzeln der eigenen Sprache eingeben. g, s, k und c gelten immer. Eine Eingabe mit unbekannten Buchstaben wird jetzt abgelehnt, statt halb gelesen zu werden.
- Der Fehlerbericht hat immer englische Kopfzeilen, damit der Entwickler ihn lesen kann.
- Hilfe und Diagnose gehen auch mit Wörtern der neuen Sprachen, zum Beispiel `/goalhub aide`.
- Nur außerhalb des Spiels geprüft (88.390 Prüfpunkte, 0 Fehler). Im Spiel ungeprüft sind die kyrillische Schrift, Namen von Fraktionen, Gebieten, Instanzen und Berufsstufen in den neuen Sprachen sowie die Breite langer Texte.

## 0.17.0 – 27.11.2026 – Karte, Besorgen, Gemeinsam spielen

- Auf Karte zeigen: Der Knopf an offenen Quest-Schritten (Reiter Stand) und an jedem Farmplatz (Reiter Gold) setzt den Kartenpunkt des Spiels. GoalHub entfernt nur seinen eigenen Punkt und fragt nach, bevor es einen selbst gesetzten ersetzt. Farmplätze merken sich ihren Ort beim nächsten Farmen.
- Besorgen (Reiter Heute) zeigt jetzt, was alle deine Ziele noch brauchen:
  - je Gegenstand: wofür er gebraucht wird, wo er schon liegt (auch bei anderen Charakteren, mit Alter der Angabe), wie viel fehlt und der beste Weg (Händler, Auktionshaus, herstellen, sammeln, per Post holen),
  - umschaltbar nach Gegenstand oder nach Ziel, unten die Summe.
- Was ein Ziel braucht, bietet „Wertvolles“ nicht zum Verkauf an, und „Kann weg“ wirft es nicht weg.
- Neue Ziele „Gemeinsam spielen“: Gilde, Freunde, Handel, Gruppe, Dungeon-Bosse, Emotes (8 Einträge im Katalog). Zählt etwas im Spiel nicht, lässt es sich von Hand abhaken.
- Zum Weitersagen kopieren: lesbarer Text deiner Ziele für Discord oder Chat. Auf Wunsch eine Zeile in den Gildenchat, nur auf Klick und mit Rückfrage.
- Fehler melden: Fenster mit kopierbarem Bericht. Namen deiner Charaktere, deines Realms und deiner Gilde werden ersetzt, Gold steht nicht drin. GoalHub verschickt selbst nichts.
- Nur außerhalb des Spiels geprüft (84.140 Prüfpunkte, 0 Fehler), im Spiel ungeprüft. Kartenpunkt und die Zählung der sozialen Ziele beruhen auf Annahmen über die Schnittstelle von Forever.

## 0.16.2 – 27.11.2026 – Ein Reiter, eine Frage

- Jeder Reiter beantwortet jetzt genau eine Frage. Nichts steht mehr doppelt.
- Heute („Was mache ich jetzt?“):
  - „Gestern offen“ und die Einkaufsliste („Besorgen“) stehen jetzt hier.
  - Erinnerungen, die schon im Plan stehen, kommen nicht mehr zusätzlich unter „Nicht vergessen“.
  - Die Erklärung der Zeitschätzung steht hinter „Zeit für heute (?)“.
- Stand („Wie weit bin ich?“): Ziele und Charaktere. Die Rolle steht nur noch hier.
- Schätze („Was liegt bei mir und was ist es wert?“):
  - „Wertvolles“ zeigt jetzt alle Charaktere mit Fundort, Händlerwert, Auktionshauspreis und dem Alter der Angabe.
  - „Das hast du schon“ aus Gold ist darin aufgegangen.
- Farmen („Was bringt diese Runde?“): nur noch eine Sitzung, laufend oder aus Gold geöffnet, mit Zurück-Knopf.
- Gold („Was hat das Farmen gebracht, was lohnt sich am Markt?“):
  - die einzige Sitzungsliste, dazu Gegnertypen, Farmplätze und Beste Zeiten,
  - „Insgesamt“ öffnet die Beute aller Sitzungen,
  - Gold pro Stunde bei Plätzen, Gegnertypen und Zeiten ist einheitlich (nur Beute und Münzen, aktuelle Preise). Ein Satz erklärt den Unterschied zur Gesamtzahl.
- Wo etwas umgezogen ist, steht am Ende des Reiters ein Abschnitt „Umgezogen“ mit Knopf zum neuen Ort.
- Die Zielleiste hat die Gruppe „Für heute“.
- Nur außerhalb des Spiels geprüft (78.819 Prüfpunkte, 0 Fehler). Im Spiel noch ungeprüft.

## 0.16.1 – 27.11.2026 – Was farme ich heute? und Raid-Vorrat

- Reiter „Heute“: neuer Abschnitt „Was farme ich heute?“ mit höchstens drei Vorschlägen. Jeder hat einen Satz „warum“ und einen Knopf:
  - für deinen Vorrat, mit Termin und fehlender Menge,
  - dein bester Farmplatz zur jetzigen Tageszeit,
  - was sich am Markt lohnt.
- Neue Ziel-Art „Raid-Vorrat“ (Reiter „Stand“): Du legst fest, was du vor einem Raid dabeihaben willst (Anlass, Rolle, Liste mit Mengen). GoalHub zählt den Bestand über alle Charaktere. Bei jedem fehlenden Gegenstand sagt es, was Kaufen oder Herstellen kostet.
- Anlegen über die Kachel „Raid-Vorrat“ oder über drei Katalog-Einträge für Onyxia. Teilen über „Ziele teilen“.
- Kalender: Onyxias Hort, Hyjalgipfel und Barrow Deeps öffnen am 9. Dezember 2026. Offiziell bestätigt ist nur Feuerwiderstand für Onyxia. Alles andere sind übliche Raid-Vorräte (Annahme).
- Rezepte: GoalHub merkt sich die Zutaten aus deinem eigenen Berufsfenster, sobald du es öffnest (auch auf einem Twink). Fremde Rezeptlisten sind nicht eingebaut.
- Was ein Vorrat noch braucht, wird nicht mehr zum Verkaufen oder Wegwerfen vorgeschlagen.
- Reiter „Gold“ verweist für die Tagesempfehlung auf „Heute“. So steht nichts doppelt.
- Kleinere Korrekturen an der Farm-Auswertung aus 0.16.0.
- Nur außerhalb des Spiels geprüft (78.495 Prüfpunkte, 0 Fehler). Rezept-Lesen, Gegenstandsnummern und Mengen je Rolle sind Annahmen. Im Spiel prüfen.

## 0.16.0 – 26.11.2026 – Gold-Zentrale, Teil 1

- Farmplätze: GoalHub merkt sich beim Farmen, wo du bist (Gebiet und Teilgebiet). Je Platz rechnet es Gold pro Stunde, Gegner pro Stunde, Leerlauf (Wartezeit zwischen Gegnern) und Konkurrenz durch andere Spieler aus.
- Der Reiter „Gold“ zeigt jetzt oben die Auswertung:
  - „Deine Ausbeute“: heute, 7 Tage, insgesamt,
  - „Deine Farmplätze“ als Rangliste,
  - „Deine Sitzungen“: ein Klick öffnet die Sitzung im Reiter Farmen,
  - „Beste Zeiten“: nach Tagesabschnitten.
- Live-Tipps beim Farmen, im Reiter Farmen und im kleinen Fenster. Es erscheint höchstens einer zugleich. Abschaltbar über „Tipps beim Farmen“. Die Tipps melden: schlechter als dein Schnitt, viel Konkurrenz, wenig Gegner, Taschen fast voll, neuer Bestwert.
- Es werden nur Zähler gespeichert, keine Namen anderer Spieler. Im Kampf liest GoalHub weiterhin nichts. Gezählt werden nur Gegner, die außerhalb des Kampfes geplündert werden.
- Kleinigkeiten am Vorführmodus und am Entwickler-Spiegel.
- Nur außerhalb des Spiels geprüft (73.051 Prüfpunkte, 0 Fehler). Ortserkennung, Konkurrenz-Messung und die Schwellen (45 s Leerlauf, dicht/mittel/dünn) sind Annahmen. Im Spiel prüfen.

## 0.15.1 – 26.11.2026 – Vorführmodus, Simulator mit Spielgrafik

- Neu: Vorführmodus `/goalhub vorführen` (auch `demo`, `showcase`). Er öffnet nacheinander 16 Ansichten des Addons und macht je ein Bildschirmfoto, damit man das Aussehen prüfen kann. Klappt das automatische Foto nicht, führt eine schmale Leiste unten Schritt für Schritt von Hand durch. Abbrechen mit `/goalhub vorführen stop` oder zweitem Aufruf. Im Kampf bricht er ab.
- Korrektur: Metallrahmen. Fünf Rahmenteile, die es in Forever nicht gibt, werden jetzt aus den vorhandenen gespiegelt (`/goalhub atlas` zeigt den Stand).
- Werkzeug (nur Entwicklung): Der Spiegel kann die Fenster mit echten Schriften und Grafiken des Spiels zeichnen, wenn sie lokal vorliegen. Diese Bilder bleiben auf dem PC (`design/spiegel-lokal/`, nicht im Repo).
- Nur außerhalb des Spiels geprüft (71.571 Prüfpunkte, 0 Fehler). Bildschirmfoto-Funktion und Rahmen-Spiegelung sind Annahmen, im Spiel prüfen.

## 0.15.0 – 26.11.2026 – Katalog, Ziele teilen

- Der Katalog wächst von 25 auf 66 feste Ziele. Mit den Zielen, die GoalHub für deinen Charakter erzeugt, sind es rund 100 je Charakter.
- Neuer Filter „Nur Passendes“: Er zeigt nur Ziele, die zu deinem Charakter passen.
- Jede Katalogseite zeigt zwölf Zeilen.
- Ziele für Raids, die es in Forever noch nicht gibt (zum Beispiel Geschmolzener Kern, Pechschwingenhort, Zul'Gurub, Naxxramas), sind mit „Noch nicht in Forever – kommt später.“ markiert.
- Neues Fenster „Ziele teilen“: Du kopierst deine Ziele als Text und gibst ihn weiter. Einen fremden Text liest du ein, nachdem du eine Vorschau gesehen hast. Das Fenster öffnest du auch mit `/goalhub teilen`.
- „Wowhead-Link kopieren“ gibt es bei Gegenstands-, Quest- und Gegner-Zielen. Die Gegenstands-Links sind geprüft. Bei Quest- und Gegner-Links ist es eine Annahme.
- Nur außerhalb des Spiels geprüft (69.173 Prüfpunkte, 0 Fehler). Im Spiel noch zu prüfen: das Fenster „Ziele teilen“, die Wowhead-Links, die Katalogseiten.

## 0.14.1 – 26.11.2026 – Korrekturen am Ausrüstungsplaner

- Ein Entwurf aus dem Kampf geht nicht mehr ohne Rückfrage verloren. Öffnest du danach ein anderes Set, fragt GoalHub erst.
- Die Wartezeit für unbekannte Gegenstandsnummern gilt jetzt für jede Nummer einzeln.
- Die Prüfung, ob ein Set-Teil schon angelegt ist, läuft bei den Schätzen schneller.
- Teile aus dem Set eines anderen Charakters werden nicht mehr als Verbesserung vorgeschlagen. Der Tooltip sagt, zu wessen Set das Teil gehört.
- Beim Einfügen prüft GoalHub einzigartige Gegenstände.
- Texte werden nicht mehr mitten im Umlaut abgeschnitten.
- Die Restzeit erscheint schon nach der ersten Messung.
- Nur außerhalb des Spiels geprüft (69.173 Prüfpunkte, 0 Fehler).

## 0.14.0 – 26.11.2026 – Ausrüstungsplaner

- Neues Ziel „Ausrüstungsset“: Ein Set legst du als Ziel an, im Assistenten (Kachel), mit `/gh set` oder über „Set bearbeiten“ am Ziel. Das geht nur für den eigenen Charakter.
- Das Set-Fenster sieht aus wie dein Charakterfenster. Für jeden Platz gibt es einen Knopf. Du füllst ihn so:
  - Gegenstand auf den Platz ziehen,
  - Umschalt-Klick auf einen Gegenstandslink,
  - Nummer eintippen,
  - oder einen Gegenstand aus deinem Bestand wählen.
- „Aktuelle Ausrüstung übernehmen“ füllt das Set mit dem, was du gerade trägst. Rechtsklick auf einen Platz leert ihn.
- Strg-Klick auf einen Platz und „Ganzes Set anprobieren“ öffnen die Anprobe des Spiels.
- Der Fortschritt steht oben, zum Beispiel „5 von 17 Plätzen angelegt“. Je Platz siehst du:
  - angelegt,
  - liegt bereit (in Taschen, Bank oder Post),
  - oder fehlt, mit Fundort (aus Questie) und Auktionspreis.
- Ringe, Schmuck und Einhandwaffen kannst du tauschen. Eine Zweihandwaffe macht die Nebenhand frei.
- Teilen: Ein Set kopierst du als Text (`GH1:set:…`) und liest es bei einem anderen Spieler wieder ein. Das geht auch aus beliebigen Listen mit Gegenstandslinks.
- Der Tooltip zeigt bei Gegenständen „Für dein Set …“, wenn du den Gegenstand für dein Set brauchst.
- Schätze meldet „anziehen“, wenn ein Set-Teil in deiner Tasche liegt. Set-Teile werden nie zum Verkauf oder für andere Charaktere vorgeschlagen.
- Hast du ungespeicherte Änderungen, fragt GoalHub nach, bevor es das Fenster schließt. Im Kampf schließt das Fenster; dein Entwurf bleibt erhalten.
- Nur außerhalb des Spiels geprüft (66.456 Prüfpunkte, 0 Fehler). Im Spiel prüfen: Anprobe, Ziehen auf die Plätze, Umschalt-Klick, mehrzeiliges Teilen-Feld, Fenstergröße, Esc mit Rückfrage.

## 0.13.0 – 25.11.2026 – Wie lange noch?: Restzeit bis zum Ziel

- Jedes Ziel mit Zahlenfortschritt zeigt jetzt, wie lange du noch spielst, zum Beispiel „noch etwa 2 Std. (1 Abend)“. Die Angabe steht hinten an der grauen Zeile in der Leiste, im Fenster und ausführlich, wenn du das Ziel aufklappst.
- So wird gerechnet:
  - Gold-Ziele: GoalHub nimmt das Gold pro Stunde aus deinen Farm-Sitzungen. Zusätzlich steht „Bei deinem besten Gegnertyp“ dabei.
  - Gegenstands-Ziele: GoalHub nimmt dein Tempo dort, wo der Gegenstand fällt. Dafür braucht es mindestens 3 Funde in 2 Sitzungen. Steht ein Preis im Auktionshaus, zeigt GoalHub zusätzlich „oder kaufen: ca. X“.
  - Alle anderen Ziele (Ruf, Beruf, Stufe mit Erfahrungsanteil, Ehre, Zähler): GoalHub nimmt dein eigenes Tempo über die Spielzeit.
- Farm-Daten gelten nur für Ziele des eingeloggten Charakters oder für kontoweite Ziele.
- GoalHub zählt dafür die Online-Zeit je Charakter mit.
- Einstellungen in „Meine Ziele“:
  - „Restzeit anzeigen“ (an): schaltet die Angabe ein oder aus.
  - „Ein Abend dauert“ (2 Std., 1 bis 6): legt fest, wie lange ein Abend bei dir dauert. Daraus rechnet GoalHub die Zahl in Abende um.
- Zu wenig Daten? Dann steht „spiel ein wenig“ statt einer Zahl.
- Nur außerhalb des Spiels geprüft (63.420 Prüfpunkte, 0 Fehler). Im Spiel prüfen: Questie- und AtlasLoot-Zugriff, Erkennung der AtlasLoot-Eigenzeile, keine doppelte Zeile, Online-Zeit zählt nach /reload und Logout weiter, Restzeit-Anzeige in der Leiste passt.

## 0.12.3 – 25.11.2026 – Dropchancen und Fundorte

- Mit installiertem Questie zeigt der Tooltip eines Gegenstands, bei welchen Gegnern er fällt, zum Beispiel „Fällt bei: A, B (+3) – laut Questie“.
- Mit AtlasLoot kommt zusätzlich die Dropchance dazu.
- Zeigt AtlasLoot seine Dropchance schon selbst, lässt GoalHub den Prozentwert weg. So steht die Zahl nicht doppelt da.
- Die Zeile steht auch in der aufgeklappten Zielansicht von Gegenstands-Zielen.
- GoalHub liest die Daten von Questie und AtlasLoot nur zur Laufzeit. Nichts davon wird ins Addon übernommen. Ohne Questie gibt es keine Zeile.
- Neue Einstellung: „Dropchancen und Fundorte zeigen“ (an). Eine Diagnosezeile zeigt, ob GoalHub die Daten findet.
- Die Werte stammen aus Classic-Daten.
- Nur außerhalb des Spiels geprüft (63.420 Prüfpunkte, 0 Fehler). Im Spiel prüfen: Questie- und AtlasLoot-Zugriff, Erkennung der AtlasLoot-Eigenzeile, keine doppelte Zeile, Online-Zeit zählt nach /reload und Logout weiter, Restzeit-Anzeige in der Leiste passt.

## 0.12.2 – 24.11.2026 – Gegnertypen: welcher Gegner bringt am meisten Gold

- Neu auf der Farm-Seite: der Abschnitt „Gegnertypen“. Er zeigt aus all deinen gespeicherten Farm-Sitzungen, welcher Gegnertyp (zum Beispiel Humanoide, Wildtiere oder Untote) dir am meisten Gold pro Stunde gebracht hat. Dazu stehen Gold je Gegner und die Zahl der geplünderten Gegner.
- So funktioniert es: Öffnest du während einer Farm-Sitzung eine Leiche, merkt sich GoalHub den Gegnertyp. Beute und Münzen aus diesem Fenster zählen dann für diesen Typ. Am besten hast du den Gegner dabei im Ziel oder unter der Maus.
- Truhen, Erz und Kräuter stehen in einer eigenen Zeile. Plünderst du mehrere verschiedene Gegner auf einmal oder ist der Typ nicht erkennbar, landet das unter „Typ nicht erkennbar“. Beide Zeilen stehen immer am Ende der Liste.
- Gold pro Stunde ist geschätzt: GoalHub teilt die Zeit einer Sitzung auf die Zahl der geplünderten Gegner auf. Im Tooltip steht, wie viel Prozent deiner Beute einem Typ zugeordnet werden konnten und welche Gegner dabei am häufigsten vorkamen.
- Unter 10 Gegnern eines Typs steht noch keine Zahl, sondern „zu wenig Daten“.
- Im Kampf liest GoalHub weiterhin nichts. Was du im Kampf plünderst, wird dem Typ nur zugeordnet, wenn er vorher schon feststand.
- Die Daten sammelt GoalHub selbst; Daten aus anderen Addons werden nicht verwendet.
- Nur außerhalb des Spiels geprüft (62.064 Prüfpunkte, 0 Fehler). Im Spiel noch zu prüfen: ob GoalHub den Gegnertyp beim Plündern zuverlässig erkennt.

## 0.12.1 – 24.11.2026 – Feinschliff: Rückkauf, Post, Aussehen

- Rückkauf beim Händler: Kaufst du etwas zurück, zieht GoalHub den Betrag jetzt nach dem Wert des zurückgekauften Gegenstands von der richtigen Farm-Sitzung ab. Kaufst du etwas zurück, das gar keine Beute war, bleibt deine Beute unangetastet. Rundungsreste gehen nicht mehr verloren.
- Zurückgekommene Auktionen: Kommt ein Gegenstand aus dem Auktionshaus per Post zurück (abgelaufen oder zurückgezogen), zählt GoalHub ihn wieder als Beute, sobald du ihn aus dem Briefkasten nimmst.
- „Kann weg“: Bei sicheren Funden steht jetzt der Hinweis, vorher zu prüfen, ob eine Folgequest den Gegenstand noch braucht.
- Gewählte Umschalter, zum Beispiel im Farm-Fenster, sind ruhiger und trotzdem klar erkennbar: dunkle Fläche, Goldrand. Im Aussehen „Dunkel“ steht zusätzlich eine Goldlinie unten.
- Das Einstellungsfenster hat jetzt einen Titel und einen Knopf zum Schließen.
- Feine Linien sowie Ränder von Eingabefeldern und Kästchen sind pixelgenau, ohne Lücken.
- Noch nicht im Spiel geprüft: die Erkennung der Auktionshaus-Post und das Verhalten beim Schließen des Briefkastens. Was du im Kampf aus dem Briefkasten nimmst, erkennt GoalHub nicht.
- Nur außerhalb des Spiels geprüft (61.688 Prüfpunkte, 0 Fehler).

## 0.12.0 – 21.11.2026 – Zielbibliothek: fertige Ziele zum Auswählen

- Neu: die Seite „Fertige Ziele“. Du erreichst sie über „Ziel hinzufügen“ → „Fertige Ziele ansehen“ oder über den Knopf „Fertige Ziele“ bei „Deine Ziele“. Links wählst du eine Kategorie, oben kannst du suchen, rechts siehst du vor dem Hinzufügen die Schritte.
- Neun Kategorien: Stufe und Gold, Reittiere, Berufe, Dungeon-Schlüssel, Raid-Zugänge, Ruf, PvP, besondere Waffen, Raid.
- Zum Start 25 feste Ziele, darunter neun Dungeon-Schlüssel, die Zugänge zu Onyxia, Geschmolzenem Kern, Pechschwingenhort und Naxxramas, erstes und schnelles Reittier und fünf besondere Waffen. Dazu kommen Ziele passend zu deinem Charakter: „Ehrfürchtig bei …“ für jede Fraktion deiner Seite und „… auf 300“ für jeden deiner Berufe.
- Neue Ziel-Art „Anleitung“: ein Ziel mit Schritten. GoalHub hakt ab, was es lesen kann (Stufe, Gegenstand im Besitz, Quest, Ruf, Gold). Schritte, die GoalHub nicht lesen kann, hakst du in „Deine Ziele“ per Klick selbst ab.
- Schritte, die noch nicht gehen, zeigen den Grund, zum Beispiel „Braucht noch Stufe 40“.
- Im Tooltip eines Gegenstands steht, für welches deiner Ziele du ihn brauchst.
- Die Angaben der Bibliothek stammen aus Classic-Wissen und sind für Forever noch nicht im Spiel geprüft. So steht es auch bei jedem dieser Ziele.
- GoalHub liest jetzt auch den Schlüsselbund (falls Forever ihn hat).
- Erkennt GoalHub einen Schritt nicht von selbst, kannst du ihn von Hand abhaken.
- Rüstungssets sind noch nicht dabei; sie kommen mit dem Ausrüstungsplaner.
- Nur außerhalb des Spiels geprüft (60.924 Prüfpunkte, 0 Fehler).

## 0.11.3 – 21.11.2026 – Ruf-Ziele: alle Fraktionen wählbar, mit Wegen zum Ruf

- Beim Ziel „Ruf verbessern“ fehlten Fraktionen in der Auswahl. Ursache: GoalHub kannte nur, was das Ruffenster des Spiels gerade zeigte. Jetzt bringt GoalHub eine eigene Liste mit 32 Fraktionen mit (Städte, Dampfdruckkartell, Argentumdämmerung, Holzschlundfeste, Raid- und PvP-Fraktionen und weitere), passend zu deiner Seite.
- Auch Fraktionen, die du noch nicht getroffen hast, lassen sich als Ziel wählen, sofern GoalHub deinen Ruf schon einmal lesen konnte. Der Balken zählt, sobald die Fraktion in deinem Ruffenster steht, und läuft dann von deiner Stufe an.
- Fraktionen der Gegenseite (Allianz oder Horde) werden nie angeboten.
- Die Wege zum Ruf stehen als schlichte Hinweise mit Punkt unter dem Ziel, nicht als abzuhakende Aufgaben.
- In der Auswahl steht hinter jeder Fraktion deine aktuelle Stufe.
- Jedes Ruf-Ziel zeigt jetzt, wodurch du den Ruf bekommst (zum Beispiel Quests, Abgaben oder bestimmte Gegner).
- Die Fraktionsliste und die Wege stammen aus Classic-Wissen und sind für Forever noch nicht im Spiel geprüft. So steht es auch beim Ziel.
- Nur außerhalb des Spiels geprüft (56.828 Prüfpunkte, 0 Fehler).

## 0.11.2 – 21.11.2026 – Preise-Kasten am Auktionshaus verschiebbar

- Der Kasten „GoalHub: Preise“ am Auktionshaus lässt sich mit der Maus an einen anderen Platz ziehen. GoalHub merkt sich den Platz. Ein Rechtsklick auf den Kasten setzt ihn zurück an den Standardplatz.
- Der Standardplatz ist jetzt rechts neben dem Auktionshaus. Vorher lag der Kasten darunter und verdeckte die Reiter.
- Der Erklärtext im Kasten hat jetzt drei Zeilen und ist etwas kürzer, damit er nicht mehr abgeschnitten wird (im Spiel noch nicht geprüft).
- Nur außerhalb des Spiels geprüft (55.912 Prüfpunkte, 0 Fehler).

## 0.11.1 – 21.11.2026 – Gegenprüfung: dunkles Aussehen, viele Korrekturen

- Neues Standard-Aussehen „Dunkel (Standard)“: kein Buch mehr im Hintergrund, sondern eine ruhige dunkle Fläche mit feinen Goldlinien. Die Ornamente um die Gegenstandssymbole sind weg, dafür hat jedes Symbol einen dünnen Rand in der Farbe seiner Qualität. „Modern warm“ und „Klassisch“ gibt es weiter.
- Ruhiger: Die Abschnittsbalken sind einheitlich dunkel mit Goldschrift, die Farbe steht nur noch als schmaler Streifen links. Knöpfe in Listen sind dunkel mit Goldrand, kräftig ist nur noch die eine Hauptaktion der Seite.
- Das Einstellungsfenster hat zwei Spalten und passt jetzt auch auf kleinere Bildschirme. Ist der Bildschirm trotzdem zu klein, werden die Einstellungsfenster passend verkleinert.
- Geldbeträge sind besser lesbar: keine leeren Stellen mehr („12 G“ statt „12 G 0 S“), große Beträge mit Tausenderpunkt („12.345 G“). Preise kannst du auch als „12 G 50 S“ eintippen.
- Den Kurzbefehl /wm gibt es nicht mehr, weil das Spiel ihn vermutlich selbst benutzt (im Spiel noch nicht geprüft). Das Fenster öffnest du mit /goalhub oder kurz /gh.
- Farm-Sitzung: Kaufst du beim Händler etwas zurück, wird der Wert jetzt bei der Sitzung abgezogen, in der du es verkauft hast, auch wenn inzwischen eine andere Sitzung läuft. Die Seite „Gold“ und das Farmfenster zeigen für eine Sitzung jetzt denselben Wert. Der Wert der Beute rechnet die Auktionsgebühr ein, Verkauftes zählt nicht mehr doppelt.
- Meine Ziele: „Ziel erreicht“ wird nicht mehr mehrfach gemeldet, wenn der Wert um das Ziel pendelt. Im Verlauf steht je Ziel und Tag ein Eintrag.
- Kann weg: Gegenstände von täglichen und wiederholbaren Quests gelten nicht mehr als „sicher“. Was GoalHub nicht sicher weiß, steht unter „Bitte prüfen“ mit dem Grund dabei.
- Bessere Ausrüstung: Bei einem anderen Charakter nennt der Hinweis jetzt dessen Klasse. Zu einer Zweihandwaffe wird nicht mehr gleichzeitig eine Nebenhand empfohlen.
- Bekannte Grenze: Kommt eine Auktion unverkauft per Post zurück, bleibt der Gegenstand in der Sitzung als „weg“ gezählt.
- Nur außerhalb des Spiels geprüft (Probelauf, 55.890 Prüfpunkte, 0 Fehler). Im Spiel noch zu prüfen: Schärfe der feinen Linien, Breite der Texte im Einstellungsfenster, ob /gh frei ist, die Angaben des Spiels zu täglichen Quests und Raid-IDs.

## 0.11.0 – 21.11.2026 – Das Addon heißt jetzt GoalHub

- Neuer Name: Aus Waymark wird GoalHub, denn der Name Waymark war bei CurseForge schon vergeben. Am Aufbau und an den Funktionen ändert sich nichts.
- Das Fenster öffnest du jetzt mit /goalhub, kurz mit /gh. /waymark gibt es nicht mehr.
- Die Tastenbelegung musst du einmal neu setzen (Optionen, Tastaturbelegung, Eintrag GoalHub).
- Der Addon-Ordner heißt jetzt GoalHub. Ein alter Ordner Waymark im Spiel kann gelöscht werden. Gespeicherte Ziele und Sitzungen aus Waymark werden nicht übernommen, weil das Addon noch nie veröffentlicht war.
- Nur außerhalb des Spiels geprüft (Probelauf), nicht im Spiel selbst.

## 0.10.1 – 21.11.2026 – Design: einheitlich, ruhiger, edler

- Alle Fenster im Aussehen „Zauberbuch“ sehen jetzt aus wie das Buch: derselbe Metallrahmen, dieselbe dunkle Kopfleiste, Pergament als Fläche, dieselben Abschnittsbalken und Knöpfe. Das gilt für „Farm-Sitzung“, „Meine Ziele“, „Jetzt dran“, „Neues Ziel“, Menüs, Rückfragen und die Felder am Händler, Briefkasten, an der Bank und am Auktionshaus.
- Weniger Text auf einmal: Jede Seite hat nur noch eine kurze Einleitung. Die ausführliche Erklärung steht beim ersten Öffnen einmal da und danach hinter dem „?“ neben der Überschrift (Drüberfahren oder Klick). Erklärungen zu Abschnitten stehen hinter dem „?“ im Balken.
- Listen sind ruhiger: je Zeile ein Symbol, ein Titel und eine Zweitzeile, die Werte stehen rechts in einer Spalte. Höchstens ein roter Knopf je Zeile, alles Weitere sind kleine Symbolknöpfe (Stern, Pfeile, Kreuz, Stift) mit Tooltip. Sie werden voll sichtbar, wenn die Maus über der Zeile ist.
- Sauber ausgerichtet: Alles liegt in einer festen Innenfläche der Seite und läuft nicht mehr in Schnörkel, Ecken oder das Lesezeichen-Band. „Waymark“ steht klein oben im Rahmen, die Version rechts unten.
- Edler: dunkle, satte Überschriften, Knöpfe mit Tiefe und Goldrand, Zierlinien zwischen den Blöcken, Balken als dunkle Rinne mit Goldrand, weiches Einblenden beim Öffnen.
- Gegenstandsnamen stehen auf Pergament dunkel. Die Qualität zeigt der farbige Rahmen des Symbols.
- „Gestern offen“ weglegen fragt jetzt nach. Ausgeschaltete Knöpfe sagen, warum sie aus sind („Am Auktionshaus möglich.“).
- `/wm atlas` nennt zusätzlich die Größe der Rahmen-Grafiken.
- „Modern warm“ und „Klassisch“ sind unverändert.
- Nur außerhalb des Spiels geprüft (Probelauf, 48.494 Prüfpunkte, 0 Fehler). Im Spiel noch zu prüfen: die Maße der Innenflächen und Rahmen (aus einem Bild geschätzt), der Pergament-Ausschnitt der kleinen Fenster, die Symbolknöpfe bei deiner UI-Skalierung.

## 0.10.0 – 20.11.2026 – Auktionshaus-Scan und Reiter „Gold“

- Neu am Auktionshaus: ein kleines Waymark-Feld mit dem Knopf „Preise scannen“. Der Scan läuft nur auf deinen Klick, zeigt den Fortschritt und lässt sich abbrechen. Er dauert je nach Auktionshaus eine halbe bis einige Minuten. Waymark kauft, bietet und verkauft nie.
- Such während des Scans bitte nicht selbst im Auktionshaus. Tust du es doch, bricht der Scan ab und sagt dir, dass du ihn neu starten sollst. Er bricht auch ab, wenn das Auktionshaus nichts mehr liefert, spätestens nach 10 Minuten.
- Waymark merkt sich je Gegenstand Preis, Menge und den Verlauf der letzten 14 Tage. Daraus kommt der Trend: steigt, fällt oder stabil.
- Neuer Reiter „Gold“ mit drei Abschnitten: „Das hast du schon“ (Dinge aus Taschen und Bank, die im Auktionshaus mehr bringen als beim Händler, mit Erlös nach 5 % Abzug), „Das kannst du farmen“ (Rohstoffe passend zu deinen Sammelberufen) und „Aus deinen Farm-Sitzungen“ (Gold pro Stunde zu heutigen Preisen).
- Die Preise aus dem eigenen Scan gelten jetzt überall: Farm-Sitzung, Schätze und Tooltip. Reihenfolge: dein eigener Preis, eigener Scan (höchstens 7 Tage alt), Auctionator (wenn installiert), Händler.
- Farm-Sitzung: Knöpfe zeigen im Kampf sofort den richtigen Zustand. „Zurücksetzen“ beginnt sauber neu, auch für das Ziel „Gold farmen“. Die Summe in „Alle zusammen“ zählt nichts mehr doppelt. Überall heißt es jetzt „Aufgehobenes Gold“.
- Einen Knopf „Im Auktionshaus suchen“ gibt es nicht, weil er am Suchfeld des Spiels vorbeigegangen wäre. „Zeigen“ hebt den Gegenstand in deinen Taschen hervor.
- Nur außerhalb des Spiels geprüft (Probelauf, 46.470 Prüfpunkte, 0 Fehler). Im Spiel noch zu prüfen: ob der Scan in Forever läuft, ob das Feld am Auktionshaus richtig sitzt, die 5 % Abzug. Die Liste der Rohstoffe ist eine eigene Schätzung.

## 0.9.2 – 20.11.2026 – Neues Fenster „Farm-Sitzung“

- Das kleine Fenster „Farm-Sitzung“ zeigt jetzt alles auf einen Blick: Gebiet, Zustand und Uhr, Gegenstände und Gegenstände pro Stunde, Wert der Beute und Gold pro Stunde, aufgehobenes Gold und die Beuteliste mit Anzahl, Wert und Preisquelle (H = Händler, A = Auktionshaus, E = eigener Preis). Mit dem Mausrad blätterst du durch die Liste.
- Vier Knöpfe unten: Start/Stopp, Pause/Weiter, Zurücksetzen (mit Rückfrage) und Gebiete. „Gebiete“ zeigt je Gebiet die Zeit dort, den Wert und Gold pro Stunde.
- Geld steht mit den Münzsymbolen des Spiels da, auch im Reiter „Farmen“. Dort gibt es zwei neue Kacheln: Gegenstände und Gegenstände pro Stunde.
- Eingeklappt bleibt das Fenster eine Zeile. `/wm farm fenster` zeigt oder versteckt es.
- Zahlen korrigiert: Eine beendete Sitzung behält ihren Wert, auch wenn du die Beute danach verkaufst (die Stücke sind dann als „später verkauft“ markiert). Sitzungen, die länger als 24 Stunden beendet sind, werden nicht mehr nachträglich geändert. Ein Rückkauf beim Händler mindert immer. Beim Verkaufen werden die Taschen nur noch einmal gelesen.
- Bekannte Grenze: Verkaufst du Beute einer beendeten Sitzung, während eine neue läuft, zählt der Erlös bei der neuen. In „Alle zusammen“ steht dieser Wert dann zweimal.
- Nur außerhalb des Spiels geprüft (Probelauf, 42.315 Prüfpunkte, 0 Fehler). Im Spiel noch zu prüfen: Münzsymbole, Gebietswechsel, Blättern in der Liste.

## 0.9.1 – 20.11.2026 – Farm-Sitzung: richtige Zahlen bei Verkauf und Rückkauf

- Verkaufst du Beute erst nach dem Beenden oder Pausieren der Sitzung, zählt sie nicht mehr doppelt. Sie gilt dann als verkauft, auch im Ziel „Gold farmen“ mit Beutewert.
- Zurückkaufen beim Händler stimmt jetzt auch bei mehreren Stücken schnell hintereinander und nach erneutem Öffnen des Händlers. Ein normaler Kauf wird nicht mehr mit einem Rückkauf verwechselt.
- Neuer Hinweis im Reiter „Farmen“: Solange Händler, Post, Handel oder Auktionshaus offen ist, steht da, dass gerade keine Beute gezählt wird.
- Der Tooltip „Wert der Beute“ sagt jetzt ehrlich, was gemeint ist: Beute, die du noch nicht beim Händler verkauft hast. Verschickte, versteigerte oder verbrauchte Stücke erkennt Waymark nicht.
- Nur außerhalb des Spiels geprüft (Probelauf, 41.973 Prüfpunkte, 0 Fehler). Im Spiel noch zu prüfen: Erkennung des Rückkaufs.

## 0.9.0 – 20.11.2026 – Farm-Sitzung: Gold pro Stunde und Beute mit Wert

- Neuer Reiter „Farmen“: Starte eine Sitzung, farme, und sieh, wie viel Gold die Runde bringt. Oben steht groß „Gefarmt“, Gold pro Stunde und die Dauer, darunter Münzen, Wert der Beute und Verkauf beim Händler. Pause zählt nicht mit.
- Beuteliste mit Wert je Gegenstand. Der Preis kommt von deinem eigenen Preis, sonst aus Auctionator (wenn installiert), sonst vom Händler, und die Quelle steht dabei. Per Rechtsklick: „Nicht mitzählen“ und „Eigenen Preis setzen“. Beides lässt sich in den Einstellungen des Reiters einsehen und einzeln zurücknehmen.
- Frühere Sitzungen mit Ort, Datum, Dauer und Gold pro Stunde: fortsetzen, umbenennen, löschen. Ansicht „Alle zusammen“.
- Kleines Fenster „Farm-Sitzung“ am Bildschirmrand mit Gold pro Stunde und Pause-Knopf. Befehle `/wm farm`, `/wm farm start|pause|stop` und eine Tastenbelegung.
- Auf Wunsch startet die Sitzung von selbst beim Betreten eines Dungeons oder Schlachtzugs (Standard aus).
- Ziel „Gold farmen“: neue Wahl „Auch Beute mit Wert“. Dann zählt Beute schon, bevor sie verkauft ist.
- Gezählt wird nicht: Hergestelltes, Käufe beim Händler, Post, Handel und Auktionshaus. Zurückkaufen beim Händler zählt nicht doppelt. Im Kampf wird nichts ausgewertet, die Beute wird danach nachgetragen.
- Nur außerhalb des Spiels geprüft (Probelauf, 41.803 Prüfpunkte, 0 Fehler). Im Spiel noch zu prüfen: ob die Beutemeldungen erkannt werden, Händler und Rückkauf, Start in Instanzen. Quest-Belohnungen und Handel zählen bisher als Münzen.

## 0.8.2 – 20.11.2026 – Kleine Verbesserungen am Zauberbuch

- Im Buch erreichst du den letzten Eintrag einer Liste jetzt mit einem Mal Scrollen.
- Leiste „Meine Ziele“: Der leere Teil der Balken ist sichtbar. Abschnitte, die sich einklappen lassen, zeigen ein kleines Dreieck.
- Leiste, „Jetzt dran“, „Neues Ziel“ und Menüs haben im Zauberbuch einheitliche Goldrahmen mit Eckzierden.
- EXP-Buffs: Der Tag wechselt jetzt wie überall um 6 Uhr. Eine heute schon weggeklickte Erinnerung kann deshalb einmal wiederkommen. Lederverarbeitung wird in jeder Spielsprache erkannt.
- Hinweistexte auf Pergament sind dunkler. Bei „Deckkraft“ steht im Zauberbuch, dass die Leiste immer gut deckend bleibt.
- Nur außerhalb des Spiels geprüft. Im Spiel noch zu prüfen: Dreiecke, Eckzierden, Bildlauf, Erkennung der Lederverarbeitung.

## 0.8.1 – 20.11.2026 – „Kann weg“ und besser lesbares Zauberbuch

- Neu im Reiter „Schätze“: Abschnitt „Kann weg“. Er zeigt Quest-Gegenstände in deinen Taschen, deren Quest abgeschlossen ist oder nicht mehr in deinem Questlog steht, jeweils mit Grund und, wenn möglich, dem Preis beim Händler. Wegwerfen oder verkaufen machst du selbst, Waymark löscht nie etwas.
- Darunter „Bitte prüfen“: Quest-Gegenstände, zu denen Waymark keine Quest in deinem Log findet. Hier ist Waymark nicht sicher, also nichts davon ungeprüft wegwerfen.
- Waymark merkt sich dafür je Charakter, welcher Gegenstand zu welcher Quest gehört. Abschaltbar im Menü „…“ unter Hilfen („Kann weg“).
- Zauberbuch besser lesbar (nach dem ersten Test im Spiel): dunkle, größere Schrift auf dem Pergament, kräftigere Farben für „fehlt“ und „aktiv“, Titel und Fußzeilen liegen nicht mehr unter dem Rahmen.
- Leiste „Meine Ziele“, „Jetzt dran“ und Meldungen haben im Zauberbuch einen dunklen, deckenden Grund mit heller Schrift.
- Die weißen Blöcke in den Balken sind weg: Der Glanz ist nur noch zu sehen, während er über den Balken läuft.
- Jede Zeile in den Listen ist eine Karte mit Symbol. Lange Texte brechen um, statt abgeschnitten zu werden. Der gewählte Zeit-Knopf im Reiter „Heute“ ist klar markiert.
- Im Spiel bestätigt (Test 0.8.0): Die Spielgrafiken, das Porträt, das 3D-Modell und die Symbole gibt es in Forever. Noch zu prüfen: die Erkennung bei „Kann weg“, der bewegte Glanz, die neuen Symbole in den Listen. Probelauf: 38.236 Prüfpunkte, 0 Fehler.

## 0.8.0 – 20.11.2026 – Neues Aussehen „Zauberbuch“

- Das Hauptfenster ist jetzt ein aufgeschlagenes Buch wie das Zauberbuch im Spiel: Pergamentseiten, Metallrahmen, oben links dein Porträt, daneben die Reiter Heute, Stand und Schätze als Symbolknöpfe. Waymark nutzt dafür die Grafiken, die das Spiel selbst mitbringt.
- Neue linke Seite „Dein Charakter“: dein Charakter als 3D-Modell (mit der Maus drehen, Mausrad zoomt), rundherum deine Ausrüstung. Ein grüner Pfeil an einem Platz heißt: Waymark hat dafür etwas Besseres gefunden. Darunter Stufe, Erfahrung mit Erholung, Gold und die EXP-Buffs.
- Listen haben farbige Abschnitte wie im Zauberbuch. Balken glänzen, Zeilen leuchten beim Drüberfahren, „Ziel erreicht“ funkelt. Abschaltbar mit der neuen Einstellung „Effekte“.
- Leiste „Meine Ziele“ und Meldungen im Pergament-Stil.
- „Zauberbuch“ ist das neue Standard-Aussehen, auch wenn du vorher „Modern warm“ hattest. Zurück geht es im Menü „…“ unter Allgemein → Aussehen (gilt nach /reload). „Klassisch“ bleibt, wenn du es gewählt hattest.
- Fehlt im Spiel eine der Grafiken, nimmt Waymark von selbst „Modern warm“. `/wm atlas` zeigt, welche fehlen.
- Nur außerhalb des Spiels geprüft (Probelauf, 36.733 Prüfpunkte, 0 Fehler). Im Spiel noch zu prüfen: ob es alle Grafiken in Forever gibt, Porträt, 3D-Modell, Schrift der Überschriften, Effekte.

## 0.7.1 – 20.11.2026 – Erinnerung „EXP-Buffs“ beim Leveln

- Bis Stufe 60 steht oben in der Leiste „Meine Ziele“ ein neuer Abschnitt „EXP-Buffs“. Er zeigt, ob Essen mit EXP-Bonus (+5 %) und der Schlafsack-Buff (bis +3 %) aktiv sind und wie lange noch, und wie viel Erholung (Ausgeruht) du hast.
- Fehlt etwas, steht der nächste Schritt da: Essen essen, Schlafsack benutzen, oder „Questreihe ab Stufe 14 (Start Westfall/Brachland)“, wenn du noch keinen Schlafsack hast. Mit Lederverarbeitung gibt es einen Hinweis aufs Lagerzelt.
- Läuft Essen oder Schlafsack ab, kommt eine kurze Meldung. Im Kampf wird nichts gelesen und nichts gemeldet.
- Ein- und ausschalten im Menü „…“ unter Erinnerungen („EXP-Buffs beim Leveln“). Ab Stufe 60 verschwindet alles von selbst.
- Nur außerhalb des Spiels geprüft (Probelauf, 33.954 Prüfpunkte, 0 Fehler). Die Spell- und Gegenstands-Nummern der Buffs stammen aus Fan-Guides und sind im Spiel noch zu prüfen.

## 0.7.0 – 20.11.2026 – Neues Aussehen „Modern warm“

- Alle Waymark-Fenster haben ein neues Aussehen: dunkles Braun, Gold und warme Farben statt der grauen WoW-Standardfenster. Das betrifft das Hauptfenster, die Leiste „Meine Ziele“, die Eingabe „Neues Ziel“, die Meldung „Ziel erreicht“ und „Jetzt dran“.
- Neue Einstellung „Aussehen“ im Menü „…“ unter Allgemein: „Modern warm“ (Standard) oder „Klassisch“ (wie bis 0.6.0). Ein Wechsel gilt nach /reload.
- Leiste „Meine Ziele“: Lange Zielnamen werden nicht mehr abgeschnitten, bis zu zwei Zeilen. Die Zahl steht bei Bedarf darunter. „Als Nächstes“ hat bis zu zwei Zeilen. Neben jedem Ziel steht ein Symbol für die Zielart.
- „Jetzt dran“ wächst mit dem Text. Nichts liegt mehr übereinander.
- Hauptfenster: Die Hinweise stehen vollständig da, große Leerflächen gibt es nicht mehr. Das Suchfeld hat den Platzhalter „Ziele durchsuchen“.
- Wenn du mit der Maus über Knöpfe oder Zeilen fährst, werden sie hervorgehoben.
- Für Entwickler: `npm run spiegel` zeichnet die echten Fenster als HTML (design/spiegel/). Mit `-- --look classic` auch im klassischen Aussehen.
- Nur außerhalb des Spiels geprüft (Probelauf, 32.206 Prüfpunkte, 0 Fehler). Im Spiel noch zu prüfen: Schriften und die Zeichen × ‹ ›, Farbverläufe, Hover.

## 0.6.0 – 20.11.2026

- Reiter „Stand“: eigene Ziele frei eintragen. Jedes Ziel gibt es für „Heute“ oder „Langfristig“. Heute zählt, was du ab jetzt bis morgen früh schaffst; ein neuer Tag beginnt um 6 Uhr.
- Was nicht bis 6 Uhr geschafft ist, landet in „Gestern offen“. Dort kannst du es wieder aufnehmen oder weglegen.
- Ziel-Arten: Gold sparen, Gold farmen (zählt nur das Gold aus Beute und Verkauf, nicht Post von eigenen Charakteren), Ruf, Beruf, Stufe und Erfahrung, Gegenstände, Questreihen Onyxia, Molten Core und Blackwing Lair, eine einzelne Quest, eine Fähigkeit, Ehre, Raid, eigener Zähler und eigenes Häkchen.
- Eingabe in drei Schritten: Was willst du erreichen? Wie viel? Für wann? Mit Vorlagen „Farmabend“ und „Raidvorbereitung“. Gegenstände lassen sich per Umschalt-Klick aus dem Chat einfügen.
- Leiste „Meine Ziele“ am Bildschirmrand: Balken je Ziel, +/− für Zähler, Häkchen für Erledigtes, Rechtsklick-Menü. Die Leiste lässt sich einklappen und verschieben, auch sperren.
- Meldungen: Hinweis in der Mitte des Bildschirms und Ton, wenn ein Ziel erreicht ist. Im Chat bei 25, 50 und 75 Prozent. Alles einzeln abschaltbar.
- Reiter „Stand“ mit Suche und „Erledigte ausblenden“.
- Einstellungen für „Meine Ziele“, Tastenbelegungen unter „Waymark“, Befehle `/wm ziel` und `/wm ziele`.
- Nur außerhalb des Spiels geprüft (Probelauf, 29.722 Prüfpunkte, 0 Fehler). Im Spiel noch nicht getestet.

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
