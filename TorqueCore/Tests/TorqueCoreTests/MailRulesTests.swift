import XCTest
@testable import TorqueCore

final class MailRulesTests: XCTestCase {
    func h(_ from: String = "Lena Kern <lena@kern.de>", to: String = "Ich <max.muster@gmail.com>", _ extra: [String: String] = [:]) -> MailHeaders {
        MailHeaders(MailPart(mimeType: nil, headers: [.init(name: "From", value: from), .init(name: "To", value: to), .init(name: "Subject", value: "Samstag")] + extra.map { .init(name: $0.key, value: $0.value) }))
    }
    let mine: Set<String> = ["maxmuster@googlemail.com"]
    func ask(_ t: String, _ head: MailHeaders? = nil, answered: Bool = false) -> String? { MailWaiting.question(head ?? h(), text: t, mine: mine, answered: answered) }

    func testWaiting() {
        XCTAssertEqual(ask("Hallo Max,\n\nkommst du am Samstag mit? Wir fahren um 9.\n\nLena"), "kommst du am Samstag mit?")
        XCTAssertEqual(ask("Bitte gib mir bis Freitag Bescheid."), "Bitte gib mir bis Freitag Bescheid."); XCTAssertNotNil(ask("Please let me know if that works."))
        XCTAssertNotNil(ask("Können Sie den Termin bestätigen?", h("Herr Bau <bau@firma.de>", to: "x@y.de, max.muster+arbeit@gmail.com")))
    }
    func testNotWaiting() {
        XCTAssertNil(ask("Kommst du?", answered: true)); XCTAssertNil(ask("Danke, alles erledigt."))
        XCTAssertNil(ask("Kommst du?", h(to: "andere@x.de"))); XCTAssertNil(ask("Kommst du?", h(to: "andere@x.de", ["Cc": "max.muster@gmail.com"])))
        XCTAssertNil(ask("Kommst du?", h("Max <maxmuster@gmail.com>")))
        for a in ["noreply@x.de", "shop-noreply@x.de", "newsletter@x.de", "info@x.de", "support+123@x.de", "kaputt"] { XCTAssertNil(ask("Kennst du schon das?", h(a)), a) }
        for e in [["List-Id": "<l.x.de>"], ["List-Unsubscribe": "<https://x.de>"], ["Precedence": "bulk"], ["Auto-Submitted": "auto-replied"]] { XCTAssertNil(ask("Kommst du?", h("a@b.de", e))) }
        XCTAssertNotNil(ask("Kommst du?", h("a@b.de", ["Auto-Submitted": "no"])))
        XCTAssertNil(ask("Siehe https://x.de/a?b=c und mehr.")); XCTAssertNil(ask("Haben Sie noch Fragen?")); XCTAssertNil(ask("Danke dir.\n\nAm 3. Mai 2026 um 10:00 schrieb\nMax <m@x.de>:\n> Kommst du?"))
        XCTAssertNil(ask("Passt.\n-- \nSchon gewusst?")); XCTAssertNil(ask("Passt.\n\nVon: Max\nGesendet: Montag\nKommst du?")); XCTAssertNil(ask(""))
    }
    func testRules() throws {
        XCTAssertNil(MailRule(sender: "quatsch", folder: "A")); XCTAssertNil(MailRule(sender: "a@b.de", folder: " \n")); XCTAssertNil(MailRule(sender: "@", folder: "A"))
        let d = try XCTUnwrap(MailRule(sender: " @Shop.de ", folder: "Shop\r\nX")), a = try XCTUnwrap(MailRule(sender: "chef@shop.de", folder: "Chef"))
        XCTAssertEqual(d.folder, "Shop X")
        XCTAssertTrue(d.matches("a@SHOP.de")); XCTAssertTrue(d.matches("a@mail.shop.de")); XCTAssertFalse(d.matches("a@meinshop.de")); XCTAssertFalse(d.matches("shop.de")); XCTAssertFalse(d.matches("shop.de@evil.com"))
        XCTAssertEqual(MailRule.first(in: [d, a], for: "chef@shop.de")?.folder, "Chef"); XCTAssertNil(MailRule.first(in: [d, a], for: ""))
    }
    func testUnsubscribe() {
        func u(_ v: String, _ post: String = "") -> MailUnsubscribe? { .read(h("a@b.de", ["List-Unsubscribe": v, "List-Unsubscribe-Post": post])) }
        let one = "List-Unsubscribe=One-Click", web = URL(string: "https://x.de/u?i=1")!
        XCTAssertEqual(u("<mailto:u@x.de>, <https://x.de/u?i=1>", one), .oneClick(web)); XCTAssertEqual(u("<https://x.de/u?i=1>"), .page(web))
        XCTAssertEqual(u("<mailto:u@x.de?subject=Ab%20melden%0D%0ABcc:%20e@x.de&bcc=e@x.de&body=ok>, <https://x.de/u?i=1>"), .mail(to: "u@x.de", subject: "Ab melden Bcc: e@x.de", body: "ok"))
        for bad in ["<http://x.de/u>", "<https://192.168.0.1/u>", "<https://fritz.box/u>", "<https://localhost/u>", "<https://a:b@x.de/u>", "<https://x.de:8443/u>", "<https://[::1]/u>", "<javascript:alert(1)>", "", "kaputt", "<mailto:>", "<mailto:a@b.de,c@d.de>"] { XCTAssertNil(u(bad, one), bad) }
    }
    /// Senden darf nur die Oberfläche auslösen.
    func testOnlyScreensCreateSendTap() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Timely")
        guard let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil) else { return }
        for case let f as URL in files where f.pathExtension == "swift" && !f.path.contains("/Timely/Screens/") {
            let code = try String(contentsOf: f, encoding: .utf8).components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            XCTAssertFalse(code.contains("SendTap("), f.lastPathComponent); XCTAssertFalse(code.contains("SendTap.init"), f.lastPathComponent)
        }
    }
}

