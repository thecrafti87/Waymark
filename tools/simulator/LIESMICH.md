# GoalHub-Simulator

Damit klickst du das Addon im Browser durch, ohne das Spiel zu starten. Er ist **nicht das Spiel**: Was hier gut aussieht, ist im Spiel noch nicht geprüft.

## Starten

Im Projektordner:

```powershell
npm run simulator
```

Der Browser öffnet sich von selbst (Adresse `http://127.0.0.1:4870/`; ist der Platz belegt, nimmt er den nächsten freien und nennt ihn). Beenden: im Fenster `Strg+C`.
Voraussetzung wie beim Spiegel: Node.js und einmal `npm install`.

- Anderer Anschluss: `npm run simulator -- 5000`
- Ohne echte Spielgrafik (Ersatzflächen): `npm run simulator -- --ohne-spielgrafik`
- Browser nicht öffnen: `npm run simulator -- --kein-browser`

Der Server ist nur auf diesem Rechner erreichbar. Echte Spielgrafik kommt nur aus dem lokalen Ordner und wird nicht ins Projekt kopiert.

Änderst du am Addon-Code etwas, genügt „Zurücksetzen“ oben in der Leiste.

## Bedienen

Links- und Rechtsklick wie im Spiel, Maus darüber zeigt die Erklärung (Tooltip), Mausrad blättert, `Esc` schließt.

| In der Leiste oben | Wofür |
| --- | --- |
| Fenster öffnen | jedes Fenster direkt aufrufen (Hauptfenster, Zielleiste, Einstellungen, Farmfenster …) |
| Aussehen | zwischen den Aussehen umschalten; die Liste kommt aus dem Addon-Code |
| Sprache | Deutsch oder Englisch |
| Beispiel | Beispiel-Charakter wählen (Stufe 34, Stufe 60, leer, Farmen, Goldfarmberater) |
| Im Kampf | tut so, als wärst du im Kampf |
| /reload | lädt das Addon neu, gespeicherte Daten bleiben (siehe Grenzen) |
| Zurücksetzen | alles von vorn |
| Befehlsfeld | Chat-Befehle wie `/goalhub help` |

**Farmberater testen** – Wähle **Beispiel → Goldfarmberater** und **Fenster öffnen → Farmberater**. Bei 30 Minuten führt Fungal Rock, bei 60 Minuten die Frostsäblerfelsen. Unter **Details** bleibt der seltene Stab getrennt. **Fehlende Wege** führt zum Nordtal. Gib vier Minuten ein und schau, wie sich die Rangfolge ändert. Das Beispiel enthält erfundene Runden. Der Simulator lädt keine Marktpreise aus dem Internet. [Anleitung und Rechenweg](../../docs/Farmberater.md)

Unten steht, was GoalHub in den Chat schreibt. Die unterste Zeile nennt das Teil unter der Maus samt Datei und Zeile – hilfreich für Fehlermeldungen an Claude.

Erscheint „Diese Aktion braucht das Spiel: …“, kennt der Simulator eine Spielfunktion nicht. Er läuft weiter.

## Grenzen

- Fenster lassen sich nicht verschieben oder in der Größe ziehen.
- Kein 3D-Modell und kein Charakterbild.
- Gegenstands-Tooltips und manche Symbole sind Platzhalter.
- Eigene Bilddateien des Addons im Format TGA werden nicht gezeichnet.
- Schrift, Umbrüche und Abstände sind nur nahe am Spiel, nicht genau gleich.
- Fängt das Addon einen Fehler selbst ab, siehst du hier keine Meldung.
- Charakter, Taschen, Preise und Quests sind erfundene Beispiele.
- Ein Klick braucht etwa eine halbe Sekunde, nach Aussehen- oder Sprachwechsel länger.
- „/reload“ behält die gespeicherten Daten, spielt aber das Einloggen nicht wie im Spiel nach (z. B. Fortsetzen einer Farm-Sitzung).
- Eingabefelder sind nachsichtiger als im Spiel: `Esc` gibt die Tastatur immer frei.
- Alle offenen Browser-Reiter bedienen denselben Simulator.

## Selbsttest

```powershell
node tools/simulator/selbsttest.mjs
```

Klickt ohne Browser alle Reiter, Fenster, Aussehen und die Kampfsperre durch. Gehört nicht zu `npm run check`.
