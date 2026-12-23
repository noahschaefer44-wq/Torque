import Foundation
import Testing
@testable import TorqueCore

private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }()
private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))! }

@Suite struct SpokenTextTests {
    @Test func splitsTimeAcrossSentences() {
        let l = SpokenText.lines("Das ist eins. Das ist zwei.", start: 10, end: 20)
        #expect(l.count == 2 && l[0].start == 10 && abs(l[1].end - 20) < 0.001 && l[0].end == l[1].start)
        #expect(SpokenText.lines("  ", start: 0, end: 5).isEmpty)
    }
    @Test func spliceNeverDoubles() {
        let old = [SpokenLine(start: 0, end: 4, text: "a"), SpokenLine(start: 4, end: 9, text: "halb")]
        let out = SpokenText.splice([SpokenLine(start: 4, end: 10, text: "ganz")], into: old, from: 4)
        #expect(out.map(\.text) == ["a", "ganz"])
    }
    @Test func holdsBackSentenceAtCut() {
        let l = [SpokenLine(start: 0, end: 300, text: "a"), SpokenLine(start: 590, end: 600, text: "halber Sa")]
        #expect(SpokenText.hold(l, from: 0, cut: 600, isLast: false).resume == 590)
        #expect(SpokenText.hold(l, from: 0, cut: 600, isLast: false).keep.count == 1)
        #expect(SpokenText.hold(l, from: 0, cut: 600, isLast: true).keep.count == 2)
        // Ein einziger langer Satz darf nicht zur Endlosschleife werden
        #expect(SpokenText.hold([l[0]], from: 0, cut: 300, isLast: false).resume == 300)
        // Vor dem Schnitt war Ruhe, der Satz ist also vollständig
        #expect(SpokenText.hold([l[0], SpokenLine(start: 400, end: 410, text: "b")], from: 0, cut: 600, isLast: false).resume == 600)
    }
    @Test func clocks() {
        #expect(SpokenText.clock(247) == "4:07" && SpokenText.clock(3723) == "1:02:03" && SpokenText.clock(.nan) == "0:00")
        #expect(SpokenText.spokenClock(61) == "1 Minute 1 Sekunde" && SpokenText.spokenClock(0) == "Anfang")
    }
    @Test func findsLineAtTime() {
        let l = (0..<5).map { SpokenLine(start: Double($0) * 10, end: Double($0) * 10 + 8, text: "Zeile \($0)") }
        #expect(SpokenText.index(at: 9, in: l) == 0 && SpokenText.index(at: 40, in: l) == 4 && SpokenText.index(at: 0, in: l) == 0)
        #expect(SpokenText.index(at: 3, in: []) == nil)
        #expect(SpokenText.hits("zeile 3", in: l) == [3] && SpokenText.hits(" ", in: l).isEmpty)
    }
    @Test func sectionsKeepEverything() {
        let l = (0..<200).map { SpokenLine(start: Double($0), end: Double($0) + 1, text: String(repeating: "x", count: 90)) }
        let s = SpokenText.sections(l)
        #expect(s.flatMap { $0 } == l && s.allSatisfy { $0.reduce(0) { $0 + $1.text.count } <= 6000 })
    }
    @Test func consentExpires() {
        #expect(TapeRules.mayResume(heldSince: day(2026, 1, 5, 10), now: day(2026, 1, 5, 10, 10)))
        #expect(!TapeRules.mayResume(heldSince: day(2026, 1, 5, 10), now: day(2026, 1, 5, 11)))
    }

    private let lesson = SpokenText.lines("Heute geht es um die Nebenkosten. Die Abrechnung muss zwölf Monate nach Ende des Zeitraums da sein. Bitte lest bis Freitag das Kapitel über Heizkosten. Die Schulaufgabe ist am Dienstag um neun.", start: 0, end: 100)
    @Test func readsNotes() {
        let out = """
        **TITEL:** Nebenkostenabrechnung
        KURZ: Es ging um Nebenkosten und
        ihre Fristen.
        - PUNKT: Die Abrechnung muss 12 Monate nach Ende des Zeitraums vorliegen.
        PUNKT 2: Die Frist beträgt 36 Monate.
        AUFGABE: Kapitel über Heizkosten lesen | bis Freitag
        AUFGABE: Vertrag beim Notar unterschreiben | morgen
        TERMIN: Schulaufgabe | am Dienstag um neun
        TERMIN: Schulaufgabe
        """
        let n = TapePrompt.parse(out, lines: lesson, began: day(2026, 12, 23, 8), calendar: cal)
        #expect(n.title == "Nebenkostenabrechnung" && n.short == "Es ging um Nebenkosten und ihre Fristen.")
        #expect(n.points.count == 1 && n.points[0].at > 0)
        #expect(n.tasks.map(\.title) == ["Kapitel über Heizkosten lesen"] && n.tasks[0].date == day(2026, 12, 25) && !n.tasks[0].hasTime)
        #expect(n.dates.count == 1 && n.dates[0].date == day(2026, 12, 29, 9) && n.dates[0].hasTime)
    }
    @Test func inventedDateIsDropped() {
        let n = TapePrompt.parse("AUFGABE: Kapitel über Heizkosten lesen | bis Montag", lines: lesson, began: day(2026, 12, 23), calendar: cal)
        #expect(n.tasks.count == 1 && n.tasks[0].date == nil)
    }
    @Test func mergesAcrossSections() {
        var a = TapeNotes(), b = TapeNotes()
        a.short = "Eins."; b.short = "Zwei."
        a.tasks = [TapeFind(title: "Kapitel Heizkosten lesen", at: 1)]
        b.tasks = [TapeFind(title: "Heizkosten Kapitel lesen", date: day(2026, 12, 25), at: 50), TapeFind(title: "Arbeitsblatt drucken", at: 60)]
        let m = TapePrompt.merge([a, b])
        #expect(m.short == "Eins. Zwei." && m.tasks.count == 2 && m.tasks[0].date != nil && m.tasks[0].at == 1)
        #expect(TapePrompt.finish(m, with: "TITEL: Heizkosten\nKURZ: Alles.").short == "Alles.")
        #expect(TapePrompt.finish(m, with: "Ich kann das nicht.") == m)
    }
    @Test func numerals() {
        #expect(Numerals.digits("dreiundzwanzig von zweihundertfünfzig") == "23 von 250")
        #expect(Numerals.value("zweitausendsechsundzwanzig") == 2026 && Numerals.value("hundert") == 100 && Numerals.value("Hund") == nil && Numerals.value("Rund") == nil)
        #expect(Numerals.digits("ein Mieter und eine Frist") == "ein Mieter und eine Frist")
        #expect(Evidence.numbers(in: "1.200 Euro, 2,50 und 7") == ["1200", "2,5", "7"])
    }
}
