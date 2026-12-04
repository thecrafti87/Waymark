# Drei Entwürfe für GoalHub

`index.html` per Doppelklick öffnen. Reine HTML- und CSS-Dateien plus ein kleines eigenes Skript (`entwuerfe.js`: Tooltips, Umschalter), ohne Internet und ohne Bauschritt.

**Nur im Browser geprüft (Edge), nichts im Spiel.** Das Addon ist unverändert.

## Gemeinsam

- **Maßstab:** wie in den Screenshots, 1 Punkt im Spiel = 1,2 Bildpunkte. Alle Angaben unten sind **Bildpunkte im Entwurf**; für Lua durch 1,2 teilen. Hauptfenster 1180×750 px (≈ 983×625 Punkt, heute 960×600), Leiste 360 px (300 Punkt), Einstellungen 1080×920 px (900×767 Punkt, höchstens 768 hoch).
- **Schriften:** Friz Quadrata (Ersatz hier: Constantia/Palatino), Arial Narrow (echt), Morpheus (Ersatz: Palatino in Kapitälchen, nur C). Skurri wird nicht benutzt.
- **Kleinste Schrift:** 14 px ≈ 11,7 Punkt (heute „Zweittext“ 11 Punkt).
- **Symbole und Figur** sind farbige Platzhalter; im Spiel kommen sie vom Spiel.
- **Zählung der Einstellungen, in jedem Entwurf gleich:** 22 Einstellungen (19 Häkchen + Sprache, Aussehen, Mindestwert) und 6 Knöpfe (Ausgeblendete zeigen, Diagnose, Fehler melden, Vorführen, Zum Reiter Stand, Einstellungen „Meine Ziele“) = 28 Elemente.
- **Neu im Entwurf, noch nicht im Addon:** die drei „Die Reihenfolge“-Zeilen sind als *Beispielzeile* gekennzeichnet (im Screenshot abgeschnitten). Einige Erklärsätze zu „?“, Reitern und Knöpfen sind neu formuliert oder gekürzt; beim Umbau gegen `Locale.lua` abgleichen und jede neue Zeile auch auf Englisch anlegen (und in die vier weiteren Sprachen).
- „(?)“ hinter „Zeit für heute“ ist aus dem heutigen Spiel übernommen.

## A · Ruhig und luftig

**Farben:** Fläche `#161514`, Rand `#34312c`, Linien `#2b2925`, Text `#ece7dc`, Zweittext `#a9a296`, Akzent `#e0a942` (Schrift darauf `#191307`), Erholung `#5b93cf`, Hauptkasten Verlauf waagrecht `#2b2417` → `#1e1c19`, Rand `#5a4a28`, Hilfezeile `#201d17`.
**Schriften:** „Heute“ Friz 30; Fenstertitel Friz 19; Zeilentitel Friz 17; Text Arial Narrow 15; Zweittext 14; Abschnitte Arial Narrow fett 14,5 in Großbuchstaben, Sperrung.
**Maße:** Kopf 60 hoch; linke Spalte 312; Rand rechts/links 40; Zeile ≥ 58; Einstellungszeile 43; Knopf 28, Hauptknopf „Los“ 40; Schalter 34×18; Hilfezeile 68.
**Eigene Grafiken (2):** (1) Neun-Felder-Rahmen mit Ecke 8 (Fenster, Hauptkasten); (2) Pille/Kreis (Schalter, „?“).
**Umbau:** `Theme.lua`: vierte Palette; Knöpfe „ruhig“ nur mit Rand; Häkchen → Schalter. `Skin.lua`: Metallrahmen und Porträt in diesem Aussehen weglassen, Abschnittsbänder → reine Überschrift. `Hub.lua`: Reiter als Textleiste, Kasten „Als Nächstes“ (erster Schritt hervorgehoben), Zeit-Knöpfe in die Titelzeile, Einstellungen: Erklärtexte raus aus den Zeilen, `OnEnter` schreibt sie in eine Hilfezeile. `GoalBar.lua`: Abschnitte mit Haarlinien.
**Aufwand:** mittel. **Risiko:** Erklärungen sieht man erst beim Überfahren. Die Hilfezeile mildert das, widerspricht aber teils „die App erklärt sich selbst“.

## B · Karten

