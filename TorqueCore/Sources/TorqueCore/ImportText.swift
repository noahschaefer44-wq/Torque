import Foundation

/// Markdown und reiner Text.
enum ImportText {
    /// UTF-8, UTF-16 mit Kennung, sonst Windows-1252.
    static func decode(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let s = String(data: data, encoding: .utf16) { return clean(s) }
        return clean(String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self))
    }
    private static func clean(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return t.hasPrefix("\u{FEFF}") ? String(t.dropFirst()) : t
    }

    /// Erste Zeile als Überschrift, ohne Markdown-Zeichen.
    static func headline(_ text: String) -> String {
        let line = text.split(separator: "\n").lazy.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#*_> \t-")) }.first { !$0.isEmpty } ?? ""
        return line.count <= 60 ? line : line.prefix(59).trimmingCharacters(in: .whitespaces) + "…"
    }

    static func markdown(_ source: String, title: String, modified: Date) -> ImportedNote? {
        var text = source, date = modified
        // Kopfdaten zwischen zwei Strichzeilen
        if let head = source.prefixMatch(of: #/---[ \t]*\n(?<fields>(?:[^\n]*\n)*?)---[ \t]*(?:\n|$)/#) {
            text = String(source[head.range.upperBound...])
            for line in head.fields.split(separator: "\n") {
                let pair = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'\t")) }
                if pair.count == 2, ["date", "created", "datum", "erstellt"].contains(pair[0].lowercased()), let d = ImportDate.parse(pair[1]) { date = d; break }
            }
        }
        return note("markdown", text, title, ImportDate.parse(title) ?? date)
    }

    static func plain(_ text: String, title: String, modified: Date) -> ImportedNote? {
        note("txt", text, title, ImportDate.leading(title) ?? modified)
    }

    private static func note(_ source: String, _ raw: String, _ name: String, _ date: Date) -> ImportedNote? {
        var links: [String] = []
        let text = raw.replacing(#/(!?)\[\[([^\[\]|]+)(?:\|([^\[\]]*))?\]\]/#) { m -> String in
            // „Ordner/Ziel#Abschnitt“ meint die Notiz „Ziel“.
            let path = m.2.split(separator: "#", omittingEmptySubsequences: false)[0]
            let target = (String(path) as NSString).lastPathComponent, ending = (target as NSString).pathExtension.lowercased()
            if m.1 == "!", ["png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "pdf", "mp3", "m4a", "wav", "mov", "mp4", "webm", "canvas"].contains(ending) { return "" }
            let shown = m.3.map(String.init)
            // Verweis innerhalb derselben Notiz
            guard !target.trimmingCharacters(in: .whitespaces).isEmpty else { return shown ?? String(m.2.drop { $0 == "#" || $0 == "^" }) }
            let title = MemoryText.title(ending == "md" ? (target as NSString).deletingPathExtension : target)
            links.append(title)
            return "[[" + title + (shown.map { "|" + $0 } ?? "") + "]]"
        }.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || source == "markdown" else { return nil }
        let title = MemoryText.title(name)
        return ImportedNote(id: StableID.make(source, MemoryText.key(title)), title: title, text: text, links: links, date: date)
    }
}

