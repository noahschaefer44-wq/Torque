import XCTest
@testable import TorqueCore

final class PromptReuseTests: XCTestCase {
    private func system(_ time: String, events: [String] = ["Mo 09:00–10:00: Zahnarzt"], papers: [String] = [], tail: String = "") -> String {
        "Du bist Slimely.\nJetzt: \(time)\nTon: trocken\n<daten>\nJetzt: \(time)\nTermine der nächsten 14 Tage:\n" + events.joined(separator: "\n") + "\nOffene Aufgaben: keine"
            + (papers.isEmpty ? "" : "\nAus Dokumenten:\n" + papers.joined(separator: "\n")) + "\n</daten>" + tail
    }
    private func user(_ t: String) -> PromptLedger.Turn { .init(fromUser: true, text: t) }
    private func watt(_ t: String) -> PromptLedger.Turn { .init(fromUser: false, text: t) }

    func testFollowUpSendsOnlyNews() {
        var l = PromptLedger(system: system("10:00"), turns: [user("Was steht an?")])
        XCTAssertNil(l.next(system: system("10:00"), turns: [user("Was steht an?")]))
        l.answered("Zahnarzt.")
        let next = l.next(system: system("10:01", papers: ["Miete: 500 Euro"]), turns: [user("Was steht an?"), watt("Zahnarzt."), user("Und die Miete?")])
        XCTAssertEqual(next, "<daten>\nNeuer Stand, ersetzt ältere Angaben zum selben Punkt:\nJetzt: 10:01\nAus Dokumenten:\nMiete: 500 Euro\n</daten>\n\nUnd die Miete?")
    }
    func testUnchangedDataSendsOnlyTheQuestion() {
        var l = PromptLedger(system: system("10:00"), turns: [user("a")]); l.answered("b")
        XCTAssertEqual(l.next(system: system("10:00"), turns: [user("a"), watt("b"), user("c")]), "c")
    }
    func testRemovedEventResendsTheSection() {
        var l = PromptLedger(system: system("10:00", events: ["Mo: A", "Di: B"]), turns: [user("a")]); l.answered("b")
        let next = l.next(system: system("10:00", events: ["Di: B"]), turns: [user("a"), watt("b"), user("c")])
        XCTAssertEqual(next?.contains("Termine der nächsten 14 Tage:\nDi: B"), true); XCTAssertEqual(next?.contains("Mo: A"), false)
    }
    func testReadPassagesAreNotRepeated() {
        var l = PromptLedger(system: system("1", papers: ["P1"]), turns: [user("a")]); l.answered("b")
        l.asked(system: system("1", papers: ["P2"]), question: "c"); l.answered("d")
        XCTAssertEqual(l.next(system: system("1", papers: ["P1"]), turns: [user("c"), watt("d"), user("e")]), "e")
    }
    func testStartsOverWhenSomethingFixedChanged() {
        var l = PromptLedger(system: system("1"), turns: [user("a")]); l.answered("b")
        XCTAssertNil(l.next(system: system("1", tail: "\nSkill an"), turns: [user("a"), watt("b"), user("c")]))
        XCTAssertNil(l.next(system: system("1"), turns: [user("x"), watt("b"), user("c")]))
        XCTAssertNil(l.next(system: system("1"), turns: [user("c")]))
    }
    func testStoredChatDiffersFromWhatWasSent() {
        var l = PromptLedger(system: "s", turns: [user("<ergebnisse>\nNetz\n</ergebnisse>\n\nFrage: Wer war das?")])
        l.answered("Schau:\n```python\nprint(1)\n```\nFertig.")
        XCTAssertEqual(l.next(system: "s", turns: [user("Wer war das?"), watt("Schau:\n\nFertig."), user("Und?")]), "Und?")
        var m = PromptLedger(system: "s", turns: [user("Was steht da?\n<datei name=\"a.pdf\">\nStelle 1\n</datei>")]); m.answered("Text")
        XCTAssertNotNil(m.next(system: "s", turns: [user("Was steht da?\n<datei name=\"a.pdf\">\nanders\n</datei>"), watt("Text"), user("Mehr")]))
    }
    func testShortenedHistoryStillFits() {
        var l = PromptLedger(system: "s", turns: [user("1"), watt("2"), user("3")]); l.answered("4")
        XCTAssertEqual(l.next(system: "s", turns: [user("3"), watt("4"), user("5")]), "5")
    }
    func testTokenTail() {
        // 1 öffnet, 2 schließt, 9 ist der Umbruch dazwischen, 7 ein leerer Denkblock nur in der Vorlage der letzten Antwort
        let full = [1, 50, 2, 9, 1, 60, 2, 9, 1, 51, 2, 9, 1, 8]
        XCTAssertEqual(TokenTail.after([1, 50, 2, 9, 1, 7, 60, 2], in: full, opener: 1, closer: 2), [9, 1, 51, 2, 9, 1, 8])
        XCTAssertEqual(TokenTail.after([1, 50, 2, 9, 1, 7, 60], in: full, opener: 1, closer: 2), [2, 9, 1, 51, 2, 9, 1, 8])
        XCTAssertNil(TokenTail.after([1, 50], in: [1, 50, 2, 9, 1, 8], opener: 1, closer: 2))
        XCTAssertNil(TokenTail.after([], in: full, opener: 1, closer: 2))
    }
}
