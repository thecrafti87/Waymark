# Waymark 0.7.1 – Erinnerung „EXP-Buffs“ beim Leveln

Stand 2026-11-20. Wunsch von Benni: Während der Levelphase (bis Stufe 60) zeigt Waymark, welche EXP-Buffs gerade fehlen.

Entscheidungen von Benni:
- **Anzeige:** eigener Abschnitt „EXP-Buffs“ oben in der Leiste „Meine Ziele“ plus kurze Meldung, wenn ein Buff abläuft. Ab Stufe 60 verschwindet alles.
- **Geprüft werden:** Essen, Schlafsack, Ausgeruht/Zelt. Nicht: Archmagister's Wisdom (unsicher).

## 1. Was es in Forever gibt (Recherche 2026-11-20, nicht im Spiel geprüft)

Quellen: warcrafttavern.com/forever/guides/experience, wowforeverguides.com/leveling/xp-buffs, wow4evernews.com/en/articles/wow-forever-best-xp-buffs, hardcorehelper.com/forever/guides/wow-forever-leveling-guide, wowforeverleveling.com/guides/wow-forever-xp-buffs. Nur Fakten übernommen, kein Text.

| Quelle | Erkennung | Bonus | Dauer | Beim Tod |
|---|---|---|---|---|
| Essen mit EXP-Bonus („Well Fed“, Kochen) | Aura Spell 1243969 | +5 % Kill-EXP | ca. 15 min | geht verloren |
| Cozy Sleeping Bag (Gegenstand 211527), Buff „Well-Rested“ | Aura Spell 429959, Stapel 1–3 | +1 % je Stapel, max. +3 % | 1 h oder 2 h (Quellen uneinig) | bleibt |
| Ausgeruht (Erholungs-EXP) | `GetXPExhaustion()` (nil = nichts) | doppelte Kill-EXP bis Vorrat leer | – | bleibt |
| Lagerzelt (Lederverarbeitung 20, am Lagerfeuer) | kein Buff; füllt Erholung auf 5 % einer Stufe auf | – | 1 h Abklingzeit | – |

Schlafsack: Questreihe ab Stufe 14 (Allianz Start Westfall, Horde Start Brachland). Hat der Charakter den Gegenstand 211527 nicht in den Taschen (`C_Item.GetItemCount`/`GetItemCount`-Ersatz aus Compat), lautet der Hinweis „Schlafsack fehlt – Questreihe ab Stufe 14 (Start Westfall/Brachland)“ statt „Schlafsack benutzen“. Unter Stufe 14 keinen Schlafsack-Hinweis.

Zelt-Hinweis nur, wenn Lederverarbeitung ≥ 20 bekannt ist (Berufsdaten, die Waymark schon liest, sonst weglassen) und der Erholungsvorrat unter 5 % einer Stufe liegt.

## 2. Bauen

1. **Neue Datei `Waymark/Reminders/XpBuffs.lua`** nach dem Muster von `Reminders/Upkeep.lua`: eigener Schalter `xpbuffs` (Standard an), Prüfung nur außerhalb des Kampfes, nur aktueller Charakter, nur Stufe < 60 (`UnitLevel("player")`, max. Stufe aus `GetMaxPlayerLevel` falls vorhanden, sonst 60). Auslöser: Einloggen (wie Upkeep, 3 s später), `PLAYER_REGEN_ENABLED` (entprellt), `UNIT_AURA` für player (entprellt, nie im Kampf), `PLAYER_LEVEL_UP`, `PLAYER_UPDATE_RESTING`, `BAG_UPDATE_DELAYED` (nur für Schlafsack-Besitz, entprellt), ein leiser Zeitgeber alle 60 s außerhalb des Kampfes für „läuft bald ab“.
   - Auren lesen über `C_UnitAuras.GetPlayerAuraBySpellID` (Rückfall: `AuraUtil`/`UnitAura`-Schleife über Compat). Alles mit `Compat.try` und `Compat.num`, Geheimwerte nie verwenden. Im Kampf nichts.
   - Zustand: je Buff `active`, `stacks`, `remaining` (Sekunden aus expirationTime − GetTime), Erholung in % einer Stufe (`GetXPExhaustion()/UnitXPMax("player")`).
   - Spell- und Item-IDs als Konstanten oben in der Datei mit Kommentar „Annahme aus Recherche 2026-11-20, im Spiel prüfen“.
