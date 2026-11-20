# Waymark 0.7.0 – Neues Aussehen „Modern warm“

Verbindlicher Bauauftrag für 0.7.0. Es gelten weiter die Aufbau-Dokumente bis 0.6.0 und `CLAUDE.md`.

Entscheidung Benni (20.11.2026): Waymark soll schöner aussehen als der Standard-Stil von WoW, so wie andere moderne Addons. Grundlage ist der Stil „Modern dunkel“ (flach, ruhige Flächen, dünne Balken, klare Abstände), aber **in WoW-passenden warmen Farben: Gold, Metall, Bronze**. Die Vorlage ist `design/vorschau.html`, Stil „Modern warm“. Wo dieses Dokument und die Vorschau sich widersprechen, gilt dieses Dokument.

Das ist ein **Umbau des Aussehens, kein Umbau der Bedienung**. Abläufe, Texte, Knöpfe und Daten bleiben gleich. Kein neuer sichtbarer Text ohne Locale-Eintrag (de + en).

---

## 1. Neue Datei `Waymark/Theme.lua`

In die `.toc` direkt nach `Compat.lua` (vor allem, was Fenster baut). Enthält alle Farben, Schriften und Bausteine an **einer** Stelle. Kein anderer Code nennt danach noch Farbwerte oder Blizzard-Vorlagen direkt, sondern fragt `ns.Theme`.

### 1.1 Farben (r, g, b in 0–1)

| Name | Wert | Hex | Wofür |
|---|---|---|---|
| `bgTop` | 0.110, 0.086, 0.059 | #1c160f | Fensterfläche oben |
| `bgBottom` | 0.063, 0.047, 0.031 | #100c08 | Fensterfläche unten (senkrechter Verlauf) |
| `border` | 0.431, 0.353, 0.212 | #6e5a36 | Bronze-Rand 1 px |
| `outline` | 0, 0, 0 | #000 | dunkle Außenlinie 1 px um den Bronze-Rand |
| `sheen` | 0.941, 0.812, 0.478, Alpha 0.10→0 | | Metallglanz: Verlauf in der Kopfzeile von oben nach unten |
| `title` | 0.941, 0.812, 0.478 | #f0cf7a | Fenstertitel, Abschnittsüberschriften |
| `accent` | 0.851, 0.663, 0.247 | #d9a93f | Akzent: Auswahl, Hover-Kante, Schrittanzeige |
| `text` | 0.937, 0.902, 0.831 | #efe6d4 | normaler Text |
| `muted` | 0.639, 0.580, 0.471 | #a39478 | Nebentext, graue Zeile, Zahlen rechts |
| `barBg` | 0.165, 0.129, 0.090 | #2a2117 | Balken-Hintergrund, mit 1 px schwarzer Kante |
| `barFrom` / `barTo` | 0.659, 0.471, 0.122 → 0.941, 0.812, 0.478 | #a8781f → #f0cf7a | Balken offen, waagrechter Verlauf |
| `doneFrom` / `doneTo` | 0.310, 0.478, 0.165 → 0.549, 0.757, 0.322 | #4f7a2a → #8cc152 | Balken erreicht; Zahl „erreicht“ in `doneTo` |
| `btnTop` / `btnBottom` | 0.227, 0.184, 0.125 → 0.141, 0.110, 0.071 | #3a2f20 → #241c12 | Knopf normal |
| `btnText` | 0.914, 0.851, 0.706 | #e9d9b4 | Knopftext |
| `primTop` / `primBottom` | 0.886, 0.710, 0.322 → 0.659, 0.471, 0.122 | #e2b552 → #a8781f | Hauptknopf („Weiter“, „Ziel anlegen“) |
| `primText` | 0.110, 0.071, 0.024 | #1c1206 | Text auf Hauptknopf |
| `card` | Gold 0.941, 0.812, 0.478, Alpha 0.04 | | Karten, Kacheln, Live-Stand-Kasten |
| `cardBorder` | 0.239, 0.192, 0.133 | #3d3122 | Rand von Karten und Kacheln |
| `hover` | Gold, Alpha 0.05 | | Zeile unter der Maus |
| `error` | 0.878, 0.376, 0.290 | #e0604a | Fehlersätze |
| `hint` | 1, 0.82, 0.30 | | gelbe Hinweise (z. B. Zeitraum gewechselt) |

