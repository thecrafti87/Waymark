# GoalHub

GoalHub 0.38.0 für World of Warcraft Forever bringt deine Ziele und deine Farmrunden in einem Fenster zusammen.

- **Heute** zeigt die nächsten Aufgaben, Berufe und die Sammel- und Bastelliste.
- **Stand** zeigt deinen Charakter, Fortschritte und offene Ziele.
- **Schätze** macht ungenutzte Dinge aus deinem Besitz sichtbar.
- **Farmen** startet und verwaltet Farmrunden. Im Aussehen „Veredelt“ siehst du während einer Runde die Beute, Vorräte und den geschätzten Ertrag pro Stunde nach Kosten. Der Wert unverkaufter Beute ist eine Schätzung. „Ohne Fund rechnen“ ändert nur den Vergleichswert pro Stunde. „Kleines Fenster“ behält die wichtigsten Werte im Blick.
- **Gold** zeigt oben, wie viel Gold dein Charakter insgesamt eingenommen hat, und hilft dir, Preise, Orte und frühere Runden zu vergleichen. Achte beim Vergleich darauf, ob Kosten bereits abgezogen sind.

**Farmberater** – Öffne **Farmen → Plätze vergleichen** oder `/goalhub farm plan`. Gib die verfügbare Zeit ein. Du siehst pro Platz, wie viel nach Wegzeit und Kosten voraussichtlich bleibt. Mit **Wegzeit** misst du eine Strecke, mit **Neues testen** findest du Ideen für die erste Runde. [Anleitung mit Beispiel](docs/Farmberater.md) · [Freiwilliger Preisimport](tools/Marktpreise.html) · [Data by Umbral Market](https://umbralmarket.com/forever).

**Auktionshaus** – Öffne das AH und klicke auf „Preise scannen“. Über „Schnell verkaufen“ → „Verkaufsregeln“ kannst du beispielsweise 20 Stoff behalten, höchstens 50 pro Posten anbieten und den Preis des günstigsten Angebots übernehmen. Der Mindestpreis gilt je Stück. Prüfe den ersten Posten vor dem Klick. Jeder Klick oder Tastendruck stellt höchstens einen Posten ein.

**Handelszentrale** – `/goalhub handel` zeigt Schnäppchen, unterbotene Angebote, Preisalarme, die Verkaufsbilanz und den Farmberater. Öffne für die Bilanz den Briefkasten und für Unterbietungen deine Auktionen. Die erste Bewertung von Schnäppchen braucht drei frühere Scan-Tage. Prüfe Menge und Preis im Spiel. GoalHub kauft, bietet und storniert nie.

GoalHub kann RestedXP, Questie und Auctionator zur Laufzeit lesen, wenn sie installiert sind. Es liefert keine fremden Daten mit.

Die neue Darstellung wurde außerhalb des Spiels geprüft. Mit `npm run simulator` kannst du sie in der Beispielrunde ausprobieren. Weitere Änderungen stehen im [Changelog](CHANGELOG.md).

---

GoalHub 0.38.0 for World of Warcraft Forever brings your goals and farming sessions together in one window.

- **Today** shows your next tasks, professions and gathering and crafting list.
- **Status** shows your character, progress and remaining goals.
- **Treasures** helps you find things you own but have yet to use.
- **Farming** starts and manages sessions. In the Refined theme, you can see your loot, supplies and estimated hourly return after expenses during a session. Unsold loot is valued at an estimated price. Excluding a single valuable drop changes only the comparison rate. The small window keeps the essential numbers in view.
- **Gold** shows how much gold your character has taken in overall, and helps you compare prices, locations and earlier sessions. Check whether expenses are included when comparing rates.

**Farm advisor** – Go to **Farming → Compare spots** or enter `/goalhub farm plan`. Set your time budget to compare estimated returns after travel and expenses. Use **Travel time** to time a route, or **Try new spots** for your first run. [Guide with example](docs/Farmberater.md#english) · [Optional price import](tools/Marktpreise.html) · [Data by Umbral Market](https://umbralmarket.com/forever).

**Auction house** – Open the AH and scan prices. In Quick sell → Selling rules, you can keep 20 cloth, post up to 50 at a time and match the lowest price. The minimum applies per unit. Check your first listing before posting. Each click or keypress posts at most one lot.

**Trade desk** – `/goalhub trade` shows bargains, undercuts, price alerts, sales history and farming recommendations. Open the mailbox for sales and your auctions for undercuts. Bargains require three earlier scan days. Check quantity and price in game. GoalHub never buys, bids or cancels auctions.

GoalHub can read RestedXP, Questie and Auctionator at runtime if installed. It ships no third-party data.

The new design has been checked outside the game. Run `npm run simulator` to try the sample session. See the [changelog](CHANGELOG.md) for other changes.

## Lizenz / License

Alle Rechte vorbehalten. All rights reserved. Siehe [LICENSE.txt](LICENSE.txt).
