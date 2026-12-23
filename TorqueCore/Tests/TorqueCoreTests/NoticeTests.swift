import XCTest
@testable import TorqueCore

final class NoticeTests: XCTestCase {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }
    func at(_ d: Int, _ h: Int = 12, _ min: Int = 0, month m: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h, minute: min))! }
    func n(_ id: String, _ at: Date, _ r: Notice.Rank = .nag, _ turn: Int = 0) -> Notice { Notice(id: id, at: at, title: "", body: "", rank: r, turn: turn) }
    func pick(_ w: [Notice], perDay: Int = 20, sent: Int = 0, slots: Int = 40, now: Date? = nil) -> [String] {
        NoticeBudget.pick(w, perDay: perDay, sent: sent, slots: slots, now: now ?? at(10, 8), calendar: cal).map(\.id)
    }

    func testDayLimit() {
        let many = (0..<30).map { n("a\($0)", at(10, 9, $0)) }
        XCTAssertEqual(pick(many).count, 20); XCTAssertEqual(pick(many, sent: 15).count, 5); XCTAssertEqual(pick(many, sent: 25).count, 0)
        XCTAssertEqual(pick(many, perDay: 99).count, 20, "über 20 geht nie"); XCTAssertEqual(pick(many, perDay: 0), [])
        XCTAssertEqual(pick(many + [n("morgen", at(11))], sent: 20), ["morgen"], "der nächste Tag zählt neu")
    }
    func testOrderOfImportance() {
        let w = [n("plausch", at(10, 9), .chatter), n("auftrag", at(10, 20), .order), n("termin", at(10, 18), .soon), n("a0", at(10, 10), .nag, 0), n("a1", at(10, 11), .nag, 1), n("b0", at(10, 19), .nag, 0)]
        XCTAssertEqual(pick(w, perDay: 4), ["a0", "termin", "b0", "auftrag"]); XCTAssertEqual(pick(w, perDay: 1), ["auftrag"])
    }
    func testFarOrdersKeepTheirSlot() {
        let near = (0..<60).map { n("n\($0)", at(10 + $0 / 15, 9, $0 % 15)) }
        let got = pick(near + [n("fern", at(28), .order)], slots: 30)
        XCTAssertEqual(got.count, 30); XCTAssertEqual(got.last, "fern"); XCTAssertEqual(got.first, "n0")
    }
    func testPastAndDouble() { XCTAssertEqual(pick([n("alt", at(9)), n("x", at(10)), n("x", at(11))]), ["x"]) }

    func testLedger() {
        var l = NoticeLedger(); let zone = cal.timeZone
        l.replace(planned: [n("a", at(10, 9)), n("b", at(10, 15))])
        l.settle(now: at(10, 12), zone: zone); XCTAssertEqual(l.count(on: at(10), zone: zone), 1)
        l.replace(planned: []); l.settle(now: at(10, 16), zone: zone)
        XCTAssertEqual(l.count(on: at(10), zone: zone), 1, "zurückgezogene zählen nicht")
        l.mark("c", at: at(10, 16), zone: zone); l.mark("c", at: at(10, 17), zone: zone); XCTAssertEqual(l.count(on: at(10), zone: zone), 2)
        XCTAssertTrue(l.knows("a")); l.settle(now: at(20), zone: zone); XCTAssertFalse(l.knows("a"))
    }

    // MARK: Hartnäckig

    func plan(_ level: NagLevel, from: Date, now: Date, days: Int = 1) -> [Date] { NagLogic.plan(Nag(id: "1", title: "Müll", level: level, from: from), now: now, days: days, calendar: cal).map(\.at) }
    func testNagTimes() {
        XCTAssertEqual(plan(.gentle, from: at(9), now: at(10, 8)), [at(10, 10)]); XCTAssertEqual(plan(.gentle, from: at(9), now: at(10, 11), days: 2), [at(11, 10)])
        XCTAssertEqual(plan(.thrice, from: at(9), now: at(10, 12)), [at(10, 14), at(10, 19)])
        XCTAssertEqual(plan(.hourly, from: at(10, 19, 40), now: at(10, 12)), [at(10, 19, 40), at(10, 21)], "20 Uhr läge zu dicht")
        XCTAssertEqual(plan(.hourly, from: at(9), now: at(10, 7)).count, 14)
        XCTAssertEqual(plan(.gentle, from: at(12, 17), now: at(10)), [at(12, 17)], "erst ab der Fälligkeit"); XCTAssertEqual(plan(.hourly, from: at(30), now: at(10)), [])
        XCTAssertTrue(plan(.hourly, from: at(9), now: at(10, 0), days: 3).allSatisfy { (8...21).contains(cal.component(.hour, from: $0)) })
    }
    func testNagCount() {
        let p = NagLogic.plan(Nag(id: "1", title: "Müll", level: .thrice, from: at(9, 8)), now: at(10, 12), days: 2, calendar: cal)
        XCTAssertEqual(p.map(\.count), [4, 5, 6, 7, 8]); XCTAssertEqual(p.map(\.turn), [0, 1, 0, 1, 2])
    }
    func testSnooze() {
        XCTAssertEqual(NagLogic.snooze(.hourly, now: at(10, 12), calendar: cal), at(10, 15)); XCTAssertEqual(NagLogic.snooze(.hourly, now: at(10, 20), calendar: cal), at(11, 8))
        XCTAssertEqual(NagLogic.snooze(.gentle, now: at(10, 12), calendar: cal), at(11, 10)); XCTAssertEqual(NagLogic.snooze(.thrice, now: at(11, 1), calendar: cal), at(11, 8))
        var nag = Nag(id: "1", title: "Müll", level: .hourly, from: at(9)); nag.snoozed = at(10, 15)
        XCTAssertEqual(NagLogic.plan(nag, now: at(10, 12), days: 1, calendar: cal).first?.at, at(10, 15))
    }
    func testGone() {
        var nag = Nag(id: "1", title: "Müll", level: .hourly, from: at(9))
        XCTAssertFalse(NagLogic.isGone(&nag, listed: false, now: at(10, 12))); XCTAssertFalse(NagLogic.isGone(&nag, listed: false, now: at(10, 12, 5)))
        XCTAssertFalse(NagLogic.isGone(&nag, listed: true, now: at(10, 12, 9))); XCTAssertFalse(NagLogic.isGone(&nag, listed: false, now: at(10, 13)))
        XCTAssertTrue(NagLogic.isGone(&nag, listed: false, now: at(10, 13, 11)))
    }
    func testNagText() {
        let polite = (0..<20).map { NagLogic.text("Müll", count: $0, bite: 0) }, hard = NagLogic.text("Müll", count: 12, bite: 10)
        XCTAssertFalse(polite.contains(hard)); XCTAssertTrue(hard.contains("„Müll“")); XCTAssertNotEqual(NagLogic.text("Müll", count: 0, bite: 10), hard)
        XCTAssertEqual(NagLogic.text("Zahnarzt anrufen", count: 12, bite: 10), NagLogic.text("Zahnarzt anrufen", count: 0, bite: 0))
        XCTAssertLessThan(NagLogic.text(String(repeating: "x", count: 300), count: 0, bite: 0).count, 90)
    }

    // MARK: Orte

    func place(_ s: String, _ p: String, _ t: String, leaving: Bool = false, always: Bool = false, line: UInt = #line) {
        XCTAssertEqual(PlacePhrase.parse(s), PlaceWish(place: p, task: t, leaving: leaving, always: always), s, line: line)
    }
    func testPlaces() {
        place("erinner mich beim Edeka an Milch", "Edeka", "Milch"); place("Erinnere mich bei der Post an das Paket", "Post", "Paket")
        place("erinner mich im Baumarkt daran, Schrauben zu kaufen", "Baumarkt", "Schrauben zu kaufen"); place("Erinner mich an Milch beim Edeka", "Edeka", "Milch")
        place("beim Edeka erinner mich an Milch und Brot", "Edeka", "Milch und Brot"); place("erinner mich zuhause an die Wäsche", "Zuhause", "Wäsche")
        place("Wenn ich zu Hause ankomme, erinner mich an die Wäsche", "Zuhause", "Wäsche"); place("erinner mich, wenn ich beim Edeka bin, an Milch", "Edeka", "Milch")
        place("wenn ich die Arbeit verlasse, erinner mich an den Schirm", "Arbeit", "Schirm", leaving: true)
        place("erinner mich jedes Mal am Hauptbahnhof an die Fahrkarte", "Hauptbahnhof", "Fahrkarte", always: true)
        place("erinner mich an den Schlüssel, wenn ich die Arbeit verlasse", "Arbeit", "Schlüssel", leaving: true)
        place("erinner mich an Milch, sobald ich beim Edeka bin", "Edeka", "Milch")
    }
    func testNoPlaces() {
        for s in ["erinner mich am Freitag an Milch", "erinner mich in zwei Stunden an den Kuchen", "erinner mich am Abend an die Tabletten", "erinner mich im Januar an die Steuer", "erinner mich an Milch",
                  "erinner mich am 24.12. an die Geschenke", "erinner mich in einer halben Stunde an die Pizza", "Was gibt es beim Edeka?", "Ich war beim Edeka", "erinner mich am Freitag um 9 an Milch", "erinner mich am nächsten Montag an Milch"] {
            XCTAssertNil(PlacePhrase.parse(s), s)
        }
    }
}
