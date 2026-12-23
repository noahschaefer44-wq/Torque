import Foundation

public enum OfficeExcel {
    private static let ns = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"\(OfficeXML.relations)\""

    /// Zelle, wie sie in die Datei kommt. Leere Texte bleiben leer.
    static func cell(_ text: String, _ format: SheetPlan.Format) -> SheetMath.Cell {
        if text.isEmpty { return .value(.empty) }
        if text.hasPrefix("="), text.count > 1 { return .formula(text) }
        if format == .date, let d = OfficeNumber.day(text) { return .value(.number(d)) }
        if [.number, .euro, .percent].contains(format), let n = OfficeNumber.parse(text) { return .value(.number(n)) }
        return .value(.text(text))
    }

    /// Rechnet alles einmal durch. Wirft mit Fundstelle, wenn eine Formel nicht aufgeht.
    static func computed(_ plan: SheetPlan) throws -> [[[SheetMath.Value]]] {
        let grid = plan.sheets.map { s -> (name: String, rows: [[SheetMath.Cell]]) in
            (s.name, [s.columns.map { .value(.text($0.title)) }] + (s.rows + (s.total.isEmpty ? [] : [s.total])).map { row in row.enumerated().map { cell($0.element, s.columns[$0.offset].format) } })
        }
        var math = SheetMath(grid)
        return try grid.enumerated().map { s, sheet in
            try sheet.rows.enumerated().map { r, row in
                try row.indices.map { c in
                    do { return try math.value(sheet: s, row: r, column: c) }
                    catch { throw OfficeError.plan("Blatt „\(sheet.name)“, Zelle \(SheetMath.name(row: r, column: c)): \(error.localizedDescription)") }
                }
            }
        }
    }

