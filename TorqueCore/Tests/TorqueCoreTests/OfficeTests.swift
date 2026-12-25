import XCTest
@testable import TorqueCore

/// Mit OFFICE_OUT=<Ordner> landen die Dateien dort, um sie mit LibreOffice anzusehen.
final class OfficeTests: XCTestCase {
    private func keep(_ data: Data, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["OFFICE_OUT"] else { return }
        try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }
    private func part(_ data: Data, _ name: String) throws -> String {
        String(decoding: try XCTUnwrap(OfficeZip.open(data).read(name)), as: UTF8.self)
    }
    private func wellFormed(_ data: Data) throws {
        for e in try ImportZip.entries(in: data) where e.name.hasSuffix(".xml") || e.name.hasSuffix(".rels") { XCTAssertNoThrow(try XMLMap(ImportZip.read(e, in: data, limit: 10_000_000)), e.name) }
    }
    static let text = """
    Klar: ```json
    {"title":"Wartungsplan Heizung & Lüftung","subtitle":"Drei Häuser, ein Winter","blocks":[
    {"kind":"text","text":"Die Anlagen sind zwischen 9 und 22 Jahre alt. **Die älteste fällt zuerst aus**, deshalb steht sie oben.\\n\\nAlle Preise sind Angebote vom Oktober und gelten bis Jahresende."},
    {"kind":"heading","level":1,"text":"Reihenfolge"},
    {"kind":"list","numbered":true,"items":["Brenner im Hinterhaus reinigen und die Donaudampfschifffahrtsgesellschaft als Mieter vorher benachrichtigen, weil das Warmwasser zwei Stunden fehlt","Filter tauschen","Druck prüfen"]},
    {"kind":"heading","level":2,"text":"Was es kostet"},
    {"kind":"table","columns":["Arbeit","Haus","Kosten"],"rows":[["Brenner reinigen","Hinterhaus","1.240,00 €"],["Filter <groß>","Vorderhaus","86,50 €"],["Druck prüfen, Ausdehnungsgefäß füllen und Protokoll für die Eigentümer schreiben","Neubau","0 €"]]},
    {"kind":"heading","level":3,"text":"Nicht vergessen"},
    {"kind":"list","items":["Schlüssel für den Keller","Zählerstand notieren"]},
    {"kind":"list","numbered":true,"items":["Neue Liste beginnt bei eins"]},]}
    ```
    """
    func testWordAndHTML() throws {
        guard case .text(let plan) = try OfficePlan.parse(Self.text, kind: .word) else { return XCTFail() }
        XCTAssertEqual(plan.blocks.count, 8)
        let file = OfficeWord.file(plan, tone: .moss)
        try wellFormed(file)
        XCTAssertTrue(try part(file, "word/document.xml").contains("Filter &lt;groß&gt;"))
        XCTAssertTrue(try part(file, "word/document.xml").contains("<w:rPr><w:b/></w:rPr><w:t xml:space=\"preserve\">Die älteste"))
        try keep(file, "text.docx"); try keep(Data(OfficeHTML.page(plan, tone: .moss).utf8), "text.html")
        XCTAssertEqual(try JSONDecoder().decode(OfficePlan.self, from: JSONEncoder().encode(OfficePlan.text(plan))), .text(plan))
    }
    func testPlanIsStrict() {
        func why(_ s: String, _ k: OfficeKind) -> String { do { _ = try OfficePlan.parse(s, kind: k); return "" } catch { return error.localizedDescription } }
        XCTAssertTrue(why("Gerne!", .word).contains("JSON"))
        XCTAssertTrue(why(#"{"title":"A","blocks":[{"kind":"video"}]}"#, .word).contains("video"))
        XCTAssertTrue(why(#"{"title":"A","blocks":[{"kind":"table","columns":["a"],"rows":[["1","2"]]}]}"#, .word).contains("2 Werte"))
        XCTAssertTrue(why(#"{"title":"A","sheets":[{"name":"x","columns":[{"title":"a"}],"rows":[["=WEBSERVICE(\"http://x\")"]]}]}"#, .excel).contains("nicht erlaubt"))
        XCTAssertTrue(why(#"{"title":"A","sheets":[{"name":"x","columns":[{"title":"a"}],"rows":[["=A2+1"]]}]}"#, .excel).contains("sich selbst"))
        XCTAssertTrue(why(#"{"title":"A","sheets":[{"name":"x","columns":[{"title":"a"}],"rows":[["=cmd|' /C calc'!A0"]]}]}"#, .excel).contains("gehört in keine Formel"))
        XCTAssertEqual(OfficePlan.fileName("../../etc: Plan/2026?"), "etc Plan 2026")
    }
    static let sheet = #"""
    {"title":"Nebenkosten","sheets":[{"name":"Kosten","columns":[{"title":"Posten","format":"text"},{"title":"Netto","format":"euro"},{"title":"Steuer","format":"percent"},{"title":"Brutto","format":"euro"},{"title":"Fällig","format":"date"}],
    "rows":[["Müll",412.5,0.19,"=RUNDEN(B{row}*(1+C{row});2)","2026-12-24"],["Hausmeister","1.200,00 €",0.19,"=ROUND(B{row}*(1+C{row}),2)","15.01.2027"],["Grundsteuer",860,0,"=B{row}*(1+C{row})",""]],"total":["Summe","=SUM(B2:B{last})","","=SUM(D2:D{last})",""]},
    {"name":"Je Wohnung","columns":[{"title":"Wohnung","format":"text"},{"title":"Fläche","format":"number"},{"title":"Anteil","format":"euro"}],"rows":[["EG",61.5,"=Kosten!D$5*B{row}/SUM(B$2:B$3)"],["OG",84,"=WENN(B{row}>70;Kosten!D$5*B{row}/SUMME(B$2:B$3);0)"]]}]}
    """#
    func testExcel() throws {
        guard case .sheet(let plan) = try OfficePlan.parse(Self.sheet, kind: .excel) else { return XCTFail() }
        let values = try OfficeExcel.computed(plan)
        XCTAssertEqual(values[0][1][3], .number(490.88)); XCTAssertEqual(values[0][4][3], .number(490.88 + 1428 + 860))
        guard case .number(let eg) = values[1][1][2], case .number(let og) = values[1][2][2] else { return XCTFail() }
        XCTAssertEqual(eg + og, 2778.88, accuracy: 0.001)
        let file = try OfficeExcel.file(plan, tone: .ink)
        try wellFormed(file)
        XCTAssertTrue(try part(file, "xl/worksheets/sheet1.xml").contains("<f>ROUND(B2*(1+C2),2)</f><v>490.88</v>"))
        try keep(file, "sheet.xlsx")
    }
    func testMath() throws {
        func run(_ f: String) throws -> SheetMath.Value {
            var m = SheetMath([("A", [[.value(.number(3)), .value(.text("x")), .value(.empty), .formula(f)], [.value(.number(4)), .value(.text("y"))]])])
            return try m.value(sheet: 0, row: 0, column: 3)
        }
        XCTAssertEqual(try run("=2+3*4^2/2-10%"), .number(25.9)); XCTAssertEqual(try run("=-A1^2"), .number(9))
        XCTAssertEqual(try run("=SUM(A1:C2)"), .number(7)); XCTAssertEqual(try run("=IF(A1>2,\"ja, gut\",1/0)"), .text("ja, gut"))
        XCTAssertEqual(try run("=IFERROR(1/0,\"-\")"), .text("-")); XCTAssertEqual(try run("=SUMIF(B1:B2,\"y\",A1:A2)"), .number(4))
        XCTAssertEqual(try run("=COUNTIF(A1:A2,\">3\")"), .number(1)); XCTAssertEqual(try run("=ROUND(2.675,2)"), .number(2.68)); XCTAssertEqual(try run("=A1&\" Stück\""), .text("3 Stück"))
        XCTAssertThrowsError(try run("=B1*2")); XCTAssertThrowsError(try run("=SUM(")); XCTAssertThrowsError(try run("=[1]A!B1"))
        XCTAssertEqual(OfficeNumber.parse("1.234,50 €"), 1234.5); XCTAssertEqual(OfficeNumber.parse("19 %"), 0.19); XCTAssertNil(OfficeNumber.parse("0821 123")); XCTAssertNil(OfficeNumber.parse("01234")); XCTAssertNil(OfficeNumber.parse("24.12.2026"))
        XCTAssertEqual(OfficeNumber.day("24.12.2026"), 46380); XCTAssertNil(OfficeNumber.day("31.02.2026"))
    }
    func testSlides() throws {
        let long = (1...9).map { "Punkt \($0): " + String(repeating: "ein ziemlich langer Satz über die Heizung ", count: 3) }
        let plan = SlidePlan(title: "Warum die Heizung zuerst dran ist", subtitle: "Eigentümerversammlung, Januar 2027", slides: [
            .init(title: "Der Kessel ist 22 Jahre alt und verliert Wärme", points: ["Ersatzteile gibt es nur noch gebraucht", "Der **Verbrauch** steigt seit drei Wintern", "Ein Ausfall im Januar trifft 14 Wohnungen"], notes: "Hier kurz die Rechnung von 2024 zeigen."),
            .init(title: "Ein neuer Kessel kostet weniger als zwei Notdienste", figure: "14", label: "Wohnungen ohne Warmwasser, wenn er im Winter ausfällt"),
            .init(title: "Drei Angebote liegen vor", columns: ["Firma", "Lieferzeit", "Preis"], rows: [["Müller & Söhne", "6 Wochen", "18.400 €"], ["Wärmetechnik Lech", "10 Wochen", "16.950 €"]]),
            .init(title: "Wir brauchen heute einen Beschluss", text: "Ohne Beschluss verfällt das günstigste Angebot am 31. Januar."),
            .init(title: "Zu viel für eine Folie", points: long),
        ])
        let file = OfficeSlides.file(plan, tone: .brick)
        try wellFormed(file); try keep(file, "slides.pptx")
        XCTAssertGreaterThan(OfficeSlides.split(plan.slides[4]).count, 1)
        XCTAssertEqual(OfficeSlides.split(plan.slides[4]).flatMap(\.points), long)
    }

    // MARK: Vorlagen

    func testMarkSplitOverRuns() throws {
        let xml = "<?xml version=\"1.0\"?><w:document xmlns:w=\"x\"><w:body><w:p><w:r><w:rPr><w:b/></w:rPr><w:t>Hallo {</w:t></w:r><w:r><w:t>{Na</w:t></w:r><w:r><w:rPr><w:i/></w:rPr><w:t xml:space=\"preserve\">me}}, bis {{ Tag }}!</w:t></w:r></w:p><w:p><w:r><w:t>Unterschrift: ________</w:t></w:r></w:p><w:p><w:r><w:t>Kapitel ........... 3</w:t></w:r></w:p></w:body></w:document>"
        let file = OfficeZip.pack([.init("word/document.xml", xml), .init("word/x.bin", Data([1, 2, 3]))])
        let fields = try OfficeTemplate.fields(in: file, kind: .word)
        XCTAssertEqual(fields.map(\.label), ["Name", "Tag", "Unterschrift"])
        let out = try OfficeTemplate.fill(file, kind: .word, values: ["mark:name": "Ä & Co\nZeile 2", fields[2].id: "Slimely"])
        let done = try part(out, "word/document.xml")
        XCTAssertTrue(done.contains("<w:rPr><w:b/></w:rPr><w:t xml:space=\"preserve\">Hallo Ä &amp; Co</w:t><w:br/><w:t xml:space=\"preserve\">Zeile 2</w:t></w:r>"), done)
        XCTAssertTrue(done.contains(">, bis {{ Tag }}!</w:t>")); XCTAssertTrue(done.contains("Unterschrift: Slimely<")); XCTAssertTrue(done.contains("Kapitel ........... 3"))
        XCTAssertEqual(try OfficeZip.open(out).read("word/x.bin"), Data([1, 2, 3]))
        XCTAssertEqual(try OfficeTemplate.fill(file, kind: .word, values: ["mark:name": "  "]), file)
    }
    func testRealTemplates() throws {
        guard let dir = ProcessInfo.processInfo.environment["OFFICE_IN"] else { throw XCTSkip("Nur mit OFFICE_IN") }
        for (n, k) in [("v.docx", OfficeKind.word), ("v.xlsx", .excel), ("v.pptx", .powerpoint)] {
            let data = try Data(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent(n)), fields = try OfficeTemplate.fields(in: data, kind: k)
            print(n, OfficeTemplate.list(fields))
            let days = ["Datum": "24.12.2026", "Betrag": "1.234,50 €", "Stunden": "7,5"]
            let values = Dictionary(uniqueKeysWithValues: fields.map { f in (f.id, days.first { f.label.contains($0.key) }?.value ?? "[\(f.label)]") })
            try keep(OfficeTemplate.fill(data, kind: k, values: values), "filled-" + n)
        }
    }
    func testValues() {
        let f = [OfficeField(id: "a", label: "A", place: "", kind: .cell), OfficeField(id: "b", label: "B", place: "", kind: .mark)]
        XCTAssertEqual(OfficeTemplate.values(from: "Hier: {\"1\":\" x \",\"2\":7.5,\"9\":\"nein\"}", fields: f), ["a": "x", "b": "7,5"])
    }
    func testBrokenInput() {
        XCTAssertThrowsError(try OfficeTemplate.fields(in: Data("kein zip".utf8), kind: .word))
        XCTAssertThrowsError(try XMLMap(Data("<!DOCTYPE x [<!ENTITY a \"b\">]><x/>".utf8)))
        XCTAssertThrowsError(try XMLMap(Data("<a><b></a>".utf8)))
    }
}
