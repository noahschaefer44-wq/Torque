import XCTest
@testable import TorqueCore

final class TimelyTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; c.locale = Locale(identifier: "de_DE"); return c }
    private func at(_ s: String) -> Date { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = cal.timeZone; f.dateFormat = "yyyy-MM-dd HH:mm"; return f.date(from: s)! }

    func testEveryPictureDraws() {
        XCTAssertGreaterThan(PictureBook.all.count, 100)
        for p in PictureBook.all { XCTAssertGreaterThan(InkEngine.draw(p.code).count, 1, p.name) }
        XCTAssertEqual(Set(PictureBook.all.map(\.name)).count, PictureBook.all.count)
    }
    func testPicturesFitTitles() {
        let want = ["Zahnarzttermin": "zahnarzt", "Torso": "hantel", "Zur Post": "brief", "Zimmer aufräumen": "besen", "Skincare mit Tretinoin": "tube", "Büro": "laptop", "Bei Papa": "familie", "Geburtstag Oma": "kuchen", "Pizza bestellen": "pizza",
                    "Berufsschule": "schule", "Döner essen": "doener", "Müll rausbringen": "muell", "Friseur 16 Uhr": "friseur", "Musterung Bundeswehr": "stiefel", "Ins Bett": "bett", "Steuererklärung machen": "geld", "Einkaufen gehen": "einkauf"]
        for (t, p) in want { XCTAssertEqual(PictureBook.match(t), p, t) }
        XCTAssertNil(PictureBook.match("Xylophonquark"))
    }
    func testDrawingFromModel() {
        XCTAssertEqual(PictureBook.read("hantel").name, "hantel")
        XCTAssertNotNil(PictureBook.read("bW3 16,40 46,38 72,40 70,72 56,86 32,86 18,72;iK5 72,48 90,48 86,68 70,68").code)
        XCTAssertNil(PictureBook.read("Ich kann das leider nicht zeichnen.").code)
        XCTAssertNil(PictureBook.read("bW3 1,1 2,2 3,3;iK3 1,1 2,2").code)
    }
    func testEverySecondWeekend() {
        var i = PlanItem(title: "Bei Papa", kind: .away, start: at("2026-12-26 00:00"), minutes: 1440, hasTime: false, allDay: true); i.rule = PlanRule(weekdays: [6, 7], every: 2)
        let days = PlanLogic.hits([i], from: at("2026-12-26 09:00"), days: 30, calendar: cal).map(\.day)
        XCTAssertEqual(days, ["2026-12-26", "2026-12-27", "2027-01-09", "2027-01-10", "2027-01-23", "2027-01-24"])
        XCTAssertNotNil(PlanLogic.packing([i], now: at("2026-12-25 19:00"), calendar: cal))
        XCTAssertNil(PlanLogic.packing([i], now: at("2026-12-26 19:00"), calendar: cal))
    }
    func testOpenTasksStay() {
        let old = PlanItem(title: "Zur Post", kind: .task, start: at("2026-12-20 12:30"))
        var weekly = PlanItem(title: "Müll", kind: .task, start: at("2026-12-01 18:00")); weekly.rule = PlanRule(weekdays: [2]); weekly.done = ["2026-12-29"]
        let open = PlanLogic.open([old, weekly], now: at("2026-12-26 10:00"), calendar: cal)
        XCTAssertEqual(open.map(\.day), ["2026-12-20", "2027-01-05"])
        XCTAssertEqual(PlanHit.parse(open[0].id)?.item, old.id)
    }
    func testAdoptMergesDuplicates() {
        func s(_ t: String, _ d: String, _ m: Double = 60) -> PlanLogic.Seen { .init(id: d, title: t, start: at(d), end: at(d).addingTimeInterval(m * 60), allDay: false, place: "") }
        let gym = ["2026-12-29 17:00", "2026-12-30 17:00", "2027-01-05 17:00", "2027-01-06 17:00", "2027-01-12 17:00"].map { s("Gym", $0) }
        let out = PlanLogic.adopt(gym + [s("Zahnarzt", "2026-12-30 09:00")], tasks: gym.map { s("gym", "2026-12-29 17:00", 0) ; return $0 } + [s("Skincare", "2026-12-29 06:30", 0)], known: [], streaks: ["Skincare"], calendar: cal)
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out.first { $0.title == "Gym" }?.rule?.weekdays, [2, 3])
        XCTAssertTrue(PlanLogic.adopt([s("Zahnarzt", "2026-12-30 09:00")], tasks: [], known: out, streaks: [], calendar: cal).isEmpty)
    }
    func testSpokenStreak() {
        let s = StreakLogic.parse("Ich will Dienstag, Mittwoch, Freitag und Samstag ins Gym, erinner mich um halb fünf und lass nicht locker", now: at("2026-12-26 10:00"), calendar: cal)
        XCTAssertEqual(s?.title, "Gym"); XCTAssertEqual(s?.weekdays, [2, 3, 5, 6]); XCTAssertEqual(s?.minute, 990); XCTAssertEqual(s?.push, .until)
        let k = StreakLogic.parse("jeden Tag Zähne putzen um 22 Uhr", now: at("2026-12-26 10:00"), calendar: cal)
        XCTAssertEqual(k?.title, "Zähne putzen"); XCTAssertEqual(k?.weekdays.count, 7); XCTAssertEqual(k?.minute, 1320)
    }
    func testStepsEverySecondDayThenDaily() {
        let r = RoutineStep("Tretinoin", wait: 12, every: 2, anchor: "2026-12-25", daily: "2027-01-08")
        XCTAssertTrue(r.due(on: at("2026-12-25 22:00"), calendar: cal)); XCTAssertFalse(r.due(on: at("2026-12-26 22:00"), calendar: cal))
        XCTAssertTrue(r.due(on: at("2027-01-08 22:00"), calendar: cal)); XCTAssertTrue(r.due(on: at("2027-01-09 22:00"), calendar: cal))
    }
    func testLevelsAndGoodDays() {
        XCTAssertEqual(StreakLogic.level(0).level, 1); XCTAssertEqual(StreakLogic.level(100).level, 2); XCTAssertEqual(StreakLogic.level(599).level, 3); XCTAssertEqual(StreakLogic.level(600).level, 4)
        func d(_ p: Bool, _ x: Bool, _ j: Bool = false) -> StreakDay { StreakDay(planned: p, done: x, joker: j) }
        XCTAssertTrue(StreakLogic.isGood([d(true, true), d(true, false, true), d(true, false)])); XCTAssertFalse(StreakLogic.isGood([d(true, true), d(true, false)])); XCTAssertFalse(StreakLogic.isGood([d(false, false)]))
        XCTAssertEqual(StreakLogic.jokersLeft([["2026-12-12"], ["2026-12-24", "2026-11-02"]], month: "2026-12-26"), 1)
    }
    func testGym() {
        let old = GymDay(plan: "Torso", start: at("2026-12-23 17:00"), entries: [GymEntry(name: "Latzug", sets: [GymSet(kilo: 57.5, reps: 10, done: true), GymSet(kilo: 57.5, reps: 10, done: true)])])
        let now = at("2026-12-26 17:00")
        XCTAssertEqual(GymLogic.suggest(GymLogic.last("Latzug", in: [old], before: now)).first?.kilo, 60)
        XCTAssertTrue(GymLogic.isRecord(GymSet(kilo: 60, reps: 10), exercise: "Latzug", in: [old], before: now)); XCTAssertFalse(GymLogic.isRecord(GymSet(kilo: 50, reps: 10), exercise: "Latzug", in: [old], before: now))
        XCTAssertEqual(GymLogic.text(57.5), "57,5")
    }
    func testSleepWatch() {
        var w = SleepWatch(); let t = at("2026-12-26 23:00")
        for i in 0..<20 { w.add(72 + i % 5, at: t.addingTimeInterval(Double(i) * 30), rest: 55, touched: nil) }
        XCTAssertNil(w.asleepSince)
        for i in 20..<70 { w.add(56 + i % 3, at: t.addingTimeInterval(Double(i) * 30), rest: 55, touched: nil) }
        XCTAssertNotNil(w.asleepSince)
        for i in 70..<80 { w.add(84, at: t.addingTimeInterval(Double(i) * 30), rest: 55, touched: nil) }
        XCTAssertNil(w.asleepSince)
        var b = SleepWatch()
        for i in 0..<60 { b.add(56, at: t.addingTimeInterval(Double(i) * 30), rest: 55, touched: t.addingTimeInterval(1700)) }
        XCTAssertNil(b.asleepSince, "iPhone gerade benutzt")
    }
    func testQuiet() {
        let school = QuietRule(name: "Schule", weekdays: [4], from: 525, to: 960), night = QuietRule(name: "Nacht", weekdays: [5], from: 1380, to: 420)
        XCTAssertTrue(school.covers(at("2026-12-24 10:00"), calendar: cal)); XCTAssertFalse(school.covers(at("2026-12-23 10:00"), calendar: cal))
        XCTAssertTrue(night.covers(at("2026-12-26 02:00"), calendar: cal)); XCTAssertEqual(night.end(after: at("2026-12-25 23:30"), calendar: cal), at("2026-12-26 07:00"))
    }
    func testLog() {
        let l = LogDay.parse(#"{"text":"Mittags gab es {1}. Schluss war um {2}.","gaps":[{"n":1,"ask":"was denn?"},{"n":2,"ask":"wann?"},{"n":3,"ask":"x"}],"tasks":[{"title":"Zur Post Montag","said":"muss zur Post"}]}"#, day: "2026-12-25")
        XCTAssertEqual(l?.gaps.count, 2); XCTAssertEqual(l?.pieces.count, 5); XCTAssertEqual(l?.plain, "Mittags gab es. Schluss war um.")
        XCTAssertEqual(LogDay.plainDay("War im Büro", day: "x").gaps.count, 2)
    }
    func testTaste() throws {
        let y = try MediaTaste.read(Data(#"[{"title":"Warum Beton? angesehen","titleUrl":"https://www.youtube.com/watch?v=abcdefghijk","subtitles":[{"name":"Kanal A","url":"https://www.youtube.com/channel/UC1"}]},{"title":"Werbung","titleUrl":"https://www.youtube.com/watch?v=aaaaaaaaaaa"}]"#.utf8))
        XCTAssertEqual(y.channels.first?.id, "UC1"); XCTAssertEqual(y.titles, ["Warum Beton? (Kanal A)"]); XCTAssertEqual(y.seen.count, 1)
        let t = try MediaTaste.read(Data(#"{"Activity":{"Video Browsing History":{"VideoList":[{"Date":"2026-12-01","Link":"https://www.tiktokv.com/share/video/1/"}]}},"Direct Messages":{"Chat History":{"a":[{"Link":"https://www.tiktok.com/geheim"}]}}}"#.utf8))
        XCTAssertEqual(t.tiktoks.count, 1)
        XCTAssertThrowsError(try MediaTaste.read(Data("<html>".utf8)))
        XCTAssertEqual(FeedVideo.read(Data("<feed><entry><yt:videoId>abcdefghijk</yt:videoId><title>A &amp; B</title><published>2026-12-20T10:00:00+00:00</published></entry></feed>".utf8), channel: "K").first?.title, "A & B")
    }
}

final class SlimeTests: XCTestCase {
    func testAllLooksStayInFrame() {
        for m in [SlimeMood.calm, .sulky, .happy, .asleep] { for g in SlimeGear.allCases {
            let all = SlimeArt.shapes(m, gear: g).flatMap(\.points)
            XCTAssertGreaterThan(all.map(\.y).min()!, -60, "\(m) \(g)"); XCTAssertLessThan(all.map(\.x).max()!, 202)
        } }
    }
    /// Schreibt Bögen zum Ansehen, wenn SLIME_OUT gesetzt ist.
    func testSheet() throws {
        guard let out = ProcessInfo.processInfo.environment["SLIME_OUT"] else { return }
        func svg(_ s: [InkShape], _ box: String) -> String {
            "<svg viewBox=\"\(box)\" width=\"150\" height=\"160\">" + s.map { "<path fill=\"#\(String(format: "%06X", $0.color))\" fill-opacity=\"\($0.alpha)\" d=\"M" + $0.points.map { String(format: "%.1f %.1f", $0.x, $0.y) }.joined(separator: "L") + "Z\"/>" }.joined() + "</svg>"
        }
        var h = "<body style='margin:4px'>"
        for m in [SlimeMood.calm, .sulky, .happy, .asleep] { h += SlimeGear.allCases.map { svg(SlimeArt.shapes(m, gear: $0), "-4 -46 208 236") }.joined() + "<br>" }
        h += SlimeTint.allCases.map { svg(SlimeArt.shapes(.calm, color: $0.color, inside: PictureBook.code("hantel")), "-4 -46 208 236") }.joined() + "<br>"
        h += PictureBook.all.prefix(14).map { svg(InkEngine.draw($0.code), "-4 -4 108 108") }.joined()
        try h.write(toFile: out, atomically: true, encoding: .utf8)
    }
}

final class SlimeVoiceTests: XCTestCase {
    func testKeepsShapeAndLength() {
        let x = (0..<44_100).map { Float(sin(Double($0) * 0.02)) * 0.4 }, y = SlimeVoice.shape(x, rate: 44_100)
        XCTAssertEqual(Double(y.count), 44_100 / SlimeVoice.lift, accuracy: 400)
        XCTAssertTrue(y.allSatisfy { $0.isFinite && abs($0) < 2 })
        XCTAssertTrue(SlimeVoice.shape([], rate: 44_100).isEmpty)
    }
    /// SLIME_IN rohe Fließkommawerte, SLIME_WAV Ziel
    func testRender() throws {
        let env = ProcessInfo.processInfo.environment
        guard let source = env["SLIME_IN"], let target = env["SLIME_WAV"] else { return }
        let d = try Data(contentsOf: URL(fileURLWithPath: source)), x = d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        func put(_ v: [Float], _ name: String) throws { try v.withUnsafeBytes { Data($0) }.write(to: URL(fileURLWithPath: target + name)) }
        try put(SlimeVoice.plop(rate: 44_100, opening: true) + SlimeVoice.shape(x, rate: 44_100).map { tanh($0 * 1.7) * 0.9 } + SlimeVoice.plop(rate: 44_100, opening: false), ".f32")
        try put(SlimeVoice.squish(rate: 44_100), ".squish.f32")
    }
    func testTodoistRules() {
        XCTAssertEqual(PlanLogic.weekdays("every tue, wed, fri, sat at 17:00"), [2, 3, 5, 6])
        XCTAssertEqual(PlanLogic.weekdays("jeden Di, Mi, Fr und Sa um 17:00"), [2, 3, 5, 6])
        XCTAssertEqual(PlanLogic.weekdays("every 2 days"), Set(1...7))
        XCTAssertEqual(PlanLogic.weekdays("jeden Tag"), Set(1...7))
        XCTAssertEqual(PlanLogic.weekdays("jeden Morgen"), Set(1...7))
        XCTAssertNil(PlanLogic.weekdays("every month"))
        XCTAssertTrue(PlanLogic.isEverySecondDay("every other day")); XCTAssertTrue(PlanLogic.isEverySecondDay("alle 2 Tage")); XCTAssertFalse(PlanLogic.isEverySecondDay("every day"))
    }
}