final class MailFindsTests: XCTestCase {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }
    func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))! }
    /// Eingang immer am Mittwoch, 23.12.2026.
    func find(_ s: String, _ t: String) -> [MailFind] { MailFinds.find(subject: s, text: t, received: day(2026, 12, 23, 11), calendar: cal) }
    func only(_ k: MailFind.Kind, _ s: String, _ t: String, line: UInt = #line) throws -> MailFind {
        let all = find(s, t)
        XCTAssertEqual(all.map(\.kind), [k], line: line)
        let f = try XCTUnwrap(all.first, line: line)
        XCTAssertFalse(f.quote.isEmpty, line: line)
        return f
    }
    func testCodes() throws {
        XCTAssertEqual(try only(.code, "Dein Anmeldecode", "Hallo,\n\nDein Code lautet:\n\n482913\n\nEr gilt 10 Minuten.").code, "482913")
        XCTAssertEqual(try only(.code, "Sign in to Example", "Your verification code is 113 204. It expires in 10 minutes.").code, "113 204")
        XCTAssertEqual(try only(.code, "Google", "G-482913 ist dein Bestätigungscode.").code, "G-482913")
        XCTAssertEqual(try only(.code, "Confirm your login", "Enter this code: K7QP2X").code, "K7QP2X")
    }
    func testNoCodes() {
        for t in ["Mit dem Rabattcode SAVE2026 sparst du 20 %.", "Der Fehlercode 404123 trat auf.", "Dein Bestätigungscode kommt per SMS.", "Bestätigungscode 111222 oder 333444", "Unser Code of Conduct gilt seit 2024."] {
            XCTAssertFalse(find("Anmelden", t).contains { $0.kind == .code }, t)
        }
    }
    func testAppointments() throws {
        let a = try only(.appointment, "Terminbestätigung", "Ihr Termin ist am Donnerstag, den 14. Januar 2027 um 15:30 Uhr in der Praxis.")
        XCTAssertEqual(a.date, day(2027, 1, 14, 15, 30)); XCTAssertTrue(a.hasTime); XCTAssertTrue(a.dateIsWritten)
        let b = try only(.appointment, "Besichtigung", "Die Besichtigung findet am 5.1. um 9 Uhr statt.")
        XCTAssertEqual(b.date, day(2027, 1, 5, 9)); XCTAssertFalse(b.dateIsWritten)
        XCTAssertEqual(try only(.appointment, "Project meeting", "The meeting is scheduled for January 12, 2027 at 3:15 pm.").date, day(2027, 1, 12, 15, 15))
        XCTAssertEqual(try only(.appointment, "Einladung", "Datum: 08.01.2027\nUhrzeit: 18:00 Uhr").date, day(2027, 1, 8, 18))
        XCTAssertFalse(try only(.appointment, "Info", "Der Besprechungstermin ist am 8. Januar 2027.").hasTime)
    }
    func testNoAppointments() {
        for t in ["Unser Termin am 3.12.2026 war schön.", "Der Termin am 14.01.2027 um 15 Uhr entfällt.", "Wir haben vom 24.12.2026 bis 06.01.2027 geschlossen.", "Der Termin ist am 31.02.2027.", "Treffen wir uns bald?", "Version 1.2.3 ist da."] {
            XCTAssertEqual(find("Hallo", t), [], t)
        }
    }
    func testDeadlines() throws {
        let a = try only(.deadline, "Unterlagen", "Bitte senden Sie die Unterlagen bis spätestens zum 15.01.2027 zurück.")
        XCTAssertEqual(a.date, day(2027, 1, 15)); XCTAssertEqual(a.quote, "Bitte senden Sie die Unterlagen bis spätestens zum 15.01.2027 zurück.")
        XCTAssertEqual(try only(.deadline, "Form", "Please reply by January 8.").title, "Antwort bis")
        XCTAssertEqual(try only(.deadline, "Kurs", "Anmeldeschluss: 10. Januar 2027").date, day(2027, 1, 10))
    }
    func testParcels() throws {
        let a = try only(.parcel, "Dein Paket ist unterwegs", "Dein DHL Paket wird voraussichtlich am 28.12.2026 zugestellt.\nSendungsnummer: 00340434161094021501")
        XCTAssertEqual(a.date, day(2026, 12, 28)); XCTAssertEqual(a.code, "00340434161094021501")
        XCTAssertEqual(try only(.parcel, "Hermes", "Deine Sendung kommt morgen zwischen 10:30 und 13:30 Uhr.").date, day(2026, 12, 24))
        let c = try only(.parcel, "Your order", "Your package will be delivered on Monday.")
        XCTAssertEqual(c.date, day(2026, 12, 28)); XCTAssertFalse(c.dateIsWritten)
        XCTAssertNil(try only(.parcel, "Your order has shipped", "Your package is on its way.").date)
        XCTAssertEqual(find("DHL", "Dein Paket wurde heute zugestellt."), [])
    }
    func testInvoices() throws {
        let a = try only(.invoice, "Ihre Rechnung Nr. 4711", "Zwischensumme 100,00 €\nMwSt 19,00 €\nRechnungsbetrag: 1.119,00 €\nBitte überweisen Sie den Betrag bis zum 10.01.2027.")
        XCTAssertEqual(a.amount, "1.119,00 €"); XCTAssertEqual(a.date, day(2027, 1, 10))
        let b = try only(.invoice, "Invoice INV-22", "Subtotal $10.00\nAmount due: $12.99\nDue date: January 20, 2027")
        XCTAssertEqual(b.amount, "$12.99"); XCTAssertEqual(b.date, day(2027, 1, 20))
        XCTAssertNil(try only(.invoice, "Deine Rechnung", "Artikel A 5,00 €\nArtikel B 7,00 €").amount)
        XCTAssertNil(try only(.invoice, "Deine Rechnung", "Du findest sie im Anhang.").amount)
        XCTAssertEqual(find("Angebote", "Nur heute 9,99 € statt 19,99 €."), [])
    }
    func testSubscriptions() throws {
        let a = try only(.subscription, "Dein Konto", "Dein Abo verlängert sich am 01.02.2027 für 9,99 € im Monat.")
        XCTAssertEqual(a.date, day(2027, 2, 1)); XCTAssertEqual(a.amount, "9,99 €"); XCTAssertEqual(a.title, "Abo verlängert sich")
        XCTAssertEqual(try only(.subscription, "Reminder", "Your free trial ends on January 3, 2027.").title, "Abo endet")
        XCTAssertEqual(find("News", "Du hast unseren Newsletter abonniert."), [])
    }
    func testQuotedHistoryIgnoredAndSize() {
        XCTAssertEqual(find("Re: Termin", "Vielen Dank für die schnelle Rückmeldung, das passt mir sehr gut.\n\nAm 20.12.2026 um 10:00 schrieb Max <m@x.de>:\n> Termin am 14.01.2027 um 15 Uhr?"), [])
        XCTAssertEqual(find("", ""), [])
        let t = Date()
        _ = find("Rechnung", String(repeating: "Termin 1.1. Code 12 bis 3 4,5 € am ", count: 3000)); _ = find("x", String(repeating: "1", count: 50_000)); _ = find("x", String(repeating: "a b. C ", count: 7000))
        XCTAssertLessThan(Date().timeIntervalSince(t), 20)
    }
}
