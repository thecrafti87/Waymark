# Waymark 0.10.1 – Design: einheitlich, ruhiger, edler, sauber ausgerichtet

Stand 2026-11-21. Benni hat 0.10.0 im Spiel gesehen (Bildschirmfoto vom 21.11.) und schreibt: „Bitte das Design nochmal verbessern.“ Seine Antworten: Es geht ums Hauptfenster (Buch); es ist **zu voll und unruhig**, **nicht edel genug**, **unsauber ausgerichtet**. Und: **„Einheitlich soll es sein.“**

Zielbild bleibt sein Vorbild, das Zauberbuch des Spiels: `C:\Users\benja\AppData\Local\Temp\claude\725397d3620dc911\613a52bd-71cc-4d63-a024-b906345288f8\images\1.webp` (ansehen!). Dort: dunkle, satte Seitenüberschriften, viel Luft, je Zeile ein Symbol und höchstens zwei kurze Textzeilen, Werte rechtsbündig in einer Spalte, farbige Abschnittsbalken, rote Knöpfe mit Goldrand, alles innerhalb der Pergamentseite.

## 1. Was auf Bennis Bild von 0.10.0 zu sehen ist (im Spiel, gilt als Ist-Stand)

Gut und bleibt: Buch-Grafiken, 3D-Modell, Porträt, Symbol-Reiter, Münzsymbole, Beuteliste im Farm-Fenster funktionieren.

Mängel:
1. **Drei verschiedene Stile nebeneinander:** Das Buch ist Pergament mit Metallrahmen. „Farm-Sitzung“ und „Meine Ziele“ sind dunkle Kästen mit dünnen Goldlinien und Eckwinkeln, anderer Kopf, andere Knöpfe. Das wirkt nicht wie ein Addon.
2. **Seitenüberschriften blass:** „DEIN CHARAKTER“, „GOLD“ und der Name „ORDI“ stehen hell/geprägt auf dem Pergament statt dunkel und satt.
3. **Text läuft in die Zierelemente der Seite:** Überschrift und Einleitung rechts stoßen oben links an den Seitenschnörkel; die Fußzeile links („Ziehen dreht das Modell …“) läuft in die Ecke und ins Lesezeichen-Band und ist abgeschnitten; die Abschnittsbalken reichen rechts bis über den Seitenrand zur Bildlaufleiste.
4. **Zu viel Text:** Einleitung (2 Zeilen), Satz unter dem Scan-Knopf (2 Zeilen), Erklärsatz unter jedem Abschnittsbalken (2 Zeilen), Fußzeilen links und rechts, „6 von 16 – mit dem Mausrad blättern“. Die eigentliche Liste bekommt nur ein Drittel der Seite.
5. **Karten unruhig:** drei Textzeilen in drei Größen/Farben, Münzsymbole mitten im Fließtext, Knopf „Zeigen“ als flacher dunkler Balken.
6. **Knöpfe flach:** dunkelbraune Rechtecke ohne Tiefe; der ausgeschaltete Knopf „Preise scannen“ ist ein blasser Fleck. Der Knopf „…“ oben rechts ist ein dunkles Kästchen.
7. **Kopfleiste:** „Waymark Version 0.10.0“ hängt lose zwischen Reitern und Schließen-Knopf.
8. **Linke Seite:** Modellrahmen, Ausrüstungsplätze, Balken und EXP-Buffs haben unterschiedliche linke/rechte Kanten; der Stufen-Balken ist ein schwarzer Kasten.

## 2. Ein Baukasten für alle Fenster (Einheitlichkeit)

Alle Waymark-Fenster im Aussehen „Zauberbuch“ bestehen aus denselben fünf Bausteinen (in `Skin.lua`/`Theme.lua`, einmal gebaut, überall benutzt):

