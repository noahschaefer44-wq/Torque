import Foundation
import Testing
@testable import TorqueCore

private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }()
private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

@Suite struct FSRSTests {
    /// Dieselben Zahlen wie test_memo_state in py-fsrs
    @Test func matchesReferenceState() {
        var s: Double?, d: Double?
        for (r, days) in zip([FSRS.Rating.again, .good, .good, .good, .good, .good], [0, 0, 1, 3, 8, 21]) { let n = FSRS.update(stability: s, difficulty: d, days: days, rating: r); s = n.stability; d = n.difficulty }
        #expect(abs(s! - 53.62691) < 1e-4 && abs(d! - 6.3574867) < 1e-4)
    }
    /// Abstände aus test_review_card in py-fsrs. Dort liegen zwischen den ersten Antworten nur Minuten.
    @Test func matchesReferenceIntervals() {
        let ratings: [FSRS.Rating] = [.good, .good, .good, .good, .good, .good, .again, .again, .good, .good, .good, .good, .good]
        let after = [0, 2, 11, 46, 163, 498, 0, 0, 2, 4, 7, 12, 21]
        var s: Double?, d: Double?
        for i in ratings.indices {
            let n = FSRS.update(stability: s, difficulty: d, days: i == 0 ? 0 : after[i - 1], rating: ratings[i]); s = n.stability; d = n.difficulty
            if after[i] > 0 { #expect(FSRS.interval(stability: n.stability) == after[i]) }
        }
    }
    @Test func schedulesByDay() {
        let now = day(2026, 1, 5, 21)
        let a = FSRS.review(CardMemory(), known: true, now: now, calendar: cal)
        #expect(a.due == day(2026, 1, 7) && a.reviews == 1 && a.lapses == 0)
        let b = FSRS.review(a, known: false, now: day(2026, 1, 7, 9), calendar: cal)
        #expect(FSRS.isDue(b, now: day(2026, 1, 7, 9)) && b.lapses == 1 && b.stability! < a.stability!)
    }
    @Test func examPullsForward() {
        var m = CardMemory(); m.stability = 200; m.difficulty = 5; m.last = day(2026, 1, 1); m.due = day(2026, 1, 5)
        #expect(FSRS.review(m, known: true, now: day(2026, 1, 5), before: day(2026, 1, 12, 8), calendar: cal).due == day(2026, 1, 11))
        #expect(FSRS.review(m, known: true, now: day(2026, 1, 11), before: day(2026, 1, 12, 8), calendar: cal).due! > day(2026, 2, 1))
    }
}

@Suite struct FlashcardTests {
    private let text = """
    Die Kaution darf höchstens drei Monatsmieten betragen. Der Mieter darf sie in drei Raten zahlen.
    Der Vermieter muss über die Betriebs-
    kosten spätestens zwölf Monate nach Ende des Zeitraums abrechnen. Verwaltungskosten sind keine Betriebskosten.
    """
    private func card(_ f: String, _ b: String, _ q: String = "") -> Flashcard { Flashcard(front: f, back: b, quote: q) }

