# Waymark 0.4.0 – Handeln statt nur zeigen

Verbindlicher Bauauftrag für 0.4.0. Es gelten weiter die Aufbau-Dokumente 0.1.0 bis 0.3.0 (Rahmen, Verbote) und `CLAUDE.md`.

## 1. Was 0.4.0 kann

Waymark hilft dort, wo der Spieler gerade steht: beim Händler, am Briefkasten, an der Bank, im Tooltip und beim Plündern. Jede Hilfe folgt aus dem, was Waymark schon weiß (Bestand, Schätze). Allgemeine Komfort-Funktionen wie in Leatrix Plus (schnelles Plündern, automatisch reparieren, Quests automatisch annehmen) baut Waymark **nicht**.

Grundsätze für alles in dieser Fassung:

- Nichts geschieht von selbst. Jede Handlung, die etwas im Spiel verändert (verkaufen, kaufen, in den Brief legen, aus der Bank nehmen), löst der Spieler mit einem Klick aus. Briefe schickt immer der Spieler selbst ab.
- Jede Hilfe ist in den Einstellungen einzeln abschaltbar, mit einem Satz „wofür ist das“. Vorgabe: an.
- Nichts im Kampf.
- Verträglichkeit: Waymark schaut erst 0,5 Sekunden nach dem Öffnen von Händler, Bank oder Briefkasten nach. Hat ein anderes Addon den Plunder da schon verkauft, bietet Waymark nichts mehr an.
- Jede Spiel-Funktion, die etwas verändert, einzeln geschützt aufrufen und als „Annahme, im Spiel prüfen“ kommentieren. Scheitert sie, erscheint ein verständlicher Satz und nichts weiter passiert.

## 2. Neue Dateien

```
Waymark/Actions/Dock.lua       gemeinsames kleines Feld neben Händler, Bank, Briefkasten
Waymark/Actions/Merchant.lua   Plunder verkaufen, Einkaufsliste beim Händler
Waymark/Actions/Mail.lua       an eigenen Charakter schicken
Waymark/Actions/Bank.lua       Mitnehm-Liste
Waymark/Actions/Shopping.lua   Einkaufsliste verwalten
Waymark/Actions/Tooltip.lua    Zusatz im Gegenstands-Tooltip
Waymark/Actions/Toast.lua      Hinweis bei neuem Schatz
```

In die `.toc` nach `Bridges.lua` und vor `Hub.lua`.

## 3. Gespeicherte Daten

```lua
WaymarkDB.settings.actions = { sellJunk = true, mailToAlt = true, bankList = true, shopping = true, tooltip = true, toast = true }
WaymarkDB.shopping = { [itemID] = { count = Zahl, note = Text oder nil } }
```

## 4. Dock.lua

Ein kleines Feld (etwa 280 breit, Höhe nach Inhalt, höchstens 8 Zeilen plus „und N weitere“), das sich rechts neben `MerchantFrame`, `BankFrame` bzw. `MailFrame` hängt, wenn es diese gibt, sonst in die Bildschirmmitte. Titel sagt, worum es geht, ein Satz erklärt es, Zeilen mit Symbol, Text und höchstens einer Schaltfläche, unten bei Bedarf eine Schaltfläche für alle. Ein „x“ mit dem Wort „Schließen“ schließt es bis zum nächsten Öffnen des Händlers usw. Es schließt mit dem jeweiligen Fenster und im Kampf. `EnableMouse(true)`.

## 5. Die Hilfen

**Plunder verkaufen (Merchant.lua).** Beim Händler (`MERCHANT_SHOW`, 0,5 s später): Liegt grauer, verkäuflicher Plunder in den Taschen, zeigt das Feld „Plunder verkaufen: N Gegenstände, zusammen X“ mit einer Schaltfläche. Der Klick verkauft sie nacheinander (`C_Container.UseContainerItem(bag, slot)` bzw. `UseContainerItem`; geschützt; höchstens 12 je Bild über `ns.after`, damit das Spiel nicht drosselt), danach eine Chat-Zeile mit der Summe aus dem tatsächlichen Geldzuwachs (`GetMoney` vorher/nachher). Nie etwas anderes als Qualität 0 mit Händlerwert > 0 verkaufen; Quest-Gegenstände nie.

**Einkaufsliste (Shopping.lua, Merchant.lua).** Die Regel „Material“ bekommt für Rezepte, denen Zutaten fehlen, einen zweiten Fundtyp „Dir fehlen 4 × X für ‚Y‘“ mit der Schaltfläche „Auf die Einkaufsliste“. Der Reiter „Schätze“ zeigt unten den Abschnitt **Einkaufsliste** (Gegenstand, Menge, „Entfernen“; leerer Zustand mit Erklärung). Mengen sinken von selbst, wenn die Gegenstände im Bestand auftauchen; bei 0 fällt der Eintrag weg. Beim Händler: Verkauft er etwas von der Liste (`GetMerchantNumItems`, `GetMerchantItemID` bzw. `GetMerchantItemLink`), zeigt das Feld „Hier gibt es: X (du brauchst 4)“ mit „Kaufen“ (`BuyMerchantItem(index, menge)`, geschützt, Stapelgrößen beachten). Im Auktionshaus kauft Waymark nichts; der Tooltip-Zusatz sagt dort nur „steht auf deiner Einkaufsliste (4)“.

