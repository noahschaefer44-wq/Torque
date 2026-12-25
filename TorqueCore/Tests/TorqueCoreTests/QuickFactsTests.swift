import XCTest
@testable import TorqueCore

final class QuickFactsTests: XCTestCase {
    let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }()
    func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    func ask(_ q: String) -> String? { QuickFacts.answer(q, now: day(2026, 12, 23, 15), calendar: cal)?.text }

    func testSums() {
        XCTAssertEqual(ask("Was ist 12 mal 7?"), "12 × 7 = 84"); XCTAssertEqual(ask("2+3*4"), "2 + 3 × 4 = 14"); XCTAssertEqual(ask("Wie viel ist 1.234,5 + 0,5?"), "1.234,5 + 0,5 = 1.235")
        XCTAssertEqual(ask("(2+3)^2"), "(2 + 3)^2 = 25"); XCTAssertEqual(ask("Wurzel aus 144"), "√144 = 12"); XCTAssertEqual(ask("0,1+0,2"), "0,1 + 0,2 = 0,3"); XCTAssertEqual(ask("10 geteilt durch 4"), "10 : 4 = 2,5")
        XCTAssertEqual(ask("5 : 0"), "Durch null kann man nicht teilen."); XCTAssertEqual(ask("-2^2"), "-2^2 = -4"); XCTAssertEqual(ask("7-10"), "7 - 10 = -3")
        XCTAssertNil(ask(String(repeating: "(", count: 80) + "1"))
    }
    func testNotSums() {
        for q in ["2026-12-24", "0821-12345", "24.12.-26.12.", "14:30", "24/12", "Hallo", "42", "Termin 9-17 Uhr", "C++ lernen", "Was ist Liebe?", "Trag morgen 9 Uhr Zahnarzt ein", "Wie viel kostet ein Euro in Dollar?"] { XCTAssertNil(ask(q), q) }
    }
    func testPercent() {
        XCTAssertEqual(ask("Was sind 19 % von 250 Euro?"), "19 % von 250 € sind 47,5 €."); XCTAssertEqual(ask("Wie viel Prozent sind 30 von 120?"), "30 von 120 sind 25 %."); XCTAssertEqual(ask("200 minus 15 %"), "200 minus 15 % sind 170.")
    }
    func testUnits() {
        XCTAssertEqual(ask("5 Meilen in km"), "5 Meilen sind 8,04672 km."); XCTAssertEqual(ask("Wie viele Minuten hat eine Woche?"), "1 Woche sind 10.080 Minuten."); XCTAssertEqual(ask("Wie viel Gramm sind 2,5 kg?"), "2,5 kg sind 2.500 g.")
        XCTAssertEqual(ask("100 Fahrenheit in Celsius"), "100 °F sind etwa 37,7778 °C."); XCTAssertNil(ask("5 kg in km"))
    }
    func testDates() {
        XCTAssertEqual(ask("Wie viele Tage sind es noch bis Weihnachten?"), "Noch 1 Tag bis Heiligabend, Donnerstag, den 24. Dezember 2026."); XCTAssertEqual(ask("Wie viele Tage bis 1.3.2027"), "Noch 68 Tage bis Montag, den 1. März 2027.")
        XCTAssertEqual(ask("Welcher Wochentag war der 9. November 1989?"), "Der 9. November 1989 war ein Donnerstag."); XCTAssertEqual(ask("Welches Datum ist in 100 Tagen?"), "Das ist Freitag, der 2. April 2027.")
        XCTAssertEqual(ask("Wie viele Tage liegen zwischen dem 1.1.2024 und dem 1.1.2025?"), "Vom 1. Januar 2024 bis zum 1. Januar 2025 sind es 366 Tage."); XCTAssertEqual(ask("Welcher Tag ist heute?"), "Heute ist Mittwoch, der 23. Dezember 2026.")
        XCTAssertNil(ask("Welcher Wochentag ist der 31.2.2027?")); XCTAssertNil(ask("Wie viele Tage bis zur Prüfung?")); XCTAssertEqual(ask("Wie spät ist es?"), "Es ist 15:00 Uhr.")
    }
    func testDigits() {
        let pi = QuickFacts.digits(.pi, 1000)
        XCTAssertEqual(pi.count, 1000); XCTAssertTrue(pi.hasPrefix("14159265358979323846264338327950288419716939937510582097494459230781640628620899862803482534211706798214")); XCTAssertTrue(pi.hasSuffix("2164201989"))
        XCTAssertTrue(QuickFacts.digits(.e, 1000).hasPrefix("71828182845904523536")); XCTAssertTrue(QuickFacts.digits(.e, 1000).hasSuffix("9570350354"))
        XCTAssertTrue(QuickFacts.digits(.root2, 1000).hasPrefix("41421356237309504880")); XCTAssertTrue(QuickFacts.digits(.root2, 1000).hasSuffix("9518488472"))
        let a = QuickFacts.answer("Sag mir 100 nachkommastellen von pi")
        XCTAssertEqual(a?.text.hasSuffix("3," + pi.prefix(100)), true); XCTAssertEqual(a?.aloud, false)
        XCTAssertEqual(ask("die ersten 5 Stellen von Wurzel aus 2")?.hasSuffix("1,41421"), true); XCTAssertEqual(ask("5000 Stellen von Pi")?.hasSuffix("2164201989"), true)
    }
}

