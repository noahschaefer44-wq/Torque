import XCTest
@testable import TorqueCore

final class KnowMeTests: XCTestCase {
    func a(_ i: Int, _ answer: String) -> KnowMeAnswer { KnowMeAnswer(question: KnowMeLogic.starter[i], answer: answer) }

    func testStarterIsClean() {
        XCTAssertGreaterThanOrEqual(KnowMeLogic.starter.count, 12); XCTAssertEqual(Set(KnowMeLogic.starter.map(\.text)).count, KnowMeLogic.starter.count)
        for q in KnowMeLogic.starter { XCTAssertTrue(KnowMeLogic.topics.contains(q.topic)); XCTAssertTrue(([q.text] + q.options).allSatisfy(KnowMeLogic.isAllowed), q.text) }
    }
    func testNextDependsOnAnswers() {
        XCTAssertEqual(KnowMeLogic.next(after: [])?.topic, "Arbeit")
        XCTAssertEqual(KnowMeLogic.next(after: [a(0, "Ausbildung")])?.topic, "Lernen"); XCTAssertNotEqual(KnowMeLogic.next(after: [a(0, "Arbeit")])?.topic, "Lernen")
        var answers: [KnowMeAnswer] = []
        while let q = KnowMeLogic.next(after: answers) { answers.append(KnowMeAnswer(question: q, answer: q.options[0])); if answers.count > 50 { return XCTFail() } }
        XCTAssertEqual(Set(answers.map(\.question)).count, answers.count)
        XCTAssertFalse(answers.contains { $0.question.text.hasPrefix("Wann passt Training") })      // "Gar nicht" überspringt sie
    }
    func testParserIsStrict() {
        let good = #"{"text":"Welche Musik läuft beim Lernen?","options":["Keine","Lo-Fi","Rock"],"topic":"lernen"}"#
        XCTAssertEqual(KnowMeLogic.parse("Hier:\n```json\n[\(good),\(good)]\n```", asked: []).map(\.topic), ["Lernen"])
        for bad in [#"{"text":"Hast du Krankheiten?","options":["Ja","Nein"],"topic":"Alltag"}"#, #"{"text":"Welche Partei wählst du?","options":["A","B"],"topic":"Alltag"}"#,
                    #"{"text":"Woran glaubst du?","options":["A","B"],"topic":"Alltag"}"#, #"{"text":"Was magst du?","options":["A"],"topic":"Alltag"}"#,
                    #"{"text":"Kein Fragezeichen","options":["A","B"],"topic":"Alltag"}"#, #"{"text":"Was magst du?","options":["A",2],"topic":"Alltag"}"#,
                    #"{"text":"Was magst du?","options":["A","B"],"topic":"Gesundheit"}"#, #"{"text":"Welcher Humor trifft deinen?","options":["A","B"],"topic":"Humor"}"#] {
            XCTAssertEqual(KnowMeLogic.parse("[\(bad)]", asked: []), [], bad)
        }
        XCTAssertEqual(KnowMeLogic.parse("keine Ahnung", asked: []), [])
        let q = KnowMeLogic.parse(good, asked: [])[0]; XCTAssertEqual(KnowMeLogic.parse(good, asked: [KnowMeAnswer(question: q, answer: "x")]), [])
    }
    func testFacts() {
        XCTAssertEqual(KnowMeLogic.fact(from: a(6, "Trocken."))?.text, "Humor: Trocken."); XCTAssertNil(KnowMeLogic.fact(from: a(6, " "))); XCTAssertNil(KnowMeLogic.fact(from: a(3, "Noch offen")))
        let own = KnowMeAnswer(question: KnowMeQuestion(text: "Welche Musik läuft beim Lernen?", options: [], topic: "Lernen"), answer: "Lo-Fi")
        XCTAssertEqual(KnowMeLogic.fact(from: own)?.text, "Welche Musik läuft beim Lernen? Lo-Fi."); XCTAssertEqual(KnowMeLogic.fact(from: own)?.title, "Welche Musik läuft beim Lernen")
    }
    func testPromptNamesLimits() { let p = KnowMeLogic.prompt(for: [a(6, "Trocken")]); XCTAssertTrue(p.system.contains("Religion")); XCTAssertTrue(p.prompt.contains("Trocken")) }
}