Deckkraft der Fensterfläche: Hauptfenster und Ablauf 0.95; Leiste aus `settings.goals.barAlpha` (wie bisher).

### 1.2 Schriften

Nur Schriften, die im Spiel liegen (keine fremden Schriftdateien, Lizenz):
- **Titel und Abschnitte:** `Fonts\\FRIZQT__.TTF`, Titel 13, Abschnitt 10, Farbe `title`. Abschnittsüberschriften („HEUTE“, „LANGFRISTIG“, „GESTERN OFFEN“) in Großbuchstaben: eigene Locale-Einträge mit großgeschriebenem Text, **nicht** `string.upper` (zerstört ä, ö, ü in UTF-8).
- **Text:** `Fonts\\ARIALN.TTF` 12 (normal), 11 (Zeilen der Leiste), 10 (graue Zeile, Fußzeile).
- Eigene Font-Objekte über `CreateFont("WaymarkFontTitle")` usw. anlegen, damit Größe/Farbe an einer Stelle stehen. Schatten 1 px schwarz, keine Kontur.
- **Annahme, im Spiel prüfen:** Pfade der Spielschriften in Forever; Deutsch/Englisch-Zeichen (ä ö ü ß „ “ –) in ARIALN vorhanden.

### 1.3 Bausteine (Funktionen in `ns.Theme`)

Alle mit flachen Farbtexturen (`SetColorTexture`, Textur `Interface\\Buttons\\WHITE8X8`) und Verläufen (`Texture:SetGradient("VERTICAL"|"HORIZONTAL", CreateColor(...), CreateColor(...))`; fehlt das, alte Form `SetGradientAlpha`, sonst einfarbig – über `Compat` absichern, Annahme kommentieren).

- `Theme.window(frame, opts)` – Fensterfläche (Verlauf `bgTop`→`bgBottom`), Bronze-Rand 1 px aus vier Texturen, schwarze Außenlinie 1 px, optional Kopfzeile (`opts.title`, Höhe 26) mit Metallglanz-Verlauf und 1-px-Trennlinie `border`, Schließen-Knopf „×“ als kleiner Theme-Knopf rechts. Ersetzt `BasicFrameTemplateWithInset` und `BackdropTemplate`.
- `Theme.button(parent, w, h, onClick, kind)` – `kind` = `"normal"` | `"primary"` | `"small"` | `"icon"`. Fläche als Verlauf, Rand 1 px `border` (primary: `title`), Text `btnText` bzw. `primText`, Schrift ARIALN 12 (small 11). Hover: Rand `accent` und Fläche um 15 % heller; gedrückt: Fläche dunkler, Text 1 px nach unten; aus: Alpha 0.4, kein Hover. Ersetzt `UIPanelButtonTemplate`. Muss `SetText`, `GetText`, `Enable`, `Disable`, `IsEnabled`, `SetEnabled` und `GetFontString` wie ein Spielknopf können, damit der übrige Code unverändert bleibt.
- `Theme.edit(parent, w)` – Eingabefeld: Fläche schwarz Alpha 0.35, Rand 1 px `border`, mit Fokus Rand `accent`, Textabstand 6. Ersetzt `InputBoxTemplate`.
- `Theme.check(parent)` – Kästchen 14×14: Rand `muted`, angehakt Fläche `doneTo`-Verlauf mit Häkchen (Textur `Interface\\Buttons\\UI-CheckBox-Check`, eingefärbt dunkel; Annahme). Ersetzt `UICheckButtonTemplate`, gleiche Methoden `SetChecked`/`GetChecked`.
- `Theme.bar(parent, w, h)` – Balken (Höhe Leiste 5, Hub 6): Hintergrund `barBg` mit 1-px-Kante schwarz, Füllung als Textur mit Verlauf `barFrom`→`barTo`, erreicht `doneFrom`→`doneTo`. `bar:SetProgress(p, done)`.
- `Theme.card(frame)` – Fläche `card`, Rand 1 px `cardBorder` (Karten im Reiter Stand, Kacheln, Zeitraum-Knöpfe, Live-Stand). `Theme.select(frame, on)` – ausgewählt: Rand `accent` + zweite Linie innen.
- `Theme.heading(parent, text)` – Abschnittsüberschrift (Friz 10, `title`), rechts daneben Anzahl in `muted`.
- `Theme.rowHover(row)` – beim Hover 2-px-Kante links in `accent` und Fläche `hover`.
- `Theme.icon(parent, size, texture)` – Spielsymbol mit Ausschnitt `SetTexCoord(0.08, 0.92, 0.08, 0.92)` und 1-px-Rand `cardBorder`.
- `Theme.steps(parent, n)` – Schrittanzeige im Ablauf: n Striche, erledigte als Verlauf `barFrom`→`barTo`, offene `barBg`.
- `Theme.tooltip` – Tooltips bleiben `GameTooltip` des Spiels (nicht umfärben, sonst greift Waymark in fremde Tooltips ein).