**Farben:** Fläche `#14181f`, Seitenleiste `#0f1218`, Karte Verlauf senkrecht `#222a37` → `#1b212c`, Kartenrand `#323c4e`, Text `#e9edf3`, Zweittext `#a5b0c2`, Hauptknopf `#5cc28a` → `#3d9a68` (Schrift `#07170e`), Auswahl `#f0c75e`, Balken `#c8942b` → `#f5cf6a`, Farbkanten `#5cc28a` / `#f0c75e` / `#4f9be8` / `#c46a4e`.
**Schriften:** „Heute“ Friz fett 30; Kartentitel Friz 18; Abschnitte Friz fett 15; Text Arial Narrow 15; Zweittext 14.
**Maße:** Reiterleiste 150; Charakterspalte 290; Seitenleiste Einstellungen 250; Kartenabstand 12, Innenabstand 11/14; Farbkante 4; Hauptknopf 130×42; Balken 12; Schalter 44×24.
**Eigene Grafiken (3):** (1) Karten-/Knopfecke 6; (2) weicher Schatten; (3) Pille/Kreis.
**Umbau:** `Theme.lua`: Palette, Karte und Hauptknopf neu, Schalter. `Skin.lua`: kein Metallrahmen, `Skin.GEO`/`Skin.INNER` neu (drei Spalten). `Hub.lua`: Reiter senkrecht, Heute als Kartenraster mit wechselnder Kartenhöhe samt Bildlauf, Einstellungen in vier Gruppenseiten. `GoalBar.lua`: Abschnitte als Karten.
**Aufwand:** groß. „Alles auf einmal“ ist nur eine Ansichtshilfe im Entwurf (wird dort rund 2090 px hoch); im Spiel zeigt B eine Gruppe nach der anderen.

## C · Veredeltes Spielgefühl

**Farben:** Leder Verlauf senkrecht `#2a1a10` → `#150d08`, Goldrand `#b8923f` / `#e7c76e`, Pergament `#e9dab2` → `#d9c492`, Tinte `#2c1d0c`, Zweittinte `#57431f`, Überschrift auf Pergament `#6a2410`, Gold auf Leder `#f2cd6a`, Hauptknopf `#9c2f1f` → `#611509` (Schrift `#ffe9a8`), Knopf `#4a3218` → `#2c1d0e`, Auswahl `#f2d073` → `#cc9c33`.
**Schriften:** „Heute“ Morpheus 32; Fenstertitel Morpheus 22; Zeilentitel Friz fett 16; Knöpfe Friz 14,5; Erklärungen Arial Narrow 14.
**Maße:** Kopf 66; Lesezeichen 42/50 hoch; linke Spalte 316; Pergament-Innenabstand 10/26; Zeile ≥ 54; Hauptaktion mind. 156 breit; Schalter Raute 18.
**Eigene Grafiken (3):** (1) Eckbeschlag Metall; (2) Pergamentrand (Neun-Felder, Doppellinie); (3) Raute an/aus. Das runde Porträt nutzt wie heute die Maske des Spiels.
**Umbau:** `Theme.lua`: Palette mit **zwei Schriftwelten** (auf Leder hell, auf Pergament dunkel), der Schriftschatten fällt auf Pergament weg; rote Knöpfe nur noch für die Hauptaktion. `Skin.lua`: Pergamentfläche, Eckbeschläge, Lesezeichen-Reiter. `Hub.lua`: Hauptaktion je Seite markieren, Einstellungen in zwei Lesezeichen. `GoalBar.lua`: nur Farben und Abschnittsköpfe.
**Aufwand:** mittel. **Risiko:** Jede Textstelle auf Pergament braucht eine dunkle Farbrolle; übersehene helle Texte wären unlesbar. Auch die anderen Fenster (Farmen, Teilen, Vorrat) wären betroffen.

## Empfehlung: A, mit zwei Dingen aus B

1. **A** beantwortet „Was mache ich jetzt?“ am klarsten (ein Kasten, ein Knopf) und räumt die Textwand in den Einstellungen am stärksten auf. Bausteine sind fast nur Rechtecke, also gut umsetzbar.
2. Aus **B** die Gruppen-Seitenleiste für die Einstellungen übernehmen und die Erklärung **sichtbar** unter jeder Zeile lassen. Pro Gruppe sind es höchstens zehn Zeilen, dann braucht es kein Überfahren, und die Regel „die App erklärt sich selbst“ bleibt erfüllt.

Wer das Spielgefühl behalten will, nimmt C; dafür ist das Hauptfenster am nächsten am heutigen Aufbau.

## Eigene Befunde zum heutigen Aussehen (zusätzlich)

- Hauptknopf und Nebenknopf einer Zeile sehen gleich aus.
- Die Zeitwahl steht zwischen Titel und Liste und liest sich wie eine eigene Zeile.
- Links unten bleibt Platz; alle drei Entwürfe geben ihn der Figur.
