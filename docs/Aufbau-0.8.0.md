# Waymark 0.8.0 – Aussehen „Zauberbuch“

Stand 2026-11-20. Wunsch von Benni: Das Hauptfenster soll aussehen wie das Zauberbuch im Spiel, ein aufgeschlagenes Buch mit Pergamentseiten. Dazu die Effekte aus Entwurf C (Glanz, Leuchten, Funkeln), die Eleganz aus A (Zierlinien), echte WoW-Symbole und eine Charakteransicht mit Ausrüstungsplätzen. Wörtlich: „Es muss noch viel, viel hübscher aussehen. Mach es richtig professionell.“

Vorlage: `design/vorschau-elegant.html#d` (Entwurf D, Commit 0d6249e). Sie zeigt Aufbau und Inhalte. Für das Aussehen im Spiel gilt aber dieser Auftrag.

## 0. Grundentscheidung: Grafiken des Spiels statt eigener Bilder

„Professionell“ geht in WoW am sichersten mit den Grafiken, die das Spiel selbst mitbringt. Waymark verweist zur Laufzeit per `Texture:SetAtlas(name)` darauf und liefert **keine** Blizzard-Dateien aus. Das ist üblich (z. B. nutzt die Bibliothek in Details `RedButton-Exit`) und verletzt die Lizenzregel nicht, weil nichts Fremdes ins Repo kommt.

- Die Namen stammen aus Blizzards UI-Quellen für Retail (Recherche 2026-11-20). Forever nutzt laut Zweitquelle die Retail-Oberfläche. **Ob jeder Atlas in Forever vorhanden ist, ist ungeprüft.**
- Darum gilt: Beim ersten Bauen prüft Waymark jeden Atlas mit `C_Texture.GetAtlasInfo(name)`. Fehlt ein **Pflicht-Atlas** (Tabelle unten, Spalte „Pflicht“), fällt das ganze Aussehen still auf „Modern warm“ zurück, und `/wm diagnose` sowie der neue Befehl `/wm atlas` nennen die fehlenden Namen. Fehlt ein **Kür-Atlas**, wird nur dieses Teil durch den passenden Theme-Baustein von „Modern warm“ ersetzt.
- Alles hinter `Compat`-Hilfen: `Compat.atlasExists(name)`, `Compat.setAtlas(tex, name, useAtlasSize)` (mit `pcall`, liefert true/false).

### Atlas-Tabelle (alle Namen als Konstanten oben in der neuen Datei `Skin.lua`, Kommentar „Annahme aus Retail-UI-Quellen 2026-11-20, in Forever prüfen“)

| Teil | Atlas | Pflicht |
|---|---|---|
| Kopfleiste des Buchs | `spellbook-background-evergreen-header` | ja |
| linke Seite | `spellbook-background-evergreen-left` | ja |
| rechte Seite | `spellbook-background-evergreen-right` | ja |
| Lesezeichen-Band | `spellbook-background-evergreen-ribbon` | nein |
| Abschnitts-Unterlage | `spellbook-list-backplate` | nein |
| Zierlinie | `spellbook-divider` | nein |
| Symbolrahmen | `spellbook-item-iconframe`, Hover `spellbook-item-iconframe-hover`, inaktiv `spellbook-item-iconframe-inactive` | nein |
| Zeilen-Unterlage | `spellbook-item-backplate` | nein |
| Porträtring | `UI-Frame-Portrait` | nein |
| Metallrahmen außen | Ecken `UI-Frame-PortraitMetal-CornerTopLeft`, `UI-Frame-Metal-CornerTopRight`, `UI-Frame-Metal-CornerBottomLeft`, `UI-Frame-Metal-CornerBottomRight`; Kanten `_UI-Frame-Metal-EdgeTop`, `_UI-Frame-Metal-EdgeBottom`, `!UI-Frame-Metal-EdgeLeft`, `!UI-Frame-Metal-EdgeRight` (Kanten mit `SetHorizTile`/`SetVertTile` bzw. gestreckt) | ja |
| Schließen | `RedButton-Exit`, gedrückt `RedButton-exit-pressed`, Hover `RedButton-Highlight` (ADD) | nein |
| Reiter | aktiv `uiframe-activetab-left/right`, `_uiframe-activetab-center`; normal `uiframe-tab-left/right`, `_uiframe-tab-center` | nein |
| Suchfeld | `common-search-border-left/right/middle`, Lupe `common-search-magnifyingglass` | nein |
| Bildlaufleiste | `minimal-scrollbar-track-top`, `!minimal-scrollbar-track-middle`, `minimal-scrollbar-track-bottom`, Griff `minimal-scrollbar-small-thumb-top/-middle/-bottom` | nein |
| Meldung „Ziel erreicht“ | `ui-achievement-alert-background`, Glanz `ui-achievement-alert-glow-glow`, `ui-achievement-alert-glow-shine`, Symbolrahmen `ui-achievement-iconframe` | nein |
| Leiste „Meine Ziele“ | Hintergrund `QuestLog-main-background`, Zierrand `questlog-frame-filigree` | nein |

