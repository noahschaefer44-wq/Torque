import Foundation

/// Liest IMAP-Antworten (RFC 3501). Kennt kein Netz, bekommt nur Bytes.
public enum MailIMAP {
    public enum Failure: Error, Equatable { case malformed, tooLarge, unsafeText }

    public indirect enum Value: Equatable, Sendable {
        case atom(String), text(Data), list([Value]), empty
        public var string: String? {
            switch self {
            case .atom(let s): s
            case .text(let d): String(decoding: d, as: UTF8.self)
            case .list, .empty: nil
            }
        }
        public var list: [Value] { if case .list(let l) = self { l } else { [] } }
    }

    /// `tag` ist "*", "+" oder die Marke des Befehls.
    public struct Response: Equatable, Sendable {
        public var tag = "", name = ""
        public var number: UInt32?
        public var values: [Value] = []
        public var code = "", text = ""
    }

    // MARK: Rahmen

    /// Sammelt Bytes und gibt vollständige Antworten heraus, auch wenn Literale zerteilt ankommen.
    public struct Reader: Sendable {
        private var buffer: [UInt8] = []
        private var lineStart = 0, scan = 0
        private let limit: Int
        public init(limit: Int = 8_000_000) { self.limit = limit }

        public mutating func append(_ data: Data) { buffer += data }

        public mutating func next() throws -> Response? {
            while true {
                if buffer.count > limit { throw Failure.tooLarge }
                guard scan <= buffer.count else { return nil }
                guard let end = buffer[scan...].firstIndex(of: 10) else { scan = buffer.count; return nil }
                if let n = literal(buffer[lineStart..<end]), !isStatus() {
                    guard n <= limit else { throw Failure.tooLarge }
                    lineStart = end + 1 + n
                    scan = lineStart
                    continue
                }
                let frame = Array(buffer[..<end])
                buffer.removeFirst(end + 1)
                lineStart = 0; scan = 0
                if frame.allSatisfy({ $0 == 13 }) { continue }
                var parser = Parser(bytes: frame)
                return try parser.response()
            }
        }

        private func literal(_ line: ArraySlice<UInt8>) -> Int? {
            var l = line
            if l.last == 13 { l.removeLast() }
            guard l.last == UInt8(ascii: "}"), let open = l.lastIndex(of: UInt8(ascii: "{")) else { return nil }
            var digits = l[(open + 1)..<(l.endIndex - 1)]
            if digits.last == UInt8(ascii: "+") { digits.removeLast() }
            guard !digits.isEmpty, digits.count < 12, digits.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(String(decoding: digits, as: UTF8.self))
        }

        /// Freitext nach OK oder NO darf wie ein Literal aussehen.
        private func isStatus() -> Bool {
            let words = buffer.prefix(80).split(separator: 32, maxSplits: 2)
            guard words.count > 1 else { return false }
            return MailIMAP.statusNames.contains(String(decoding: words[1], as: UTF8.self).uppercased())
        }
    }

    static let statusNames: Set<String> = ["OK", "NO", "BAD", "BYE", "PREAUTH"]

    // MARK: Zerlegen

    struct Parser {
        let bytes: [UInt8]
        var i = 0
        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func response() throws -> Response {
            var r = Response()
            r.tag = word()
            guard !r.tag.isEmpty else { throw Failure.malformed }
            if r.tag == "+" { r.text = rest(); return r }
            var name = word()
            if r.tag == "*", let n = UInt32(name) { r.number = n; name = word() }
            r.name = name.uppercased()
            guard !r.name.isEmpty else { throw Failure.malformed }
            if MailIMAP.statusNames.contains(r.name) {
                var text = rest()
                if text.hasPrefix("["), let close = text.firstIndex(of: "]") {
                    r.code = String(text[text.index(after: text.startIndex)..<close])
                    text = String(text[text.index(after: close)...])
                }
                r.text = text.trimmingCharacters(in: .whitespaces)
                return r
            }
            r.values = try values(depth: 0)
            return r
        }

