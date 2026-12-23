import XCTest
@testable import TorqueCore

final class HabitTests: XCTestCase {
    let zone = TimeZone(identifier: "Europe/Berlin")!
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = zone; return c }
    func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))! }
    func streak(_ done: Set<String>, _ days: Set<Int>, _ now: Date) -> Int { HabitLogic.streak(done: done, plans: [HabitPlan(from: "2026-01-01", weekdays: days)], now: now, zone: zone) }
    let all = Set(1...7)

    func testTodayOpenBreaksNothing() {
        let done: Set = ["2026-12-21", "2026-12-22"]
        XCTAssertEqual(streak(done, all, at(2026, 12, 23)), 2); XCTAssertEqual(streak(done.union(["2026-12-23"]), all, at(2026, 12, 23)), 3)
        XCTAssertEqual(streak(done, all, at(2026, 12, 24)), 0); XCTAssertEqual(streak([], all, at(2026, 12, 24)), 0); XCTAssertEqual(streak(done, [], at(2026, 12, 23)), 0)
    }
    func testOnlyPlannedDays() {
        // Montag, Mittwoch, Freitag. Dienstag zählt nicht, Lücken am Wochenende stören nicht.
        let done: Set = ["2026-12-16", "2026-12-18", "2026-12-21", "2026-12-22"]
        XCTAssertEqual(streak(done, [1, 3, 5], at(2026, 12, 23)), 3); XCTAssertEqual(streak(done, [1, 3, 5], at(2026, 12, 24)), 0)
    }
    func testClockChange() {
        XCTAssertEqual(streak(["2026-03-27", "2026-03-28", "2026-03-29", "2026-03-30"], all, at(2026, 3, 30, 0, 5)), 4)
        XCTAssertEqual(streak(["2026-10-24", "2026-10-25", "2026-10-26"], all, at(2026, 10, 26, 23, 55)), 3)
        let cairo = TimeZone(identifier: "America/Santiago")!
        XCTAssertEqual(HabitLogic.streak(done: ["2026-09-05", "2026-09-06", "2026-09-07"], plans: [HabitPlan(from: "2026-01-01", weekdays: all)], now: at(2026, 9, 7, 18), zone: cairo), 3)
    }
    func testWeekdays() {
        XCTAssertEqual(HabitLogic.weekday(at(2026, 12, 21, 0, 1), zone: zone), 1); XCTAssertEqual(HabitLogic.weekday(at(2026, 12, 27, 23, 59), zone: zone), 7)
        XCTAssertEqual(HabitLogic.key(at(2026, 1, 2, 0, 1), zone: zone), "2026-01-02")
    }
    func testChangingWeekdaysKeepsStreak() {
        let old = [HabitPlan(from: "2026-01-01", weekdays: [1, 3])], new = HabitLogic.changing(old, to: [2, 4], on: at(2026, 12, 17), zone: zone)
        let done: Set = ["2026-12-14", "2026-12-16", "2026-12-17", "2026-12-22"]
        XCTAssertEqual(HabitLogic.streak(done: done, plans: new, now: at(2026, 12, 23), zone: zone), 4)
        XCTAssertEqual(HabitLogic.changing(new, to: [2, 4], on: at(2026, 12, 20), zone: zone), new)
        XCTAssertEqual(HabitLogic.changing(new, to: [5], on: at(2026, 12, 17), zone: zone).count, 2)
    }
    func testStreakWarnings() {
        let plan = [HabitPlan(from: "2026-01-01", weekdays: all)], now = at(2026, 12, 23)
        let n = NudgePlanner.streaks([("Laufen", ["2026-12-22"], plan), ("Lesen", ["2026-12-22", "2026-12-23"], plan), ("Neu", [], plan)], minutes: 1170, now: now, calendar: cal)
        XCTAssertEqual(n.map(\.subject), ["Laufen", "Lesen"]); XCTAssertEqual(n.map(\.at), [at(2026, 12, 23, 19, 30), at(2026, 12, 24, 19, 30)])
        XCTAssertTrue(NudgePlanner.streaks([("Laufen", ["2026-12-22"], [HabitPlan(from: "2026-01-01", weekdays: [2])])], minutes: 1170, now: now, calendar: cal).isEmpty)
    }
    func testPostponedThreeTimes() {
        var log = PostponeLog(); let now = at(2026, 12, 1)
        XCTAssertNil(log.note(id: "a", due: at(2026, 12, 2), now: now, calendar: cal)); XCTAssertNil(log.note(id: "a", due: at(2026, 12, 3), now: now, calendar: cal))
        XCTAssertNil(log.note(id: "a", due: at(2026, 12, 1), now: now, calendar: cal)); XCTAssertNil(log.note(id: "a", due: at(2026, 12, 4), now: now, calendar: cal))
        let fire = log.note(id: "a", due: at(2026, 12, 5), now: now, calendar: cal); XCTAssertEqual(fire, at(2026, 12, 1, 17))
        XCTAssertEqual(log.note(id: "a", due: at(2026, 12, 5), now: at(2026, 12, 1, 16), calendar: cal), fire)
        XCTAssertNil(log.note(id: "a", due: at(2026, 12, 5), now: at(2026, 12, 1, 18), calendar: cal))
        log.tidy(now: at(2027, 6, 1)); XCTAssertEqual(log, PostponeLog())
    }
    func testNudgeLimit() {
        let now = at(2026, 12, 23, 8), events = (0..<40).map { (id: "\($0)", title: "T\($0)", start: now.addingTimeInterval(Double($0) * 3600)) }
        let p = NudgePlanner.plan(events: events, postponed: [("x", "Steuer", at(2026, 12, 23, 17))], eveningMinutes: 1230, now: now, calendar: cal)
        XCTAssertEqual(p.count, 18); XCTAssertEqual(p.filter { $0.kind == .evening }.count, 3); XCTAssertEqual(p.filter { $0.kind == .postponed }.count, 1)
        XCTAssertEqual(p[0].subject, "T1"); XCTAssertEqual(p[0].at, now.addingTimeInterval(3000)); XCTAssertEqual(p, p.sorted { $0.at < $1.at })
        XCTAssertTrue(NudgePlanner.plan(events: [], postponed: [], eveningMinutes: nil, now: now, calendar: cal).isEmpty)
    }
    func testTodoistDates() {
        XCTAssertEqual(TodoistDue.parse("2027-01-15", zone: zone)?.date, at(2027, 1, 15, 0)); XCTAssertEqual(TodoistDue.parse("2027-01-15", zone: zone)?.hasTime, false)
        XCTAssertEqual(TodoistDue.parse("2027-01-15T10:30:00", zone: zone)?.date, at(2027, 1, 15, 10, 30)); XCTAssertEqual(TodoistDue.parse("2027-07-15T10:30:00.000000Z", zone: zone)?.date, at(2027, 7, 15, 12, 30))
        XCTAssertNil(TodoistDue.parse("morgen")); XCTAssertNil(TodoistDue.parse("2027-02-31"))
    }
    func testBirthdays() {
        func next(_ d: Int, _ m: Int, _ y: Int?) -> (date: Date, turns: Int?)? { BirthdayLogic.next(day: d, month: m, year: y, now: at(2026, 12, 23, 18), zone: zone) }
        XCTAssertEqual(next(23, 12, 2000)?.date, at(2026, 12, 23, 0)); XCTAssertEqual(next(23, 12, 2000)?.turns, 26)
        XCTAssertEqual(next(1, 1, 2000)?.turns, 27); XCTAssertNil(next(1, 1, nil)?.turns); XCTAssertNil(next(1, 1, 1604)?.turns); XCTAssertNil(next(31, 4, nil))
        XCTAssertEqual(next(29, 2, 2004)?.date, at(2027, 3, 1, 0))
    }
    func testSleepUnion() {
        XCTAssertEqual(SleepLogic.hours([(at(2026, 1, 1, 0), at(2026, 1, 1, 4)), (at(2026, 1, 1, 2), at(2026, 1, 1, 3)), (at(2026, 1, 1, 3), at(2026, 1, 1, 6)), (at(2026, 1, 1, 7), at(2026, 1, 1, 8))]), 7)
        XCTAssertNil(SleepLogic.hours([]))
    }
}