/// Datumsangaben aus Exporten, ohne DateFormatter, weil es viele sind.
enum ImportDate {
    /// `monthFirst`: 3/4/2025 ist der 4. März.
    static func parse(_ s: String, monthFirst: Bool = false, zone: TimeZone = .current) -> Date? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (6...80).contains(t.count) else { return nil }
        if let m = t.wholeMatch(of: #/(\d{4})[-\/](\d{1,2})[-\/](\d{1,2})(?:[T ](\d{1,2}):(\d{2})(?::(\d{2})(?:[.,]\d+)?)?)? ?(Z|UTC|[+-]\d{2}:?\d{2})?/#) {
            return date(m.1, m.2, m.3, m.4, m.5, m.6, zone: m.7.flatMap(offset) ?? zone)
        }
        if let m = t.wholeMatch(of: #/(\d{1,2})\. ?(\d{1,2})\. ?(\d{4}|\d{2})(?:,? (\d{1,2}):(\d{2})(?::(\d{2}))?)?(?: Uhr)?/#) {
            return date(year(m.3), m.2, m.1, m.4, m.5, m.6, zone: zone)
        }
        if let m = t.wholeMatch(of: #/(\d{1,2})\/(\d{1,2})\/(\d{4}|\d{2})(?:,? (\d{1,2}):(\d{2})(?::(\d{2}))?)?/#) {
            return date(year(m.3), monthFirst ? m.1 : m.2, monthFirst ? m.2 : m.1, m.4, m.5, m.6, zone: zone)
        }
        if let m = t.firstMatch(of: #/(\d{4})年(\d{1,2})月(\d{1,2})日/#) { return date(m.1, m.2, m.3, nil, nil, nil, zone: zone) }
        return written(t, zone)
    }

    /// Datum am Anfang eines Dateinamens, etwa „2025-03-04 Segeln“.
    static func leading(_ s: String) -> Date? {
        s.prefixMatch(of: #/\d{4}-\d{2}-\d{2}(?!\d)/#).flatMap { parse(String($0.0)) } ?? parse(s)
    }

    /// Ausgeschrieben wie „Dienstag, 23. Dezember 2026“ oder „Tuesday, December 23, 2026“.
    private static func written(_ t: String, _ zone: TimeZone) -> Date? {
        let words = t.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard words.count <= 7, let y = words.first(where: { $0.count == 4 && Int($0) != nil }), let m = words.lazy.compactMap(month).first else { return nil }
        let day = words.lazy.map { $0.filter(\.isNumber) }.first { (1...2).contains($0.count) }
        guard let day else { return nil }
        return date(Substring(y), Substring(String(m)), Substring(day), nil, nil, nil, zone: zone)
    }

    /// Deutsch, Englisch, Französisch, Spanisch, Italienisch.
    private static let months: [[String]] = [
        ["jan", "gen", "ene"], ["feb", "fev"], ["mar", "mrz"], ["apr", "avr", "abr"], ["mai", "may", "mag"], ["jun", "juin", "giu"],
        ["jul", "juil", "lug"], ["aug", "aou", "ago"], ["sep", "set"], ["okt", "oct", "ott"], ["nov"], ["dez", "dec", "dic"],
    ]
    private static func month(_ word: String) -> Int? {
        let w = MemoryText.key(word)
        // Wochentage beginnen teils gleich: mardi, martes, martedi, Marcoledi gibt es nicht als Monat.
        guard w.count >= 3, !["mardi", "martes", "martedi"].contains(w) else { return nil }
        return months.firstIndex { $0.contains { w.hasPrefix($0) } }.map { $0 + 1 }
    }

    private static func year(_ s: Substring) -> Substring { s.count == 2 ? "20" + s : s }
    private static func offset(_ s: Substring) -> TimeZone? {
        guard s != "Z", s != "UTC" else { return TimeZone(secondsFromGMT: 0) }
        let d = s.filter(\.isNumber)
        guard let h = Int(d.prefix(2)), let m = Int(d.suffix(2)) else { return nil }
        return TimeZone(secondsFromGMT: (s.first == "-" ? -1 : 1) * (h * 3600 + m * 60))
    }

    /// Ohne Uhrzeit gilt Mittag, dann verschiebt keine Zeitzone den Tag.
    private static func date(_ y: Substring, _ mo: Substring, _ d: Substring, _ h: Substring?, _ mi: Substring?, _ s: Substring?, zone: TimeZone) -> Date? {
        guard let y = Int(y), let mo = Int(mo), let d = Int(d), (1900...2200).contains(y), (1...12).contains(mo), (1...31).contains(d) else { return nil }
        let hour = h.flatMap { Int($0) } ?? 12, minute = mi.flatMap { Int($0) } ?? 0, second = s.flatMap { Int($0) } ?? 0
        guard hour < 24, minute < 60, second < 61 else { return nil }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        let parts = DateComponents(year: y, month: mo, day: d, hour: hour, minute: minute, second: second)
        guard let out = c.date(from: parts), c.component(.day, from: out) == d else { return nil }
        return out
    }
}

/// Tabellen mit Datum und Text.
enum ImportCSV {
    static func entries(_ text: String) throws -> (entries: [ImportedEntry], skipped: Int) {
        var rows = parse(text)
        guard let first = rows.first else { return ([], 0) }
        let width = first.count, sample = rows.dropFirst().prefix(50)
        func column(_ c: Int) -> [String] { sample.map { c < $0.count ? $0[c] : "" } }
        // Mindestens die Hälfte der Zeilen muss dort ein Datum haben.
        func isDate(_ c: Int) -> Bool {
            let cells = sample.isEmpty ? [first[c]] : column(c)
            return cells.filter { ImportDate.parse($0) != nil || ImportDate.parse($0, monthFirst: true) != nil }.count * 2 >= cells.count
        }
        let heads = first.map { MemoryText.key($0) }
        let dated = (0..<width).filter(isDate)
        guard let when = dated.first(where: { ["datum", "date", "erstellt", "created", "tag", "day"].contains(heads[$0]) }) ?? dated.first else { throw ImportError.noDate }
        let hasHead = ImportDate.parse(first[when]) == nil && ImportDate.parse(first[when], monthFirst: true) == nil
        if hasHead { rows.removeFirst() }
        let monthFirst = rows.contains { row in when < row.count && ImportDate.parse(row[when]) == nil && ImportDate.parse(row[when], monthFirst: true) != nil }
        let name = hasHead ? heads.firstIndex { ["titel", "title", "betreff", "uberschrift"].contains($0) } : nil
        let rest = (0..<width).filter { $0 != when && $0 != name }
        func length(_ c: Int) -> Int { (sample.isEmpty ? [first[c]] : column(c)).reduce(0) { $0 + $1.count } }
        let named = hasHead ? rest.first { ["text", "inhalt", "content", "entry", "eintrag", "note", "notiz", "body"].contains(heads[$0]) } : nil
        guard let body = named ?? rest.max(by: { length($0) < length($1) }) ?? name else { throw ImportError.unknown }

        var out: [ImportedEntry] = [], skipped = 0
        for row in rows {
            guard when < row.count, body < row.count, let date = ImportDate.parse(row[when], monthFirst: monthFirst) else { skipped += 1; continue }
            let text = row[body].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { skipped += 1; continue }
            let title = name.flatMap { $0 < row.count && !row[$0].isEmpty ? row[$0] : nil } ?? ImportText.headline(text)
            out.append(ImportedEntry(id: StableID.make("csv", row[when], text), date: date, title: title, text: text))
        }
        return (out, skipped)
    }

