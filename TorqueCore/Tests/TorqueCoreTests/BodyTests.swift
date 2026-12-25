import Foundation
import Testing
@testable import TorqueCore

private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }()
private func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }

@Suite struct PulseTests {
    @Test func packets() {
        #expect(PulsePacket(Data([0x00, 72]))?.bpm == 72)
        #expect(PulsePacket(Data([0x01, 0x2C, 0x00]))?.bpm == 44)
        #expect(PulsePacket(Data([0x06, 90]))?.worn == true && PulsePacket(Data([0x04, 90]))?.worn == false && PulsePacket(Data([0x00, 90]))?.worn == nil)
        #expect(PulsePacket(Data([0x16, 61, 0x10, 0x03]))?.bpm == 61)
        #expect(PulsePacket(Data()) == nil && PulsePacket(Data([1, 60])) == nil && PulsePacket(Data([1, 0xFF, 0xFF])) == nil && PulsePacket(Data([0, 0]))?.bpm == 0)
        #expect(PulsePacket(Data([9, 9, 0x00, 72]).dropFirst(2))?.bpm == 72)
    }
    @Test func zones() {
        #expect(PulseZone.of(90, max: 200) == .rest && PulseZone.of(100, max: 200) == .easy && PulseZone.of(139, max: 200) == .steady && PulseZone.of(180, max: 200) == .peak && PulseZone.of(230, max: 200) == .peak)
        for top in 150...215 { for z in PulseZone.allCases { let r = z.range(max: top); #expect(PulseZone.of(r.lowerBound, max: top) == z && PulseZone.of(r.upperBound, max: top) == z) } }
        #expect(PulseZone.estimatedMax(age: 20) == 194)
    }
    /// Spielt Sekunden ab und sammelt, was Slimely sagt.
    private func run(_ plan: [(Int, Int)], target: PulseZone?) -> (Coach, [(Int, CoachCue)]) {
        var c = Coach(start: at(1, 10), max: 200, target: target), out: [(Int, CoachCue)] = [], t = 0
        for (bpm, length) in plan { for _ in 0..<length { if let cue = c.add(bpm, at: at(1, 10).addingTimeInterval(Double(t))) { out.append((t, cue)) }; t += 1 } }
        return (c, out)
    }
    @Test func announcesZonesOnceAndNotForSpikes() {
        let (_, cues) = run([(95, 30), (130, 60), (150, 5), (130, 60), (150, 60)], target: nil)
        #expect(cues.map(\.1) == [.zone(.steady), .zone(.brisk)])
    }
    @Test func pushesAndEases() {
        let (_, low) = run([(125, 600)], target: .brisk)
        #expect(low.dropFirst().allSatisfy { $0.1 == .push(.brisk) } && (3...6).contains(low.count))
        for (a, b) in zip(low, low.dropFirst()) { #expect(b.0 - a.0 >= 90) }
        let (_, high) = run([(170, 400)], target: .steady)
        #expect(high.contains { $0.1 == .ease(.steady) } && !high.contains { if case .push = $0.1 { true } else { false } })
        #expect(run([(150, 600)], target: .brisk).1.count == 1)
    }
    @Test func warnsAboveMaximumAndNeverPushesThere() {
        let (_, cues) = run([(205, 200)], target: .peak)
        #expect(cues.filter { $0.1 == .tooHigh }.count == 4 && !cues.contains { if case .push = $0.1 { true } else { false } })
    }
    @Test func lostSignalOnceAndGapsDoNotCount() {
        var c = Coach(start: at(1, 10), max: 200, target: nil)
        _ = c.add(120, at: at(1, 10)); _ = c.add(120, at: at(1, 10).addingTimeInterval(5))
        #expect(c.silence(at: at(1, 10).addingTimeInterval(10)) == nil && c.silence(at: at(1, 10).addingTimeInterval(30)) == .lost && c.silence(at: at(1, 10).addingTimeInterval(60)) == nil)
        _ = c.add(140, at: at(1, 10, 5))
        let t = c.finish(sport: "Laufen", at: at(1, 10, 6))
        #expect(t.seconds.reduce(0, +) == 5 && t.average == 120 && t.top == 140 && t.minutes == 6)
    }
    @Test func summary() {
        let (c, _) = run([(130, 600), (150, 600)], target: .brisk)
        let t = c.finish(sport: "Laufen", at: at(1, 10, 20))
        #expect(t.curve.count == 120 && t.curve.first == 130 && t.curve.last == 150 && abs(t.average - 140) <= 1 && abs((t.hit ?? 0) - 0.5) < 0.01)
        #expect(Coach(start: at(1, 10), max: 190, target: nil).finish(sport: "x", at: at(1, 10)).average == 0)
    }
}

@Suite struct BodyTests {
    private func night(_ day: Int, _ hours: Double, wake: Int = 7) -> Night { Night(parts: [SleepPart(start: at(day, wake).addingTimeInterval(-hours * 3600), end: at(day, wake), stage: .light)]) }
    private func days(resting: Double, hrv: Double?, sleep: Double) -> [BodyDay] {
        var out = (1...10).map { i in var d = BodyDay(day: String(format: "2026-12-%02d", i)); d.resting = 55; d.hrv = 50; d.night = night(i, 7.8); return d }
        var t = BodyDay(day: "2026-12-11"); t.resting = resting; t.hrv = hrv; t.night = night(11, sleep); out.append(t)
        return out
    }
    @Test func nightPrefersStagesAndIgnoresNaps() {
        let phone = [SleepPart(start: at(2, 22), end: at(3, 8), stage: .light, vague: true)]
        let band = [SleepPart(start: at(2, 23), end: at(3, 2), stage: .deep), SleepPart(start: at(3, 2), end: at(3, 3), stage: .awake), SleepPart(start: at(3, 3), end: at(3, 6), stage: .rem), SleepPart(start: at(3, 14), end: at(3, 15), stage: .light)]
        let n = Night.best(["iPhone": phone, "Google Health": band])
        #expect(n?.asleep == 6 && n?.hours(.awake) == 1 && n?.end == at(3, 6))
        #expect(Night.best([:]) == nil && Night.best(["a": []]) == nil && Night.best(["a": [SleepPart(start: at(1, 1), end: at(1, 2), stage: .awake)]]) == nil)
    }
    @Test func recovery() {
        #expect(Recovery.judge(days(resting: 56, hrv: 49, sleep: 8), today: "2026-12-11", target: 8)?.level == .good)
        let r = Recovery.judge(days(resting: 62, hrv: 35, sleep: 5), today: "2026-12-11", target: 8)
        #expect(r?.level == .low && r?.reasons == [.shortSleep(5), .restingUp(7), .hrvDown(30)])
        #expect(Recovery.judge(days(resting: 56, hrv: nil, sleep: 6), today: "2026-12-11", target: 8)?.level == .fair)
        #expect(Recovery.judge(days(resting: 56, hrv: nil, sleep: 4.5), today: "2026-12-11", target: 8)?.level == .low)
        #expect(Recovery.judge([], today: "2026-12-11", target: 8) == nil && Recovery.judge([BodyDay(day: "2026-12-11")], today: "2026-12-11", target: 8) == nil)
    }
    @Test func ease() {
        let ev = [DayEase.Slot(id: "a", title: "Meeting", start: at(11, 9), end: at(11, 11)), .init(id: "b", title: "Call", start: at(11, 11, 5), end: at(11, 12)), .init(id: "k", title: "Klettern mit Jonas", start: at(11, 18), end: at(11, 20)), .init(id: "z", title: "Kino", start: at(12, 19), end: at(12, 21))]
        #expect(DayEase.ideas(.low, events: ev, now: at(11, 8), calendar: cal) == [.shift(id: "k", title: "Klettern mit Jonas", to: at(13, 18)), .pause(at(11, 12), minutes: 20)])
        #expect(DayEase.ideas(.fair, events: ev, now: at(11, 8), calendar: cal) == [.pause(at(11, 12), minutes: 20)])
        #expect(DayEase.ideas(.good, events: ev, now: at(11, 8), calendar: cal).isEmpty)
        #expect(DayEase.isSport("Krafttraining") && DayEase.isSport("Beintraining") && !DayEase.isSport("Transport planen") && !DayEase.isSport("Zahnarzt"))
    }
    @Test func bed() {
        let wakes = [at(1, 7), at(2, 7, 10), at(3, 6, 50)]
        #expect(BedPlan.bedtime(tonight: at(11, 18), firstEvent: nil, wakes: wakes, target: 8, calendar: cal) == at(11, 22, 45))
        #expect(BedPlan.bedtime(tonight: at(11, 18), firstEvent: at(12, 7, 15), wakes: wakes, target: 8, calendar: cal) == at(11, 21, 45))
        #expect(BedPlan.bedtime(tonight: at(11, 18), firstEvent: at(12, 14), wakes: wakes, target: 8, calendar: cal) == at(11, 22, 45))
        #expect(BedPlan.bedtime(tonight: at(12, 1), firstEvent: nil, wakes: wakes, target: 8, calendar: cal) == at(11, 22, 45))
        #expect(BedPlan.bedtime(tonight: at(11, 18), firstEvent: nil, wakes: [], target: 8, calendar: cal) == nil)
    }
    @Test func google() {
        let rest = Data(#"{"dataPoints":[{"name":"x","dailyRestingHeartRate":{"date":{"year":2026,"month":12,"day":24},"beatsPerMinute":"57"}},{"dailyRestingHeartRate":{"beatsPerMinute":5}}]}"#.utf8)
        #expect(GoogleHealth.daily(.resting, rest) == ["2026-12-24": 57])
        let warm = Data(#"{"dataPoints":[{"dailySleepTemperatureDerivations":{"date":{"year":2026,"month":12,"day":24},"nightlyTemperatureCelsius":34.5,"baselineTemperatureCelsius":34.0}}]}"#.utf8)
        #expect(GoogleHealth.daily(.warmth, warm) == ["2026-12-24": 0.5])
        #expect(GoogleHealth.daily(.vo2, Data(#"{"dataPoints":[{"dailyVO2Max":{"date":{"year":2026,"month":12,"day":24},"vo2Max":44.1}}]}"#.utf8)) == ["2026-12-24": 44.1])
        let sleep = Data(#"{"dataPoints":[{"sleep":{"interval":{"startTime":"2026-12-23T22:00:00Z","startUtcOffset":"3600s","endTime":"2026-12-24T05:00:00Z"},"type":"STAGES","stages":[{"startTime":"2026-12-23T22:00:00Z","endTime":"2026-12-24T01:00:00.500Z","type":"LIGHT"},{"startTime":"2026-12-24T01:00:00.500Z","endTime":"2026-12-24T05:00:00Z","type":"DEEP"}]}},{"sleep":{"interval":{"startTime":"2026-12-24T13:00:00Z","endTime":"2026-12-24T23:00:00Z"},"metadata":{"nap":true}}}]}"#.utf8)
        let n = GoogleHealth.nights(sleep, calendar: cal)
        #expect(n.count == 1 && n["2026-12-24"]?.asleep == 7 && n["2026-12-24"]?.staged == true)
        #expect(GoogleHealth.steps(Data(#"{"rollupDataPoints":[{"civilStartTime":{"date":{"year":2026,"month":12,"day":24},"time":{}},"steps":{"countSum":"8123"}}]}"#.utf8)) == ["2026-12-24": 8123])
        #expect(String(decoding: GoogleHealth.stepsRequest(from: at(1, 0), to: at(2, 0), calendar: cal), as: UTF8.self).contains(#""date":{"day":1,"month":12,"year":2026}"#))
        #expect(GoogleHealth.nights(Data("kaputt".utf8), calendar: cal).isEmpty)
    }
    @Test func fills() {
        var a = BodyDay(day: "x"), b = BodyDay(day: "x"); a.steps = 5; b.steps = 9; b.hrv = 40
        #expect(a.filled(from: b).steps == 5 && a.filled(from: b).hrv == 40)
    }
}
