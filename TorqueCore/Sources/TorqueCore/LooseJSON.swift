import Foundation

/// Tolerantes JSON für Antworten kleiner Modelle: Codeblöcke, Hüllen, abgeschnittene Listen, falsche Typen.
enum LooseJSON: Decodable {
    case null, bool(Bool), number(Double), string(String), array([LooseJSON]), object([String: LooseJSON])

    static let maxBytes = 20_000

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([LooseJSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: LooseJSON].self)) }
    }

    /// Text eines einfachen Wertes. Platzhalter wie "null" zählen als leer.
    var text: String? {
        switch self {
        case .string(let s):
            let t = PlanPrompt.clean(s)
            return ["", "null", "nil", "none", "-", "n/a", "unbekannt", "undefined"].contains(t.lowercased()) ? nil : t
        case .number(let n):
            guard n.isFinite, abs(n) < 1e9 else { return nil }
            return n == n.rounded() ? String(Int(n)) : String(n)
        default: return nil
        }
    }

    /// Sucht Einträge im Text. `item` bekommt kleingeschriebene Schlüssel.
    static func objects<T>(in output: String, as item: ([String: LooseJSON]) -> T?) -> [T] {
        var text = output
        // Denktext kann Zwischenstände enthalten.
        if let end = text.range(of: "</think>", options: .backwards) { text = String(text[end.upperBound...]) }
        let bytes = Array(text.utf8.prefix(maxBytes))
        var lastArray: [T]?
        var loose: [T] = []
        var i = 0
        while i < bytes.count {
            if bytes[i] == UInt8(ascii: "[") || bytes[i] == UInt8(ascii: "{"),
               let (json, next) = balanced(bytes, from: i),
               let value = try? JSONDecoder().decode(LooseJSON.self, from: Data(json)) {
                let found = value.items(item, depth: 0)
                if !found.isEmpty {
                    if case .array = value { lastArray = found } else { loose += found }
                    i = next
                    continue
                }
            }
            i += 1
        }
        return lastArray ?? loose
    }

    private func items<T>(_ item: ([String: LooseJSON]) -> T?, depth: Int) -> [T] {
        guard depth < 5 else { return [] }
        switch self {
        case .array(let list): return list.flatMap { $0.items(item, depth: depth + 1) }
        case .object(let raw):
            let o = Dictionary(raw.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
            // Hülle wie {"items":[...]} vor dem Eintrag selbst prüfen, sie kann auch einen Titel tragen.
            let nested = o.sorted { $0.key < $1.key }.flatMap { pair -> [T] in
                switch pair.value { case .array, .object: return pair.value.items(item, depth: depth + 1); default: return [] }
            }
            return nested.isEmpty ? (item(o).map { [$0] } ?? []) : nested
        default: return []
        }
    }

    /// Schneidet einen geschlossenen JSON-Block aus und repariert Kommas am Ende sowie Umbrüche in Texten.
    private static func balanced(_ b: [UInt8], from start: Int) -> (json: [UInt8], next: Int)? {
        var stack: [UInt8] = [], out: [UInt8] = []
        var inString = false, escaped = false
        for i in start..<b.count {
            let c = b[i]
            if inString {
                if c < 0x20 { out.append(0x20); escaped = false; continue }
                out.append(c)
                if escaped { escaped = false }
                else if c == UInt8(ascii: "\\") { escaped = true }
                else if c == UInt8(ascii: "\"") { inString = false }
                continue
            }
            switch c {
            case UInt8(ascii: "\""): inString = true
            case UInt8(ascii: "["): stack.append(UInt8(ascii: "]"))
            case UInt8(ascii: "{"): stack.append(UInt8(ascii: "}"))
            case UInt8(ascii: "]"), UInt8(ascii: "}"):
                guard stack.popLast() == c else { return nil }
                while let last = out.last, last <= 0x20 { out.removeLast() }
                if out.last == UInt8(ascii: ",") { out.removeLast() }
            default: break
            }
            // Begrenzte Tiefe hält auch entgleiste Ausgaben schnell.
            if stack.count > 12 { return nil }
            out.append(c)
            if stack.isEmpty { return (out, i + 1) }
        }
        return nil
    }
}