Größen nicht raten: bei gestreckten Flächen per Anker, bei Ecken und Bändern `useAtlasSize` bzw. `C_Texture.GetAtlasInfo(name).width/height`.

## 1. Neues Aussehen „Zauberbuch“

- `settings.look` bekommt den Wert `"book"`. **Standard für neue und bestehende Spieler: `"book"`**, wenn alle Pflicht-Atlanten da sind; sonst wird intern `"warm"` benutzt (die gespeicherte Wahl bleibt `"book"`, damit es nach einem Spiel-Update von selbst klappt). Einstellung „Aussehen“: „Zauberbuch“ (neu, Standard), „Modern warm“, „Klassisch“. Satz „wofür“: „Zauberbuch sieht aus wie das Zauberbuch im Spiel und nutzt dessen Grafiken. Gilt nach /reload.“
- `Theme.lua`: dritte Palette `book` für Schrift- und Akzentfarben auf Pergament (dunkelbraune Schrift `#2b1a0c`-Bereich, gedämpfte Schrift höchstens so hell, dass der Kontrast zum Pergament ≥ 4.5:1 bleibt, Gold für Akzente, Grün/Ocker/Blau/Rot für Abschnitte wie im Zauberbuch). Alle Theme-Bausteine (button, edit, check, bar, card, heading, rowHover, icon, select, badge …) bekommen eine Buch-Fassung, die die Atlanten nutzt, wo sie passen, sonst die Warm-Fassung mit Buch-Farben. Keine Farbzahlen außerhalb `Theme.lua`.
- Neue Datei `Waymark/Skin.lua` (in die .toc nach Theme.lua): Atlas-Konstanten, Prüfung, Bausteine `Skin.book(frame, leftWidth)` (Rahmen, Kopf, zwei Seiten, Band), `Skin.portrait(frame)`, `Skin.iconFrame(button)`, `Skin.section(parent, text, count, color)` (farbiger Abschnittsbalken wie im Zauberbuch: Grün „Jetzt möglich“, Ocker „Es fehlt etwas“, Blau „Bald/Langfristig“, Rot „Noch nicht“), `Skin.divider(parent)`, `Skin.scrollbar(slider)`, `Skin.search(edit)`, `Skin.close(button)`.
- **Schriften:** Überschriften der Seiten in `Fonts\MORPHEUS.TTF` (Rückfall FRIZQT, wenn `SetFont` false liefert), Text in FRIZQT, Zahlen in ARIALN. Als neue `WaymarkFont…`-Objekte im Muster von `ensureFonts()`.

## 2. Hauptfenster als Buch