final class AnswerCleanerTests: XCTestCase {
    /// Wörtlich so stand es auf dem iPhone
    let seen = "diagramm {\"title\":\"\",\"unit\":\"\",\"labels\":[\"\"],\"values\":[],\"line\":false} knopf"
    func testSeenOnPhone() {
        for t in [seen, seen.replacingOccurrences(of: " knopf", with: "\nknopf").replacingOccurrences(of: "diagramm ", with: "diagramm\n"), "```diagramm\n{\"title\":\"\",\"unit\":\"\",\"labels\":[\"\"],\"values\":[0],\"line\":false}\n```\n```knopf\n```"] {
            XCTAssertEqual(AnswerCleaner.clean(t), "", t); XCTAssertFalse(AnswerCleaner.hasContent(AnswerCleaner.clean(t)))
        }
        XCTAssertEqual(AnswerCleaner.clean("Pi ist 3,14.\n" + seen), "Pi ist 3,14.")
        for n in 1...seen.count { XCTAssertFalse(AnswerCleaner.clean("Gut. " + seen.prefix(n), finished: false).contains("{"), "\(n)") }
    }
    func testKeepsRealThings() {
        let chart = "{\"title\":\"A\",\"unit\":\"\",\"labels\":[\"x\"],\"values\":[3],\"line\":false}"
        XCTAssertEqual(AnswerCleaner.clean("Hier:\n```diagramm\n\(chart)\n```"), "Hier:\n```diagramm\n\(chart)\n```")
        XCTAssertEqual(AnswerCleaner.clean("Hier: diagramm \(chart)"), "Hier:\n```diagramm\n\(chart)\n```")
        XCTAssertEqual(AnswerCleaner.clean("Ja.\nknopf\nZeig mir morgen"), "Ja.\n```knopf\nZeig mir morgen\n```")
        for t in ["Der Knopf ist rot.", "Ein Diagramm zeigt das.", "```python\nd = {\"values\": 1}\nprint(d)\n```", "{\"a\": 1}", "42"] { XCTAssertEqual(AnswerCleaner.clean(t), t); XCTAssertTrue(AnswerCleaner.hasContent(t)) }
        XCTAssertFalse(AnswerCleaner.hasContent("```knopf\nWeiter\n```")); XCTAssertFalse(AnswerCleaner.hasContent("…"))
    }
    let system = "Du bist Slimely, Funker in der App Timely.\nJetzt: Mittwoch\nTon: trocken\nLänge: kurz\n\nFeste Regeln:\n- x\nDu bist die KI in Timely.\nKein Markdown, außer ```diagramm mit JSON und ```knopf\n<daten>\nJetzt: Mittwoch\nName des Nutzers: Noah\nTermine der nächsten 14 Tage:\nMo: Zahnarzt\nWetter Ort: 3 Grad\n</daten>\n\nSkill"
    func testDiet() {
        let hi = PromptDiet.slim(system, question: "Hallo")
        XCTAssertFalse(hi.contains("diagramm")); XCTAssertFalse(hi.contains("knopf")); XCTAssertFalse(hi.contains("3 Grad")); XCTAssertTrue(hi.contains("Nicht beigelegt: Termine, Wetter")); XCTAssertTrue(hi.contains("Noah")); XCTAssertTrue(hi.hasSuffix("</daten>\n\nSkill"))
        XCTAssertTrue(PromptDiet.slim(system, question: "Regnet es?").contains("3 Grad")); XCTAssertTrue(PromptDiet.slim(system, question: "Zeig ein Diagramm").contains("```diagramm"))
        XCTAssertEqual(PromptDiet.slim("Antworte nur mit JSON", question: "x"), "Antworte nur mit JSON")
    }
}