### 1.4 Einstellung „Aussehen“

Neue Einstellung `settings.look = "warm" | "classic"`, Standard `"warm"`. Im Einstellungs-Feld (Spalte „Allgemein“ o. ä., wo Sprache steht): „Aussehen: Modern warm / Klassisch“ mit Satz „wofür“: *„Modern warm: ruhige, dunkle Fenster in Gold und Bronze. Klassisch: Fenster im Stil des Spiels.“* Wechsel gilt nach `/reload`; das sagt ein Satz unter der Wahl (Fenster neu bauen ist zu aufwendig und riskant). Klassisch = genau das Aussehen von 0.6.0 (bisherige Vorlagen). Damit hat Benni einen Rückweg, falls im Spiel etwas schlecht aussieht.

Umsetzung: `Theme.lua` hat beide Sätze; die Bausteine bauen bei `"classic"` mit den bisherigen Vorlagen wie heute. Der übrige Code ruft nur noch `Theme.*`.

---

## 2. Was umgestellt wird

Jedes Fenster, das Waymark baut, nutzt danach ausschließlich `Theme`:

1. **Hauptfenster** (`Hub.lua`): Rahmen, Kopf mit Titel „Waymark“ und Version klein in `muted`, Reiter als flache Knöpfe (aktiver Reiter: Text `title`, 2-px-Strich `accent` unten; andere `muted`), Filterband, Karten im Reiter Stand (`Theme.card`, Balken `Theme.bar`, Marke „Heute“/„Langfristig“ als kleine Fläche mit Text in `accent` bzw. `muted`), Listen in Heute/Schätze, Einstellungs-Feld(er), Rückfragefeld. `Hub.kit` (`newButton`, `newEdit`, `newCheck`, `makeBackground` …) leitet auf `Theme` um – so ziehen GoalBar und GoalWizard mit.
2. **Leiste „Meine Ziele“** (`GoalBar.lua`): wie Vorschau – Kopf mit Glanz, Knöpfe +, ‹/›, …, × als `icon`-Knöpfe 18×18, Abschnitte, Zeilen mit Symbol 16×16 links (Kategorie-Symbol der Art), Titel, Zahl rechts in `muted` (erreicht `doneTo`), Balken 5 px, graue Zeile, Hover-Kante. Rechtsklick-Menü und Rückfragefeld im selben Stil. Fußzeile „Waymark 0.7.0“ in `muted`, Größe 10.
3. **Eingabe-Ablauf** (`GoalWizard.lua`): Kopf, Schrittanzeige `Theme.steps`, Kacheln als `card` mit Symbol 26×26, Name, Satz klein in `muted`; Auswahl `Theme.select`; ausgegraute Kacheln Alpha 0.35; Felder `Theme.edit`; Vorschläge `small`-Knöpfe; Live-Stand als `card`; Zeitraum-Knöpfe als große `card`; Kontrollsatz mit 3-px-Kante links in `accent`; Fuß mit „Abbrechen“ links, „Zurück“, „Weiter“/„Ziel anlegen“ als `primary` rechts.
4. **Toast** (`Actions/Toast.lua`): Fenster-Fläche ohne Kopf, links Symbol 38×38 mit Verlauf `doneFrom`→`doneTo`, darüber klein „ZIEL ERREICHT“ (Friz 10, `title`), darunter der Name (ARIALN 15, `text`). Einblenden 0.25 s (AnimationGroup Alpha), Ausblenden wie bisher.
5. **Tracker „Jetzt dran“** (`Tracker.lua`) und sonstige Waymark-Fenster: gleicher Rahmen und Bausteine.
6. **Minikarten-Knopf:** bleibt rund wie im Spiel üblich (Spieler erwarten das), nur das Symbol prüfen.

Abstände: Innenabstand 9, Zeilenabstand der Leiste wie in 0.6.0, Fensterkopf 26. Bestehende Maße der Fenster bleiben, außer wo der neue Rahmen 1–2 px mehr braucht.