    @Test func parsesLooseOutput() {
        let c = CardMaker.parse("<think>FRAGE: x</think>\n1. **FRAGE:** Wie hoch darf die Kaution sein?\n**ANTWORT:** Höchstens drei Monatsmieten\nSTELLE: „Die Kaution darf höchstens drei Monatsmieten betragen.“\n\nFRAGE 2: Offen?")
        #expect(c.count == 1 && c[0].back == "Höchstens drei Monatsmieten" && c[0].quote.hasPrefix("Die Kaution"))
    }
    @Test func keepsOnlyProven() {
        let out = CardMaker.verified([
            card("Wie hoch darf die Kaution höchstens sein?", "3 Monatsmieten"),
            card("Wie hoch darf die Kaution höchstens sein?", "Vier Monatsmieten"),
            card("Wann muss über Betriebskosten abgerechnet werden?", "Spätestens zwölf Monate nach Ende des Zeitraums"),
            card("Was gilt für Verwaltungskosten?", "Sie sind Betriebskosten"),
            card("Was sind Verwaltungskosten nicht?", "Das sind keine Betriebskosten"),
            card("Wer zahlt die Grundsteuer im Haus?", "Der Eigentümer"),
            card("Darf der Mieter in Raten zahlen?", "Ja"),
            card("Darf die Kaution drei Monatsmieten betragen?", "Drei Monatsmieten"),
        ], in: text)
        #expect(out.map(\.back) == ["3 Monatsmieten", "Spätestens zwölf Monate nach Ende des Zeitraums", "Das sind keine Betriebskosten"])
        #expect(out.allSatisfy { !$0.quote.isEmpty })
    }
    @Test func dropsDoubles() {
        let one = card("Wie hoch darf die Kaution höchstens sein?", "drei Monatsmieten")
        #expect(CardMaker.verified([one, card("Wie hoch darf eine Kaution sein?", "höchstens drei Monatsmieten")], in: text).count == 1)
        #expect(CardMaker.verified([one], in: text, known: [one]).isEmpty)
        #expect(!CardMaker.same(card("Welche Frist gilt für Mieter?", "Drei Monate"), card("Welche Frist gilt für Vermieter?", "Drei Monate")))
    }
    @Test func spreadsAcrossText() {
        #expect(CardMaker.plan(sections: 1, cards: 10).map(\.section) == [0])
        let p = CardMaker.plan(sections: 50, cards: 20)
        #expect(p.first?.section == 0 && p.last?.section == 49 && p.count == 7 && Set(p.map(\.section)).count == 7)
        #expect(CardMaker.plan(sections: 0, cards: 10).isEmpty)
    }
    @Test func queueBringsMissedBack() {
        let cards = (0..<5).map { card("Frage Nummer \($0)", "a") }, ids = cards.map(\.id)
        var q = DrillQueue(cards, now: Date())
        q.answer(false); #expect(q.current == ids[1] && q.waiting[3] == ids[0])
        for _ in 0..<5 { q.answer(true) }
        #expect(q.isDone && q.clean == 4 && q.run == 5 && q.missed == 1)
        q.answer(true); #expect(q.known == 5)
    }
    @Test func queueOrder() {
        let now = day(2026, 1, 10)
        var solid = card("sitzt", "a"), weak = card("wackelt", "b"), later = card("später", "c")
        solid.memory.stability = 100; solid.memory.last = day(2026, 1, 1); solid.memory.due = day(2026, 1, 9)
        weak.memory.stability = 1; weak.memory.last = day(2026, 1, 1); weak.memory.due = day(2026, 1, 2)
        later.memory.stability = 5; later.memory.last = now; later.memory.due = day(2026, 1, 20)
        let new = card("neu", "d"), all = [new, solid, later, weak]
        #expect(DrillQueue(all, now: now).waiting == [weak.id, solid.id, new.id])
        #expect(DrillQueue(all, now: now, all: true).total == 4)
        #expect(CardDeck(title: "x", cards: all).shaky(on: day(2026, 1, 12)) == 2)
    }
}

@Suite struct AnswerTests {
    @Test(arguments: [
        ("drei Monate", "3 Monate"), ("ähm also ich glaube das sind drei Monatsmieten", "Drei Monatsmieten"), ("drei", "3 Monate"), ("zwölf Prozent", "12 %"),
        ("die Mietsicherheit", "Kaution"), ("der Vermietter", "Der Vermieter"), ("Grundbuch", "Das Grundbuch (beim Amtsgericht)"), ("Amtsgericht", "Amtsgericht oder Landgericht"), ("zweitausend Euro", "2.000 €"),
    ]) func right(_ said: String, _ want: String) { #expect(AnswerCheck.check(said, against: want) == .right) }
    @Test(arguments: [("vier Monate", "3 Monate"), ("sieben", "12")]) func wrong(_ said: String, _ want: String) { #expect(AnswerCheck.check(said, against: want) == .wrong) }
    @Test(arguments: [
        ("Nitrit", "Nitrat"), ("Besitzer", "Eigentümer"), ("Hypotonie", "Hypertonie"), ("nicht erlaubt", "erlaubt"), ("Mieter", "Vermieter"), ("Kosten", "Ausgaben"), ("Genehmigung", "Erlaubnis"),
        ("drei oder vier Monate", "3 Monate"), ("das Amt", "Das Grundbuchamt trägt die Vormerkung ein"),
    ]) func unsure(_ said: String, _ want: String) { #expect(AnswerCheck.check(said, against: want) == .unsure) }
    @Test func commands() {
        #expect(AnswerCheck.reply("Weiß ich nicht.", expected: "x") == .pass && AnswerCheck.reply("Keine Ahnung", expected: "x") == .pass)
        #expect(AnswerCheck.reply("Ähm, ich weiß es gerade nicht mehr", expected: "x") == .pass)
        #expect(AnswerCheck.reply("Stopp", expected: "x") == .stop && AnswerCheck.reply("Pause", expected: "Pause") == .answer)
        #expect(AnswerCheck.reply("Wie bitte?", expected: "x") == .again && AnswerCheck.reply(" ", expected: "x") == .silence)
        #expect(AnswerCheck.reply("Nicht vor Ende der Frist", expected: "x") == .answer)
    }
    @Test func readsJudge() {
        #expect(AnswerCheck.parse("Richtig.") == true && AnswerCheck.parse("falsch") == false && AnswerCheck.parse("Nicht richtig") == false && AnswerCheck.parse("richtig oder falsch") == nil && AnswerCheck.parse("") == nil)
    }
}

@Suite struct ExamTests {
    @Test(arguments: ["Klausur Mietrecht", "Matheklausur", "Schulaufgabe Deutsch", "Kurzarbeit BWL", "IHK-Prüfung", "Zwischenprüfung Teil 1", "Abschlussprüfung", "Prüfung", "Mündliche Prüfung", "Vokabeltest", "Englischprüfung", "Klausur Mietvertrag", "Theorieprüfung", "Prüfung LF 5"])
    func exams(_ t: String) { #expect(ExamFinder.isExam(t)) }
    @Test(arguments: ["Testfahrt", "TÜV-Prüfung", "TÜV Prüfung Golf", "Testament besprechen", "Prüfung Heizungsanlage", "Aufzugsprüfung", "Rechnungsprüfung", "Lernen für Klausur", "Klausurtagung", "Prüfungsvorbereitung", "Rückgabe Schulaufgabe", "Corona-Test",
                      "Treffen mit Ex", "Ex-Freundin", "Meine Ex", "Express-Lieferung", "Sehtest", "Text schreiben", "Anmeldung IHK-Prüfung", "Prüfung Nebenkostenabrechnung", "Klausur fällt aus", "Contest", "Protest", "Sicherheitsprüfung"])
    func others(_ t: String) { #expect(!ExamFinder.isExam(t)) }

    private let now = Date(timeIntervalSince1970: 1_767_600_000)
    private func found(_ titles: [String], _ decks: [CardDeck] = [], _ chosen: [String: UUID?] = [:]) -> [Exam] {
        ExamFinder.exams(in: titles.enumerated().map { ($0.element, $0.element, now.addingTimeInterval(Double($0.offset + 1) * 86_400)) }, decks: decks, chosen: chosen, now: now)
    }
    @Test func shortWordsNeedTopic() {
        #expect(found(["Test", "Test neues Rad", "Ex", "Test Mathe", "Ex Geschichte", "Test LF 7"]).map(\.title) == ["Test Mathe", "Ex Geschichte", "Test LF 7"])
        #expect(found(["Test Grundbuch"], [CardDeck(title: "Grundbuch und Notar")]).count == 1)
    }
    @Test func matchesDeck() {
        let a = CardDeck(title: "Lernfeld 5"), b = CardDeck(title: "LF 6 Mietrecht"), m = CardDeck(title: "Mathematik, Brüche")
        let decks = [a, b, m]
        #expect(found(["Schulaufgabe LF5", "Klausur Mietrecht", "Matheklausur", "Mathe Klausur", "Abschlussprüfung", "Klausur LF 9"], decks).map(\.deck) == ([a.id, b.id, m.id, m.id, nil, nil] as [UUID?]))
        #expect(found(["Klausur Mietrecht"], [b, CardDeck(title: "Mietrecht LF 6")]).first?.deck == nil)
    }
    @Test func userChoiceWins() {
        let d = CardDeck(title: "Irgendwas")
        #expect(found(["Abschlussprüfung", "Elterngespräch"], [d], ["Abschlussprüfung": Optional<UUID>.none, "Elterngespräch": d.id]).map(\.title) == ["Elterngespräch"])
        #expect(found(["Abschlussprüfung"], [d], ["Abschlussprüfung": UUID()]).first?.deck == nil)
    }
    @Test func remindsBefore() {
        let e = Exam(id: "a", title: "Klausur", start: day(2026, 1, 12, 8))
        #expect(ExamFinder.reminders(for: e, now: day(2026, 1, 8), calendar: cal).map(\.at) == [day(2026, 1, 9, 17), day(2026, 1, 11, 17)])
        #expect(ExamFinder.reminders(for: e, now: day(2026, 1, 12), calendar: cal).isEmpty)
    }
}