        private mutating func word() -> String {
            while i < bytes.count, bytes[i] == 32 { i += 1 }
            let start = i
            while i < bytes.count, bytes[i] != 32, bytes[i] != 13 { i += 1 }
            return String(decoding: bytes[start..<i], as: UTF8.self)
        }
        private mutating func rest() -> String {
            let s = String(decoding: bytes[i...], as: UTF8.self)
            i = bytes.count
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private mutating func values(depth: Int) throws -> [Value] {
            guard depth < 60 else { throw Failure.malformed }
            var out: [Value] = []
            while i < bytes.count {
                switch bytes[i] {
                case 32, 13, 10: i += 1
                case UInt8(ascii: "("):
                    i += 1
                    out.append(.list(try values(depth: depth + 1)))
                case UInt8(ascii: ")"):
                    guard depth > 0 else { throw Failure.malformed }
                    i += 1
                    return out
                case UInt8(ascii: "\""): out.append(.text(try quoted()))
                case UInt8(ascii: "{"): out.append(.text(try literal()))
                default:
                    let s = atom()
                    out.append(s.uppercased() == "NIL" ? .empty : .atom(s))
                }
            }
            guard depth == 0 else { throw Failure.malformed }
            return out
        }

        private mutating func quoted() throws -> Data {
            i += 1
            var out = Data()
            while i < bytes.count {
                let c = bytes[i]
                i += 1
                if c == UInt8(ascii: "\"") { return out }
                if c == UInt8(ascii: "\\"), i < bytes.count { out.append(bytes[i]); i += 1 } else { out.append(c) }
            }
            throw Failure.malformed
        }

        private mutating func literal() throws -> Data {
            guard let nl = bytes[i...].firstIndex(of: 10) else { throw Failure.malformed }
            let head = bytes[i..<nl].filter { (48...57).contains($0) }
            guard let n = Int(String(decoding: head, as: UTF8.self)), n <= bytes.count - nl - 1 else { throw Failure.malformed }
            i = nl + 1 + n
            return Data(bytes[(nl + 1)..<i])
        }

        /// In eckigen Klammern gehören Leerzeichen und runde Klammern dazu: BODY[HEADER.FIELDS (FROM)]
        private mutating func atom() -> String {
            let start = i
            var inside = 0
            while i < bytes.count {
                let c = bytes[i]
                if c == UInt8(ascii: "[") { inside += 1 }
                if c == UInt8(ascii: "]"), inside > 0 { inside -= 1 }
                if inside == 0, c == 32 || c == 13 || c == UInt8(ascii: "(") || c == UInt8(ascii: ")") { break }
                i += 1
            }
            return String(decoding: bytes[start..<i], as: UTF8.self)
        }
    }

    // MARK: Auswertung

    public struct Fetched: Equatable, Sendable {
        public var uid: UInt32 = 0
        public var flags: Set<String> = []
        public var date: Date?
        /// Kopfzeilen (HEADER.FIELDS) und Text (TEXT oder ganze Mail).
        public var header = Data(), body = Data()
    }

    /// nil, wenn es keine FETCH-Antwort mit UID ist.
    public static func fetched(_ r: Response) -> Fetched? {
        guard r.name == "FETCH", let items = r.values.first?.list else { return nil }
        var f = Fetched(), i = 0
        while i + 1 < items.count {
            let key = (items[i].string ?? "").uppercased(), value = items[i + 1]
            i += 2
            var data = Data()
            if case .text(let d) = value { data = d }
            if key == "UID" { f.uid = UInt32(value.string ?? "") ?? 0 }
            else if key == "FLAGS" { f.flags = Set(value.list.compactMap { $0.string?.lowercased() }) }
            else if key == "INTERNALDATE" { f.date = date(value.string ?? "") }
            else if key.hasPrefix("BODY[HEADER") { f.header = data }
            else if key.hasPrefix("BODY[") { f.body = data }
        }
        return f.uid == 0 ? nil : f
    }

    public static func search(_ responses: [Response]) -> [UInt32] {
        responses.filter { $0.name == "SEARCH" }.flatMap(\.values).compactMap { $0.string.flatMap(UInt32.init) }
    }

    /// "17-Jul-1996 02:44:25 -0700"
    static func date(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
        return f.date(from: s.trimmingCharacters(in: .whitespaces))
    }

    /// Datum für SEARCH SINCE.
    public static func day(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "d-MMM-yyyy"
        return f.string(from: d)
    }

    // MARK: Ordner

    public enum Role: String, Sendable { case inbox, sent, drafts, trash, junk, archive, all, other }
    public struct Mailbox: Equatable, Sendable {
        public var raw: String, name: String, delimiter: String, role: Role, selectable: Bool
    }

    public static func mailbox(_ r: Response) -> Mailbox? {
        guard r.name == "LIST", r.values.count >= 3, let raw = r.values[2].string, !raw.isEmpty else { return nil }
        let flags = Set(r.values[0].list.compactMap { $0.string?.lowercased() })
        let name = decodeUTF7(raw)
        return Mailbox(raw: raw, name: name, delimiter: r.values[1].string ?? "", role: role(flags, name),
                       selectable: flags.isDisjoint(with: ["\\noselect", "\\nonexistent"]))
    }

