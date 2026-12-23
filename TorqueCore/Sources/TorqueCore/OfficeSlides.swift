import Foundation

/// PowerPoint mit echten Platzhaltern, damit sich jede Folie in PowerPoint normal bearbeiten lässt.
/// 13,33 × 7,5 Zoll. Der Titel steht links in einer eigenen Spalte, der Inhalt rechts daneben.
public enum OfficeSlides {
    private static let ns = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"\(OfficeXML.relations)\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\""
    private struct Box { var x: Double, y: Double, w: Double, h: Double
        var xml: String { "<a:off x=\"\(emu(x))\" y=\"\(emu(y))\"/><a:ext cx=\"\(emu(w))\" cy=\"\(emu(h))\"/>" } }
    private static func emu(_ inch: Double) -> Int { Int((inch * 914_400).rounded()) }
    private static let titleBox = Box(x: 0.7, y: 0.75, w: 3.55, h: 5.4), bodyBox = Box(x: 4.85, y: 0.75, w: 7.75, h: 5.7), wide = Box(x: 0.7, y: 0.55, w: 11.9, h: 1.0)
    private static let types = "application/vnd.openxmlformats-officedocument.presentationml."

    public static func file(_ plan: SlidePlan, tone: OfficeTone = .ink, date: Date = Date()) -> Data {
        let slides = plan.slides.flatMap(split), n = slides.count + 1, notes = slides.enumerated().filter { !$0.element.notes.isEmpty }.map { $0.offset + 2 }
        let themeType = "application/vnd.openxmlformats-officedocument.theme+xml"
        var kinds: [(part: String, type: String)] = [("/ppt/presentation.xml", types + "presentation.main+xml"), ("/ppt/slideMasters/slideMaster1.xml", types + "slideMaster+xml"), ("/ppt/theme/theme1.xml", themeType), ("/docProps/core.xml", OfficeXML.coreType)]
        for i in 1...4 { kinds.append(("/ppt/slideLayouts/slideLayout\(i).xml", types + "slideLayout+xml")) }
        for i in 1...n { kinds.append(("/ppt/slides/slide\(i).xml", types + "slide+xml")) }
        if !notes.isEmpty { kinds.append(("/ppt/notesMasters/notesMaster1.xml", types + "notesMaster+xml")); kinds.append(("/ppt/theme/theme2.xml", themeType)) }
        for i in notes { kinds.append(("/ppt/notesSlides/notesSlide\(i).xml", types + "notesSlide+xml")) }

        var links: [(id: String, type: String, target: String)] = [("rId1", "slideMaster", "slideMasters/slideMaster1.xml")]
        if !notes.isEmpty { links.append(("rId2", "notesMaster", "notesMasters/notesMaster1.xml")) }
        for i in 1...n { links.append(("rId\(i + 2)", "slide", "slides/slide\(i).xml")) }
        links.append(("rId\(n + 3)", "theme", "theme/theme1.xml"))
        var masterLinks: [(id: String, type: String, target: String)] = (1...4).map { ("rId\($0)", "slideLayout", "../slideLayouts/slideLayout\($0).xml") }
        masterLinks.append(("rId5", "theme", "../theme/theme1.xml"))

        let ids: String = (1...n).map { "<p:sldId id=\"\(255 + $0)\" r:id=\"rId\($0 + 2)\"/>" }.joined()
        let notesID = notes.isEmpty ? "" : "<p:notesMasterIdLst><p:notesMasterId r:id=\"rId2\"/></p:notesMasterIdLst>"
        let deck = "<p:presentation \(ns)><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rId1\"/></p:sldMasterIdLst>\(notesID)<p:sldIdLst>\(ids)</p:sldIdLst><p:sldSz cx=\"12192000\" cy=\"6858000\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>"
        var parts: [OfficeZip.Part] = [
            .init("[Content_Types].xml", OfficeXML.types(kinds)), .init("_rels/.rels", OfficeXML.root("ppt/presentation.xml")),
            .init("ppt/presentation.xml", OfficeXML.head + deck), .init("ppt/_rels/presentation.xml.rels", OfficeXML.rels(links)),
            .init("ppt/theme/theme1.xml", theme(tone.hex)), .init("ppt/slideMasters/slideMaster1.xml", master()),
            .init("ppt/slideMasters/_rels/slideMaster1.xml.rels", OfficeXML.rels(masterLinks)), .init("docProps/core.xml", OfficeXML.core(plan.title, date)),
        ]
        for (i, l) in layouts().enumerated() {
            parts.append(.init("ppt/slideLayouts/slideLayout\(i + 1).xml", l))
            parts.append(.init("ppt/slideLayouts/_rels/slideLayout\(i + 1).xml.rels", OfficeXML.rels([("rId1", "slideMaster", "../slideMasters/slideMaster1.xml")])))
        }
        func add(_ i: Int, _ xml: String, layout: Int, notes text: String = "") {
            parts.append(.init("ppt/slides/slide\(i).xml", xml))
            parts.append(.init("ppt/slides/_rels/slide\(i).xml.rels", OfficeXML.rels([("rId1", "slideLayout", "../slideLayouts/slideLayout\(layout).xml")] + (text.isEmpty ? [] : [("rId2", "notesSlide", "../notesSlides/notesSlide\(i).xml")]))))
            guard !text.isEmpty else { return }
            parts.append(.init("ppt/notesSlides/notesSlide\(i).xml", OfficeXML.head + "<p:notes \(ns)><p:cSld><p:spTree>\(group)<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Folie\"/><p:cNvSpPr><a:spLocks noGrp=\"1\" noRot=\"1\" noChangeAspect=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"sldImg\"/></p:nvPr></p:nvSpPr><p:spPr/></p:sp>\(holder(3, "Notizen", "type=\"body\" idx=\"1\"", paragraphs(text)))</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:notes>"))
            parts.append(.init("ppt/notesSlides/_rels/notesSlide\(i).xml.rels", OfficeXML.rels([("rId1", "notesMaster", "../notesMasters/notesMaster1.xml"), ("rId2", "slide", "../slides/slide\(i).xml")])))
        }
        add(1, slide(holder(2, "Titel", "type=\"ctrTitle\"", paragraphs(plan.title)) + (plan.subtitle.isEmpty ? "" : holder(3, "Untertitel", "type=\"subTitle\" idx=\"1\"", paragraphs(plan.subtitle)))), layout: 1)
        for (i, s) in slides.enumerated() {
            let (xml, layout) = content(s)
            add(i + 2, xml, layout: layout, notes: s.notes)
        }
        if !notes.isEmpty {
            parts.append(.init("ppt/theme/theme2.xml", theme(tone.hex)))
            parts.append(.init("ppt/notesMasters/notesMaster1.xml", OfficeXML.head + "<p:notesMaster \(ns)><p:cSld><p:bg><p:bgRef idx=\"1001\"><a:schemeClr val=\"bg1\"/></p:bgRef></p:bg><p:spTree>\(group)<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Folie\"/><p:cNvSpPr><a:spLocks noGrp=\"1\" noRot=\"1\" noChangeAspect=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"sldImg\" idx=\"2\"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"685800\" y=\"1143000\"/><a:ext cx=\"5486400\" cy=\"3086100\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:sp>\(shape(3, "Notizen", "type=\"body\" idx=\"1\"", Box(x: 0.75, y: 4.8, w: 6, h: 3.9), "", "<a:p><a:r><a:rPr lang=\"de-DE\"/><a:t>Notizen</a:t></a:r></a:p>"))</p:spTree></p:cSld>\(map)<p:notesStyle><a:lvl1pPr><a:defRPr sz=\"1200\"/></a:lvl1pPr></p:notesStyle></p:notesMaster>"))
            parts.append(.init("ppt/notesMasters/_rels/notesMaster1.xml.rels", OfficeXML.rels([("rId1", "theme", "../theme/theme2.xml")])))
        }
        return OfficeZip.pack(parts)
    }

    // MARK: Folien

    /// Schätzt die Zeilen. Die Zeichenbreite liegt bei Georgia um 0,5 der Schriftgröße.
    static func lines(_ texts: [String], size: Double, width: Double) -> Double {
        let perLine = max(8, width * 72 / (size * 0.5))
        return texts.reduce(0) { sum, t in sum + t.components(separatedBy: "\n").reduce(0) { $0 + max(1, (Double($1.count) / perLine).rounded(.up)) } }
    }
    static func size(_ texts: [String], start: Double, smallest: Double, box w: Double, _ h: Double, gap: Double) -> Double? {
        var s = start
        while s >= smallest { if lines(texts, size: s, width: w) * s * 1.22 / 72 + Double(max(0, texts.count - 1)) * gap / 72 <= h { return s }; s -= 2 }
        return nil
    }
    /// Was nicht mehr lesbar auf eine Folie passt, wird geteilt statt verkleinert.
    static func split(_ s: SlidePlan.Slide) -> [SlidePlan.Slide] {
        if s.points.count > 1, size(s.points, start: 24, smallest: 18, box: 7.2, 5.5, gap: 12) == nil {
            var a = s, b = s; let half = (s.points.count + 1) / 2
            a.points = Array(s.points[..<half]); b.points = Array(s.points[half...]); b.notes = ""
            if !b.title.hasSuffix(" (weiter)") { b.title += " (weiter)" }
            return split(a) + split(b)
        }
        if !s.columns.isEmpty, s.rows.count > 1 {
            if height(s.columns, s.rows, size: 14) > 4.8 {
                var a = s, b = s; let half = (s.rows.count + 1) / 2
                a.rows = Array(s.rows[..<half]); b.rows = Array(s.rows[half...]); b.notes = ""
                if !b.title.hasSuffix(" (weiter)") { b.title += " (weiter)" }
                return split(a) + split(b)
            }
        }
        return [s]
    }

    /// Höhe einer Tabelle in Zoll
    private static func height(_ columns: [String], _ rows: [[String]], size: Double) -> Double {
        let w = OfficeRuns.widths(columns, rows)
        var sum = 0.0
        for row in [columns] + rows {
            var most = 1.0
            for (i, t) in row.enumerated() { most = max(most, lines([t], size: size, width: w[i] * 11.9 - 0.15)) }
            sum += most * size * 1.22 / 72 + 0.14
        }
        return sum
    }
    private static func content(_ s: SlidePlan.Slide) -> (String, Int) {
        if !s.columns.isEmpty { return (slide(holder(2, "Titel", "type=\"title\"", paragraphs(s.title)) + table(s.columns, s.rows)), 3) }
        let title = holder(2, "Titel", "type=\"title\"", paragraphs(s.title, size: size([s.title], start: 30, smallest: 20, box: 3.4, 5.2, gap: 0).map { $0 < 30 ? $0 : nil } ?? 20))
        if !s.figure.isEmpty {
            let big = min(115, 7.4 * 72 / (Double(s.figure.count) * 0.62))
            return (slide(title + holder(3, "Zahl", "type=\"body\" idx=\"1\"", paragraphs(s.figure, size: big < 115 ? big.rounded(.down) : nil)) + holder(4, "Beschreibung", "type=\"body\" idx=\"2\"", paragraphs(s.label.isEmpty ? s.text : s.label))), 4)
        }
        let list = !s.points.isEmpty, texts = list ? s.points : [s.text.isEmpty ? s.label : s.text]
        guard texts != [""] else { return (slide(title), 2) }
        let fit = size(texts, start: list ? 24 : 28, smallest: 14, box: 7.2, 5.5, gap: 12) ?? 14
        return (slide(title + holder(3, "Inhalt", "type=\"body\" idx=\"1\"", texts.map { paragraphs($0, size: fit == 24 ? nil : fit, plain: !list) }.joined())), 2)
    }
    private static func table(_ columns: [String], _ rows: [[String]]) -> String {
        let total = emu(11.9), w = OfficeRuns.widths(columns, rows).map { Int($0 * Double(total)) }, right = columns.indices.map { OfficeRuns.numeric(rows, $0) }
        let size: Double = height(columns, rows, size: 20) < 4 ? 20 : height(columns, rows, size: 17) < 4.6 ? 17 : 14
        func edge(_ tag: String, _ width: Int, _ fill: String) -> String { width == 0 ? "<a:\(tag) w=\"0\"><a:noFill/></a:\(tag)>" : "<a:\(tag) w=\"\(width)\"><a:solidFill>\(fill)</a:solidFill></a:\(tag)>" }
        func piece(_ t: String, bold: Bool, head: Bool) -> String {
            let color = head ? "accent1" : "tx1", face = head ? "+mj-lt" : "+mn-lt", weight = bold || head ? " b=\"1\"" : ""
            return "<a:r><a:rPr lang=\"de-DE\" sz=\"\(Int(size) * 100)\"\(weight)><a:solidFill><a:schemeClr val=\"\(color)\"/></a:solidFill><a:latin typeface=\"\(face)\"/></a:rPr><a:t>\(XMLMap.escaped(t))</a:t></a:r>"
        }
        func cell(_ t: String, _ i: Int, head: Bool) -> String {
            var text = ""
            for line in t.components(separatedBy: "\n") {
                let runs: [String] = OfficeRuns.split(line).map { piece($0.text, bold: $0.bold, head: head) }
                text += "<a:p><a:pPr algn=\"\(right[i] ? "r" : "l")\"/>\(runs.joined())</a:p>"
            }
            let bottom = head ? edge("lnB", 19050, "<a:schemeClr val=\"accent1\"/>") : edge("lnB", 6350, "<a:srgbClr val=\"BFBFBF\"/>")
            let edges = edge("lnL", 0, "") + edge("lnR", 0, "") + edge("lnT", 0, "") + bottom
            return "<a:tc><a:txBody><a:bodyPr/><a:lstStyle/>\(text)</a:txBody><a:tcPr marL=\"0\" marR=\"137160\" marT=\"64008\" marB=\"64008\" anchor=\"\(head ? "b" : "t")\">\(edges)<a:noFill/></a:tcPr></a:tc>"
        }
        func row(_ cells: [String], head: Bool) -> String {
            let inner: [String] = cells.indices.map { cell(cells[$0], $0, head: head) }
            return "<a:tr h=\"\(emu(0.42))\">\(inner.joined())</a:tr>"
        }
        return "<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"3\" name=\"Tabelle\"/><p:cNvGraphicFramePr><a:graphicFrameLocks noGrp=\"1\"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x=\"\(emu(0.7))\" y=\"\(emu(1.85))\"/><a:ext cx=\"\(total)\" cy=\"\(emu(0.42) * (rows.count + 1))\"/></p:xfrm><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/table\"><a:tbl><a:tblPr firstRow=\"1\"/><a:tblGrid>\(w.map { "<a:gridCol w=\"\($0)\"/>" }.joined())</a:tblGrid>\(row(columns, head: true))\(rows.map { row($0, head: false) }.joined())</a:tbl></a:graphicData></a:graphic></p:graphicFrame>"
    }

    private static let group = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"
    private static let map = "<p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/>"

    private static func slide(_ shapes: String) -> String { OfficeXML.head + "<p:sld \(ns)><p:cSld><p:spTree>\(group)\(shapes)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>" }
    private static func paragraphs(_ t: String, size: Double? = nil, plain: Bool = false) -> String {
        t.components(separatedBy: "\n").map { line in
            "<a:p>" + (plain ? "<a:pPr marL=\"0\" indent=\"0\"><a:buNone/></a:pPr>" : "") + OfficeRuns.split(line).map { "<a:r><a:rPr lang=\"de-DE\"\(size.map { " sz=\"\(Int($0) * 100)\"" } ?? "")\($0.bold ? " b=\"1\"" : "")/><a:t>\(XMLMap.escaped($0.text))</a:t></a:r>" }.joined() + "</a:p>"
        }.joined()
    }
    private static func holder(_ id: Int, _ name: String, _ ph: String, _ text: String) -> String {
        "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(name)\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/></p:cNvSpPr><p:nvPr><p:ph \(ph)/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/>\(text)</p:txBody></p:sp>"
    }
    private static func shape(_ id: Int, _ name: String, _ ph: String, _ box: Box, _ style: String, _ text: String, body: String = "<a:bodyPr/>") -> String {
        "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(name)\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/></p:cNvSpPr><p:nvPr><p:ph \(ph)/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm>\(box.xml)</a:xfrm></p:spPr><p:txBody>\(body)<a:lstStyle>\(style)</a:lstStyle>\(text)</p:txBody></p:sp>"
    }

    // MARK: Vorlage

    private static func level(_ size: Int, font: String, color: String, bold: Bool = false, bullet: Bool = false, before: Int = 0, line: Int = 100) -> String {
        "<a:lvl1pPr marL=\"\(bullet ? 285_750 : 0)\" indent=\"\(bullet ? -285_750 : 0)\" algn=\"l\"><a:lnSpc><a:spcPct val=\"\(line)000\"/></a:lnSpc><a:spcBef><a:spcPts val=\"\(before)\"/></a:spcBef>\(bullet ? "<a:buClr><a:schemeClr val=\"accent1\"/></a:buClr><a:buFont typeface=\"Georgia\"/><a:buChar char=\"–\"/>" : "<a:buNone/>")<a:defRPr sz=\"\(size)\" b=\"\(bold ? 1 : 0)\" kern=\"1200\"><a:solidFill><a:schemeClr val=\"\(color)\"/></a:solidFill><a:latin typeface=\"\(font)\"/><a:ea typeface=\"\(font)\"/><a:cs typeface=\"\(font)\"/></a:defRPr></a:lvl1pPr>"
    }
    private static func sample(_ t: String) -> String { "<a:p><a:r><a:rPr lang=\"de-DE\"/><a:t>\(t)</a:t></a:r></a:p>" }
    private static let number = "<a:p><a:fld id=\"{6B1B5B0E-3C1D-4C55-9A53-0D6C0F0B7A11}\" type=\"slidenum\"><a:rPr lang=\"de-DE\"/><a:t>‹Nr.›</a:t></a:fld></a:p>"

    private static func master() -> String {
        let tight = "<a:bodyPr lIns=\"0\" tIns=\"0\" rIns=\"0\" bIns=\"0\" anchor=\"t\"><a:normAutofit/></a:bodyPr>"
        return OfficeXML.head + "<p:sldMaster \(ns)><p:cSld><p:bg><p:bgPr><a:solidFill><a:schemeClr val=\"bg1\"/></a:solidFill><a:effectLst/></p:bgPr></p:bg><p:spTree>\(group)\(shape(2, "Titel", "type=\"title\"", titleBox, "", sample("Titel"), body: tight))\(shape(3, "Inhalt", "type=\"body\" idx=\"1\"", bodyBox, "", sample("Inhalt"), body: tight))\(shape(4, "Nummer", "type=\"sldNum\" sz=\"quarter\" idx=\"4\"", Box(x: 0.7, y: 6.75, w: 1.2, h: 0.35), level(1100, font: "+mj-lt", color: "tx2"), number, body: tight))</p:spTree></p:cSld>\(map)<p:sldLayoutIdLst>\((1...4).map { "<p:sldLayoutId id=\"\(2_147_483_648 + $0)\" r:id=\"rId\($0)\"/>" }.joined())</p:sldLayoutIdLst><p:hf hdr=\"0\" ftr=\"0\" dt=\"0\"/><p:txStyles><p:titleStyle>\(level(3000, font: "+mj-lt", color: "accent1", bold: true, line: 95))</p:titleStyle><p:bodyStyle>\(level(2400, font: "+mn-lt", color: "tx1", bullet: true, before: 1200, line: 105))</p:bodyStyle><p:otherStyle/></p:txStyles></p:sldMaster>"
    }
    private static func layouts() -> [String] {
        func layout(_ name: String, _ type: String, _ shapes: String, dark: Bool = false) -> String {
            OfficeXML.head + "<p:sldLayout \(ns)\(type.isEmpty ? "" : " type=\"\(type)\"") preserve=\"1\"><p:cSld name=\"\(name)\">\(dark ? "<p:bg><p:bgPr><a:solidFill><a:schemeClr val=\"accent1\"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>" : "")<p:spTree>\(group)\(shapes)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>"
        }
        let top = "<a:bodyPr anchor=\"t\"><a:normAutofit/></a:bodyPr>", low = "<a:bodyPr anchor=\"b\"><a:normAutofit/></a:bodyPr>"
        return [
            layout("Titelfolie", "title", shape(2, "Titel", "type=\"ctrTitle\"", Box(x: 0.7, y: 2.2, w: 10.6, h: 3.2), level(5400, font: "+mj-lt", color: "bg1", bold: true, line: 92), sample("Titel"), body: low) + shape(3, "Untertitel", "type=\"subTitle\" idx=\"1\"", Box(x: 0.7, y: 5.65, w: 10.6, h: 1.1), level(2200, font: "+mn-lt", color: "bg1"), sample("Untertitel"), body: top), dark: true),
            layout("Titel links, Inhalt rechts", "obj", shape(2, "Titel", "type=\"title\"", titleBox, "", sample("Titel"), body: top) + shape(3, "Inhalt", "type=\"body\" idx=\"1\"", bodyBox, "", sample("Inhalt"), body: top)),
            layout("Tabelle", "titleOnly", shape(2, "Titel", "type=\"title\"", wide, level(2800, font: "+mj-lt", color: "accent1", bold: true, line: 95), sample("Titel"), body: low)),
            layout("Zahl", "", shape(2, "Titel", "type=\"title\"", titleBox, "", sample("Titel"), body: top) + shape(3, "Zahl", "type=\"body\" idx=\"1\"", Box(x: 4.85, y: 1.6, w: 7.75, h: 2.2), level(11500, font: "+mj-lt", color: "accent1", bold: true, line: 90), sample("42"), body: low) + shape(4, "Beschreibung", "type=\"body\" idx=\"2\"", Box(x: 4.85, y: 4.0, w: 6.4, h: 2), level(2200, font: "+mn-lt", color: "tx1", line: 105), sample("Was die Zahl bedeutet"), body: top)),
        ]
    }
    private static func theme(_ hex: String) -> String {
        func color(_ n: String, _ v: String) -> String { "<a:\(n)><a:srgbClr val=\"\(v)\"/></a:\(n)>" }
        func font(_ n: String, _ f: String) -> String { "<a:\(n)><a:latin typeface=\"\(f)\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/></a:\(n)>" }
        let fill = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>", effect = "<a:effectStyle><a:effectLst/></a:effectStyle>"
        func line(_ w: Int) -> String { "<a:ln w=\"\(w)\"><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:ln>" }
        return OfficeXML.head + "<a:theme xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" name=\"Torque\"><a:themeElements><a:clrScheme name=\"Torque\">\(color("dk1", "111111"))\(color("lt1", "FFFFFF"))\(color("dk2", "595959"))\(color("lt2", "EDEDED"))\(color("accent1", hex))\(color("accent2", "595959"))\(color("accent3", "8C8C8C"))\(color("accent4", "B08900"))\(color("accent5", "2F5D3A"))\(color("accent6", "93361F"))\(color("hlink", hex))\(color("folHlink", "595959"))</a:clrScheme><a:fontScheme name=\"Torque\">\(font("majorFont", "Trebuchet MS"))\(font("minorFont", "Georgia"))</a:fontScheme><a:fmtScheme name=\"Torque\"><a:fillStyleLst>\(fill)\(fill)\(fill)</a:fillStyleLst><a:lnStyleLst>\(line(6350))\(line(12700))\(line(19050))</a:lnStyleLst><a:effectStyleLst>\(effect)\(effect)\(effect)</a:effectStyleLst><a:bgFillStyleLst>\(fill)\(fill)\(fill)</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>"
    }
}
