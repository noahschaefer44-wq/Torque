import XCTest
@testable import TorqueCore

final class RelayTests: XCTestCase {
    func testFitsServerLimit() {
        let big = String(repeating: "ä", count: 90_000)
        let t = RelayRules.task(question: big, note: big, before: (0..<50).map { .init(fromUser: $0 % 2 == 0, text: big) }, files: [("a.pdf", big), ("b.pdf", big)], attempt: big)
        XCTAssertLessThan(t.count, 60_000)
        XCTAssertTrue(t.contains("gekürzt auf"))
    }
    func testKeepsNewestTalk() {
        let t = RelayRules.task(question: "Q", note: "", before: [.init(fromUser: true, text: "alt"), .init(fromUser: false, text: "neu")], files: [], attempt: "")
        XCTAssertTrue(t.hasPrefix("Aufgabe:\nQ")); XCTAssertTrue(t.hasSuffix("Nutzer: alt\nSlimely: neu"))
    }
    func testTooHard() {
        XCTAssertFalse(RelayRules.tooHard(question: "Was steht heute an?", answer: "Um neun Zahnarzt."))
        XCTAssertFalse(RelayRules.tooHard(question: "Berechne 20 Prozent von 80", answer: "16"))
        XCTAssertTrue(RelayRules.tooHard(question: "Wer war 1812 Bürgermeister von Augsburg?", answer: "Das weiß ich nicht."))
        XCTAssertTrue(RelayRules.tooHard(question: "Programmier mir ein Snake-Spiel und optimier es", answer: "Klar."))
    }
}
