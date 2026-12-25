import Foundation

public enum OfficeError: LocalizedError, Equatable {
    case notOffice, tooBig, encoding, broken(String), plan(String)
    public var errorDescription: String? {
        switch self {
        case .notOffice: "Das ist keine Word-, Excel- oder PowerPoint-Datei. Alte Formate wie .doc speicherst du vorher als .docx."
        case .tooBig: "Die Datei ist zu groß. Bis 60 MB geht es."
        case .encoding: "Die Datei benutzt eine Zeichenkodierung, die Timely nicht kennt."
        case .broken(let part): "Die Datei ist beschädigt (\(part))."
        case .plan(let why): why
        }
    }
}

public enum OfficeKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case word, excel, powerpoint, pdf
    public var id: String { rawValue }
    public var title: String { switch self { case .word: "Word"; case .excel: "Excel"; case .powerpoint: "PowerPoint"; case .pdf: "PDF" } }
    public var fileExtension: String { switch self { case .word: "docx"; case .excel: "xlsx"; case .powerpoint: "pptx"; case .pdf: "pdf" } }
    public init?(fileExtension: String) {
        guard let hit = Self.allCases.first(where: { $0.fileExtension == fileExtension.lowercased() }) else { return nil }
        self = hit
    }
}

/// Schreibt ZIP ohne Kompression. Unveränderte Teile einer Vorlage behalten ihre gepackten Bytes.
public enum OfficeZip {
    public struct Part: Sendable {
        public var name: String, data: Data
        public init(_ name: String, _ data: Data) { self.name = name; self.data = data }
        public init(_ name: String, _ text: String) { self.name = name; data = Data(text.utf8) }
    }
    private struct Item { var name: String, body: Data, size: Int, crc: UInt32, method: UInt16 }
    static let limit = 60_000_000

    public static func pack(_ parts: [Part]) -> Data {
        write(parts.map { Item(name: $0.name, body: $0.data, size: $0.data.count, crc: ImportZip.crc32($0.data), method: 0) })
    }

    public static func rewrite(_ source: Data, replacing new: [String: Data]) throws -> Data {
        let source = Data(source)
        return try write(ImportZip.entries(in: source).map { e in
            if let data = new[e.name] { return Item(name: e.name, body: data, size: data.count, crc: ImportZip.crc32(data), method: 0) }
            guard !e.locked, e.offset + 30 <= source.count else { throw OfficeError.broken(e.name) }
            let start = e.offset + 30 + Int(source[e.offset + 26]) + Int(source[e.offset + 27]) << 8 + Int(source[e.offset + 28]) + Int(source[e.offset + 29]) << 8
            guard start + e.packed <= source.count else { throw OfficeError.broken(e.name) }
            return Item(name: e.name, body: source.subdata(in: start..<(start + e.packed)), size: e.size, crc: e.crc, method: e.method)
        })
    }

    /// Alle lesbaren Teile. Begrenzt, damit ein präpariertes Archiv den Speicher nicht füllt.
    static func open(_ data: Data) throws -> (names: [String], read: (String) throws -> Data?) {
        guard data.count <= limit else { throw OfficeError.tooBig }
        guard let entries = try? ImportZip.entries(in: data) else { throw OfficeError.notOffice }
        let known = Dictionary(entries.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        return (entries.map(\.name), { name in try known[name].map { try ImportZip.read($0, in: data, limit: limit) } })
    }

    private static func write(_ items: [Item]) -> Data {
        var out = Data(), index = Data()
        func u16(_ v: Int, _ d: inout Data) { d.append(contentsOf: [UInt8(v & 255), UInt8(v >> 8 & 255)]) }
        func u32(_ v: Int, _ d: inout Data) { u16(v & 0xffff, &d); u16(v >> 16 & 0xffff, &d) }
        for i in items {
            let name = Data(i.name.utf8), at = out.count
            func head(_ d: inout Data) {
                u16(20, &d); u16(0x0800, &d); u16(Int(i.method), &d); u16(0, &d); u16(0x5a21, &d)   // 1. Januar 2025
                u32(Int(i.crc), &d); u32(i.body.count, &d); u32(i.size, &d); u16(name.count, &d); u16(0, &d)
            }
            u32(0x0403_4b50, &out); head(&out); out += name; out += i.body
            u32(0x0201_4b50, &index); u16(20, &index); head(&index)
            u16(0, &index); u16(0, &index); u16(0, &index); u32(0, &index); u32(at, &index); index += name
        }
        let start = out.count
        out += index
        u32(0x0605_4b50, &out); u32(0, &out); u16(items.count, &out); u16(items.count, &out); u32(index.count, &out); u32(start, &out); u16(0, &out)
        return out
    }
}

/// XML mit Bytepositionen. Geändert wird nur, was in `Edit` steht, alles andere bleibt Byte für Byte gleich.
final class XMLMap {
    final class Node {
        let name: String
        fileprivate(set) var open: Range<Int>, close: Range<Int>
        fileprivate(set) var children: [Node] = []
        private(set) weak var parent: Node?
        fileprivate let head: String
        init(name: String, head: String, open: Range<Int>, parent: Node?) { self.name = name; self.head = head; self.open = open; close = open.upperBound..<open.upperBound; self.parent = parent }