    /// RFC 4180 mit Komma, Semikolon oder Tabulator.
    static func parse(_ text: String) -> [[String]] {
        let head = text.prefix { $0 != "\n" }
        let separator = [",", ";", "\t"].max { a, b in head.filter { String($0) == a }.count < head.filter { String($0) == b }.count }!.first!
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false
        var it = text.makeIterator(), next = it.next()
        func flush() { row.append(cell); cell = "" }
        func endRow() { flush(); if row.contains(where: { !$0.isEmpty }) { rows.append(row) }; row = [] }
        while let c = next {
            next = it.next()
            if quoted {
                if c != "\"" { cell.append(c) } else if next == "\"" { cell.append(c); next = it.next() } else { quoted = false }
            } else if c == "\"", cell.isEmpty { quoted = true }
            else if c == separator { flush() }
            else if c == "\n" { endRow() }
            else { cell.append(c) }
        }
        endRow()
        return rows
    }
}

/// Export der Apple-App Journal: eine HTML-Datei je Eintrag im Ordner „Entries“.
enum ImportHTML {
    static func journal(_ html: String, name: String) -> ImportedEntry? {
        // Ohne Kopfzeile ist es das Inhaltsverzeichnis oder eine fremde Seite.
        guard let parts = split(html), let head = parts.head else { return nil }
        guard let date = ImportDate.parse(head) ?? ImportDate.leading(name) else { return nil }
        let text = [parts.title, parts.body].filter { !$0.isEmpty }.joined(separator: "\n\n")
        guard !text.isEmpty else { return nil }
        return ImportedEntry(id: StableID.make("applejournal", name, head), date: date, title: ImportText.headline(text), text: parts.body.isEmpty ? parts.title : parts.body)
    }