**An eigenen Charakter schicken (Mail.lua).** Am Briefkasten (`MAIL_SHOW`): Gibt es Funde „für anderen Charakter“ in den **Taschen** und ist der Empfänger erreichbar, zeigt das Feld je Empfänger eine Zeile „Für Nadelfein: 3 Gegenstände“ mit „In den Brief legen“. Der Klick wechselt geschützt zum Reiter „Senden“, trägt den Empfänger ein und legt die Gegenstände als Anhänge ein (`C_Container.PickupContainerItem` + `ClickSendMailItemButton(n)`, höchstens `ATTACHMENTS_MAX_SEND` oder 12). **Abschicken tut der Spieler.** Danach ein Satz: „Der Brief ist vorbereitet. Prüfe ihn und klicke auf Senden.“ Gebundene oder unbekannt gebundene Gegenstände nie.

**Mitnehm-Liste an der Bank (Bank.lua).** Bei offener Bank: alle Funde, deren Gegenstand in der Bank liegt, als Liste mit Grund. Je Zeile „Mitnehmen“ (legt den Gegenstand in die Taschen: `UseContainerItem` am Bankplatz, geschützt) und unten „Alles mitnehmen“. Ist kein Taschenplatz frei, das sagen.

**Tooltip-Zusatz (Tooltip.lua).** An Gegenstands-Tooltips hängt Waymark bis zu drei kurze Zeilen an, mit dem Wort „Waymark“ davor:
- wo eigene Charaktere den Gegenstand haben („Nadelfein: 12 in der Bank, 3 in den Taschen“), höchstens drei Charaktere, den aktuellen nicht;
- „besser als deine Schultern“ bzw. „für Nadelfein besser“ (dieselbe Bewertung wie in „Schätze“, Ergebnis je Link zwischengespeichert);
- „Nadelfein kann das lernen“ / „steht auf deiner Einkaufsliste (4)“.
Anbindung: `TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, …)`, sonst `GameTooltip:HookScript("OnTooltipSetItem", …)`; beides geschützt. Im Kampf nichts anhängen. Der Zusatz darf den Tooltip nie zerstören: der ganze Rückruf läuft geschützt.

**Hinweis bei neuem Schatz (Toast.lua).** Taucht nach einer Neuauswertung ein Fund auf, den es vorher nicht gab (nicht beim Einloggen, nicht nach Bank- oder Postöffnen, nicht für Ausgeblendete), erscheint für 5 Sekunden ein kleines Feld oben in der Mitte („Neuer Schatz: … – Grund“), Klick öffnet „Schätze“. Höchstens ein Hinweis alle 10 Sekunden, mehrere werden zusammengefasst („3 neue Schätze“). Im Kampf wird gewartet.

## 6. Einstellungen

Das Menü „…“ wächst zu einem eigenen kleinen Einstellungs-Feld mit Abschnitten „Allgemein“ (Sprache, Mindestwert, Minikarte, „Jetzt dran“-Fenster, Ausgeblendete wieder zeigen, Diagnose) und „Hilfen“ (die sechs Schalter, je mit einem Satz). Häkchen statt Durchklicken; Sprache und Mindestwert als Reihe von Auswahl-Schaltflächen.

## 7. Prüfen ohne Spiel

Bisherige Prüfpunkte bleiben. Neue Abläufe (Varianten „modern“, „alt“, wo sinnvoll „nothing“), der Mock bildet Händler, Verkaufen, Kaufen, Brief-Anhänge und Bank-Umlagern nach und zählt jede verändernde Handlung:

1. Plunder: nur Qualität 0 mit Wert wird verkauft, Quest-Gegenstand nie; Summe stimmt; anderer verkauft vorher → kein Angebot; Verkauf scheitert → Satz, kein Fehler; gedrosselt über mehrere Bilder.
2. Einkaufsliste: hinzufügen, Menge sinkt mit dem Bestand, Eintrag verschwindet bei 0, entfernen; Händler hat es / hat es nicht; Kaufen mit Stapelgrößen; zu wenig Geld → Satz.
3. Brief: nur Taschen-Gegenstände, nur erreichbare Empfänger, nie Gebundenes; mehr als 12 → 12 und Hinweis; es wird **nie** gesendet (der Mock zählt `SendMail`-Aufrufe: 0).
4. Bank: Mitnehmen einzeln und alles; keine freien Plätze.
5. Tooltip: Zeilen in allen drei Fällen; ohne passende Daten keine Zeile; Rückruf wirft intern einen Fehler → Tooltip bleibt heil; im Kampf nichts.
6. Hinweis: neuer Fund ja, beim Einloggen nein, Ausgeblendetes nein, Zusammenfassen, Warten im Kampf.
7. Jeder Schalter aus → die Hilfe tut nichts und meldet keine Ereignisse an, die sie nicht braucht.
8. Keine verändernde Handlung ohne Klick: Der Mock unterscheidet Aufrufe aus Klick-Behandlern von allen anderen; jede Veränderung außerhalb eines Klicks ist ein Verstoß.
9. Kampf, geheime Werte, fehlende Schnittstellen und Fenster (`MerchantFrame` usw. fehlen) in allen neuen Abläufen; beide Sprachen; keine unbekannten Methoden.

Version auf 0.4.0. `CHANGELOG.md` nicht ändern.