1. **Rahmen:** derselbe Metallrahmen aus den Spielgrafiken wie am Buch (Ecken/Kanten `UI-Frame-Metal-*`), auch an „Farm-Sitzung“, „Meine Ziele“, „Jetzt dran“, „Neues Ziel“, Menüs, Rückfragen, Feld am Auktionshaus. Kleine Fenster nehmen, wenn vorhanden, die schlichte Fassung (`UI-Frame-SimpleMetal-*`, Kür-Atlas, sonst die normale). Die selbst gezeichneten Goldlinien mit Eckwinkeln entfallen im Buch.
2. **Kopfleiste:** dunkler Streifen wie am Buch (gleiche Grafik/Farbe), Titel links in Gold (FRIZ, gleiche Größe überall), rechts die kleinen Knöpfe in **einer** Art (Schließen = roter Knopf des Spiels `RedButton-Exit`; andere Kopf-Knöpfe gleich groß, gleicher Stil, mit Symbol statt „…“, „‹“, „+“ als Text – z. B. Zahnrad für Einstellungen, Plus, Pfeil; Symbole als Spielgrafiken oder selbst gezeichnete Formen, mit Tooltip).
3. **Fläche:** **Pergament in allen Fenstern** (dieselbe Seitengrafik `spellbook-background-evergreen-right`, per `SetTexCoord` auf einen ruhigen Ausschnitt ohne Schnörkel und Falz beschnitten; Kür: gelingt das nicht, die Pergament-Farbfläche aus Theme). Schrift darauf dunkel (Rollen „auf Pergament“). Die dunklen Kästen von 0.8.1 entfallen im Buch.
   - Qualitätsfarben von Gegenständen sind auf Pergament schlecht lesbar: Der **Name steht dunkel**, die Qualität zeigt der **Rahmen des Symbols** (und ein kleiner farbiger Punkt), nicht die Schriftfarbe.
   - Zustände (Läuft/Pause, fehlt/aktiv) in den dunklen, satten Tönen für Pergament.
   - Die Einstellung „Deckkraft“ der Leiste gilt im Zauberbuch für das Pergament (mindestens 0,85), der Satz dazu wird angepasst.
4. **Abschnittsbalken:** überall derselbe Balken (Höhe, Schrift, Zahl rechts, Einklapp-Dreieck), Farben wie bisher (grün/ocker/blau/rot).
5. **Knöpfe:** eine Knopf-Art mit Tiefe wie im Vorbild (rot-braun mit Goldrand, gewölbt): im Zauberbuch die Knopf-Vorlage des Spiels (`UIPanelButtonTemplate`, wenn `CreateFrame` sie annimmt – pcall; Text in Gold, Hover/gedrückt/aus kommen von der Vorlage) – sonst die eigene Buch-Fassung mit Verlauf, heller Oberkante, dunkler Unterkante und Goldrand. Gewählte Knöpfe (Zeitbudget, Filter) klar erkennbar (goldener Rand + Leuchten). Ausgeschaltete Knöpfe sehen aus wie ausgeschaltete Knöpfe, nicht wie Flecken.

Gleiche Maße überall: Außenabstand 12, Abstand zwischen Elementen 8, Zeilenhöhe Liste 44 (Karte) bzw. 22 (kompakte Zeile), Symbolgrößen 36 (Karte) und 18 (kompakt), Schriftgrößen aus drei Stufen (Überschrift 22–24, Text 12–13, Zweittext 11).

Aussehen „Modern warm“ und „Klassisch“ bleiben unverändert.

## 3. Hauptfenster: ruhiger und sauber ausgerichtet

**Sichere Innenflächen der Seiten festlegen** (Konstanten in `Skin.lua`, als „aus Bennis Bild geschätzt, im Spiel prüfen“): linke Seite und rechte Seite je ein Rechteck, das Schnörkel oben, Seitenwellen, Falz mit Band und die unteren Ecken ausspart (oben mindestens 44 unter der Seitenkante für die Überschrift, links/rechts 28, unten 40). **Alles** – Überschrift, Zierlinie, Texte, Balken, Karten, Bildlaufleiste, Fußzeile – liegt innerhalb dieses Rechtecks und nutzt dieselbe linke und rechte Kante.

**Seitenüberschrift:** dunkel und satt (kein heller Ton, kein Prägeeffekt, kein Umriss; volle Deckkraft), darunter die Zierlinie über die volle Breite der Innenfläche. Gilt auch für den Namen des Charakters.

**Weniger Text – Erklärung auf Wunsch statt immer:**
- Die Einleitung jeder Seite schrumpft auf **eine** kurze Zeile (höchstens ~70 Zeichen). Der ausführliche Text wandert hinter ein kleines **„?“** neben der Seitenüberschrift (Tooltip beim Drüberfahren, gleicher Text wie bisher). Beim allerersten Öffnen eines Reiters steht der ausführliche Text einmal sichtbar da (mit „Verstanden“), danach nur noch die kurze Zeile.
- Erklärsätze unter Abschnittsbalken entfallen als Dauertext und werden zum Tooltip des Balkens (ein kleines „?“ rechts im Balken zeigt, dass es eine Erklärung gibt).
- Fußzeilen: nur noch **eine** kleine Zeile rechts unten in der Innenfläche („Seite 2 von 4“ bzw. „6 von 16“), Bedienhinweise (Mausrad, Esc, Modell drehen) als Tooltip am „?“ der Seite. Links unten keine Fußzeile mehr.
- Reiter „Gold“/„Farmen“: Status und Knopf in **einer** Zeile (links „Preise von heute, 14:32“, rechts der Knopf), kein zweizeiliger Satz darunter – der Hinweis „Geh zu einem Auktionator …“ ist der Tooltip des ausgeschalteten Knopfs und steht zusätzlich nur im leeren Zustand groß da.

