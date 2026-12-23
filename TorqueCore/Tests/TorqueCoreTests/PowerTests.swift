import XCTest
@testable import TorqueCore

final class PowerTests: XCTestCase {
    func testBatteryRule() {
        XCTAssertTrue(PowerRules.saves(battery: 0.39, onPower: false))
        XCTAssertFalse(PowerRules.saves(battery: 0.39, onPower: true))
        XCTAssertFalse(PowerRules.saves(battery: 0.4, onPower: false))
        XCTAssertFalse(PowerRules.saves(battery: nil, onPower: false)); XCTAssertFalse(PowerRules.saves(battery: -1, onPower: false))
    }
    func testAsksOnceUntilCool() {
        var h = HeatLogic()
        XCTAssertEqual(h.check(level: 2, running: false, canSlow: true, hasSmaller: true), .nothing)
        XCTAssertEqual(h.check(level: 2, running: true, canSlow: true, hasSmaller: true), .ask([.goOn, .slower, .smaller, .stop]))
        XCTAssertEqual(h.check(level: 2, running: true, canSlow: true, hasSmaller: true), .nothing)
        h.answer(.goOn)
        XCTAssertEqual(h.check(level: 2, running: true, canSlow: true, hasSmaller: true), .nothing)
        XCTAssertEqual(h.check(level: 1, running: true, canSlow: true, hasSmaller: true), .nothing)
        XCTAssertEqual(h.check(level: 2, running: true, canSlow: false, hasSmaller: false), .ask([.goOn, .stop]))
        XCTAssertEqual(h.check(level: 1, running: true, canSlow: false, hasSmaller: false), .close)
    }
    func testSlowLastsUntilNormal() {
        var h = HeatLogic(); _ = h.check(level: 2, running: true, canSlow: true, hasSmaller: true); h.answer(.slower)
        _ = h.check(level: 1, running: true, canSlow: true, hasSmaller: true); XCTAssertTrue(h.slowed)
        _ = h.check(level: 0, running: true, canSlow: true, hasSmaller: true); XCTAssertFalse(h.slowed)
    }
    func testCriticalAlwaysHalts() {
        var h = HeatLogic(); _ = h.check(level: 2, running: true, canSlow: true, hasSmaller: true); h.answer(.goOn)
        XCTAssertEqual(h.check(level: 3, running: true, canSlow: true, hasSmaller: true), .halt); XCTAssertFalse(h.isOpen)
    }
    func testGaps() {
        XCTAssertEqual(PowerRules.gap(thermal: 0, gear: .fast, slowed: false), 0); XCTAssertNil(PowerRules.gap(thermal: 2, gear: .fast, slowed: false))
        XCTAssertGreaterThan(PowerRules.rest(gear: .cool, slowed: false), 0); XCTAssertEqual(PowerRules.rest(gear: .thorough, slowed: false), 0)
    }

    private func stats(_ read: Int, _ rs: Double, _ written: Int, _ ws: Double) -> RunStats { RunStats(read: read, readSeconds: rs, written: written, writeSeconds: ws, guessed: false) }

    func testEstimateNeedsTwoRuns() {
        var b = SpeedBook()
        b.add(stats(1000, 1, 100, 2), for: "m"); XCTAssertNil(b.estimate("m", reading: 1000, limit: 600, loading: false))
        b.add(stats(1000, 1, 100, 2), for: "m"); XCTAssertEqual(b.estimate("m", reading: 2000, limit: 600, loading: false) ?? 0, 4, accuracy: 0.01)
        XCTAssertNil(b.estimate("m", reading: 2000, limit: 600, loading: true))
        b.loaded("m", seconds: 5); XCTAssertEqual(b.estimate("m", reading: 2000, limit: 50, loading: true) ?? 0, 8, accuracy: 0.01)
    }
    func testShortRunsDoNotCount() {
        var b = SpeedBook(); b.add(stats(20, 1, 3, 1), for: "m"); XCTAssertEqual(b["m"]?.reads, 0); XCTAssertEqual(b["m"]?.writes, 0)
    }
    func testMeasuringReplaces() {
        var b = SpeedBook(); b.add(stats(1000, 10, 100, 10), for: "m"); b.measured(stats(500, 1, 100, 2), for: "m", at: Date())
        XCTAssertEqual(b["m"]?.read, 500); XCTAssertEqual(b["m"]?.isReliable, true); XCTAssertEqual(b["m"]?.typical ?? 0, 6, accuracy: 0.01)
    }
    func testSplit() { XCTAssertEqual(SpeedBook.split(total: 100, readCharacters: 300, writtenCharacters: 100).written, 25) }
    func testRemaining() {
        XCTAssertNil(Remaining.text(0.4)); XCTAssertEqual(Remaining.text(11.2), "noch etwa 12 s"); XCTAssertEqual(Remaining.text(41), "noch etwa 45 s"); XCTAssertEqual(Remaining.text(130), "noch etwa 3 Minuten")
        XCTAssertEqual(Remaining.text(19.5), "noch etwa 20 s")
    }
    func testAdvice() {
        func c(_ id: String, _ q: Double, _ read: Double, _ write: Double) -> ModelAdvice.Candidate { var s = Speed(); s.read = read; s.write = write; return .init(id: id, quality: q, speed: s) }
        XCTAssertEqual(ModelAdvice.best([c("klein", 1, 2000, 80), c("mittel", 2.9, 900, 48), c("groß", 4.4, 100, 8)]), "mittel")
        XCTAssertEqual(ModelAdvice.best([c("a", 1, 50, 5), c("b", 3, 20, 2)]), "a")
        XCTAssertNil(ModelAdvice.best([c("a", 1, 0, 0)]))
    }
}