        var whole: Range<Int> { open.lowerBound..<close.upperBound }
        var isEmptyTag: Bool { close.isEmpty }
        func child(_ n: String) -> Node? { children.first { $0.name == n } }
        /// Alle Nachfahren mit diesem Namen, in Lesereihenfolge. `within` hält vor verschachtelten Elementen an.
        func all(_ n: String, not stop: Set<String> = []) -> [Node] {
            var out: [Node] = []
            func walk(_ node: Node) { for c in node.children { if c.name == n { out.append(c) }; if !stop.contains(c.name) { walk(c) } } }
            walk(self)
            return out
        }
        func inside(_ names: Set<String>) -> Bool { var p = parent; while let n = p { if names.contains(n.name) { return true }; p = n.parent }; return false }
        func attribute(_ n: String) -> String? {
            guard let r = head.range(of: "(?<=\\s)" + NSRegularExpression.escapedPattern(for: n) + "\\s*=\\s*(\"[^\"]*\"|'[^']*')", options: .regularExpression) else { return nil }
            let v = head[r].drop { $0 != "\"" && $0 != "'" }
            return XMLMap.plain(String(v.dropFirst().dropLast()))
        }
    }
    struct Edit { var range: Range<Int>, text: String }

    let bytes: [UInt8]
    let root: Node

    init(_ data: Data) throws {
        var b = [UInt8](data)
        if b.starts(with: [0xEF, 0xBB, 0xBF]) { b.removeFirst(3) }
        guard !b.starts(with: [0xFF, 0xFE]), !b.starts(with: [0xFE, 0xFF]) else { throw OfficeError.encoding }
        bytes = b
        let top = Node(name: "", head: "", open: 0..<0, parent: nil)
        var stack = [top], i = 0
        func seek(_ pattern: [UInt8], from: Int) throws -> Int {
            var k = from
            while k + pattern.count <= b.count { if b[k] == pattern[0], b[k..<(k + pattern.count)].elementsEqual(pattern) { return k + pattern.count }; k += 1 }
            throw OfficeError.broken("XML")
        }
        while i < b.count {
            guard b[i] == 60 else { i += 1; continue }
            if b[i...].starts(with: Array("<!--".utf8)) { i = try seek(Array("-->".utf8), from: i); continue }
            if b[i...].starts(with: Array("<![CDATA[".utf8)) { i = try seek(Array("]]>".utf8), from: i); continue }
            if b[i...].starts(with: Array("<?".utf8)) { i = try seek(Array("?>".utf8), from: i); continue }
            // Office schreibt nie eine DTD. Wer eine mitbringt, will etwas anderes.
            if b[i...].starts(with: Array("<!".utf8)) { throw OfficeError.broken("DTD") }
            var j = i + 1, quote: UInt8 = 0
            while j < b.count, quote != 0 || b[j] != 62 { if quote != 0 { if b[j] == quote { quote = 0 } } else if b[j] == 34 || b[j] == 39 { quote = b[j] }; j += 1 }
            guard j < b.count else { throw OfficeError.broken("XML") }
            if b[i + 1] == 47 {
                guard stack.count > 1 else { throw OfficeError.broken("XML") }
                let n = stack.removeLast()
                guard String(decoding: b[(i + 2)..<j], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == n.name else { throw OfficeError.broken("XML") }
                n.close = i..<(j + 1)
            } else {
                let empty = b[j - 1] == 47, head = String(decoding: b[(i + 1)..<(empty ? j - 1 : j)], as: UTF8.self)
                let n = Node(name: String(head.prefix { !$0.isWhitespace }), head: head, open: i..<(j + 1), parent: stack.last)
                stack.last!.children.append(n)
                if !empty { guard stack.count < 400 else { throw OfficeError.broken("XML") }; stack.append(n) }
            }
            i = j + 1
        }
        guard stack.count == 1, let first = top.children.first else { throw OfficeError.broken("XML") }
        // Das oberste Element hält den Baum, `top` darf verschwinden
        root = first
    }

    func raw(_ r: Range<Int>) -> String { String(decoding: bytes[r], as: UTF8.self) }
    func raw(_ n: Node) -> String { raw(n.whole) }
    /// Text eines Blattes wie w:t
    func text(_ n: Node) -> String {
        guard !n.isEmptyTag else { return "" }
        return Self.plain(raw(n.open.upperBound..<n.close.lowerBound))
    }

    func applying(_ edits: [Edit]) -> Data {
        var out = Data(), at = 0
        for e in edits.enumerated().sorted(by: { ($0.element.range.lowerBound, $0.offset) < ($1.element.range.lowerBound, $1.offset) }).map(\.element) where e.range.lowerBound >= at {
            out.append(contentsOf: bytes[at..<e.range.lowerBound]); out.append(contentsOf: e.text.utf8); at = e.range.upperBound
        }
        out.append(contentsOf: bytes[at...])
        return out
    }

    static func plain(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = "", rest = Substring(s)
        while let a = rest.firstIndex(of: "&") {
            out += rest[..<a]; rest = rest[a...]
            guard let e = rest.prefix(12).firstIndex(of: ";") else { out += "&"; rest = rest.dropFirst(); continue }
            let n = rest[rest.index(after: a)..<e]
            let hit: String? = switch n {
            case "amp": "&"; case "lt": "<"; case "gt": ">"; case "quot": "\""; case "apos": "'"
            default: n.hasPrefix("#") ? (n.hasPrefix("#x") ? UInt32(n.dropFirst(2), radix: 16) : UInt32(n.dropFirst())).flatMap(Unicode.Scalar.init).map { String(Character($0)) } : nil
            }
            out += hit ?? "&\(n);"; rest = rest[rest.index(after: e)...]
        }
        return out + rest
    }
    /// Für Text und Attribute. Steuerzeichen, die XML verbietet, fallen weg.
    static func escaped(_ s: String) -> String {
        var out = ""
        for u in s.unicodeScalars {
            switch u {
            case "&": out += "&amp;"; case "<": out += "&lt;"; case ">": out += "&gt;"; case "\"": out += "&quot;"
            default: if u.value >= 32 || u == "\n" || u == "\t", u.value != 0xFFFE, u.value != 0xFFFF { out.unicodeScalars.append(u) }
            }
        }
        return out
    }
}