2. **Erinnerungen** (`Reminders.register`, order nach Upkeep): je fehlendem Buff ein Eintrag (Essen, Schlafsack, ggf. Zelt), Planer-Art passend (`kind`, `minutes` 1–2, `benefit` hoch), `key` mit Charakter und Tag.
3. **Leiste „Meine Ziele“** (`GoalBar.lua`): neuer Abschnitt ganz oben „EXP-BUFFS“ (warm: Caps-Eintrag; classic: normale Schreibweise), nur wenn Stufe < 60 und Schalter an. Je Buff eine kompakte Zeile mit Symbol (Essen/Schlafsack/Ausgeruht – Spielsymbol über die Spell-/Item-ID mit `Theme.icon`, Rückfall Fragezeichen), Name und Zustand:
   - aktiv: „Essen +5 % · noch 12 min“ in `done`-Farbe; Schlafsack „+3 % · noch 48 min“ (bzw. „+1 %“ bei weniger Stapeln, dann Hinweis „noch liegen bleiben“).
   - fehlt: „Essen fehlt – Kochessen mit EXP-Bonus essen“ in `error`/`hint`-Farbe.
   - Ausgeruht: „Ausgeruht: 85 % einer Stufe“ oder „Keine Erholung – im Gasthaus ausloggen“ (+ Zelt-Hinweis, wenn zutreffend).
   - Tooltip je Zeile: ein Satz „wofür ist das“ (z. B. „Kochessen mit EXP-Bonus gibt 5 % mehr Erfahrung für getötete Gegner, etwa 15 Minuten lang, und verschwindet beim Tod.“). Werte als „laut Recherche, im Spiel prüfen“ kennzeichnen ist im Tooltip nicht nötig, aber im Code.
   - Abschnitt einklappbar wie die anderen; die schmale Leiste zeigt einen kleinen Zähler „EXP 1/3“.
4. **Meldung beim Ablaufen:** kurze Meldung über den vorhandenen Meldeweg (Toast oder Hinweiszeile, wie Waymark sonst kleine Hinweise zeigt – nicht der große „ZIEL ERREICHT“-Toast), wenn ein aktiver Essen- oder Schlafsack-Buff verschwindet oder nur noch ≤ 2 min hat. Je Buff höchstens einmal je Ablauf, nie im Kampf (aufheben bis Kampfende), nicht beim Tod doppelt.
5. **Einstellung** im Menü „…“ → Erinnerungen: Schalter „EXP-Buffs beim Leveln“ mit Satz „Zeigt bis Stufe 60 oben in der Leiste, welche Erfahrungs-Boni (Essen, Schlafsack, Erholung) gerade fehlen, und meldet, wenn einer abläuft.“
6. **Übersetzung:** alle Texte de + en im Muster von `Locale.lua` (Bezeichner-Schlüssel, Tabellen de/en), Muster mit Platzhaltern.
7. **Aussehen:** nur Theme-Bausteine, keine Farbzahlen außerhalb Theme.lua; beide Aussehen.

## 3. Prüfen ohne Spiel

- `npm run check` grün; neue Prüfungen im Smoke: Stufe 60 → kein Abschnitt, keine Erinnerung; Stufe 20 ohne Auren → drei Hinweise; mit Aura 1243969 → Essen aktiv mit Restzeit; Schlafsack 2 Stapel → +2 %; ohne Item 211527 → Questreihen-Hinweis; unter Stufe 14 kein Schlafsack; Ablauf-Meldung genau einmal; im Kampf kein Lesen und keine Meldung; Schalter aus → nichts; Variante nothing ohne C_UnitAuras → kein Fehler.
- Mock: `C_UnitAuras.GetPlayerAuraBySpellID`, `GetXPExhaustion`, `UnitXPMax`, `UnitLevel`, Item-Zählung steuerbar.
- Frame-Spiegel: Szene „Leiste beim Leveln“ mit dem neuen Abschnitt (warm und classic).

## 4. Version

0.7.1 in `.toc` und `ns.version`. CHANGELOG macht ein anderer Schritt.