**Karten wie im Vorbild:** Symbol im Rahmen (Qualitätsfarbe), daneben **Titel** (eine Zeile, fett-dunkel) und **eine** Zweitzeile (gedämpft, eine Zeile, mit „…“ gekürzt, voller Text im Tooltip). **Werte rechtsbündig in einer festen Spalte** (Geld mit Münzsymbolen, Prozent, „3 / 14“), nicht im Fließtext. Aktions-Knopf rechts außen, alle Knöpfe einer Liste gleich breit und auf einer Linie. Dünne Trennlinie zwischen Karten statt Kasten um jede Karte; Hover leuchtet weich. Zusatzinfos (Trend, Angebot, Preisquelle, zweiter Grund) in den Tooltip der Karte.

**Kopfleiste des Buchs:** Titel „Waymark“ rechts neben den Reitern entfällt dort; stattdessen steht „Waymark“ klein mittig **im oberen Metallrahmen** wie beim Vorbild („Spellbook“), die Version klein rechts unten in der Fußzeile der rechten Seite. Reiter gleichmäßig verteilt, Beschriftung zentriert unter dem Symbol, aktiver Reiter mit Goldrahmen und Leuchten. Rechts: Einstellungen (Zahnrad) und Schließen, gleich groß, auf einer Linie.

**Linke Seite „Dein Charakter“:** ein gemeinsames Raster: Ausrüstungsplätze links und rechts bündig mit der Innenfläche, Modellrahmen dazwischen, die untere Platzreihe mittig unter dem Modell. Darunter Name (dunkel), „Stufe 42 · Jäger“ als normale Zeile (kein schwarzer Kasten; Klassenfarbe nur als kleiner Punkt oder dunkler Ton), Erfahrungsbalken über die volle Breite mit Zahl darunter, Gold. EXP-Buffs als kompakter Abschnitt mit derselben linken/rechten Kante.

## 4. „Edler“
- Zierlinie unter Überschriften und zwischen großen Blöcken aus der Spielgrafik (`spellbook-divider`), nicht selbst gezeichnet, wo vorhanden.
- Symbolrahmen überall dieselbe Spielgrafik; Gold-Akzente sparsam (Rahmen, Zahlen, aktive Elemente).
- Balken: dunkle Rinne mit feinem Goldrand, Füllung mit Verlauf und heller Oberkante; der wandernde Glanz bleibt dezent.
- Weiche Einblendung beim Öffnen (0,15 s), Hover-Leuchten, alles über die Einstellung „Effekte“ abschaltbar.
- Keine Kästen in Kästen: Flächen werden durch Abstand und Linien gegliedert, nicht durch zusätzliche Rahmen.

## 5. Regeln und Prüfungen
- Alle bisherigen Funktionen bleiben. Kein Text ohne englische Fassung; neue/kürzere Texte de + en. Die Oberfläche muss sich weiter selbst erklären: Jede Erklärung, die aus dem Dauertext verschwindet, ist über „?“/Tooltip erreichbar, und leere Zustände nennen weiter groß den nächsten Schritt.
- Farbzahlen nur in `Theme.lua`. Annahmen kennzeichnen (Innenflächen, Knopf-Vorlage, Ausschnitt der Pergamentgrafik, neue Atlanten als Kür mit Rückfall).
- Version 0.10.1.
- Smoke: alles innerhalb der Innenfläche (Rechteck-Prüfung für alle Kinder der Seiten in allen Reitern), gleiche linke/rechte Kanten, Werte-Spalte rechtsbündig, Karten mit höchstens zwei Textzeilen, ausführliche Einleitung nur beim ersten Öffnen, „?“ zeigt Text, alle Fenster nutzen dieselben Bausteine (Rahmen/Kopf/Fläche/Knopf), Kontraste auf Pergament ≥ 4,5:1 (Haupttext ≥ 7:1 gegen `#b8935a`), warm/classic unverändert, Variante ohne Atlanten/ohne Knopf-Vorlage.
- Spiegel: Die Annäherung an Bennis Bild anpassen (dunkleres, fleckiges Pergament, blaugrünes Band, Schnörkel an den Seitenecken als Sperrflächen einzeichnen), damit Überlappungen im Spiegel sichtbar werden.
