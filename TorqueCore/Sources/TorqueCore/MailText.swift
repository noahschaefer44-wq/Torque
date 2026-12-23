import Foundation

/// Nachrichtenteil, wie ihn die Gmail-API unter `payload` liefert.
public struct MailPart: Decodable, Sendable {
    public struct Header: Decodable, Sendable {
        public var name: String; public var value: String
        public init(name: String, value: String) { self.name = name; self.value = value }
    }
    public struct Body: Decodable, Sendable {
        public var data: String?
        public init(data: String?) { self.data = data }
    }
    public var mimeType: String?
    public var filename: String?
    public var headers: [Header]?
    public var body: Body?
    public var parts: [MailPart]?
    public init(mimeType: String?, filename: String? = nil, headers: [Header]? = nil, body: Body? = nil, parts: [MailPart]? = nil) {
        self.mimeType = mimeType; self.filename = filename; self.headers = headers; self.body = body; self.parts = parts
    }
    /// Kopfzeile ohne Rücksicht auf Groß- und Kleinschreibung.
    public func header(_ name: String) -> String? {
        headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

public enum MailText {
    public enum ReplyError: Error, Equatable { case noRecipient }

    // MARK: base64url

    public static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    public static func data(base64url s: String) -> Data? {
        var t = s.filter { !$0.isWhitespace && $0 != "=" }
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        t += String(repeating: "=", count: (4 - t.count % 4) % 4)
        return Data(base64Encoded: t)
    }

    // MARK: Text aus MIME

    /// Klartext der Nachricht. Anhänge zählen nicht, HTML nur, wenn es keinen Klartext gibt.
    public static func plainText(from part: MailPart) -> String {
        var plain: [String] = [], html: [String] = []
        collect(part, &plain, &html, depth: 0)
        let text = plain.isEmpty ? html.map(self.text(fromHTML:)).joined(separator: "\n\n") : plain.joined(separator: "\n\n")
        return tidy(text)
    }

    private static func collect(_ p: MailPart, _ plain: inout [String], _ html: inout [String], depth: Int) {
        guard depth < 20, (p.filename ?? "").isEmpty else { return }
        let type = (p.mimeType ?? "text/plain").lowercased()
        guard type != "message/rfc822" else { return }
        if type == "text/plain" || type == "text/html", let raw = p.body?.data, let bytes = data(base64url: raw) {
            let s = decode(bytes, charset: charset(p.header("Content-Type")))
            if !s.allSatisfy(\.isWhitespace) { if type == "text/plain" { plain.append(s) } else { html.append(s) } }
        }
        p.parts?.forEach { collect($0, &plain, &html, depth: depth + 1) }
    }

    private static func charset(_ contentType: String?) -> String {
        contentType?.firstMatch(of: #/(?i)charset\s*=\s*"?([^\s;"]+)/#).map { String($0.1) } ?? ""
    }

    /// Gmail liefert meist UTF-8, auch wenn die Kopfzeile etwas anderes sagt.
    private static func decode(_ d: Data, charset: String) -> String {
        if let s = String(data: d, encoding: .utf8) { return s }
        let encoding: String.Encoding = charset.lowercased() == "iso-8859-1" ? .isoLatin1 : .windowsCP1252
        return String(data: d, encoding: encoding) ?? String(decoding: d, as: UTF8.self)
    }

    private static func tidy(_ s: String) -> String {
        var out: [String] = []
        for line in s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false) {
            var l = line
            while let c = l.last, c.isWhitespace { l.removeLast() }
            if l.isEmpty, out.last?.isEmpty ?? true { continue }
            out.append(String(l))
        }
        while out.last?.isEmpty == true { out.removeLast() }
        return out.joined(separator: "\n")
    }

    // MARK: HTML

    public static func text(fromHTML html: String) -> String {
        let s = Array(html.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        var dropped: Set<String> = ["script", "style", "head", "title"]
        let breaking: Set<String> = ["br", "p", "div", "tr", "li", "ul", "ol", "table", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "hr"]
        func find(_ needle: String, from: Int) -> Int? {
            let n = needle.unicodeScalars.map { $0.properties.lowercaseMapping }
            guard s.count >= n.count, from <= s.count - n.count else { return nil }
            return (from...(s.count - n.count)).first { at in n.indices.allSatisfy { s[at + $0].properties.lowercaseMapping == n[$0] } }
        }
        while i < s.count {
            let c = s[i]
            if c == "<", i + 1 < s.count, s[i + 1].properties.isAlphabetic || s[i + 1] == "/" || s[i + 1] == "!" || s[i + 1] == "?" {
                if s[i...].starts(with: "<!--".unicodeScalars) { i = find("-->", from: i + 4).map { $0 + 3 } ?? s.count; continue }
                // Tagende suchen, Anführungszeichen beachten
                var j = i + 1, quote: Unicode.Scalar?
                while j < s.count {
                    if let q = quote { if s[j] == q { quote = nil } }
                    else if s[j] == "\"" || s[j] == "'" { quote = s[j] }
                    else if s[j] == ">" { break }
                    j += 1
                }
                let closing = s[i + 1] == "/"
                var name = ""
                var k = i + (closing ? 2 : 1)
                while k < j, s[k].properties.isAlphabetic || s[k].properties.numericType != nil { name.unicodeScalars.append(s[k]); k += 1 }
                name = name.lowercased()
                i = j + 1
                if dropped.contains(name), !closing {
                    // Unvollständiges HTML: ohne Endtag nur das Tag selbst weglassen.
                    if let end = find("</" + name, from: i) { i = end } else { dropped.remove(name) }
                } else if breaking.contains(name) {
                    out.append("\n")
                    if name == "li", !closing { out.append(contentsOf: "- ".unicodeScalars) }
                } else if name == "td" || name == "th" { out.append(" ") }
                continue
            }
            out.append(c.properties.isWhitespace ? " " : c)
            i += 1
        }
        let lines = decodeEntities(String(out)).split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return tidy(lines.joined(separator: "\n"))
    }

    private static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß",
        "euro": "€", "ndash": "–", "mdash": "—", "hellip": "…", "bull": "•", "middot": "·", "copy": "©", "reg": "®",
        "bdquo": "„", "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’", "sbquo": "‚", "laquo": "«", "raquo": "»",
        "eacute": "é", "egrave": "è", "agrave": "à", "ccedil": "ç", "deg": "°", "sect": "§", "times": "×",
        "zwnj": "", "zwj": "", "shy": "",
    ]

    /// Wandelt &amp;, &#39; und &#x27; um, jeweils genau einmal.
    public static func decodeEntities(_ s: String) -> String {
        s.replacing(#/&(#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7}|[A-Za-z]{2,8});/#) { m in
            let e = String(m.1)
            if e.hasPrefix("#") {
                let hex = e.dropFirst().first == "x" || e.dropFirst().first == "X"
                let n = hex ? UInt32(e.dropFirst(2), radix: 16) : UInt32(e.dropFirst())
                guard let n, n >= 0x20 || n == 9 || n == 10, let u = Unicode.Scalar(n) else { return "" }
                return String(Character(u))
            }
            return entities[e] ?? String(m.0)
        }
    }

    // MARK: Kopfzeilen

    /// Entfernt Steuerzeichen, damit über einen Wert keine weitere Kopfzeile entsteht.
    static func headerSafe(_ s: String) -> String { PlanPrompt.clean(s) }

    /// RFC 2047. Reines ASCII bleibt lesbar, alles andere wird in Stücke bis 75 Zeichen kodiert.
    public static func encodeHeader(_ value: String) -> String {
        let v = headerSafe(value)
        if v.utf8.allSatisfy({ (0x20...0x7e).contains($0) }), !v.contains("=?") { return v }
        var words: [String] = [], chunk: [UInt8] = []
        func flush() {
            guard !chunk.isEmpty else { return }
            words.append("=?UTF-8?B?" + Data(chunk).base64EncodedString() + "?=")
            chunk = []
        }
        // Skalarweise, damit auch sehr lange Zeichenfolgen die Grenze einhalten.
        for u in v.unicodeScalars {
            let bytes = Array(String(u).utf8)
            if chunk.count + bytes.count > 45 { flush() }
            chunk += bytes
        }
        flush()
        return words.joined(separator: "\r\n ")
    }

    public static func decodeHeader(_ value: String) -> String {
        guard value.contains("=?") else { return value }
        let joined = value.replacing(#/\?=\s+=\?/#, with: "?==?")
        // Benachbarte Wörter mit gleichem Zeichensatz erst als Bytes verbinden.
        var out = "", pending = Data(), charset = ""
        func flush() { if !pending.isEmpty { out += decode(pending, charset: charset); pending = Data() } }
        var rest = joined[...]
        while let m = rest.firstMatch(of: #/=\?([^?\s]+)\?([bBqQ])\?([^?]*)\?=/#) {
            let before = rest[..<m.range.lowerBound]
            if !before.isEmpty { flush(); out += before }
            if charset != String(m.1) { flush() }
            charset = String(m.1)
            pending += m.2.lowercased() == "b" ? (data(base64url: String(m.3)) ?? Data()) : quoted(String(m.3))
            rest = rest[m.range.upperBound...]
        }
        flush()
        return out + rest
    }

    private static func quoted(_ s: String) -> Data {
        let b = Array(s.utf8)
        var out = Data(), i = 0
        while i < b.count {
            if b[i] == UInt8(ascii: "="), i + 2 < b.count, let v = UInt8(String(decoding: b[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) {
                out.append(v); i += 3
            } else { out.append(b[i] == UInt8(ascii: "_") ? 0x20 : b[i]); i += 1 }
        }
        return out
    }

    /// Zerlegt eine Adresszeile, Kommas in Anführungszeichen trennen nicht.
    public static func addresses(_ header: String) -> [(name: String, address: String)] {
        var parts: [String] = [""], inQuotes = false, escaped = false
        for c in headerSafe(header) {
            if c == ",", !inQuotes { parts.append(""); continue }
            if c == "\"", !escaped { inQuotes.toggle() }
            escaped = c == "\\" && !escaped
            parts[parts.count - 1].append(c)
        }
        return parts.compactMap { part in
            var name = "", address = part.trimmingCharacters(in: .whitespaces)
            if let open = part.lastIndex(of: "<"), let close = part[open...].firstIndex(of: ">") {
                address = part[part.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
                name = part[..<open].trimmingCharacters(in: .whitespaces)
                if name.count >= 2, name.hasPrefix("\""), name.hasSuffix("\"") { name = String(name.dropFirst().dropLast()) }
                name = name.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
                name = headerSafe(decodeHeader(name))
            }
            guard address.wholeMatch(of: #/[!-~&&[^<>,;:"()\[\]\\@]]+@[!-~&&[^<>,;:"()\[\]\\@]]+/#) != nil else { return nil }
            return (name, address)
        }
    }

    // MARK: Antwort

    /// Vollständige RFC-822-Antwort. Absender und Datum ergänzt Gmail.
    public static func reply(to: String, subject: String, text: String, inReplyTo: String, references: String) throws -> Data {
        let recipients = addresses(to)
        guard !recipients.isEmpty else { throw ReplyError.noRecipient }
        let toLine = recipients.map { r -> String in
            guard !r.name.isEmpty else { return r.address }
            let encoded = encodeHeader(r.name)
            if encoded != r.name { return encoded + " <" + r.address + ">" }
            let escaped = r.name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return "\"" + escaped + "\" <" + r.address + ">"
        }.joined(separator: ",\r\n ")

        var title = headerSafe(decodeHeader(subject))
        if !title.lowercased().hasPrefix("re:"), !title.lowercased().hasPrefix("aw:") { title = title.isEmpty ? "Re:" : "Re: " + title }

        var lines = ["To: " + toLine, "Subject: " + encodeHeader(title)]
        let parent = messageIDs(inReplyTo).first
        if let parent { lines.append("In-Reply-To: " + parent) }
        var chain = messageIDs(references).filter { $0 != parent }
        if let parent { chain.append(parent) }
        // Lange Verläufe kürzen: Anfang und die letzten reichen für die Zuordnung.
        if chain.count > 20 { chain = [chain[0]] + chain.suffix(19) }
        if !chain.isEmpty { lines.append("References: " + chain.joined(separator: "\r\n ")) }
        lines += ["MIME-Version: 1.0", "Content-Type: text/plain; charset=UTF-8", "Content-Transfer-Encoding: base64", ""]

        let body = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: "\r\n")
        lines.append(Data(body.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed]))
        return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    private static func messageIDs(_ s: String) -> [String] {
        s.matches(of: #/<[!-~&&[^<>]]+>/#).map { String($0.0) }
    }
}