- Größe: links eine Seite **„Dein Charakter“** (ca. 330 breit), rechts die bisherigen Reiter (Heute / Stand / Schätze) mit dem bisherigen Inhalt (580 breit, wie heute). Gesamt etwa 960 × 600. Falz in der Mitte gehört zu den Seitengrafiken.
- Oben links ragt der **runde Porträtring** über die Kante, darin `SetPortraitTexture(tex, "player")` (rund maskiert, falls `SetMask`/`CreateMaskTexture` da ist). Rechts daneben die Reiter als **quadratische Symbolknöpfe** mit Spielsymbolen (Heute: Sanduhr/Kerze, Stand: Schriftrolle, Schätze: Truhe – Symbol-Dateinamen aus `Interface\Icons\…`, die es seit Classic gibt, z. B. `INV_Misc_PocketWatch_01`, `INV_Scroll_03`, `INV_Box_02`; als Konstanten mit Kommentar „im Spiel prüfen“), darunter klein der Name. Aktiver Reiter leuchtet.
- Titel klein mittig in der Kopfleiste („Waymark“ + Version klein), rechts oben Schließen-Knopf.
- Jede Seite: große Überschrift (MORPHEUS) mit Zierlinie darunter, Fußzeile in kleiner Schrift mit Bedienhinweis (de/en).
- Rechte Seite: Inhalte der Reiter bleiben fachlich gleich. Listen bekommen die farbigen Abschnittsbalken statt der bisherigen Überschriften, Zeilen bekommen `Skin.iconFrame` um die Symbole und die Zeilen-Unterlage, Hover leuchtet.

## 3. Linke Seite „Dein Charakter“

- **3D-Modell:** `CreateFrame("PlayerModel", nil, page)`, `SetUnit("player")` erst nach `OnShow`, `RefreshUnit()` bei `UNIT_MODEL_CHANGED`/`PLAYER_EQUIPMENT_CHANGED` (nur wenn sichtbar und nicht im Kampf). Drehen mit gedrückter linker Maustaste (`SetRotation`), Mausrad zoomt leicht (`SetPortraitZoom` 0–0.6). Rahmen darum mit Zierecken (Theme), Modell in eigenem Frame-Level, Rahmen darüber. Gibt es `PlayerModel` nicht (`pcall`), zeigt die Fläche das große Porträt.
- **Ausrüstungsplätze** links und rechts vom Modell (je 5, unten 2–3): Kopf, Hals, Schulter, Rücken, Brust, Handgelenke | Hände, Gürtel, Beine, Füße, Ringe, Schmuck | Waffen. Symbol über `GetInventoryItemTexture("player", slotId)`, leer über die Leer-Textur aus `GetInventorySlotInfo(slotName)`. Rahmen in Gegenstandsqualität (Farbe aus `GetInventoryItemQuality`). Tooltip: echter Gegenstands-Tooltip (`GameTooltip:SetInventoryItem("player", slot)`).
  - Hat Waymark für diesen Platz einen **Schatz** (bessere Ausrüstung aus `Treasures/GearUpgrade.lua`), kommt ein kleiner grüner Pfeil an den Platz, Tooltip-Zusatzzeile „Waymark hat etwas Besseres: <Name> (<Ort>)“; Klick öffnet den Reiter Schätze gefiltert auf diesen Platz (wenn es keinen Filter gibt: Reiter Schätze öffnen, das reicht).
  - Leerer Platz, für den es einen Schatz gibt: gestrichelt/pulsierend (Effekt aus C).
- Darunter: Name (MORPHEUS), „Stufe 34 · Krieger“ in Klassenfarbe, **Erfahrungsbalken** mit Erholungsanteil in Blau (unter Stufe 60), Gold.
- Darunter Abschnitt **„EXP-Buffs“** (nur unter Stufe 60 und wenn der Schalter an ist): dieselben Daten wie in der Leiste (`Reminders/XpBuffs.lua`, `XpBuffs.state`), mit echten Spielsymbolen (Spell-/Item-ID).
- Im Kampf: Hub ist zu (wie bisher), nichts lesen.

