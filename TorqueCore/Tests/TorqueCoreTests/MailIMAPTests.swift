import XCTest
@testable import TorqueCore

final class MailIMAPTests: XCTestCase {
    func all(_ s: String, chunk: Int = 1_000) throws -> [MailIMAP.Response] {
        var r = MailIMAP.Reader(limit: 10_000), out: [MailIMAP.Response] = []
        let bytes = Array(s.utf8)
        for i in stride(from: 0, to: bytes.count, by: chunk) {
            r.append(Data(bytes[i..<min(i + chunk, bytes.count)]))
            while let n = try r.next() { out.append(n) }
        }
        return out
    }
    func testFetchWithLiteralsInAnyChunkSize() throws {
        let head = "From: a@b.de\r\nSubject: ) {3}\r\n\r\n", body = "Grüße\r\na1 OK falsch\r\n"
        let s = "* 12 FETCH (UID 77 FLAGS (\\Seen $X) INTERNALDATE \"17-Jul-2026 02:44:25 +0200\" BODY[HEADER.FIELDS (FROM SUBJECT)] {\(head.utf8.count)}\r\n\(head) BODY[TEXT]<0> {\(body.utf8.count)}\r\n\(body))\r\na1 OK [READ-ONLY] fertig {5}\r\n"
        for chunk in [1, 2, 7, 1000] {
            let r = try all(s, chunk: chunk)
            XCTAssertEqual(r.count, 2)
            let f = try XCTUnwrap(MailIMAP.fetched(r[0]))
            XCTAssertEqual(f.uid, 77); XCTAssertEqual(f.flags, ["\\seen", "$x"]); XCTAssertEqual(String(decoding: f.header, as: UTF8.self), head)
            XCTAssertEqual(String(decoding: f.body, as: UTF8.self), body); XCTAssertEqual(f.date?.timeIntervalSince1970, 1_784_249_065)
            XCTAssertEqual(r[1].tag, "a1"); XCTAssertEqual(r[1].name, "OK"); XCTAssertEqual(r[1].code, "READ-ONLY")
        }
    }
    func testBodystructureSurvives() throws {
        let r = try all("* 1 FETCH (BODYSTRUCTURE ((\"TEXT\" \"PLAIN\" (\"CHARSET\" \"utf-8\") NIL NIL \"7BIT\" 12 1)(\"TEXT\" \"HTML\" NIL NIL NIL \"BASE64\" 9 1) \"ALTERNATIVE\") UID 5)\r\n")
        XCTAssertEqual(MailIMAP.fetched(r[0])?.uid, 5)
        XCTAssertEqual(r[0].values[0].list[1].list[0].list[1], .text(Data("PLAIN".utf8)))
    }
    func testSearchListAndOther() throws {
        let r = try all("* SEARCH 3 5 9\r\n* SEARCH\r\n* LIST (\\HasNoChildren \\Sent) \"/\" \"Sent Messages\"\r\n* LIST (\\Noselect) \"/\" {5}\r\nA\"B\\C\r\n* LIST () NIL INBOX\r\n* LIST (\\Trash) \"/\" \"[Gmail]/Papierk&APY-rb\"\r\n+ idling\r\n* OK [UIDVALIDITY 42] ok\r\n* BYE tschüss\r\n\r\n")
        XCTAssertEqual(MailIMAP.search(r), [3, 5, 9])
        let boxes = r.compactMap(MailIMAP.mailbox)
        XCTAssertEqual(boxes.map(\.role), [.sent, .other, .inbox, .trash]); XCTAssertEqual(boxes.map(\.selectable), [true, false, true, true])
        XCTAssertEqual(boxes[1].raw, "A\"B\\C"); XCTAssertEqual(boxes[3].name, "[Gmail]/Papierkörb")
        XCTAssertEqual(r[r.count - 2].code, "UIDVALIDITY 42"); XCTAssertEqual(r.last?.name, "BYE")
    }
    func testBrokenInput() throws {
        for bad in ["* 1 FETCH (UID 5\r\n", "* 1 FETCH UID 5)\r\n", "* LIST () \"offen\r\n", "*\r\n", " \r\n", "* 1 FETCH " + String(repeating: "(", count: 200) + "\r\n"] {
            XCTAssertThrowsError(try all(bad), bad)
        }
        XCTAssertThrowsError(try all("* 1 FETCH (BODY[] {99999999999}\r\n")); XCTAssertThrowsError(try all(String(repeating: "x", count: 10_050)))
        XCTAssertEqual(try all("* 1 FETCH (UID 5 BODY[] {50}\r\nkurz").count, 0)
        XCTAssertNil(MailIMAP.fetched(try all("* 1 FETCH (FLAGS ())\r\n")[0])); XCTAssertNil(MailIMAP.fetched(try all("* 1 FETCH\r\n")[0]))
        // Zufällige Bytes dürfen werfen, aber nie abstürzen.
        var g = SystemRandomNumberGenerator()
        let alphabet = Array("(){}[]\"\\ *+a1\r\n<>5NIL".utf8)
        for _ in 0..<3000 {
            var r = MailIMAP.Reader(limit: 500)
            r.append(Data((0..<60).map { _ in alphabet.randomElement(using: &g)! }))
            do { while try r.next() != nil {} } catch {}
        }
    }
    func testQuote() throws {
        XCTAssertEqual(try MailIMAP.quote("a\"b\\"), "\"a\\\"b\\\\\"")
        XCTAssertThrowsError(try MailIMAP.quote("x\r\na2 DELETE INBOX")); XCTAssertThrowsError(try MailIMAP.quote("ü"))
    }
    func testUTF7() {
        for (a, b) in [("Entwürfe", "Entw&APw-rfe"), ("A&B", "A&-B"), ("台北", "&U,BTFw-"), ("👍 ok", "&2D3cTQ- ok"), ("", "")] {
            XCTAssertEqual(MailIMAP.encodeUTF7(a), b); XCTAssertEqual(MailIMAP.decodeUTF7(b), a)
        }
        for broken in ["&", "a&b", "&A-", "&!!-x", "&ü-"] { XCTAssertEqual(MailIMAP.decodeUTF7(broken), broken) }
    }
    func testSMTP() throws {
        var r = MailSMTP.Reader()
        r.append(Data("250-smtp hi\r\n250-AUTH PLAIN LOG".utf8)); XCTAssertNil(try r.next())
        r.append(Data("IN\r\n250 OK\r\n354\r\n".utf8))
        XCTAssertEqual(try r.next(), .init(code: 250, lines: ["smtp hi", "AUTH PLAIN LOGIN", "OK"])); XCTAssertEqual(try r.next()?.code, 354); XCTAssertTrue(r.isDrained)
        for bad in ["hallo\r\n", "99 x\r\n", "2500 x\r\n"] { var q = MailSMTP.Reader(); q.append(Data(bad.utf8)); XCTAssertThrowsError(try q.next()) }
        XCTAssertEqual(MailSMTP.authPlain(user: "a", password: "b"), "AGEAYg==")
        XCTAssertEqual(MailSMTP.dotStuffed(Data(".a\r\n..\r\nb.".utf8)), Data("..a\r\n...\r\nb.\r\n.\r\n".utf8)); XCTAssertEqual(MailSMTP.dotStuffed(Data()), Data("\r\n.\r\n".utf8))
    }
}