    public static func file(_ plan: SheetPlan, tone: OfficeTone = .ink, date: Date = Date()) throws -> Data {
        let values = try computed(plan), main = "application/vnd.openxmlformats-officedocument.spreadsheetml."
        var parts: [OfficeZip.Part] = []
        for (i, s) in plan.sheets.enumerated() { parts.append(.init("xl/worksheets/sheet\(i + 1).xml", try sheet(s, values[i], first: i == 0))) }
        let n = plan.sheets.count
        return OfficeZip.pack([
            .init("[Content_Types].xml", OfficeXML.types([("/xl/workbook.xml", main + "sheet.main+xml"), ("/xl/styles.xml", main + "styles+xml"), ("/docProps/core.xml", OfficeXML.coreType)] + (1...n).map { ("/xl/worksheets/sheet\($0).xml", main + "worksheet+xml") })),
            .init("_rels/.rels", OfficeXML.root("xl/workbook.xml")),
            .init("xl/workbook.xml", OfficeXML.head + "<workbook \(ns)><sheets>\(plan.sheets.enumerated().map { "<sheet name=\"\(XMLMap.escaped($0.element.name))\" sheetId=\"\($0.offset + 1)\" r:id=\"rId\($0.offset + 1)\"/>" }.joined())</sheets><definedNames>\(plan.sheets.enumerated().map { "<definedName name=\"_xlnm.Print_Titles\" localSheetId=\"\($0.offset)\">'\(XMLMap.escaped($0.element.name))'!$1:$1</definedName>" }.joined())</definedNames><calcPr calcId=\"191029\" fullCalcOnLoad=\"1\"/></workbook>"),
            .init("xl/_rels/workbook.xml.rels", OfficeXML.rels((1...n).map { ("rId\($0)", "worksheet", "worksheets/sheet\($0).xml") } + [("rId\(n + 1)", "styles", "styles.xml")])),
            .init("xl/styles.xml", styles(tone.hex)), .init("docProps/core.xml", OfficeXML.core(plan.title, date)),
        ] + parts)
    }

    // Reihenfolge der Formate in styles.xml: Text, Zahl, Euro, Prozent, Tag. Dahinter dieselben fünf für die Summenzeile, dann Kopf links und rechts.
    private static func style(_ f: SheetPlan.Format) -> Int { switch f { case .text: 1; case .number: 2; case .euro: 3; case .percent: 4; case .date: 5 } }

    private static func sheet(_ s: SheetPlan.Sheet, _ values: [[SheetMath.Value]], first: Bool) throws -> String {
        let all = s.rows + (s.total.isEmpty ? [] : [s.total])
        func text(_ t: String, _ ref: String, _ style: Int) -> String { "<c r=\"\(ref)\" s=\"\(style)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(XMLMap.escaped(t))</t></is></c>" }
        var rows = "<row r=\"1\" ht=\"24\" customHeight=\"1\">" + s.columns.enumerated().map { text($0.element.title, SheetMath.name(row: 0, column: $0.offset), $0.element.format == .text ? 11 : 12) }.joined() + "</row>"
        for (r, row) in all.enumerated() {
            let isTotal = r == s.rows.count
            rows += "<row r=\"\(r + 2)\">" + (try row.enumerated().map { c, raw -> String in
                let ref = SheetMath.name(row: r + 1, column: c), st = style(s.columns[c].format) + (isTotal ? 5 : 0)
                switch cell(raw, s.columns[c].format) {
                case .value(.empty): return "<c r=\"\(ref)\" s=\"\(st)\"/>"
                case .value(.number(let n)): return "<c r=\"\(ref)\" s=\"\(st)\"><v>\(n)</v></c>"
                case .value(let v): return text(v.string, ref, st)
                case .formula(let f):
                    let body = XMLMap.escaped(try SheetMath.normalized(f))
                    switch values[r + 1][c] {
                    case .number(let n): return "<c r=\"\(ref)\" s=\"\(st)\"><f>\(body)</f><v>\(n)</v></c>"
                    case .bool(let b): return "<c r=\"\(ref)\" s=\"\(st)\" t=\"b\"><f>\(body)</f><v>\(b ? 1 : 0)</v></c>"
                    case let v: return "<c r=\"\(ref)\" s=\"\(st)\" t=\"str\"><f>\(body)</f><v>\(XMLMap.escaped(v.string))</v></c>"
                    }
                }
            }.joined()) + "</row>"
        }
        let widths = s.columns.indices.map { c -> Double in
            let longest = values.dropFirst().map { row -> Int in
                if case .number(let n) = row[c] { return s.columns[c].format == .date ? 10 : String(Int(abs(n) < 1e15 ? n : 0)).count + 7 }
                return row[c].string.components(separatedBy: "\n").map(\.count).max() ?? 0
            }.max() ?? 0
            return Double(min(52, max(9, longest + 3, s.columns[c].title.count + 5)))
        }
        let last = SheetMath.column(s.columns.count - 1)
        return OfficeXML.head + "<worksheet \(ns)><sheetPr><pageSetUpPr fitToPage=\"1\"/></sheetPr><dimension ref=\"A1:\(last)\(all.count + 1)\"/><sheetViews><sheetView showGridLines=\"0\"\(first ? " tabSelected=\"1\"" : "") workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/><selection pane=\"bottomLeft\" activeCell=\"A2\" sqref=\"A2\"/></sheetView></sheetViews><sheetFormatPr defaultRowHeight=\"18\" customHeight=\"1\"/><cols>\(widths.enumerated().map { "<col min=\"\($0.offset + 1)\" max=\"\($0.offset + 1)\" width=\"\($0.element)\" customWidth=\"1\"/>" }.joined())</cols><sheetData>\(rows)</sheetData><autoFilter ref=\"A1:\(last)\(s.rows.count + 1)\"/><pageMargins left=\"0.6\" right=\"0.6\" top=\"0.7\" bottom=\"0.7\" header=\"0.3\" footer=\"0.3\"/><pageSetup paperSize=\"9\" orientation=\"\(s.columns.count > 5 ? "landscape" : "portrait")\" fitToHeight=\"0\"/><headerFooter><oddFooter>&amp;L&amp;A&amp;RSeite &amp;P von &amp;N</oddFooter></headerFooter></worksheet>"
    }

    private static func styles(_ hex: String) -> String {
        func font(_ extra: String, _ color: String) -> String { "<font>\(extra)<sz val=\"11\"/><color rgb=\"FF\(color)\"/><name val=\"Trebuchet MS\"/><family val=\"2\"/></font>" }
        func line(_ side: String, _ style: String, _ color: String) -> String { "<\(side) style=\"\(style)\"><color rgb=\"FF\(color)\"/></\(side)>" }
        let formats = [0, 164, 165, 166, 167]
        func xf(_ num: Int, font: Int, border: Int, right: Bool, wrap: Bool) -> String { "<xf numFmtId=\"\(num)\" fontId=\"\(font)\" fillId=\"0\" borderId=\"\(border)\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment\(right ? " horizontal=\"right\"" : "") vertical=\"\(wrap ? "top" : "center")\"\(wrap ? " wrapText=\"1\"" : "")/></xf>" }
        let body = formats.enumerated().map { xf($0.element, font: 0, border: 1, right: $0.offset > 0, wrap: $0.offset == 0) }, total = formats.enumerated().map { xf($0.element, font: 1, border: 2, right: $0.offset > 0, wrap: false) }
        let xfs = ["<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>"] + body + total + [xf(0, font: 2, border: 3, right: false, wrap: false), xf(0, font: 2, border: 3, right: true, wrap: false)]
        return OfficeXML.head + "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><numFmts count=\"4\"><numFmt numFmtId=\"164\" formatCode=\"#,##0.##\"/><numFmt numFmtId=\"165\" formatCode=\"#,##0.00\\ &quot;€&quot;\"/><numFmt numFmtId=\"166\" formatCode=\"0.0%\"/><numFmt numFmtId=\"167\" formatCode=\"dd\\.mm\\.yyyy\"/></numFmts>"
            + "<fonts count=\"3\">\(font("", "1A1A1A"))\(font("<b/>", "1A1A1A"))\(font("<b/>", hex))</fonts><fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills>"
            + "<borders count=\"4\"><border/><border><left/><right/><top/>\(line("bottom", "hair", "BFBFBF"))</border><border><left/><right/>\(line("top", "thin", hex))</border><border><left/><right/><top/>\(line("bottom", "medium", hex))</border></borders>"
            + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"\(xfs.count)\">\(xfs.joined())</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Standard\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>"
    }
}
