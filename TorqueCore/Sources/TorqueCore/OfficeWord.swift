import Foundation

enum OfficeXML {
    static let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
    static let relations = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static func rels(_ list: [(id: String, type: String, target: String)]) -> String {
        head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" + list.map { r in
            "<Relationship Id=\"\(r.id)\" Type=\"\(r.type.hasPrefix("http") ? r.type : relations + "/" + r.type)\" Target=\"\(r.target)\"/>"
        }.joined() + "</Relationships>"
    }
    static func types(_ list: [(part: String, type: String)]) -> String {
        head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>"
            + list.map { "<Override PartName=\"\($0.part)\" ContentType=\"\($0.type)\"/>" }.joined() + "</Types>"
    }
    static let coreType = "application/vnd.openxmlformats-package.core-properties+xml"
    static func core(_ title: String, _ date: Date) -> String {
        let f = ISO8601DateFormatter(), d = f.string(from: date)
        return head + "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\"><dc:title>\(XMLMap.escaped(title))</dc:title><dc:language>de-DE</dc:language><dcterms:created xsi:type=\"dcterms:W3CDTF\">\(d)</dcterms:created><dcterms:modified xsi:type=\"dcterms:W3CDTF\">\(d)</dcterms:modified></cp:coreProperties>"
    }
    static func root(_ main: String) -> String {
        rels([("rId1", "officeDocument", main), ("rId2", "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties", "docProps/core.xml")])
    }
}

/// Word-Datei aus einem Plan. Schriften, die es auf Windows, Mac und iPhone gibt: Trebuchet MS für Überschriften, Georgia für Text.
public enum OfficeWord {
    private static let ns = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"\(OfficeXML.relations)\""
    private static let width = 9070      // Satzbreite in Twips: A4 mit 2,5 cm Rand

    public static func file(_ plan: TextPlan, tone: OfficeTone = .ink, date: Date = Date()) -> Data {
        var body = para(plan.title, style: "Title"), lists = 0
        if !plan.subtitle.isEmpty { body += para(plan.subtitle, style: "Subtitle") }
        for (i, b) in plan.blocks.enumerated() {
            switch b {
            case .heading(let l, let t): body += para(t, style: "Heading\(l)")
            case .text(let t): body += t.components(separatedBy: "\n\n").filter { !$0.isEmpty }.map { para($0, style: nil) }.joined()
            case .list(let items, let numbered):
                if numbered { lists += 1 }
                body += items.map { para($0, style: "ListParagraph", extra: "<w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"\(numbered ? lists + 1 : 1)\"/></w:numPr>") }.joined()
            case .table(let c, let r):
                body += table(c, r)
                // Zwei Tabellen ohne Absatz dazwischen wachsen in Word zusammen
                if i + 1 == plan.blocks.count || { if case .table = plan.blocks[i + 1] { true } else { false } }() { body += "<w:p><w:pPr><w:spacing w:after=\"0\"/></w:pPr></w:p>" }
            case .pageBreak: body += "<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>"
            }
        }
        body += "<w:sectPr><w:footerReference w:type=\"default\" r:id=\"rId4\"/><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1418\" w:right=\"1418\" w:bottom=\"1304\" w:left=\"1418\" w:header=\"709\" w:footer=\"624\" w:gutter=\"0\"/></w:sectPr>"
        let main = "application/vnd.openxmlformats-officedocument.wordprocessingml."
        return OfficeZip.pack([
            .init("[Content_Types].xml", OfficeXML.types([("/word/document.xml", main + "document.main+xml"), ("/word/styles.xml", main + "styles+xml"), ("/word/numbering.xml", main + "numbering+xml"), ("/word/settings.xml", main + "settings+xml"), ("/word/footer1.xml", main + "footer+xml"), ("/docProps/core.xml", OfficeXML.coreType)])),
            .init("_rels/.rels", OfficeXML.root("word/document.xml")),
            .init("word/document.xml", OfficeXML.head + "<w:document \(ns)><w:body>\(body)</w:body></w:document>"),
            .init("word/_rels/document.xml.rels", OfficeXML.rels([("rId1", "styles", "styles.xml"), ("rId2", "numbering", "numbering.xml"), ("rId3", "settings", "settings.xml"), ("rId4", "footer", "footer1.xml")])),
            .init("word/styles.xml", styles(tone.hex)), .init("word/numbering.xml", numbering(lists, tone.hex)),
            .init("word/settings.xml", OfficeXML.head + "<w:settings \(ns)><w:zoom w:percent=\"100\"/><w:defaultTabStop w:val=\"709\"/><w:autoHyphenation w:val=\"true\"/><w:compat><w:compatSetting w:name=\"compatibilityMode\" w:uri=\"http://schemas.microsoft.com/office/word\" w:val=\"15\"/></w:compat></w:settings>"),
            .init("word/footer1.xml", OfficeXML.head + "<w:ftr \(ns)><w:p><w:pPr><w:pStyle w:val=\"Footer\"/></w:pPr>\(run(plan.title))<w:r><w:tab/></w:r>\(field("PAGE"))</w:p></w:ftr>"),
            .init("docProps/core.xml", OfficeXML.core(plan.title, date)),
        ])
    }