    private static func split(_ html: String) -> (head: String?, title: String, body: String)? {
        var head = "", title = "", body = "", found = false
        // Offener Bereich mit Sonderrolle und wie tief er steckt
        var mode = "", tag = "", depth = 0
        var rest = Substring(html)
        func put(_ s: String) {
            switch mode {
            case "pageHeader": head += s
            case "title": title += s
            case "skip": break
            default: body += s
            }
        }
        while !rest.isEmpty {
            guard let open = rest.firstIndex(of: "<") else { put(entities(rest)); break }
            put(entities(rest[..<open]))
            if rest[open...].hasPrefix("<!--") {
                rest = rest[open...].range(of: "-->").map { rest[$0.upperBound...] } ?? ""
                continue
            }
            guard let close = rest[open...].firstIndex(of: ">") else { break }
            let inner = rest[rest.index(after: open)..<close]
            rest = rest[rest.index(after: close)...]
            let ending = inner.hasPrefix("/"), name = inner.drop { $0 == "/" }.prefix { $0.isLetter || $0.isNumber }.lowercased()
            if ["script", "style", "head"].contains(name), !ending {
                rest = rest.range(of: "</" + name + ">", options: .caseInsensitive).map { rest[$0.upperBound...] } ?? ""
                continue
            }
            if mode.isEmpty {
                let classes = inner.firstMatch(of: #/class\s*=\s*["']([^"']*)["']/#).map { $0.1.split(separator: " ").map(String.init) } ?? []
                if !ending, !inner.hasSuffix("/"), let special = classes.first(where: { ["pageHeader", "title", "assetGrid"].contains($0) }) {
                    mode = special == "assetGrid" ? "skip" : special
                    tag = name
                    depth = 1
                    if special == "pageHeader" { found = true }
                    continue
                }
            } else if name == tag {
                depth += ending ? -1 : inner.hasSuffix("/") ? 0 : 1
                if depth == 0 { mode = ""; body += "\n"; continue }
            }
            if ["br", "p", "div", "li", "h1", "h2", "h3", "blockquote", "article", "section"].contains(name) { put("\n") }
            if name == "li", !ending { put("- ") }
        }
        return (found ? squeeze(head).replacingOccurrences(of: "\n", with: " ") : nil, squeeze(title), squeeze(body))
    }

    /// Leerraum wie im Browser zusammenfassen, höchstens eine Leerzeile.
    private static func squeeze(_ s: String) -> String {
        let lines = s.split(separator: "\n", omittingEmptySubsequences: false).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return lines.joined(separator: "\n").replacing(#/\n{3,}/#) { _ in "\n\n" }.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü",
                                "szlig": "ß", "ndash": "–", "mdash": "—", "hellip": "…", "bdquo": "„", "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’", "euro": "€"]
    private static func entities(_ s: Substring) -> String {
        guard s.contains("&") else { return String(s) }
        return String(s).replacing(#/&(#[xX]?[0-9a-fA-F]+|[A-Za-z]+);/#) { m -> String in
            guard m.1.hasPrefix("#") else { return named[String(m.1)] ?? String(m.0) }
            let digits = m.1.dropFirst(), hex = digits.first == "x" || digits.first == "X"
            let value = hex ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
        }
    }
}
