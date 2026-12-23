import XCTest
@testable import TorqueCore

final class PlannerTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c
    }()
    func d(_ s: String) -> Date {   // "2026-12-23 09:00"
        let p = s.split { "- :".contains($0) }.map { Int($0)! }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: p[3], minute: p[4]))!
    }
    func place(_ x: [DraftItem], _ busy: [Busy] = [], now: String = "2026-12-23 09:02") -> [PlacedItem] {
        Planner.place(x, busy: busy, now: d(now), calendar: cal)
    }
    func ev(_ t: String, date: String? = nil, time: String? = nil, min: Int? = nil, part: DraftItem.PartOfDay = .any, kind: DraftItem.Kind = .event) -> DraftItem {
        DraftItem(title: t, kind: kind, date: date, time: time, minutes: min, part: part)
    }
    func busy(_ t: String, _ a: String, _ b: String) -> Busy { Busy(title: t, start: d(a), end: d(b)) }

    func testEmpty() { XCTAssertEqual(place([]).count, 0) }

    func testFixedStaysAndReportsConflict() {
        let r = place([ev("Arzt", date: "2026-12-24", time: "10:30")], [busy("Team", "2026-12-24 10:00", "2026-12-24 11:00")])[0]
        XCTAssertEqual(r.start, d("2026-12-24 10:30")); XCTAssertEqual(r.end, d("2026-12-24 11:30"))
        XCTAssertTrue(r.fixed); XCTAssertEqual(r.conflict, "Team")
    }
    func testTouchingIsNoConflict() {
        XCTAssertNil(place([ev("A", date: "2026-12-24", time: "11:00")], [busy("T", "2026-12-24 10:00", "2026-12-24 11:00")])[0].conflict)
    }
    func testTwoFixedConflictWithEachOther() {
        let r = place([ev("A", time: "10:00"), ev("B", time: "10:30")])
        XCTAssertEqual(r.map(\.conflict), ["B", "A"])
    }
    func testPastTimeWithoutDateMovesToTomorrow() {
        XCTAssertEqual(place([ev("A", time: "08:00")])[0].start, d("2026-12-24 08:00"))
        XCTAssertEqual(place([ev("A", time: "09:07")])[0].start, d("2026-12-23 09:07"))
        XCTAssertEqual(place([ev("A", time: "24:00")])[0].start, d("2026-12-24 00:00"))
    }
    func testNamedDateWithPastTimeStays() {
        XCTAssertEqual(place([ev("A", date: "2026-12-23", time: "08:00")])[0].start, d("2026-12-23 08:00"))
    }
    func testDefaultsAndAlignment() {
        let r = place([ev("E"), ev("R", kind: .reminder)])
        XCTAssertEqual(r[0].start, d("2026-12-23 09:05")); XCTAssertEqual(r[0].end, d("2026-12-23 10:05"))
        XCTAssertEqual(r[1].start, d("2026-12-23 10:20")); XCTAssertEqual(r[1].end, d("2026-12-23 10:35"))
        XCTAssertFalse(r[0].fixed)
    }
    func testBadMinutesUseDefault() {
        XCTAssertEqual(place([ev("E", min: -5)])[0].end.timeIntervalSince(place([ev("E", min: 0)])[0].start), 3600)
    }
    func testBufferAroundBusy() {
        // Die Lücke 10:00 bis 11:00 ist mit Puffer zu klein.
        let r = place([ev("E", date: "2026-12-23")], [busy("a", "2026-12-23 09:00", "2026-12-23 10:00"), busy("b", "2026-12-23 11:00", "2026-12-23 12:00")])[0]
        XCTAssertEqual(r.start, d("2026-12-23 12:15")); XCTAssertNil(r.conflict)
        let exact = place([ev("E")], [busy("a", "2026-12-23 09:00", "2026-12-23 10:00"), busy("b", "2026-12-23 11:30", "2026-12-23 12:00")])[0]
        XCTAssertEqual(exact.start, d("2026-12-23 10:15"))
    }
    func testParts() {
        let day = "2026-12-28"
        for (part, hour) in [(DraftItem.PartOfDay.morning, "07:00"), (.noon, "11:00"), (.afternoon, "13:00"), (.evening, "18:00"), (.any, "07:00")] {
            XCTAssertEqual(place([ev("E", date: day, part: part)])[0].start, d("\(day) \(hour)"))
        }
    }
    func testPartFullMovesUndatedToNextDay() {
        let b = [busy("Kino", "2026-12-23 18:00", "2026-12-23 22:00")]
        XCTAssertEqual(place([ev("E", part: .evening)], b)[0].start, d("2026-12-24 18:00"))
        let r = place([ev("E", date: "2026-12-23", part: .evening)], b)[0]
        XCTAssertEqual(r.conflict, "Kino"); XCTAssertEqual(cal.startOfDay(for: r.start), d("2026-12-23 00:00"))
    }
    func testUndatedPartAlreadyOver() {
        XCTAssertEqual(place([ev("E", part: .morning)], now: "2026-12-23 15:00")[0].start, d("2026-12-24 07:00"))
    }
    func testNamedTodayWithPartOverUsesRestOfDay() {
        let r = place([ev("E", date: "2026-12-23", part: .morning)], now: "2026-12-23 15:00")[0]
        XCTAssertEqual(r.start, d("2026-12-23 15:00")); XCTAssertNil(r.conflict)
    }
    func testLongItemMayLeavePartOfDay() {
        let r = place([ev("E", date: "2026-12-24", min: 360, part: .morning)])[0]
        XCTAssertEqual(r.start, d("2026-12-24 07:00")); XCTAssertNil(r.conflict)
    }
    func testLateEvening() {
        XCTAssertEqual(place([ev("E")], now: "2026-12-23 21:30")[0].start, d("2026-12-24 07:00"))
        let named = place([ev("E", date: "2026-12-23")], now: "2026-12-23 21:30")[0]
        XCTAssertEqual(named.start, d("2026-12-23 21:30")); XCTAssertEqual(named.conflict, "Tagesende")
    }
    func testPastDateIsNeverInThePast() {
        let r = place([ev("E", date: "2026-12-01")])[0]
        XCTAssertGreaterThanOrEqual(r.start, d("2026-12-23 09:02")); XCTAssertEqual(r.conflict, "Vergangenes Datum")
    }
    func testTooLongTerminates() { XCTAssertNotNil(place([ev("E", min: 1440)])[0].conflict) }

    func testDatedGoesBeforeUndated() {
        let r = place([ev("frei", min: 700), ev("heute", date: "2026-12-23", min: 700)])
        XCTAssertEqual(r.map(\.title), ["heute", "frei"]); XCTAssertEqual(r.compactMap(\.conflict), [])
    }
    func testFixedDraftBlocksFlexible() {
        let r = place([ev("flex", date: "2026-12-24"), ev("fix", date: "2026-12-24", time: "07:30")])
        XCTAssertEqual(r.map(\.title), ["fix", "flex"]); XCTAssertEqual(r[1].start, d("2026-12-24 08:45"))
    }
    func testManyItemsInvariant() {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<60 {
            let b = (0..<8).map { _ -> Busy in
                let s = d("2026-12-23 00:00").addingTimeInterval(Double(Int.random(in: 0..<4000, using: &g)) * 60)
                return Busy(title: "b", start: s, end: s.addingTimeInterval(Double(Int.random(in: 10..<200, using: &g)) * 60))
            }
            let parts: [DraftItem.PartOfDay] = [.any, .morning, .noon, .afternoon, .evening]
            let items = (0..<14).map { i in ev("\(i)", min: Int.random(in: 5..<200, using: &g), part: parts[i % 5]) }
            let r = place(items, b)
            XCTAssertEqual(r.count, 14); XCTAssertEqual(r.map(\.start), r.map(\.start).sorted())
            for (i, x) in r.enumerated() {
                XCTAssertNil(x.conflict); XCTAssertGreaterThanOrEqual(x.start, d("2026-12-23 09:02"))
                XCTAssertEqual(cal.component(.minute, from: x.start) % 5, 0)
                for y in r[(i + 1)...] { XCTAssertGreaterThanOrEqual(y.start, x.end.addingTimeInterval(900)) }
                for y in b { XCTAssertTrue(y.end.addingTimeInterval(900) <= x.start || y.start >= x.end.addingTimeInterval(900)) }
            }
        }
    }
    func testDaylightSaving() {
        // 28.03.2027: 02:00 springt auf 03:00
        XCTAssertEqual(place([ev("E", date: "2027-03-28", time: "02:30")])[0].start, d("2027-03-28 03:00"))
        XCTAssertEqual(place([ev("E", date: "2027-03-28", part: .morning)])[0].start, d("2027-03-28 07:00"))
        XCTAssertEqual(place([ev("E", time: "08:00")], now: "2027-03-27 09:00")[0].start, d("2027-03-28 08:00"))
        XCTAssertEqual(place([ev("E", part: .evening)], now: "2026-10-24 21:59")[0].start, d("2026-10-25 18:00"))
    }
    func testOtherCalendarAndInvalidDate() {
        var b = Calendar(identifier: .buddhist); b.timeZone = cal.timeZone
        let r = Planner.place([ev("E", date: "2026-12-24", time: "10:00")], busy: [], now: d("2026-12-23 09:00"), calendar: b)
        XCTAssertEqual(r[0].start, d("2026-12-24 10:00"))
        XCTAssertEqual(place([ev("E", date: "2026-02-31", time: "10:00")])[0].start, d("2026-12-23 10:00"))
    }
    func testCustomDayBounds() {
        let r = Planner.place([ev("E", part: .morning)], busy: [], now: d("2026-12-23 05:00"), calendar: cal, dayStart: 9, dayEnd: 17)
        XCTAssertEqual(r[0].start, d("2026-12-23 09:00"))
    }
}