    private static func role(_ flags: Set<String>, _ name: String) -> Role {
        let known: [(String, Role)] = [("\\sent", .sent), ("\\drafts", .drafts), ("\\trash", .trash), ("\\junk", .junk),
                                       ("\\archive", .archive), ("\\all", .all), ("\\flagged", .other), ("\\important", .other)]
        if let hit = known.first(where: { flags.contains($0.0) }) { return hit.1 }
        // iCloud nennt die Ordner so, falls die Kennzeichen fehlen.
        switch name.lowercased() {
        case "inbox": return .inbox
        case "sent messages", "sent", "gesendet": return .sent
        case "drafts", "entwürfe": return .drafts
        case "deleted messages", "trash", "papierkorb": return .trash
        case "junk", "spam", "werbung": return .junk
        case "archive", "archiv": return .archive
        default: return .other
        }
    }

    /// Zeichenkette für einen Befehl. Zeilenumbrüche würden einen zweiten Befehl einschleusen.
    public static func quote(_ s: String) throws -> String {
        guard s.utf8.allSatisfy({ (0x20...0x7e).contains($0) }) else { throw Failure.unsafeText }
        return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: Modifiziertes UTF-7

    public static func encodeUTF7(_ s: String) -> String {
        var out = "", pending: [UInt8] = []
        func flush() {
            guard !pending.isEmpty else { return }
            let b = Data(pending).base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "/", with: ",")
            out += "&" + b + "-"
            pending = []
        }
        for u in s.unicodeScalars {
            if (0x20...0x7e).contains(u.value) {
                flush()
                out += u == "&" ? "&-" : String(u)
            } else {
                for unit in String(u).utf16 { pending += [UInt8(unit >> 8), UInt8(unit & 0xff)] }
            }
        }
        flush()
        return out
    }

    /// Kaputte Stellen bleiben stehen, damit der Ordner erkennbar bleibt.
    public static func decodeUTF7(_ s: String) -> String {
        var out = "", rest = s[...]
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest.index(after: amp)
            guard let end = rest[after...].firstIndex(of: "-") else { return out + rest[amp...] }
            let code = rest[after..<end]
            if code.isEmpty { out += "&" }
            else if let units = utf16(String(code)) { out += String(decoding: units, as: UTF16.self) }
            else { out += rest[amp...end] }
            rest = rest[rest.index(after: end)...]
        }
        return out + rest
    }

    private static func utf16(_ code: String) -> [UInt16]? {
        guard code.utf8.count % 4 != 1 else { return nil }
        let padded = code.replacingOccurrences(of: ",", with: "/") + String(repeating: "=", count: (4 - code.utf8.count % 4) % 4)
        guard let d = Data(base64Encoded: padded), !d.isEmpty, d.count % 2 == 0 else { return nil }
        let b = Array(d)
        return stride(from: 0, to: b.count, by: 2).map { UInt16(b[$0]) << 8 | UInt16(b[$0 + 1]) }
    }
}

/// SMTP-Antworten und Umschlag (RFC 5321).
public enum MailSMTP {
    public struct Reply: Equatable, Sendable { public var code: Int; public var lines: [String] }

    public struct Reader: Sendable {
        private var buffer: [UInt8] = []
        private var lines: [String] = []
        public init() {}
        public mutating func append(_ d: Data) { buffer += d }
        /// Liegen nach der letzten Antwort noch Bytes herum?
        public var isDrained: Bool { buffer.isEmpty && lines.isEmpty }
        public mutating func next() throws -> Reply? {
            while let end = buffer.firstIndex(of: 10) {
                let line = String(decoding: buffer[..<end], as: UTF8.self).trimmingCharacters(in: .newlines)
                buffer.removeFirst(end + 1)
                guard line.utf8.count >= 3, let code = Int(line.prefix(3)), (200...599).contains(code) else { throw MailIMAP.Failure.malformed }
                let tail = line.dropFirst(3)
                guard tail.isEmpty || tail.hasPrefix(" ") || tail.hasPrefix("-") else { throw MailIMAP.Failure.malformed }
                lines.append(String(tail.dropFirst()))
                guard lines.count < 200 else { throw MailIMAP.Failure.tooLarge }
                if !tail.hasPrefix("-") { defer { lines = [] }; return Reply(code: code, lines: lines) }
            }
            if buffer.count > 65_536 { throw MailIMAP.Failure.tooLarge }
            return nil
        }
    }

    public static func authPlain(user: String, password: String) -> String {
        Data(("\0" + user + "\0" + password).utf8).base64EncodedString()
    }

    /// Punkte am Zeilenanfang verdoppeln und den Schlusspunkt anhängen.
    public static func dotStuffed(_ message: Data) -> Data {
        var out: [UInt8] = [], start = true
        for c in message {
            if start, c == UInt8(ascii: ".") { out.append(c) }
            out.append(c)
            start = c == 10
        }
        if !out.suffix(2).elementsEqual([13, 10]) { out += [13, 10] }
        out += Array(".\r\n".utf8)
        return Data(out)
    }
}