    private static func field(_ f: String) -> String {
        "<w:r><w:fldChar w:fldCharType=\"begin\"/></w:r><w:r><w:instrText xml:space=\"preserve\"> \(f) </w:instrText></w:r><w:r><w:fldChar w:fldCharType=\"separate\"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType=\"end\"/></w:r>"
    }
    static func run(_ text: String, bold: Bool = false) -> String {
        let lines = text.components(separatedBy: "\n").map { "<w:t xml:space=\"preserve\">\(XMLMap.escaped($0))</w:t>" }.joined(separator: "<w:br/>")
        return "<w:r>\(bold ? "<w:rPr><w:b/></w:rPr>" : "")\(lines)</w:r>"
    }
    private static func para(_ t: String, style: String?, extra: String = "") -> String {
        "<w:p>\(style == nil && extra.isEmpty ? "" : "<w:pPr>\(style.map { "<w:pStyle w:val=\"\($0)\"/>" } ?? "")\(extra)</w:pPr>")\(OfficeRuns.split(t).map { run($0.text, bold: $0.bold) }.joined())</w:p>"
    }
    private static func table(_ columns: [String], _ rows: [[String]]) -> String {
        let w = OfficeRuns.widths(columns, rows).map { Int($0 * Double(width)) }, right = columns.indices.map { OfficeRuns.numeric(rows, $0) }
        func row(_ cells: [String], head: Bool) -> String {
            "<w:tr><w:trPr><w:cantSplit/>\(head ? "<w:tblHeader/>" : "")</w:trPr>" + cells.enumerated().map { i, t in
                "<w:tc><w:tcPr><w:tcW w:w=\"\(w[i])\" w:type=\"dxa\"/></w:tcPr>\(para(t, style: head ? "TableHead" : "TableText", extra: right[i] ? "<w:jc w:val=\"right\"/>" : ""))</w:tc>"
            }.joined() + "</w:tr>"
        }
        return "<w:tbl><w:tblPr><w:tblStyle w:val=\"TorqueTable\"/><w:tblW w:w=\"\(width)\" w:type=\"dxa\"/><w:tblLayout w:type=\"fixed\"/><w:tblLook w:val=\"0420\" w:firstRow=\"1\" w:lastRow=\"0\" w:firstColumn=\"0\" w:lastColumn=\"0\" w:noHBand=\"0\" w:noVBand=\"1\"/></w:tblPr><w:tblGrid>\(w.map { "<w:gridCol w:w=\"\($0)\"/>" }.joined())</w:tblGrid>\(row(columns, head: true))\(rows.map { row($0, head: false) }.joined())</w:tbl>"
    }

    private static func styles(_ hex: String) -> String {
        func font(_ n: String) -> String { "<w:rFonts w:ascii=\"\(n)\" w:hAnsi=\"\(n)\" w:eastAsia=\"\(n)\" w:cs=\"\(n)\"/>" }
        func style(_ id: String, _ name: String, _ p: String, _ r: String, next: String = "Normal", based: String = "Normal") -> String {
            "<w:style w:type=\"paragraph\" w:styleId=\"\(id)\"><w:name w:val=\"\(name)\"/><w:basedOn w:val=\"\(based)\"/><w:next w:val=\"\(next)\"/><w:qFormat/><w:pPr>\(p)</w:pPr><w:rPr>\(r)</w:rPr></w:style>"
        }
        let sans = font("Trebuchet MS")
        return OfficeXML.head + "<w:styles \(ns)><w:docDefaults><w:rPrDefault><w:rPr>\(font("Georgia"))<w:sz w:val=\"21\"/><w:szCs w:val=\"21\"/><w:lang w:val=\"de-DE\" w:eastAsia=\"de-DE\" w:bidi=\"ar-SA\"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after=\"140\" w:line=\"300\" w:lineRule=\"auto\"/></w:pPr></w:pPrDefault></w:docDefaults>"
            + "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/><w:qFormat/></w:style>"
            + "<w:style w:type=\"table\" w:default=\"1\" w:styleId=\"TableNormal\"><w:name w:val=\"Normal Table\"/><w:tblPr><w:tblInd w:w=\"0\" w:type=\"dxa\"/><w:tblCellMar><w:top w:w=\"0\" w:type=\"dxa\"/><w:left w:w=\"108\" w:type=\"dxa\"/><w:bottom w:w=\"0\" w:type=\"dxa\"/><w:right w:w=\"108\" w:type=\"dxa\"/></w:tblCellMar></w:tblPr></w:style>"
            + style("Title", "Title", "<w:keepNext/><w:spacing w:before=\"0\" w:after=\"80\" w:line=\"240\" w:lineRule=\"auto\"/>", sans + "<w:b/><w:color w:val=\"\(hex)\"/><w:spacing w:val=\"-8\"/><w:sz w:val=\"52\"/><w:szCs w:val=\"52\"/>", next: "Subtitle")
            + style("Subtitle", "Subtitle", "<w:spacing w:after=\"440\" w:line=\"264\" w:lineRule=\"auto\"/>", "<w:color w:val=\"595959\"/><w:sz w:val=\"25\"/><w:szCs w:val=\"25\"/>")
            + style("Heading1", "heading 1", "<w:keepNext/><w:keepLines/><w:spacing w:before=\"440\" w:after=\"120\" w:line=\"252\" w:lineRule=\"auto\"/><w:outlineLvl w:val=\"0\"/>", sans + "<w:b/><w:color w:val=\"\(hex)\"/><w:sz w:val=\"32\"/><w:szCs w:val=\"32\"/>")
            + style("Heading2", "heading 2", "<w:keepNext/><w:keepLines/><w:spacing w:before=\"300\" w:after=\"80\" w:line=\"252\" w:lineRule=\"auto\"/><w:outlineLvl w:val=\"1\"/>", sans + "<w:b/><w:sz w:val=\"24\"/><w:szCs w:val=\"24\"/>")
            + style("Heading3", "heading 3", "<w:keepNext/><w:keepLines/><w:spacing w:before=\"220\" w:after=\"60\" w:line=\"252\" w:lineRule=\"auto\"/><w:outlineLvl w:val=\"2\"/>", sans + "<w:color w:val=\"\(hex)\"/><w:sz w:val=\"21\"/><w:szCs w:val=\"21\"/>")
            + style("ListParagraph", "List Paragraph", "<w:spacing w:after=\"70\"/>", "", next: "ListParagraph")
            + style("TableText", "Table Text", "<w:spacing w:before=\"50\" w:after=\"50\" w:line=\"252\" w:lineRule=\"auto\"/>", "<w:sz w:val=\"19\"/><w:szCs w:val=\"19\"/>", next: "TableText")
            + style("TableHead", "Table Head", "<w:keepNext/>", sans + "<w:b/><w:color w:val=\"\(hex)\"/><w:sz w:val=\"18\"/><w:szCs w:val=\"18\"/>", next: "TableText", based: "TableText")
            + style("Footer", "footer", "<w:tabs><w:tab w:val=\"right\" w:pos=\"\(width)\"/></w:tabs><w:spacing w:after=\"0\" w:line=\"240\" w:lineRule=\"auto\"/>", sans + "<w:color w:val=\"595959\"/><w:sz w:val=\"16\"/><w:szCs w:val=\"16\"/>", next: "Footer")
            + "<w:style w:type=\"table\" w:styleId=\"TorqueTable\"><w:name w:val=\"Timely Table\"/><w:basedOn w:val=\"TableNormal\"/><w:tblPr><w:tblBorders><w:bottom w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"8C8C8C\"/><w:insideH w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"D9D9D9\"/></w:tblBorders><w:tblCellMar><w:left w:w=\"0\" w:type=\"dxa\"/><w:right w:w=\"170\" w:type=\"dxa\"/></w:tblCellMar></w:tblPr><w:tblStylePr w:type=\"firstRow\"><w:tcPr><w:tcBorders><w:bottom w:val=\"single\" w:sz=\"12\" w:space=\"0\" w:color=\"\(hex)\"/></w:tcBorders><w:vAlign w:val=\"bottom\"/></w:tcPr></w:tblStylePr></w:style></w:styles>"
    }
    private static func numbering(_ lists: Int, _ hex: String) -> String {
        func level(_ format: String, _ text: String) -> String { "<w:lvl w:ilvl=\"0\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(format)\"/><w:lvlText w:val=\"\(text)\"/><w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"397\" w:hanging=\"397\"/></w:pPr><w:rPr><w:rFonts w:ascii=\"Trebuchet MS\" w:hAnsi=\"Trebuchet MS\"/><w:color w:val=\"\(hex)\"/></w:rPr></w:lvl>" }
        return OfficeXML.head + "<w:numbering \(ns)><w:abstractNum w:abstractNumId=\"0\"><w:multiLevelType w:val=\"singleLevel\"/>\(level("bullet", "–"))</w:abstractNum><w:abstractNum w:abstractNumId=\"1\"><w:multiLevelType w:val=\"singleLevel\"/>\(level("decimal", "%1."))</w:abstractNum><w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num>"
            + (0..<lists).map { "<w:num w:numId=\"\($0 + 2)\"><w:abstractNumId w:val=\"1\"/><w:lvlOverride w:ilvl=\"0\"><w:startOverride w:val=\"1\"/></w:lvlOverride></w:num>" }.joined() + "</w:numbering>"
    }
}

