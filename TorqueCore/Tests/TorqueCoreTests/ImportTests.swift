import XCTest
@testable import TorqueCore

/// Alle Beispiele sind erfunden, der Aufbau folgt den echten Exporten.
final class ImportTests: XCTestCase {
    let day = Date(timeIntervalSince1970: 1_740_000_000)
    func read(_ files: [(String, String)], picked: Bool = true) -> ImportPreview {
        var r = ImportReader()
        for f in files { r.add(name: f.0, data: Data(f.1.utf8), modified: day, picked: picked) }
        return r.finish()
    }
    func ymd(_ d: Date?) -> String { d.map { HabitLogic.key($0) } ?? "" }

    // MARK: Gespräche

    static func node(_ id: String, _ parent: String?, _ children: [String], _ role: String, _ parts: String, extra: String = "", type: String = "text", time: Int = 1_741_000_000) -> String {
        let kids = children.map { "\"\($0)\"" }.joined(separator: ",")
        return """
        "\(id)":{"id":"\(id)","parent":\(parent.map { "\"\($0)\"" } ?? "null"),"children":[\(kids)],"message":{"id":"m-\(id)","author":{"role":"\(role)"},"create_time":\(time).5,"content":{"content_type":"\(type)","parts":[\(parts)]},"recipient":"all"\(extra)}}
        """
    }
    let gpt = """
    [{"title":"Boot, [Farbe] und \\"Lack\\"","create_time":1741000000.1,"update_time":1741000900.2,"current_node":"d","conversation_id":"c-1","mapping":{
    "r":{"id":"r","parent":null,"children":["s"],"message":null},
    \(node("s", "r", ["u"], "system", "\"geheim\"")),
    \(node("u", "s", ["alt", "t"], "user", "{\"content_type\":\"image_asset_pointer\",\"asset_pointer\":\"file-service://x\"},\"Welche Farbe?\"", type: "multimodal_text")),
    \(node("alt", "u", [], "assistant", "\"Verworfen\"")),
    \(node("t", "u", ["h"], "assistant", "\"suche()\"", extra: ",\"recipient\":\"web\"").replacingOccurrences(of: "\"recipient\":\"all\",", with: "")),
    \(node("h", "t", ["d"], "assistant", "\"unsichtbar\"", extra: ",\"weight\":0.0")),
    \(node("d", "h", [], "assistant", "\"Blau.\u{E200}cite\u{E202}turn0\u{E201}\"", extra: ",\"weight\":1.0,\"metadata\":{\"model_slug\":\"modell-x\"}"))}},
    {"title":"leer","conversation_id":"c-2","mapping":{}}, {"title":"kaputt","conversation_id":"c-3","mapping":{"a":nope}}]
    """
    func testChatGPTFollowsCurrentBranch() {
        let p = read([("conversations.json", gpt)])
        XCTAssertEqual(p.chats.count, 1); XCTAssertEqual(p.chats[0].title, "Boot, [Farbe] und \"Lack\""); XCTAssertEqual(p.chats[0].origin, "ChatGPT")
        XCTAssertEqual(p.chats[0].messages.map(\.text), ["[Bild]\n\nWelche Farbe?", "Blau."]); XCTAssertEqual(p.chats[0].messages.map(\.mine), [true, false])
        XCTAssertEqual(p.chats[0].messages[1].model, "modell-x"); XCTAssertEqual(p.chats[0].updated.timeIntervalSince1970, 1_741_000_900.2, accuracy: 0.01)
        XCTAssertEqual(p.problems.count, 1); XCTAssertTrue(p.problems[0].contains("2 Einträge"))
    }
    func testChatGPTWithoutCurrentNodeAndLoops() {
        let p = read([("conversations-000.json", gpt.replacingOccurrences(of: "\"current_node\":\"d\"", with: "\"current_node\":null").replacingOccurrences(of: "\"parent\":null,\"children\":[\"s\"]", with: "\"parent\":\"d\",\"children\":[\"s\"]"))])
        XCTAssertEqual(p.chats.count, 1); XCTAssertFalse(p.chats[0].messages.isEmpty)
    }
    func testClaudeExport() {
        let json = """
        [{"uuid":"k-1","name":"","created_at":"2025-03-04T10:00:00.123456Z","updated_at":"2025-03-04T11:00:00Z","account":{"uuid":"x"},"chat_messages":[
        {"uuid":"a","sender":"human","text":"Wie knote ich einen Palstek?","created_at":"2025-03-04T10:00:01Z","content":[],"attachments":[{"file_name":"seil.txt","extracted_content":"…"}],"files":[]},
        {"uuid":"b","sender":"assistant","text":"alt","created_at":"2025-03-04T10:00:05+00:00","content":[{"type":"thinking","thinking":"hm"},{"type":"text","text":"Erst ein Auge legen."},{"type":"tool_use","name":"x","input":{}},{"type":"text","text":"Dann hindurch."}]}]},
        {"uuid":"k-2","name":"Leer","created_at":"2025-03-04T10:00:00Z","updated_at":"2025-03-04T10:00:00Z","chat_messages":[]}]
        """
        let p = read([("conversations.json", json)]); XCTAssertEqual(p.chats.count, 1); let c = p.chats[0]
        XCTAssertEqual(c.title, "Wie knote ich einen Palstek?"); XCTAssertEqual(c.messages.map(\.text), ["Wie knote ich einen Palstek?\n\n[Anhang: seil.txt]", "Erst ein Auge legen.\n\nDann hindurch."])
        XCTAssertEqual(c.created.timeIntervalSince1970, 1_741_082_400, accuracy: 1); XCTAssertEqual(c.origin, "Claude")
        // Zweimal dasselbe ergibt dieselben IDs, doppelt gewählt bleibt es einmal.
        XCTAssertEqual(read([("conversations.json", json), ("kopie.json", json)]).chats, p.chats)
    }
    func testOtherFilesOfAnExportStayQuiet() {
        XCTAssertEqual(read([("user.json", #"{"id":"u"}"#), ("message_feedback.json", #"[{"id":"f"}]"#), ("index.html", "<html><body>Liste</body></html>")], picked: false), ImportPreview())
        XCTAssertEqual(read([("user.json", #"{"id":"u"}"#), ("seite.html", "<p>x</p>"), ("bild.xyz", "x"), ("krumm.json", "{")]).problems.count, 4)
    }
    func testArraySplitting() {
        func parts(_ s: String) -> [String]? { let d = Data(s.utf8); return ImportJSON.elements(d)?.map { String(decoding: d.subdata(in: $0), as: UTF8.self) } }
        XCTAssertEqual(parts(#" [{"a":"]},\"["} ,[1,2], 3]"#), [#"{"a":"]},\"["} "#, "[1,2]", " 3"]); XCTAssertEqual(parts("[ ]"), []); XCTAssertNil(parts("[{}")); XCTAssertNil(parts("{}")); XCTAssertNil(parts(""))
        let shifted = Data("xx[1,2]".utf8).dropFirst(2); XCTAssertEqual(ImportJSON.elements(shifted)?.map { shifted[$0].count }, [1, 1])
    }

    // MARK: Tagebuch

    func testDayOne() {
        let json = ##"{"metadata":{"version":"1.0"},"entries":[{"uuid":"6B2F","creationDate":"2025-03-04T18:20:00Z","timeZone":"Europe\/Berlin","text":"# Am See\n\nWind 4\\. Schön\\!\n![](dayone-moment:\/\/ABC)","tags":["Segel Tag"],"photos":[{"identifier":"ABC"}]},{"uuid":"7C","creationDate":"2025-03-05T18:20:00Z","text":"![](dayone-moment:\/\/D)"}]}"##
        let p = read([("Journal.json", json)])
        XCTAssertEqual(p.entries.count, 1); XCTAssertEqual(p.entries[0].title, "Am See"); XCTAssertEqual(p.entries[0].text, "# Am See\n\nWind 4. Schön!\n\n#Segel-Tag"); XCTAssertEqual(p.entries[0].date.timeIntervalSince1970, 1_741_112_400)
        XCTAssertEqual(p.problems.count, 1)
    }
    func testAppleJournal() {
        let html = """
        <!DOCTYPE html><html><head><title>x</title><style>.p2 { color: red }</style></head><body><!-- <b> -->
        <div class="pageHeader">Dienstag, 4. März 2025</div><div class="assetGrid"><div class="gridItem assetType_photo"><img src="../Resources/A.heic"><div class="gridItemOverlayHeader">Hafen</div></div></div>
        <div class="title">Erster Wind</div><p class="p2"><span class="s1">Jule &amp; ich<br>am Steg</span></p><p class="p3"></p><p class="p2">Gr&uuml;&#223;e</p></body></html>
        """
        let p = read([("Entries/2025-03-04.html", html)]); XCTAssertEqual(p.entries.count, 1)
        XCTAssertEqual(ymd(p.entries[0].date), "2025-03-04"); XCTAssertEqual(p.entries[0].title, "Erster Wind"); XCTAssertEqual(p.entries[0].text, "Jule & ich\nam Steg\n\nGrüße")
        XCTAssertEqual(ymd(read([("a.html", html.replacingOccurrences(of: "Dienstag, 4. März 2025", with: "Tuesday, March 4, 2025"))]).entries.first?.date), "2025-03-04")
    }
    func testDates() {
        for s in ["2025-03-04", "2025/3/4", "4.3.2025", "04.03.25", "4.3.2025, 12:00 Uhr", "Dienstag, 4. März 2025", "Tuesday, 4 March 2025", "March 4th, 2025", "mardi 4 mars 2025", "martes, 4 de marzo de 2025", "2025年3月4日 火曜日", "4/3/2025"] { XCTAssertEqual(ymd(ImportDate.parse(s)), "2025-03-04", s) }
        XCTAssertEqual(ymd(ImportDate.parse("3/4/2025", monthFirst: true)), "2025-03-04"); XCTAssertEqual(ImportDate.parse("2025-03-04T10:00:00+0200")?.timeIntervalSince1970, 1_741_075_200)
        for s in ["", "31.2.2025", "Einkaufsliste", "2025", "12:30", "99.99.2025", "2025-03-04 25:00"] { XCTAssertNil(ImportDate.parse(s), s) }
    }
    func testCSV() {
        var p = read([("tagebuch.csv", "Datum;Titel;Text\r\n04.03.2025;See;\"Wind; und \"\"Welle\"\"\nzweite Zeile\"\r\n;;ohne Datum\r\n05.03.2025;;Ruhe\r\n")])
        XCTAssertEqual(p.entries.map(\.text), ["Wind; und \"Welle\"\nzweite Zeile", "Ruhe"]); XCTAssertEqual(p.entries.map(\.title), ["See", "Ruhe"]); XCTAssertEqual(p.problems.count, 1)
        p = read([("a.csv", "3/14/2025,Kuchen gebacken\n3/4/2025,Regen")]); XCTAssertEqual(p.entries.map { ymd($0.date) }, ["2025-03-14", "2025-03-04"])
        XCTAssertEqual(read([("b.csv", "a,b\n1,2")]).problems.count, 1); XCTAssertTrue(read([("c.csv", "")]).isEmpty)
    }

    // MARK: Notizen

    func testMarkdownLinksBecomeConnections() {
        let p = read([("V/Boot.md", "---\ntags: x\ncreated: 2025-03-04\n---\nMit [[Leute/Jule#Adresse|ihr]] und ![[plan.png]] am [[Steg]]. [[#Unten]]"), ("V/Jule.md", "Nachbarin"), ("V/Alt/Jule.md", "Andere Jule"), ("V/B/Jule.md", "Nachbarin")])
        XCTAssertEqual(p.markdown.map(\.title), ["Boot", "Jule", "Jule"]); XCTAssertEqual(p.markdown[0].text, "Mit [[Jule|ihr]] und  am [[Steg]]. Unten"); XCTAssertEqual(ymd(p.markdown[0].date), "2025-03-04")
        var g = MemoryGraph(); let steg = MemoryNode(title: "steg", kind: .place, text: "Am See"); g.upsert(steg)
        let made = g.importing(p.notes); g.apply(made.map { ($0, 1) }, deleting: [])
        XCTAssertEqual(g.nodes.map(\.title), ["steg", "Boot", "Jule", "Jule 2"]); XCTAssertEqual(g.nodes[0], steg)
        XCTAssertEqual(Set(g.neighbors(of: p.markdown[0].id).map(\.title)), ["steg", "Jule"]); XCTAssertEqual(g.mergeDuplicates(), [])
        // Zweiter Import ändert nichts, auch wenn inzwischen etwas bearbeitet wurde.
        XCTAssertTrue(g.importing(p.notes).isEmpty); XCTAssertEqual(g.importing(read([("Neu.md", "[[Boot]]")]).notes).first?.links, [p.markdown[0].id])
    }
    func testPlainTextGoesWhereTheUserWants() {
        var p = read([("2025-03-04 Segeln.txt", "Viel Wind"), ("leer.txt", " \n")]); XCTAssertEqual(p.notes.count, 1); XCTAssertTrue(p.journal.isEmpty)
        p.textsAs = .journal; XCTAssertTrue(p.notes.isEmpty); XCTAssertEqual(ymd(p.journal[0].date), "2025-03-04"); XCTAssertEqual(p.journal[0].id, p.texts[0].id)
        XCTAssertEqual(ImportText.decode(Data([0x47, 0x72, 0xFC, 0xDF, 0x65])), "Grüße"); XCTAssertEqual(ImportText.decode(Data([0xFF, 0xFE, 0x41, 0, 0x0D, 0, 0x0A, 0])), "A\n")
    }

    // MARK: ZIP

    let zip = Data(base64Encoded: "UEsDBBQAAAAIAMBjZFr3Tm0LHQAAALgBAAAPAAAAVmF1bHQvU2VnZWxuLm1k880sUYiO9irNSY2NVUhPLchJzCvRU/AdFR3kogBQSwMEFAAAAAAAwGNkWpUjyZsJAAAACQAAAA0AAABWYXVsdC9KdWxlLm1kTmFjaGJhcmluUEsDBBQAAAAIAMBjZFpDv6ajBAAAAAIAAAAYAAAAVmF1bHQvLm9ic2lkaWFuL2FwcC5qc29uq64FAFBLAwQUAAAAAADAY2RaAAAAAAAAAAAAAAAABgAAAFZhdWx0L1BLAwQUAAAACADAY2RaKbsjMgYAAAAEAAAACwAAAC4uL2JvZXNlLm1kK0osLQYAUEsDBBQAAAAIAMBjZFrezKNlBQAAAAMAAAANAAAAX19NQUNPU1gveC5tZCtPTQcAUEsBAhQDFAAAAAgAwGNkWvdObQsdAAAAuAEAAA8AAAAAAAAAAAAAAIABAAAAAFZhdWx0L1NlZ2Vsbi5tZFBLAQIUAxQAAAAAAMBjZFqVI8mbCQAAAAkAAAANAAAAAAAAAAAAAACAAUoAAABWYXVsdC9KdWxlLm1kUEsBAhQDFAAAAAgAwGNkWkO/pqMEAAAAAgAAABgAAAAAAAAAAAAAAIABfgAAAFZhdWx0Ly5vYnNpZGlhbi9hcHAuanNvblBLAQIUAxQAAAAAAMBjZFoAAAAAAAAAAAAAAAAGAAAAAAAAAAAAAACAAbgAAABWYXVsdC9QSwECFAMUAAAACADAY2RaKbsjMgYAAAAEAAAACwAAAAAAAAAAAAAAgAHcAAAALi4vYm9lc2UubWRQSwECFAMUAAAACADAY2Ra3syjZQUAAAADAAAADQAAAAAAAAAAAAAAgAELAQAAX19NQUNPU1gveC5tZFBLBQYAAAAABgAGAGYBAAA7AQAAAAA=")!
    func testZip() throws {
        var r = ImportReader(); r.add(name: "vault.zip", data: zip, modified: day, picked: true); let p = r.finish()
        XCTAssertEqual(p.markdown.map(\.title), ["Segeln", "Jule"]); XCTAssertTrue(p.problems.isEmpty); XCTAssertEqual(ymd(p.markdown[1].date), "2025-03-04"); XCTAssertEqual(p.markdown[0].text.count, 439)
        let e = try ImportZip.entries(in: zip)[0]; XCTAssertThrowsError(try ImportZip.read(e, in: zip, limit: 10)) { XCTAssertEqual($0 as? ImportError, .tooBig) }
        var lie = e; lie.size = 200_000_000; XCTAssertThrowsError(try ImportZip.read(lie, in: zip, limit: .max)); lie.size = 100; XCTAssertThrowsError(try ImportZip.read(lie, in: zip, limit: .max))
        lie = e; lie.locked = true; XCTAssertThrowsError(try ImportZip.read(lie, in: zip, limit: .max)) { XCTAssertEqual($0 as? ImportError, .zipLocked) }
    }
    func testBrokenZipNeverCrashes() {
        for i in 0..<zip.count {
            var r = ImportReader(); r.add(name: "a.zip", data: zip.prefix(i), modified: day, picked: true); _ = r.finish()
            for v in [UInt8(0), 255, UInt8.random(in: 0...255)] {
                var bad = zip; bad[i] = v; r = ImportReader(); r.add(name: "a.zip", data: bad, modified: day, picked: true); _ = r.finish()
            }
        }
    }

    // MARK: Sicherung

    /// Ersatz für AES-GCM: verschleiert und prüft den Zusammenhang.
    func seal(_ d: Data, _ c: Data) -> Data { Data(d.map { $0 ^ 0x5a }) + withUnsafeBytes(of: ImportZip.crc32(d + c).bigEndian) { Data($0) } }
    func open(_ d: Data, _ c: Data) throws -> Data { let p = Data(d.dropLast(4).map { $0 ^ 0x5a }); guard d.count >= 4, seal(p, c) == d else { throw BackupFrames.Failure.damaged }; return p }
    func pack(_ d: Data, step: Int = 700_001) throws -> Data {
        var out = Data(); var w = try BackupFrames.Writer(salt: Data(repeating: 7, count: 16), seal: seal) { out += $0 }
        for i in stride(from: 0, to: d.count, by: step) { try w.write(d[i..<min(i + step, d.count)]) }
        try w.finish(); return out
    }
    func unpack(_ d: Data, _ sizes: [Int]) throws -> Data {
        var at = d.startIndex, out = Data()
        var r = try BackupFrames.Reader(size: d.count, open: open) { n in let p = d[at..<min(at + n, d.endIndex)]; at += p.count; return Data(p) }
        for n in sizes { out += try r.read(n) }
        try r.finish(); return out
    }
    func testBackupFrames() throws {
        let m = BackupFrames.chunk
        for n in [0, 1, m - 1, m, m + 1, 2 * m] {
            let d = Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &* 31) }), file = try pack(d)
            XCTAssertEqual(try unpack(file, [n / 3, n - n / 3]), d); if n > 0 { XCTAssertThrowsError(try unpack(file, [n - 1])) }
            XCTAssertThrowsError(try unpack(file, [n + 1])); XCTAssertThrowsError(try unpack(file.dropLast(), [n]))
        }
        // Am Ende gekürzt, genau an einer Stückgrenze, oder Stücke vertauscht.
        let d = Data(repeating: 1, count: 3 * m), file = try pack(d), head = BackupFrames.magic.count + 16, piece = m + 8
        XCTAssertThrowsError(try unpack(file.prefix(head + 2 * piece), [2 * m]))
        XCTAssertThrowsError(try unpack(file.prefix(head) + file[(head + piece)..<(head + 2 * piece)] + file[head..<(head + piece)] + file.suffix(piece), [3 * m]))
        XCTAssertThrowsError(try unpack(Data("Hallo".utf8), [1])) { XCTAssertTrue($0 is BackupFrames.Failure) }
    }
    func testOnlyOwnBackupsAreCleanedUp() {
        let days = (10...19).map { BackupFiles.name(day: "2025-03-\($0)", tag: "ab12cd") }
        let foreign = [BackupFiles.name(day: "2020-01-01", tag: "ffff00"), "Torque 2020-01-01 ab12cd.torquebackup.pdf", "Urlaub.pdf", "Torque.ipa"]
        XCTAssertEqual(BackupFiles.outdated((days + foreign).shuffled(), tag: "ab12cd", keep: 7), Array(days.prefix(3).reversed()))
    }
}
