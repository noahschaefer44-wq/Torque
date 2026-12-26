import XCTest
@testable import TorqueCore

final class CommandTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }
    private func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
    private func p(_ s: String, _ now: Date? = nil) -> AppCommand? { AppCommand.parse(s, now: now ?? at(26, 1), calendar: cal) }

    func testLook() {
        for s in ["Mach den Dark Mode aus", "mach bitte den Dark-Mode aus.", "Kannst du den Darkmode ausschalten?", "Dunkelmodus aus", "Mach es hell", "Helles Design bitte", "Schalt den Light Mode an", "Stell auf hell"] { XCTAssertEqual(p(s), .look(.light), s) }
        for s in ["Mach den Dark Mode an", "Dark Mode", "Mach die App dunkel", "Slimely, mach bitte mal den Dark Mode rein", "Ich will das dunkle Design", "Light Mode aus"] { XCTAssertEqual(p(s), .look(.dark), s) }
        XCTAssertEqual(p("Dark Mode automatisch"), .look(.system)); XCTAssertEqual(p("Stell das Design wieder wie beim iPhone"), .look(.system))
        for s in ["Was ist Dark Mode?", "Erinner mich morgen, den Dark Mode zu testen", "Es ist dunkel draußen", "Aufgabe: Dark Mode bauen"] { XCTAssertNil(p(s), s) }
    }
    func testWake() {
        XCTAssertEqual(p("Weck mich um 7"), .wake(at(26, 7))); XCTAssertEqual(p("Stell den Wecker auf halb sieben", at(26, 22)), .wake(at(27, 6, 30)))
        XCTAssertEqual(p("Weck mich morgen um acht", at(26, 22)), .wake(at(27, 8))); XCTAssertEqual(p("Mach den Wecker aus"), .alarm(false)); XCTAssertEqual(p("Stell einen Wecker"), .open(.alarm))
        XCTAssertEqual(p("Weck mich in 20 Minuten", at(26, 14)), .wake(at(26, 14, 20))); XCTAssertEqual(p("Weck mich um 15 Uhr", at(26, 13)), .wake(at(26, 15)))
    }
    func testVoiceToneAndSlime() {
        XCTAssertEqual(p("Sei still"), .speak(false)); XCTAssertEqual(p("Mach das Vorlesen an"), .speak(true)); XCTAssertEqual(p("Töne aus"), .sounds(false))
        XCTAssertEqual(p("Sei nicht so frech"), .bite(-2)); XCTAssertEqual(p("Sei ein bisschen frecher"), .bite(2)); XCTAssertEqual(p("Fass dich kürzer"), .length(-1))
        XCTAssertEqual(p("Mach dich grün"), .color(.mint)); XCTAssertEqual(p("Setz die Mütze auf"), .gear(.beanie)); XCTAssertEqual(p("Zieh die Brille aus"), .gear(.none))
    }
    func testOpenAndCheck() {
        XCTAssertEqual(p("Öffne den Kalender"), .open(.calendar)); XCTAssertEqual(p("Zeig mir meine Streaks"), .open(.streaks)); XCTAssertEqual(p("Geh in die Einstellungen"), .open(.settings)); XCTAssertEqual(p("Öffne das Logbuch"), .open(.log))
        XCTAssertNil(p("Zeig mir meine Woche als Diagramm")); XCTAssertNil(p("Zeig mir ein Rezept"))
        XCTAssertEqual(p("Hak Skincare früh ab"), .check("skincare früh")); XCTAssertEqual(p("Zimmer aufräumen ist erledigt"), .check("zimmer aufräumen")); XCTAssertEqual(p("Ich geh schlafen"), .sleep)
        XCTAssertEqual(p("Schreib das Briefing neu"), .brief)
    }
    func testPlansStayPlans() {
        for s in ["Montag halb eins zur Post", "Trag morgen 9 Uhr Zahnarzt ein", "Ich will dreimal die Woche ins Gym", "Zimmer aufräumen", "Wie wird das Wetter?", "Mama anrufen", "Ich muss noch das Licht ausmachen", "Heute war ein guter Tag"] { XCTAssertNil(p(s), s) }
    }
    func testSecondOpinion() {
        XCTAssertTrue(AppCommand.mayMean("Mach mal, dass das nicht so in den Augen brennt")); XCTAssertFalse(AppCommand.mayMean("Montag zur Post"))
        XCTAssertEqual(AppCommand.read("dunkel\n"), .look(.dark)); XCTAssertNil(AppCommand.read("keins")); XCTAssertNil(AppCommand.read("lösche alles"))
    }
    func testSpeech() {
        for s in ["Wie geht's dir heute?", "Wie geht's dir heute", "Was steht morgen an", "Kannst du mir helfen", "Hab ich morgen was vor", "Erklär mir den Undercut", "Ist es morgen kalt"] { XCTAssertTrue(Speech.isQuestion(s), s) }
        for s in ["Heute war ich im Gym und danach gab es Döner", "Was für ein Tag, ich bin total fertig", "Montag muss ich zur Post"] { XCTAssertFalse(Speech.isQuestion(s), s) }
        XCTAssertTrue(Speech.isStory("Heute war ich im Gym und danach gab es Döner mit Jonas")); XCTAssertFalse(Speech.isStory("Montag muss ich zur Post und zum Zahnarzt gehen"))
    }
    func testLogWithoutAI() {
        let a = LogDay.plainDay("Lange gearbeitet", day: "2026-12-25"), b = LogDay.plainDay("Lange gearbeitet", day: "2026-12-26")
        XCTAssertEqual(a.gaps.count, 2); XCTAssertNotEqual(a.text, b.text); XCTAssertEqual(a.plain.prefix(17), "Lange gearbeitet.")
        XCTAssertFalse(LogDay.plainDay("Pizza gegessen", day: "2026-12-25").text.contains("Zu essen"))
        let d = LogDay(day: "x", text: "Es gab {1}. Danach {2}.", gaps: [.init(id: 1, ask: "was denn?"), .init(id: 2, ask: "was?", answer: "Kino")])
        XCTAssertEqual(d.shown, [.text("Es gab "), .gap(1), .text(" Danach "), .gap(2), .text(".")])
    }
    func testPictures() {
        XCTAssertEqual(PictureBook.match("🏋️ Rücken, Bizeps & Schultern – Training"), "hantel"); XCTAssertEqual(PictureBook.match("Kopfhaut eincremen"), "tube"); XCTAssertEqual(PictureBook.match("Massage"), "massage")
    }
}
final class BriefFilterTests: XCTestCase {
    func testNoRepeats() {
        let list = ["Bahn: Streik zwischen Ulm und Augsburg beendet", "Streik der Bahn zwischen Augsburg und Ulm ist beendet", "Neues KI-Modell von Google vorgestellt"]
        XCTAssertEqual(BriefFilter.unique(list) { $0 }.count, 2)
        XCTAssertEqual(BriefFilter.statements("Es regnet. Nimmst du einen Schirm mit? Es regnet. Morgen wird es besser."), "Es regnet. Morgen wird es besser.")
        XCTAssertFalse(BriefFilter.same("Formel 1", "Schach"))
    }
}