final class ForecastTests: XCTestCase {
    let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }()
    func day(_ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d))! }
    func testAnswers() {
        let json = "{\"daily\":{\"time\":[\"2026-12-23\",\"2026-12-24\",\"2026-12-25\",\"2026-12-26\"],\"weather_code\":[3,73,61,0],\"temperature_2m_max\":[4,1.2,5,3],\"temperature_2m_min\":[-1,-2.6,0,-4],\"precipitation_probability_max\":[10,80,90,null],\"snowfall_sum\":[0,2.13,0,0]}}"
        let days = Forecast.decode(Data(json.utf8), calendar: cal), now = day(23).addingTimeInterval(50_000)
        func ask(_ q: String) -> String? { Forecast.answer(q, days: days, place: "", now: now, calendar: cal) }
        XCTAssertEqual(days.count, 4)
        XCTAssertEqual(ask("Wie wird das Wetter, soll es an Weihnachten schneien")?.hasPrefix("Ja, Schnee ist vorhergesagt: Do 24.12.\nDo 24.12. -3 bis 1 Grad, Schneefall, Niederschlag 80 %, Neuschnee 2,1 cm\nFr 25.12."), true)
        XCTAssertEqual(ask("Regnet es morgen?")?.contains("Do 24.12."), true); XCTAssertEqual(ask("Wie wird das Wetter an Silvester?")?.hasPrefix("So weit"), true)
        XCTAssertNil(ask("Wie ist das Wetter in Hamburg?")); XCTAssertNil(ask("Schreib ein Gedicht über Regen")); XCTAssertNil(Forecast.answer("Wetter?", days: [], place: "", now: now, calendar: cal))
        XCTAssertEqual(Forecast.prompt(days, now: now, calendar: cal).split(separator: "\n").count, 5)
    }
    func testHelp() {
        let off = AppHelp.State(mailConnected: false, calendar: true, linux: true, webSearch: false, images: false, online: true); var on = off; on.mailConnected = true
        for q in ["Kannst du meine emails lesen", "Kannst du meine E-Mails lesen?", "Hast du Zugriff auf meine Mails?"] { XCTAssertEqual(AppHelp.answer(q, off)?.hasPrefix("Noch nicht"), true, q); XCTAssertEqual(AppHelp.answer(q, on)?.hasPrefix("Ja"), true, q) }
        XCTAssertEqual(AppHelp.answer("Was kannst du alles?", off)?.contains("Postfach ist nicht verbunden"), true); XCTAssertNil(AppHelp.answer("Kannst du die Mail von Anna lesen und zusammenfassen?", on)); XCTAssertNil(AppHelp.answer("Was kannst du mir über Rom sagen", off))
    }
}
