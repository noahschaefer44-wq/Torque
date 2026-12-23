import XCTest
@testable import TorqueCore

final class MailTextTests: XCTestCase {
    func b(_ s: String) -> MailPart.Body { .init(data: MailText.base64url(Data(s.utf8))) }

    func testBase64url() {
        for n in 0..<40 { let d = Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &* 251) }); XCTAssertEqual(MailText.data(base64url: MailText.base64url(d)), d) }
        XCTAssertEqual(MailText.base64url(Data([0xfb, 0xff])), "-_8"); XCTAssertEqual(MailText.data(base64url: "-_8="), Data([0xfb, 0xff]))
        XCTAssertNil(MailText.data(base64url: "ä!"))
    }
    func testNestedPlainPreferred() {
        let alt = MailPart(mimeType: "multipart/alternative", parts: [.init(mimeType: "text/plain", body: b("Grüße\r\n\r\n\r\nAlex  ")), .init(mimeType: "text/html", body: b("<b>nein</b>"))])
        let mail = MailPart(mimeType: "multipart/mixed", parts: [alt, .init(mimeType: "text/plain", filename: "a.txt", body: b("Anhang"))])
        XCTAssertEqual(MailText.plainText(from: mail), "Grüße\n\nAlex")
    }
    func testHTMLFallbackAndEmpty() {
        let m = MailPart(mimeType: "multipart/alternative", parts: [.init(mimeType: "text/plain", body: b(" \n")), .init(mimeType: "text/html", body: b("<p>Hallo</p>"))])
        XCTAssertEqual(MailText.plainText(from: m), "Hallo"); XCTAssertEqual(MailText.plainText(from: .init(mimeType: "image/png")), "")
    }
    func testLatin1() {
        let body = MailPart.Body(data: MailText.base64url(Data([0x47, 0x72, 0xfc, 0xdf, 0x65])))
        XCTAssertEqual(MailText.plainText(from: .init(mimeType: "text/plain", headers: [.init(name: "content-type", value: "text/plain; charset=\"ISO-8859-1\"")], body: body)), "Grüße")
    }
    func testDecodesGmailJSON() throws {
        let json = #"{"partId":"","mimeType":"text/plain","filename":"","headers":[{"name":"Subject","value":"X"}],"body":{"size":2,"data":"SGk"}}"#
        let p = try JSONDecoder().decode(MailPart.self, from: Data(json.utf8))
        XCTAssertEqual(MailText.plainText(from: p), "Hi"); XCTAssertEqual(p.header("subject"), "X")
    }
    func testHTML() {
        let h = "<html><head><title>T</title><style>p{a:b}</style></head><body><!-- x > y --><p class=\"a>b\">Hallo&nbsp;&Uuml;ber &amp;lt; 3 < 4</p>\n<ul><li>Eins<li>Zwei</ul>Zeile<br/>Neu<script>if(a<b){}</script> &#8364; &#x41; &foo;</body></html>"
        XCTAssertEqual(MailText.text(fromHTML: h), "Hallo Über &lt; 3 < 4\n\n- Eins\n- Zwei\nZeile\nNeu € A &foo;")
        XCTAssertEqual(MailText.text(fromHTML: "a<b"), "a"); XCTAssertEqual(MailText.text(fromHTML: "<style>x"), "x")
    }
    func testHeaderEncoding() {
        XCTAssertEqual(MailText.encodeHeader("Hello"), "Hello")
        let long = String(repeating: "Prüfung der Heizkosten 👍 ", count: 12).trimmingCharacters(in: .whitespaces)
        let e = MailText.encodeHeader(long)
        for l in e.components(separatedBy: "\r\n ") { XCTAssertLessThanOrEqual(l.utf8.count, 75) }
        XCTAssertEqual(MailText.decodeHeader(e.replacingOccurrences(of: "\r\n", with: "")), long)
        XCTAssertEqual(MailText.decodeHeader("=?iso-8859-1?Q?Gr=FC=DFe_an?= dich =?UTF-8?B?w6Q=?="), "Grüße an dich ä")
    }
    func testAddresses() {
        let r = MailText.addresses("\"Schäfer, N\" <a@b.de>, c@d.de, =?UTF-8?Q?J=C3=B6rg?= <e@f.de>, kaputt, <x y@z>")
        XCTAssertEqual(r.map(\.address), ["a@b.de", "c@d.de", "e@f.de"]); XCTAssertEqual(r.map(\.name), ["Schäfer, N", "", "Jörg"])
    }
    func reply(_ to: String = "Jörg <a@b.de>", _ subject: String = "Frage", _ id: String = "<1@x>", _ refs: String = "<0@x>") throws -> String {
        String(decoding: try MailText.reply(to: to, subject: subject, text: "Hallo Jörg,\nok", inReplyTo: id, references: refs), as: UTF8.self)
    }
    func testReply() throws {
        let m = try reply()
        XCTAssertTrue(m.contains("To: =?UTF-8?B?SsO2cmc=?= <a@b.de>\r\n")); XCTAssertTrue(m.contains("Subject: Re: Frage\r\n"))
        XCTAssertTrue(m.contains("In-Reply-To: <1@x>\r\n")); XCTAssertTrue(m.contains("References: <0@x>\r\n <1@x>\r\n"))
        let body = m.components(separatedBy: "\r\n\r\n")[1]
        XCTAssertEqual(Data(base64Encoded: body, options: .ignoreUnknownCharacters), Data("Hallo Jörg,\r\nok".utf8))
        XCTAssertTrue(try reply("a@b.de", "RE: x").contains("Subject: RE: x\r\n")); XCTAssertTrue(try reply("a@b.de", "AW: x").contains("Subject: AW: x\r\n"))
    }
    func testInjection() throws {
        let m = try reply("\"X\r\nBcc: evil@x.de\" <a@b.de>", "Hi\r\nBcc: evil@x.de\u{0}\u{85}", "<1@x>\r\nBcc: e@x.de", "<0@x>\nX: y")
        let names = m.components(separatedBy: "\r\n\r\n")[0].components(separatedBy: "\r\n").filter { !$0.hasPrefix(" ") }.map { String($0.prefix { $0 != ":" }) }
        XCTAssertEqual(names, ["To", "Subject", "In-Reply-To", "References", "MIME-Version", "Content-Type", "Content-Transfer-Encoding"])
        XCTAssertFalse(m.components(separatedBy: "\r\n\r\n")[0].replacingOccurrences(of: "\r\n", with: "").contains { $0.isNewline })
        XCTAssertThrowsError(try reply("niemand"))
        XCTAssertThrowsError(try reply("a@b.de\r\nBcc: e@x.de"))
    }
    func testNoMessageID() throws {
        let m = try reply("a@b.de", "", "", "")
        XCTAssertFalse(m.contains("In-Reply-To")); XCTAssertFalse(m.contains("References")); XCTAssertTrue(m.contains("Subject: Re:\r\n"))
    }
    func testWeather() {
        XCTAssertEqual(WeatherCode.describe(0, isDay: false).symbol, "moon.stars"); XCTAssertEqual(WeatherCode.describe(63, isDay: true).text, "Regen")
        for c in [0,1,2,3,45,48,51,53,55,56,57,61,63,65,66,67,71,73,75,77,80,81,82,85,86,95,96,97,99] { XCTAssertNotEqual(WeatherCode.describe(c, isDay: true).text, "Unbekannt") }
    }
}