final class MailMIMETests: XCTestCase {
    func text(_ s: String) -> String { MailText.plainText(from: MailMIME.parse(Data(s.utf8))) }
    func testMultipart() {
        let m = "Subject: =?utf-8?Q?Gr=C3=BC=C3=9Fe?=\r\n =?utf-8?B?IQ==?=\r\nContent-Type: multipart/mixed;\r\n boundary=\"x=1\"\r\n\r\nVorspann\r\n--x=1\r\nContent-Type: multipart/alternative; boundary=y\r\n\r\n--y\r\nContent-Type: text/plain; charset=iso-8859-15\r\nContent-Transfer-Encoding: Quoted-Printable\r\n\r\nPreis 5 =A4, sch=F6n la=\r\nng\r\n--y\r\nContent-Type: text/html\r\n\r\n<b>nein</b>\r\n--y--\r\n--x=1\r\nContent-Type: text/plain; name*=utf-8''J%C3%A4n.txt\r\nContent-Disposition: attachment\r\n\r\ngeheim\r\n--x=1--\r\nNachspann"
        let p = MailMIME.parse(Data(m.utf8))
        XCTAssertEqual(MailText.plainText(from: p), "Preis 5 €, schön lang"); XCTAssertEqual(MailHeaders(p).subject, "Grüße!")
        XCTAssertEqual(p.parts?[1].filename, "Jän.txt")
    }
    func testBase64AndTruncation() {
        let b = Data("Hällo Welt, wie geht es".utf8).base64EncodedString()
        XCTAssertEqual(text("Content-Transfer-Encoding: base64\n\n" + b.prefix(10) + "\r\n!" + b.dropFirst(10)), "Hällo Welt, wie geht es")
        for n in 0...20 { let d = Data((0..<n).map { UInt8($0 * 11) }); XCTAssertEqual(MailMIME.base64(Array(d.base64EncodedString().utf8)[...]), d) }
        XCTAssertEqual(text("Content-Type: multipart/alternative; boundary=q\r\n\r\n--q\r\nContent-Type: text/plain\r\n\r\nAbgeschn"), "Abgeschn")
        let html = MailMIME.parse(Data("Content-Type: text/html\r\n\r\n<p>Da</p><style>p{color:red".utf8))
        XCTAssertEqual(MailText.plainText(from: html, truncated: true), "Da")
        let long = MailPart(mimeType: "text/plain", body: .init(data: MailText.base64url(Data("Größe ü".utf8.dropLast()))))
        XCTAssertEqual(MailText.plainText(from: long), "Größe")
    }
    func testWindows1252() {
        var d = Data("Content-Type: text/plain; charset=windows-1252\r\n\r\n".utf8); d += [0x84, 0x48, 0x69, 0x93, 0x20, 0x80]
        XCTAssertEqual(MailText.plainText(from: MailMIME.parse(d)), "„Hi“ €")
    }
    func testBrokenMIME() {
        XCTAssertEqual(text(""), ""); XCTAssertEqual(text("nur eine Zeile"), ""); XCTAssertEqual(text("A: b\n\nLF reicht"), "LF reicht")
        XCTAssertEqual(text("Content-Type: multipart/mixed\r\n\r\nohne Grenze"), "")
        XCTAssertEqual(MailMIME.quotedPrintable(Array("a=ZZ b= \r\nc=".utf8)[...]), Data("a=ZZ bc".utf8))
        // Sich selbst enthaltende Teile dürfen weder Stapel noch Speicher sprengen.
        _ = MailMIME.parse(Data(String(repeating: "Content-Type: multipart/mixed; boundary=z\r\n\r\n--z\r\n", count: 500).utf8))
        _ = MailMIME.parse(Data(("Content-Type: multipart/mixed; boundary=z\r\n\r\n" + String(repeating: "--z\r\n\r\nx\r\n", count: 5000)).utf8))
        var g = SystemRandomNumberGenerator()
        for _ in 0..<2000 { let p = MailMIME.parse(Data((0..<80).map { _ in Array("=-:; \r\n\"az".utf8).randomElement(using: &g)! })); _ = MailText.plainText(from: p); _ = MailHeaders(p) }
    }
    func testCompose() throws {
        let id = UUID(), d = try MailText.compose(from: "Jörg \"J\"\r\nBcc: x@y.de <a@b.de>", to: "c@d.de", subject: "Hi\r\nBcc: x@y.de", text: "A\n.\nB", date: Date(timeIntervalSince1970: 0), id: id)
        let p = MailMIME.parse(d), names = p.headers!.map(\.name)
        XCTAssertEqual(names, ["From", "Date", "Message-ID", "To", "Subject", "MIME-Version", "Content-Type", "Content-Transfer-Encoding"])
        XCTAssertEqual(MailText.addresses(p.header("From")!).map(\.address), ["a@b.de"]); XCTAssertEqual(MailText.plainText(from: p), "A\n.\nB")
        XCTAssertEqual(p.header("Message-ID"), "<\(id.uuidString.lowercased())@b.de>")
        XCTAssertThrowsError(try MailText.compose(from: "kaputt", to: "c@d.de", subject: "", text: "")); XCTAssertThrowsError(try MailText.compose(to: "", subject: "", text: ""))
    }
}
