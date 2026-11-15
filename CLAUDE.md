# Waymark – Regeln für die Arbeit am Projekt

Addon für World of Warcraft: Forever (Interface 16001, moderne Schnittstelle wie Retail, Kampfdaten gesperrt).

## Zuerst lesen

Der Plan und alle Entscheidungen stehen im Obsidian-Vault:

- `20 Apps/Waymark/Waymark.md` (Übersicht, Zeile „Stand“ nach jeder Fassung nachziehen)
- `20 Apps/Waymark/Waymark – Plan Hub und Abendplaner (Stand, Schätze, Heute).md`
- `20 Apps/BeZi Leveling/` (Grundlagen zur Forever-Schnittstelle)

## Feste Regeln

- **Lizenz „Alle Rechte vorbehalten“.** Kein fremder Code und keine fremden Daten ins Repo oder ins Paket, auch nicht in kleinen Stücken. Das gilt besonders für Questie (GPL) und RestedXP (CC BY-NC-SA).
- **Fremde Addons nur zur Laufzeit lesen** (RestedXP, Questie, Auctionator), wenn sie installiert sind. Ohne sie muss alles laufen, nur mit weniger Treffern und einem Hinweis.
- **Keine fremden Bibliotheken**, solange es ohne geht. Sonst vorher die Lizenz prüfen.
- **Im Kampf liest Waymark nichts.** Das Fenster bleibt zu, so kommt es nie an geheime Werte.
- **Deutsch ist die Quellsprache, Englisch gehört von Anfang an dazu.** Kein neuer Text ohne englische Fassung.
- **Versionen 0.M.P**, sichtbar im Addon, jede Fassung mit Zeile in `CHANGELOG.md`.
- **Die Oberfläche erklärt sich selbst.** Jede Funktion mit einem Satz „wofür ist das“, leere Zustände nennen den nächsten Schritt.
- **Ungeprüftes kennzeichnen.** Was nur außerhalb des Spiels geprüft ist, wird so benannt.

## Wer was macht (Vorgabe von Benni, 15.11.2026)

- **Fable plant:** Aufbau, Aufträge an die anderen Modelle, Entscheidungen.
- **Sonnet programmiert:** Subagent mit `model: "sonnet"`.
- **Opus prüft:** Subagent mit `model: "opus"`, liest den Code selbst und lässt `npm run check` laufen.
- **Haiku macht den Rest:** Changelog, Vault-Notizen, Aufräumen. Subagent mit `model: "haiku"`.
- Das `model`-Feld immer ausdrücklich setzen.

## Wo was liegt

- Mac: `~/ClaudeCode/Projekte/Waymark`
- Windows-PC: `W:\Claude Code\01_Projekte\02_Tools\Waymark` (dort auch das Spiel und RestedXP zum Testen)
- Eigener Code zum Übernehmen (Pfeil, Zeitmessung, Übersetzung, Probelauf) liegt bisher nur auf dem PC: `W:\Claude Code\01_Projekte\02_Tools\BEZI-Leveling`