### 2.1 Layout-Fehler, die der Frame-Spiegel am 0.6.0-Stand zeigt (mit beheben, in beiden Aussehen)

1. **Leiste, abgeschnittene Titel:** Titel und Zahl teilen sich eine Zeile, Titel werden nach ~140 px mit „…“ gekürzt („3.000 Ruf bei Donnerfels sa…“, „Gold sparen (alle auf diesem …“). Lösung: Titel volle Zeilenbreite (bis zu 2 Zeilen, Zeilenhöhe wächst mit), Zahl rechts **unter** dem Titel neben dem Balken bzw. rechts über dem Balken in eigener Zeile – so wie in `design/vorschau.html`. Lange Zahlen wie „3200 G 10 S / 10000 G“ dürfen den Titel nicht mehr verdrängen. Zeilenhöhen dynamisch, Liste rechnet Höhen aus den tatsächlichen Texthöhen.
2. **Leiste, „Als Nächstes“:** einzeiliger Hinweis wird gekürzt; bis zu 2 Zeilen erlauben, Tooltip mit vollem Text bleibt.
3. **Schmale Leiste:** Buchstaben-Icons („C“, „N“, „B“) durch das echte Kategorie-Symbol (`Theme.icon`) ersetzen; Prozent bleibt.
4. **Tracker „Jetzt dran“:** feste Höhe 70 – langer Schritt-Text bricht um und liegt über Zeit und Knöpfen. Höhe aus Texthöhe berechnen, Zeit und Knöpfe unter den Text.
5. **Hub, Reiter Stand:** große Leerfläche unter „Gestern offen“ – Abschnitte direkt untereinander, keine festen Höhen-Blöcke.
6. **Ersatzknöpfe im Spiegel:** der Spiegel zeichnet Blizzard-Vorlagen als rote/lila Platzhalter. Nach dem Umbau dürfen im Aussehen `warm` keine Platzhalter mehr sichtbar sein (Beleg dafür, dass keine Vorlage mehr benutzt wird).

Nach dem Umbau mit `npm run spiegel` nachweisen, dass 1–6 behoben sind (Szene mit langen Titeln und langem Schritt-Text muss in den Beispieldaten vorkommen; die Onyxia-Kette mit 14 Quests ist ein gutes Beispiel).

---

## 3. Prüfen ohne Spiel

1. `npm run check` grün; vorhandene Prüfpunkte bleiben (Anpassungen nur dort, wo Prüfungen ausdrücklich Vorlagen-Namen wie `UIPanelButtonTemplate` erwarten – dann auf beide Aussehen prüfen).
2. Neue Prüfungen:
   - Beide Aussehen (`warm`, `classic`) bauen alle Fenster ohne Fehler, in den Varianten modern, alt, nothing.
   - Kein Waymark-Fenster nutzt bei `warm` noch `UIPanelButtonTemplate`, `InputBoxTemplate`, `UICheckButtonTemplate`, `BasicFrameTemplateWithInset` (Prüfung über die Vorlagen-Aufrufe im Mock).
   - Außerhalb von `Theme.lua` keine Farbzahlen in `SetColorTexture`/`SetTextColor`/`SetVertexColor` (statische Prüfung über die Quelldateien; Ausnahmen begründen und auflisten).
   - Theme-Knopf kann alles, was der Code vom Spielknopf erwartet (SetText, Disable, Enable, IsEnabled, GetFontString, Klick).
   - Fehlt `SetGradient` und `CreateColor` (Variante nothing/alt): einfarbig, kein Fehler.
   - Einstellung „Aussehen“: Standard warm, Wechsel gespeichert, Hinweis „gilt nach /reload“, beide Sprachen.
3. **Frame-Spiegel:** `npm run spiegel` baut die Szenen in `design/spiegel/` neu. Die Bilder müssen der Vorschau `design/vorschau.html` (Stil Modern warm) erkennbar entsprechen. Zusätzlich je Szene eine Fassung mit `--look classic` (`design/spiegel/klassisch/`), damit beide verglichen werden können.

---

## 4. Version

Version in `.toc` und `ns.version` auf **0.7.0**. `CHANGELOG.md` nicht ändern (macht ein anderer Schritt). Der Fahrplan verschiebt sich: Farm-Fenster wird 0.8.0, Auktionshaus 0.9.0 usw. (wird im Vault nachgezogen).