## 4. Effekte (aus C)

Alle über Animationsgruppen der Spiel-Schnittstelle, nie per OnUpdate in jedem Frame, außer beim Drehen des Modells:
- Fortschrittsbalken: Glanz, der alle paar Sekunden einmal darüberläuft (Textur mit `ADD`, Translation-Animation); voller Balken leuchtet golden.
- Hover über Zeilen und Symbolrahmen: weiches Aufleuchten (Alpha-Animation 0.15 s), Atlas `spellbook-item-iconframe-hover` wenn vorhanden.
- Meldung „Ziel erreicht“: Erfolgs-Hintergrund, Glanz-Wischer und kurzes Funkeln (2–3 Sternchen-Texturen, z. B. Atlas `ui-achievement-alert-glow-shine`; sonst eigene Form aus Theme).
- Alle Effekte abschaltbar mit der neuen Einstellung „Effekte“ (Standard an), Satz „wofür“: „Glanz, Leuchten und Funkeln. Aus, wenn dir das zu unruhig ist.“

## 5. Leiste „Meine Ziele“ und kleine Fenster

- Leiste: Pergament-Hintergrund mit Metall- oder Filigranrand, Abschnitte als farbige Balken, Symbole in `Skin.iconFrame`, Balken mit Glanz. Breite wie bisher (260). Lange Texte dürfen umbrechen, nichts abschneiden.
- „Jetzt dran“, „Neues Ziel“ (Assistent), Meldungen: gleicher Stil (Pergament + Metallrand), Knöpfe in Buch-Fassung.

## 6. Übersetzung, Version, Prüfungen

- Alle neuen Texte de + en in `Locale.lua` (Abschnittsnamen, Fußzeilen, Einstellungen, `/wm atlas`-Ausgabe, Tooltip-Zeilen). Muster mit Platzhaltern.
- Version 0.8.0 in `.toc` und `ns.version`. CHANGELOG macht ein anderer Schritt.
- `tools/wow-mock.lua`: `C_Texture.GetAtlasInfo` steuerbar (alle da / Pflicht fehlt / Kür fehlt), Frame-Typ `PlayerModel` mit `SetUnit`, `RefreshUnit`, `SetRotation`, `SetPortraitZoom`; `SetPortraitTexture`, `GetInventoryItemTexture`, `GetInventorySlotInfo`, `GetInventoryItemQuality`.
- `tools/smoke.mjs`: neue Prüfungen: Look book mit allen Atlanten → Buch gebaut; Pflicht fehlt → warm, `/wm atlas` nennt Namen; Kür fehlt → Ersatzbaustein, kein Fehler; Variante nothing ohne `C_Texture`/`PlayerModel` → kein Fehler, Rückfall; Ausrüstungsplätze mit/ohne Gegenstand; Schatz-Pfeil am richtigen Platz; im Kampf kein Lesen; Effekte aus → keine Animationsgruppen gestartet. Bestehende Prüfungen für warm und classic bleiben grün (`WAYMARK_LOOK=classic` ebenso, neu `WAYMARK_LOOK=warm`).
- `tools/render-ui.mjs` (Frame-Spiegel): Texturen mit `_atlas` als CSS-Annäherung zeichnen (Tabelle Atlas → Hintergrund/Verlauf/Rand im Stil von Entwurf D), damit man Aufbau und Abstände sehen kann. Im Bild deutlich vermerken: „Spiegel: Spielgrafiken angenähert“. Szenen: Hauptfenster Buch (Reiter Heute, Stand, Schätze), Leiste beim Leveln, Meldung.

## 7. Aufteilung

Ein Paket, aber zwei Commits: (1) Skin, Theme-Buchfassung, Hauptfenster als Buch, Leiste, Meldungen, Effekte; (2) linke Seite „Dein Charakter“ mit Modell, Plätzen, Schatz-Pfeilen, EXP-Buffs.
