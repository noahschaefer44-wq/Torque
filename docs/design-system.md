# Designregeln für Torque

Der Kern ist das einzige Spektakel. Alles andere ist ruhig, damit er wirkt.

- **Farbe** steht für Zustand und Zeit: Kern, Tagesring, laufender Termin, ausgewählter Knoten. Nie für normale Knöpfe oder Überschriften.
- **Weiß gefüllt** ist genau ein Knopf je Ansicht: der nächste Schritt. Alle anderen sind Glas (`ActionButton`).
- **Liquid Glass** nur für Bedienung, die über Inhalt schwebt: Tableiste, Eingabe, Nebenknöpfe. Nie für Karten oder Text.
- **Flächen** nutzen `Plate`: Feld 8, Knopf 10, Karte 14. Keine Schatten, kein Leuchten.
- **Schrift**: `Font.ui`, folgt der iOS-Textgröße. Breite Schrift (`Font.wide` ab 26) nur für Seitentitel und große Zahlen. Keine Großbuchstaben-Etiketten, keine Monospace-Zierde. Monospace nur im Terminal.
- **Abstand**: Vielfache von 4. Seitenrand 20, Karten 16.
- **Bewegung** antwortet auf eine Handlung oder zeigt echte Daten. Listen erscheinen ohne Auftritt. Eine Kurve (`.torque`), abschaltbar über „Bewegung reduzieren“.
- **Text**: sagt, was passiert. Kein Ausrufezeichen, keine Werbesprache. Fehler nennen den Ausweg.
- Tippflächen ab 44 pt. Text mindestens 13, in der Tableiste 11.

Skills dazu: `.claude/skills/swiftui-ui-patterns`, `swiftui-liquid-glass`, `swiftui-performance-audit` (MIT, Thomas Ricouard).