/// Dieselbe Gestaltung als HTML. Die App druckt es in ein PDF.
public enum OfficeHTML {
    public static func page(_ plan: TextPlan, tone: OfficeTone = .ink) -> String {
        func inline(_ t: String) -> String { OfficeRuns.split(t).map { let s = XMLMap.escaped($0.text).replacingOccurrences(of: "\n", with: "<br>"); return $0.bold ? "<b>\(s)</b>" : s }.joined() }
        var body = "<h1 class=title>\(inline(plan.title))</h1>"
        if !plan.subtitle.isEmpty { body += "<p class=sub>\(inline(plan.subtitle))</p>" }
        for b in plan.blocks {
            switch b {
            case .heading(let l, let t): body += "<h\(l + 1)>\(inline(t))</h\(l + 1)>"
            case .text(let t): body += t.components(separatedBy: "\n\n").filter { !$0.isEmpty }.map { "<p>\(inline($0))</p>" }.joined()
            case .list(let items, let n): let tag = n ? "ol" : "ul"; body += "<\(tag)>\(items.map { "<li>\(inline($0))</li>" }.joined())</\(tag)>"
            case .table(let c, let r):
                let w = OfficeRuns.widths(c, r), right = c.indices.map { OfficeRuns.numeric(r, $0) ? " class=n" : "" }
                func cells(_ list: [String], _ tag: String) -> String { "<tr>" + list.enumerated().map { "<\(tag)\(right[$0.offset])>\(inline($0.element))</\(tag)>" }.joined() + "</tr>" }
                body += "<table><colgroup>\(w.map { "<col style=\"width:\(Int($0 * 1000).description.dropLast()).\(Int($0 * 1000) % 10)%\">" }.joined())</colgroup><thead>\(cells(c, "th"))</thead><tbody>\(r.map { cells($0, "td") }.joined())</tbody></table>"
            case .pageBreak: body += "<div class=break></div>"
            }
        }
        return """
        <!DOCTYPE html><html lang="de"><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'"><meta name="viewport" content="width=device-width"><title>\(XMLMap.escaped(plan.title))</title><style>
        html{-webkit-text-size-adjust:none}body{margin:0;font:10.5pt/1.5 Georgia,serif;color:#111;hyphens:auto;-webkit-hyphens:auto}
        h1,h2,h3,h4,th{font-family:"Trebuchet MS",sans-serif;hyphens:manual;-webkit-hyphens:manual;break-after:avoid;break-inside:avoid}
        h1{font-size:26pt;line-height:1.12;color:#\(tone.hex);margin:0 0 4pt;letter-spacing:-.01em}.sub{font-size:12.5pt;line-height:1.35;color:#595959;margin:0 0 22pt}
        h2{font-size:16pt;line-height:1.2;color:#\(tone.hex);margin:22pt 0 6pt}h3{font-size:12pt;line-height:1.25;margin:15pt 0 4pt}h4{font-size:10.5pt;font-weight:400;color:#\(tone.hex);margin:11pt 0 3pt}
        p{margin:0 0 7pt;orphans:2;widows:2}ul,ol{margin:0 0 7pt;padding-left:20pt}li{margin-bottom:3.5pt}ul{list-style:"–  "}li::marker{color:#\(tone.hex);font-family:"Trebuchet MS",sans-serif}
        table{width:100%;border-collapse:collapse;table-layout:fixed;margin:4pt 0 14pt;font-size:9.5pt;line-height:1.35;border-bottom:.5pt solid #8c8c8c}thead{display:table-header-group}tr{break-inside:avoid}
        th{font-size:9pt;text-align:left;vertical-align:bottom;color:#\(tone.hex);border-bottom:1.5pt solid #\(tone.hex);padding:3pt 8pt 3pt 0}td{vertical-align:top;border-bottom:.5pt solid #d9d9d9;padding:3pt 8pt 3pt 0;overflow-wrap:anywhere}
        .n{text-align:right;font-variant-numeric:tabular-nums lining-nums}.break{break-after:page}
        </style></head><body>\(body)</body></html>
        """
    }
}
