import XCTest
@testable import TorqueCore

final class OrderTests: XCTestCase {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }
    func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))! }
    /// Mittwoch, 23.12.2026, 12 Uhr
    var now: Date { at(2026, 12, 23) }
    func read(_ s: String, file: StaticString = #filePath, line: UInt = #line) -> ParsedOrder? {
        switch OrderParser.parse(s, now: now, calendar: cal) {
        case .success(let o): return o
        case .failure(let p): XCTFail("\(s): \(p)", file: file, line: line); return nil
        }
    }
    func check(_ s: String, _ plan: String, _ task: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let o = read(s, file: file, line: line) else { return }
        XCTAssertEqual(o.schedule.text, plan, s, file: file, line: line); XCTAssertEqual(o.task, task, s, file: file, line: line)
    }
    func fails(_ s: String, _ p: OrderParser.Problem, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(OrderParser.parse(s, now: now, calendar: cal), .failure(p), s, file: file, line: line)
    }

    func testWeekdays() {
        check("jeden Freitag um 16 Uhr meine Woche zusammenfassen", "Jeden Freitag um 16:00 Uhr", "Meine Woche zusammenfassen")
        check("Fass mir jeden Sonntag um 18:30 die Woche zusammen", "Jeden Sonntag um 18:30 Uhr", "Fass mir die Woche zusammen")
        check("freitags um 16.15 Uhr Post prüfen", "Jeden Freitag um 16:15 Uhr", "Post prüfen")
        check("jeden Montag, Mittwoch und Freitag um 7 Training vorschlagen", "Jeden Montag, Mittwoch und Freitag um 7:00 Uhr", "Training vorschlagen")
        check("montags und donnerstags um 8 Uhr die Mails sortieren", "Jeden Montag und Donnerstag um 8:00 Uhr", "Die Mails sortieren")
        check("Montag bis Freitag um 6:45 Uhr Wetter", "Werktags um 6:45 Uhr", "Wetter")
        check("samstags bis montags um 10 Uhr Wetter", "Jeden Montag, Samstag und Sonntag um 10:00 Uhr", "Wetter")
        check("werktags um 7 sag mir, was ansteht", "Werktags um 7:00 Uhr", "Sag mir, was ansteht")
        check("am Wochenende um 10 Uhr Ausflug vorschlagen", "Am Wochenende um 10:00 Uhr", "Ausflug vorschlagen")
        check("jeden Sonnabend um 9 Uhr Einkaufsliste", "Jeden Samstag um 9:00 Uhr", "Einkaufsliste")
        check("jeden Freitagabend Filmtipp", "Jeden Freitag um 19:00 Uhr", "Filmtipp")
        check("sonntagabends um 8 Woche planen", "Jeden Sonntag um 20:00 Uhr", "Woche planen")
    }
    func testDaily() {
        check("täglich um 7 Uhr das Wetter", "Jeden Tag um 7:00 Uhr", "Das Wetter")
        check("jeden Morgen um halb sieben ein englisches Wort erklären", "Jeden Tag um 6:30 Uhr", "Ein englisches Wort erklären")
        check("jeden Abend um 9 an die Tabletten erinnern", "Jeden Tag um 21:00 Uhr", "An die Tabletten erinnern")
        check("erinnere mich jeden Abend ans Zähneputzen", "Jeden Tag um 19:00 Uhr", "Erinnere mich ans Zähneputzen")
        check("abends um 8 vorlesen", "Jeden Tag um 20:00 Uhr", "Vorlesen")
        check("jeden Tag um 8 und um 18 Uhr Schlagzeilen", "Jeden Tag um 8:00 und 18:00 Uhr", "Schlagzeilen")
        check("jeden Tag um 8, 12 und 18 Uhr Schlagzeilen", "Jeden Tag um 8:00, 12:00 und 18:00 Uhr", "Schlagzeilen")
        check("täglich um 8 Uhr abends Tagebuchfrage", "Jeden Tag um 20:00 Uhr", "Tagebuchfrage")
        check("täglich um viertel nach sieben Lage", "Jeden Tag um 7:15 Uhr", "Lage")
        check("täglich um viertel vor acht Lage", "Jeden Tag um 7:45 Uhr", "Lage")
        check("täglich 7 Uhr 30 Lage", "Jeden Tag um 7:30 Uhr", "Lage")
        check("alle zwei Tage um 18 Uhr Pflanzen gießen", "Jeden zweiten Tag um 18:00 Uhr", "Pflanzen gießen")
        check("jeden Mittag eine kurze Pause vorschlagen", "Jeden Tag um 12:00 Uhr", "Eine kurze Pause vorschlagen")
        check("jeden Tag um Mitternacht Datum notieren", "Jeden Tag um 0:00 Uhr", "Datum notieren")
    }
    func testMonths() {
        check("jeden ersten Montag im Monat um 9 Uhr Miete prüfen", "Jeden ersten Montag im Monat um 9:00 Uhr", "Miete prüfen")
        check("am letzten Freitag im Monat um 15 Uhr Ausgaben zusammenfassen", "Jeden letzten Freitag im Monat um 15:00 Uhr", "Ausgaben zusammenfassen")
        check("jeden 15. im Monat um 12 Uhr Konto prüfen", "Am 15. jedes Monats um 12:00 Uhr", "Konto prüfen")
        check("am 1. jedes Monats um 8 Uhr Zählerstand ablesen", "Am 1. jedes Monats um 8:00 Uhr", "Zählerstand ablesen")
        check("am letzten Tag des Monats um 20 Uhr Monat zusammenfassen", "Am letzten Tag im Monat um 20:00 Uhr", "Monat zusammenfassen")
        check("monatlich am 3. um 10 Uhr Rechnung schreiben", "Am 3. jedes Monats um 10:00 Uhr", "Rechnung schreiben")
    }
    func testIntervals() {
        check("alle zwei Stunden ans Trinken erinnern", "Alle 2 Stunden von 8:00 bis 22:00 Uhr", "Ans Trinken erinnern")
        check("alle 3 Stunden von 9 bis 18 Uhr Mails prüfen", "Alle 3 Stunden von 9:00 bis 18:00 Uhr", "Mails prüfen")
        check("stündlich dehnen", "Jede Stunde von 8:00 bis 22:00 Uhr", "Dehnen")
        check("alle zwei Wochen freitags um 14 Uhr Berichte", "Jede zweite Woche freitags um 14:00 Uhr", "Berichte")
        check("jeden zweiten Freitag um 14 Uhr Berichte", "Jede zweite Woche freitags um 14:00 Uhr", "Berichte")
        check("alle 14 Tage montags um 9 Uhr Müll", "Jede zweite Woche montags um 9:00 Uhr", "Müll")
        check("jede Woche am Dienstag um 9 Uhr Müll", "Jeden Dienstag um 9:00 Uhr", "Müll")
    }
    func testGuessAndRest() {
        XCTAssertEqual(read("werktags Lage")?.guessedTime, true); XCTAssertEqual(read("werktags um 7 Lage")?.guessedTime, false)
        // Uhrzeiten und Tage im Auftrag bleiben stehen
        check("jeden Freitag um 16 Uhr prüfen, ob der Zug um 17 Uhr fährt", "Jeden Freitag um 16:00 Uhr", "Prüfen, ob der Zug um 17 Uhr fährt")
        check("jeden Sonntag um 18 Uhr den Plan für Montag schreiben", "Jeden Sonntag um 18:00 Uhr", "Den Plan für Montag schreiben")
        check("jeden Tag um 8 Uhr 3 Vokabeln abfragen", "Jeden Tag um 8:00 Uhr", "3 Vokabeln abfragen")
        check("Bitte jeden Tag um 8 Uhr Lage", "Jeden Tag um 8:00 Uhr", "Lage")
    }
    /// Beim Bearbeiten steht der Zeitplan als Text im Feld, der Leser muss seine eigenen Sätze verstehen.
    func testRoundTrip() {
        let rules: [Schedule.Rule] = [.weekly(days: [5], every: 1, anchor: "2026-12-23"), .weekly(days: [1, 2, 3, 4, 5], every: 1, anchor: "2026-12-23"), .weekly(days: [6, 7], every: 1, anchor: "2026-12-23"), .weekly(days: [1, 4, 7], every: 1, anchor: "2026-12-23"),
                                      .weekly(days: [5], every: 2, anchor: "2026-12-23"), .weekly(days: [1, 5], every: 3, anchor: "2026-12-23"), .days(every: 1, anchor: "2026-12-23"), .days(every: 2, anchor: "2026-12-23"), .days(every: 5, anchor: "2026-12-23"),
                                      .monthDay(15), .monthDay(-1), .monthWeekday(nth: 1, weekday: 1), .monthWeekday(nth: -1, weekday: 5)]
        for r in rules { for t in [[480], [450, 1080], [0, 720, 1125]] {
            let plan = Schedule(r, times: t); XCTAssertEqual(read(plan.text + " x")?.schedule, plan, plan.text)
        } }
        for e in 1...12 { let plan = Schedule(.hours(every: e, from: 540, to: 1080), times: [540]); XCTAssertEqual(read(plan.text + " x")?.schedule, plan, plan.text) }
    }
    func testProblems() {
        fails("morgen um 9 Zahnarzt", .noRepeat); fails("am Freitag um 16 Uhr aufräumen", .noRepeat); fails("", .noRepeat)
        fails("alle fünf Minuten nachsehen", .tooOften); fails("jeden Tag um 25 Uhr Lage", .badTime); fails("jeden Tag um 8:75 Lage", .badTime)
        fails("jeden Freitag um 16 Uhr", .noTask); fails("jedes Jahr am 3. Mai gratulieren", .noRepeat); fails("jeden 40. im Monat zahlen", .noRepeat)
        fails("am ersten Werktag im Monat um 8 Uhr Miete", .noRepeat); fails("alle 20 Stunden nachsehen", .badTime)
    }
    func testCommand() {
        let yes = ["jeden Freitag um 16 Uhr meine Woche zusammenfassen", "Fass mir jeden Sonntag um 18 Uhr die Woche zusammen", "werktags um 7 Lage", "Jeden Morgen ein Witz"]
        let no = ["Warum regnet es jeden Montag?", "Ich gehe jeden Freitag um 16 Uhr zum Training", "Trag jeden Montag um 18 Uhr Training ein", "Wie war mein Tag", "Erzähl mir, was abends im Kino läuft", "Morgen um 9 Zahnarzt"]
        for s in yes { XCTAssertTrue(OrderParser.isCommand(s, now: now, calendar: cal), s) }
        for s in no { XCTAssertFalse(OrderParser.isCommand(s, now: now, calendar: cal), s) }
    }

    // MARK: Termine

    func next(_ s: String, _ n: Int = 1, from: Date? = nil) -> [Date] { read(s)?.schedule.upcoming(after: from ?? now, count: n, calendar: cal) ?? [] }
    func testNext() {
        XCTAssertEqual(next("jeden Mittwoch um 12 Uhr x", 2), [at(2026, 12, 30), at(2027, 1, 6)], "genau jetzt zählt nicht mehr")
        XCTAssertEqual(next("jeden Mittwoch um 12:01 Uhr x"), [at(2026, 12, 23, 12, 1)])
        XCTAssertEqual(next("werktags um 7 x", 3), [at(2026, 12, 24, 7), at(2026, 12, 25, 7), at(2026, 12, 28, 7)])
        XCTAssertEqual(next("jeden ersten Montag im Monat um 9 x", 3), [at(2027, 1, 4, 9), at(2027, 2, 1, 9), at(2027, 3, 1, 9)])
        XCTAssertEqual(next("jeden fünften Montag im Monat um 9 x"), [at(2027, 3, 29, 9)])
        XCTAssertEqual(next("jeden letzten Freitag im Monat um 9 x", 2), [at(2026, 12, 25, 9), at(2027, 1, 29, 9)])
        XCTAssertEqual(next("jeden 31. im Monat um 9 x", 3), [at(2026, 12, 31, 9), at(2027, 1, 31, 9), at(2027, 2, 28, 9)])
        XCTAssertEqual(next("am letzten Tag im Monat um 9 x", 1, from: at(2028, 2, 3)), [at(2028, 2, 29, 9)])
        XCTAssertEqual(next("alle zwei Stunden x", 3), [at(2026, 12, 23, 14), at(2026, 12, 23, 16), at(2026, 12, 23, 18)])
        XCTAssertEqual(next("alle zwei Stunden x", 1, from: at(2026, 12, 23, 22, 30)), [at(2026, 12, 24, 8)])
        XCTAssertEqual(next("alle zwei Tage um 18 Uhr x", 2), [at(2026, 12, 23, 18), at(2026, 12, 25, 18)])
    }
    func testEverySecondWeek() {
        // Anker ist die Woche vom 21.12.
        XCTAssertEqual(next("alle zwei Wochen freitags um 9 x", 3), [at(2026, 12, 25, 9), at(2027, 1, 8, 9), at(2027, 1, 22, 9)])
        XCTAssertEqual(next("alle zwei Wochen montags um 9 x", 2), [at(2027, 1, 4, 9), at(2027, 1, 18, 9)])
        // Über die Zeitumstellung hinweg
        XCTAssertEqual(next("alle zwei Wochen montags um 9 x", 2, from: at(2027, 3, 16)), [at(2027, 3, 29, 9), at(2027, 4, 12, 9)])
    }
    func testClockChange() {
        let daily = read("jeden Tag um 7 x")!.schedule
        XCTAssertEqual(daily.upcoming(after: at(2027, 3, 27, 8), count: 2, calendar: cal), [at(2027, 3, 28, 7), at(2027, 3, 29, 7)])
        XCTAssertEqual(daily.upcoming(after: at(2027, 10, 30, 8), count: 2, calendar: cal), [at(2027, 10, 31, 7), at(2027, 11, 1, 7)])
        // 2:30 Uhr gibt es am 28.3.2027 nicht und am 31.10.2027 zweimal
        let night = Schedule(.days(every: 1, anchor: "2027-01-01"), times: [150])
        XCTAssertEqual(night.upcoming(after: at(2027, 3, 28, 0), count: 2, calendar: cal), [at(2027, 3, 28, 3), at(2027, 3, 29, 2, 30)])
        let autumn = night.upcoming(after: at(2027, 10, 31, 0), count: 2, calendar: cal)
        XCTAssertEqual(autumn.count, 2); XCTAssertEqual(autumn[1], at(2027, 11, 1, 2, 30)); XCTAssertEqual(autumn[1].timeIntervalSince(autumn[0]), 25 * 3600)
    }
    func testDue() {
        let s = read("jeden Freitag um 16 x")!.schedule
        XCTAssertNil(s.due(since: at(2026, 12, 23), now: at(2026, 12, 25, 15, 59), calendar: cal))
        XCTAssertEqual(s.due(since: at(2026, 12, 23), now: at(2026, 12, 25, 16), calendar: cal), at(2026, 12, 25, 16))
        XCTAssertNil(s.due(since: at(2026, 12, 25, 16), now: at(2026, 12, 26), calendar: cal))
        XCTAssertEqual(s.due(since: at(2026, 11, 1), now: at(2026, 12, 26), calendar: cal), at(2026, 12, 25, 16), "nur der letzte zählt")
        XCTAssertEqual(read("alle zwei Stunden x")!.schedule.due(since: at(2026, 12, 22), now: at(2026, 12, 23, 7), calendar: cal), at(2026, 12, 22, 22))
    }
    func testCodable() throws {
        for s in ["jeden Freitag um 16 x", "jeden ersten Montag im Monat um 9 x", "stündlich x", "jeden 3. im Monat um 9 x"] {
            let plan = read(s)!.schedule
            XCTAssertEqual(try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(plan)), plan)
        }
    }
}
