import XCTest
@testable import TorqueCore

final class DocumentTests: XCTestCase {
    let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }()
    func day(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d))! }
    func find(_ t: String) -> [TextFinding] { DocumentRules.findings(in: t, calendar: cal) }

    func testPaymentWithDateAndAmount() {
        let f = find("Sehr geehrte Damen und Herren,\n\nbitte überweisen Sie den Betrag von 1.234,56 € bis zum\n15.01.2027 auf unser Konto. Vielen Dank.")
        XCTAssertEqual(f, [TextFinding(title: "Zahlung fällig", date: day(2027, 1, 15), amount: "1.234,56 €", quote: "bitte überweisen Sie den Betrag von 1.234,56 € bis zum 15.01.2027 auf unser Konto.")])
    }
    func testDateForms() {
        for t in ["Zahlbar bis 15.1.27", "Fällig am: Freitag, den 15. Januar 2027", "Fälligkeit 15.01.2027", "zahlbar bis spätestens 15. Jan. 2027", "Zahlungsziel: 2027-01-15", "zahlbar\nbis\n15.01.2027"] {
            XCTAssertEqual(find(t).map(\.date), [day(2027, 1, 15)], t); XCTAssertEqual(find(t).first?.title, "Zahlung fällig", t)
        }
        XCTAssertEqual(find("Antwort bis zum 3. März 2027 erbeten.").map(\.date), [day(2027, 3, 3)])
    }
    func testNeverGuesses() {
        let noYear = find("Bitte melden Sie sich bis zum 15.01. bei uns.")
        XCTAssertEqual(noYear.count, 1); XCTAssertNil(noYear[0].date); XCTAssertEqual(noYear[0].title, "Frist, Jahr fehlt im Text")
        XCTAssertNil(find("Gültig bis 31.12.98")[0].date)
        XCTAssertEqual(find("Zahlbar bis 31.02.2027"), []); XCTAssertEqual(find("Zahlbar bis 45.13.2027"), [])
        XCTAssertEqual(find("Rechnungsdatum: 02.01.2027\nKundennummer 4711"), [])
        XCTAssertEqual(find("Zeitraum vom 01.01.2027 bis 31.01.2027"), []); XCTAssertEqual(find("vom 1. bis 15.01.2027 geschlossen"), [])
    }
    func testRelativeDeadlines() {
        XCTAssertEqual(find("Zahlbar innerhalb von 14 Tagen nach Rechnungserhalt.").map(\.title), ["Zahlung fällig: 14 Tage nach Rechnungserhalt"])
        XCTAssertEqual(find("Gegen diesen Bescheid kann innerhalb eines Monats nach Bekanntgabe Widerspruch erhoben werden.").map(\.title), ["Widerspruch: 1 Monat nach Bekanntgabe"])
        XCTAssertEqual(find("Der Vertrag ist mit einer Frist von drei Monaten kündbar.").map(\.title), ["Kündigung: 3 Monate"])
        XCTAssertEqual(find("Zahlungsziel: 30 Tage").map(\.title), ["Zahlung fällig: 30 Tage"])
        XCTAssertTrue(find("Bitte binnen zwei Wochen antworten.").allSatisfy { $0.date == nil && !$0.quote.isEmpty })
        XCTAssertEqual(find("Wir hatten 14 Tage Urlaub."), [])
    }
    func testAmounts() {
        let f = find("Nettobetrag 100,00 €\nMwSt 19,00 €\nGesamtbetrag 119,00 EUR\nMahngebühr: € 5,00\nKaution 50,– €")
        XCTAssertEqual(f.map(\.title), ["Nettobetrag", "MwSt", "Gesamtbetrag", "Mahngebühr", "Kaution"])
        XCTAssertEqual(f.map(\.amount), ["100,00 €", "19,00 €", "119,00 €", "5,00 €", "50,– €"])
        XCTAssertEqual(find("Preis 1,234.56 €"), []); XCTAssertEqual(find("Raum 12, 3 Personen"), [])
        XCTAssertEqual(find("Guthaben 1234,50€")[0].amount, "1234,50 €")
    }
    func testQuoteIsAlwaysFromText() {
        let long = String(repeating: "und noch etwas mehr Text ohne Ende ", count: 40) + "zahlbar bis zum 15.01.2027 " + String(repeating: "weiter geht es hier ", count: 40)
        let f = find(long); XCTAssertEqual(f.count, 1); XCTAssertTrue(f[0].quote.contains("15.01.2027")); XCTAssertLessThan(f[0].quote.count, 260)
        XCTAssertTrue(long.contains(f[0].quote.trimmingCharacters(in: CharacterSet(charactersIn: "… "))))
    }
    func testSnippets() {
        XCTAssertEqual(TextSearch.snippet(for: "MUNCHEN", in: "Zug nach München"), "Zug nach München")
        XCTAssertNotNil(TextSearch.snippet(for: "Muenchen", in: "Zug nach München")); XCTAssertNotNil(TextSearch.snippet(for: "strasse", in: "Lange Straße"))
        XCTAssertNotNil(TextSearch.snippet(for: "straße", in: "lange STRASSE")); XCTAssertNotNil(TextSearch.snippet(for: "zug munchen", in: "München, dann der Zug"))
        XCTAssertNil(TextSearch.snippet(for: "zug berlin", in: "Zug nach München")); XCTAssertNil(TextSearch.snippet(for: "  ", in: "a")); XCTAssertNil(TextSearch.snippet(for: "a", in: ""))
        let s = TextSearch.snippet(for: "nadel", in: String(repeating: "Heu ", count: 200) + "Nadel " + String(repeating: "Heu ", count: 200))!
        XCTAssertTrue(s.hasPrefix("… Heu") && s.hasSuffix("Heu …") && s.contains("Nadel")); XCTAssertLessThan(s.count, 130)
    }
    func testPassages() {
        var i = PassageIndex(); let a = UUID(), b = UUID()
        i.add(a, title: "Mietvertrag", text: "Die Heizkosten werden jährlich abgerechnet. " + String(repeating: "Allgemeiner Satz über Räume. ", count: 60) + "Die Kündigungsfrist beträgt drei Monate.")
        i.add(b, title: "Handyvertrag", text: "Der Tarif kostet zehn Euro. Eine Drosselung gibt es ab fünf Gigabyte.")
        XCTAssertTrue(i.search("Wie lange ist die Kündigungsfrist?", limit: 3)[0].text.contains("drei Monate"))
        XCTAssertTrue(i.search("kosten heizung", limit: 1)[0].text.contains("Heizkosten")); XCTAssertEqual(i.search("Drosselung", limit: 5).map(\.id), [b])
        XCTAssertEqual(i.search("Drosselung", in: a, limit: 5), []); XCTAssertEqual(i.search("der die das", limit: 5), [])
        i.remove(b); XCTAssertFalse(i.contains(b)); XCTAssertEqual(i.search("Drosselung", limit: 5), [])
        XCTAssertTrue(PassageIndex.split(String(repeating: "x", count: 5000)).allSatisfy { $0.count <= 1000 })
    }
}
