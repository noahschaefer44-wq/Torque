import Testing
@testable import TorqueCore

@Suite struct SpokenGermanTests {
    @Test(arguments: [
        ("Um 15:30 Uhr hast du Zahnarzt.", "Um fünfzehn Uhr dreißig hast du Zahnarzt."),
        ("Von 9:00 bis 13:01.", "Von neun Uhr bis dreizehn Uhr eins."),
        ("Um 1 Uhr.", "Um ein Uhr."),
        ("Draußen sind es 3,5 °C und 80 % Regen.", "Draußen sind es drei Komma fünf Grad und achtzig Prozent Regen."),
        ("Es hat -4 Grad.", "Es hat minus vier Grad."),
        ("Das kostet 1.299,00 €.", "Das kostet eintausendzweihundertneunundneunzig Euro."),
        ("Macht 3,50 €.", "Macht drei Euro fünfzig."),
        ("Macht 1 Euro.", "Macht ein Euro."),
        ("Am 24.12. ist Heiligabend.", "Am vierundzwanzigsten Dezember ist Heiligabend."),
        ("Heute ist der 1.3.2027.", "Heute ist der erste März zweitausendsiebenundzwanzig."),
        ("Mittwoch, 7. Januar", "Mittwoch, siebter Januar"),
        ("bis zum 31. Oktober", "bis zum einunddreißigsten Oktober"),
        ("Das ist z. B. eine KI.", "Das ist zum Beispiel eine Ka I."),
        ("Pi ist 3,14159.", "Pi ist drei Komma eins vier eins fünf neun."),
        ("Du hast 3 E-Mails und 1 Aufgabe.", "Du hast drei E-Mails und ein Aufgabe."),
        ("Seit 1998 läuft das.", "Seit neunzehnhundertachtundneunzig läuft das."),
        ("Im Jahr 2026.", "Im Jahr zweitausendsechsundzwanzig."),
        ("Ruf 0821 an.", "Ruf null acht zwei eins an."),
        ("9–10 Leute, 2,48 GB, 5 km", "neun bis zehn Leute, zwei Komma vier acht Gigabyte, fünf Kilometer"),
        ("1000000 Euro", "eine Million Euro"),
        ("Ich mag Slimely & Co, m und W.", "Ich mag Slimely und Co, m und W."),
        ("Nichts zu ändern hier.", "Nichts zu ändern hier."),
    ]) func reads(_ pair: (String, String)) { #expect(SpokenGerman.text(pair.0) == pair.1) }
    @Test func neverLeavesDigits() {
        for s in ["Version 3.2.1", "192.168.0.1", "A4", "10:61", "12.345.678.901.234.567", "1.2.3.4.5", "50/50", "100%ig"] {
            #expect(!SpokenGerman.text(s).contains(where: { $0.isNumber }), "\(s) -> \(SpokenGerman.text(s))")
        }
    }
    @Test func cutsIntoPieces() {
        #expect(SpokenGerman.pieces("Er sagt „Hallo“ – und geht") == ["Er sagt Hallo, und geht."])
        #expect(SpokenGerman.pieces("") == [] && SpokenGerman.pieces("...") == [])
        let long = String(repeating: "Das ist ein Teil, der weitergeht, ", count: 30)
        let parts = SpokenGerman.pieces(long)
        #expect(parts.count > 3 && parts.allSatisfy { $0.count <= 242 })
        #expect(parts.joined(separator: " ").filter(\.isLetter) == long.filter(\.isLetter))
        #expect(SpokenGerman.pieces(String(repeating: "a", count: 600)).joined().filter(\.isLetter).count == 600)
    }
    @Test func numbers() {
        #expect(SpokenGerman.words(16) == "sechzehn" && SpokenGerman.words(17) == "siebzehn" && SpokenGerman.words(101) == "einhunderteins")
        #expect(SpokenGerman.words(101_000) == "einhunderteintausend" && SpokenGerman.words(21) == "einundzwanzig" && SpokenGerman.words(2_000_001) == "zwei Millionen eins")
    }
}
