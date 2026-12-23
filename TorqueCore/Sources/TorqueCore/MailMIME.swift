import Foundation

/// Zerlegt eine rohe Mail in denselben Baum, den die Gmail-API liefert. Unvollständige Mails sind erlaubt.
public enum MailMIME {
    public static func parse(_ raw: Data) -> MailPart {
        var budget = 200
        return parse(Array(raw)[...], depth: 0, budget: &budget)
    }

    private static func parse(_ raw: ArraySlice<UInt8>, depth: Int, budget: inout Int) -> MailPart {
        budget -= 1
        let (headers, body) = split(raw)
        var part = MailPart(mimeType: "text/plain", headers: headers)
        let type = parameters(part.header("Content-Type") ?? "")
        if type.value.contains("/") { part.mimeType = type.value }
        let disposition = parameters(part.header("Content-Disposition") ?? "")
        part.filename = disposition.fields["filename"] ?? type.fields["name"] ?? (disposition.value == "attachment" ? "Anhang" : "")
        if part.mimeType?.hasPrefix("multipart/") == true, let boundary = type.fields["boundary"], !boundary.isEmpty, depth < 20 {
            var parts: [MailPart] = []
            for piece in pieces(body, boundary) where budget > 0 { parts.append(parse(piece, depth: depth + 1, budget: &budget)) }
            part.parts = parts
            return part
        }
        // Anhänge werden nicht gebraucht, nur ihr Name.
        guard part.filename?.isEmpty ?? true, part.mimeType?.hasPrefix("text/") == true else { return part }
        let decoded = decode(body, encoding: part.header("Content-Transfer-Encoding") ?? "")
        part.body = .init(data: MailText.base64url(decoded))
        return part
    }

    /// Kopf und Rumpf trennen, umbrochene Kopfzeilen verbinden.
    private static func split(_ raw: ArraySlice<UInt8>) -> ([MailPart.Header], ArraySlice<UInt8>) {
        var lines: [String] = [], at = raw.startIndex
        while at < raw.endIndex {
            let end = raw[at...].firstIndex(of: 10) ?? raw.endIndex
            var line = raw[at..<end]
            if line.last == 13 { line.removeLast() }
            at = min(end + 1, raw.endIndex)
            if line.isEmpty { break }
            // Kopfzeilen in rohem Latin-1 kommen vor.
            let text = String(bytes: line, encoding: .utf8) ?? String(bytes: line, encoding: .isoLatin1) ?? ""
            if line.first == 32 || line.first == 9, !lines.isEmpty { lines[lines.count - 1] += " " + text.trimmingCharacters(in: .whitespaces) }
            else { lines.append(text) }
        }
        let headers = lines.compactMap { line -> MailPart.Header? in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.contains(" ") else { return nil }
            return .init(name: name, value: line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
        return (headers, raw[at...])
    }

    private static func pieces(_ body: ArraySlice<UInt8>, _ boundary: String) -> [ArraySlice<UInt8>] {
        let mark = Array(("--" + boundary).utf8)
        var out: [ArraySlice<UInt8>] = [], start: Int?, at = body.startIndex
        while at < body.endIndex {
            let end = body[at...].firstIndex(of: 10) ?? body.endIndex
            let line = body[at..<end]
            if line.starts(with: mark) {
                let tail = line.dropFirst(mark.count)
                let closing = tail.starts(with: Array("--".utf8))
                if closing || tail.allSatisfy({ $0 == 32 || $0 == 9 || $0 == 13 }) {
                    if let start { out.append(body[start..<max(start, trimmedEnd(body, at))]) }
                    start = closing ? nil : min(end + 1, body.endIndex)
                    if closing { return out }
                }
            }
            at = end + 1
        }
        // Abgeschnittene Mail: der letzte Teil zählt trotzdem.
        if let start, start < body.endIndex { out.append(body[start...]) }
        return out
    }
    /// Der Umbruch vor der Grenze gehört zur Grenze.
    private static func trimmedEnd(_ b: ArraySlice<UInt8>, _ at: Int) -> Int {
        var e = at
        if e > b.startIndex, b[e - 1] == 10 { e -= 1 }
        if e > b.startIndex, b[e - 1] == 13 { e -= 1 }
        return e
    }

    /// "text/plain; charset=utf-8; name*=UTF-8''a%20b"
    static func parameters(_ header: String) -> (value: String, fields: [String: String]) {
        var parts: [String] = [""], quoted = false, escaped = false
        for c in header {
            if escaped { parts[parts.count - 1].append(c); escaped = false; continue }
            if quoted, c == "\\" { escaped = true; continue }
            if c == "\"" { quoted.toggle(); continue }
            if c == ";", !quoted { parts.append(""); continue }
            parts[parts.count - 1].append(c)
        }
        var fields: [String: String] = [:]
        for p in parts.dropFirst() {
            guard let eq = p.firstIndex(of: "=") else { continue }
            var key = p[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            var value = p[p.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if key.hasSuffix("*") {
                key.removeLast()
                value = value.components(separatedBy: "'").last.flatMap(\.removingPercentEncoding) ?? value
            } else { value = MailText.decodeHeader(value) }
            if fields[key] == nil { fields[key] = value }
        }
        return (parts[0].trimmingCharacters(in: .whitespaces).lowercased(), fields)
    }

    static func decode(_ body: ArraySlice<UInt8>, encoding: String) -> Data {
        switch encoding.trimmingCharacters(in: .whitespaces).lowercased() {
        case "base64": return base64(body)
        case "quoted-printable": return quotedPrintable(body)
        default: return Data(body)
        }
    }

    /// Überspringt Fremdzeichen und verträgt ein abgeschnittenes Ende.
    static func base64(_ b: ArraySlice<UInt8>) -> Data {
        var out = Data(), bits: UInt32 = 0, count = 0
        for c in b {
            let v: UInt32
            switch c {
            case 65...90: v = UInt32(c) - 65
            case 97...122: v = UInt32(c) - 71
            case 48...57: v = UInt32(c) + 4
            case 43: v = 62
            case 47: v = 63
            case 61: bits = 0; count = 0; continue
            default: continue
            }
            bits = bits << 6 | v
            count += 1
            if count % 4 != 1 { out.append(UInt8(truncatingIfNeeded: bits >> (6 - UInt32((count - 1) % 4) * 2))) }
            if count == 4 { bits = 0; count = 0 }
        }
        return out
    }

    static func quotedPrintable(_ slice: ArraySlice<UInt8>) -> Data {
        let b = Array(slice)
        var out = Data(), i = 0
        while i < b.count {
            guard b[i] == UInt8(ascii: "=") else { out.append(b[i]); i += 1; continue }
            if i + 2 < b.count, let hi = hex(b[i + 1]), let lo = hex(b[i + 2]) { out.append(hi << 4 | lo); i += 3; continue }
            // Weicher Umbruch, auch mit Leerzeichen davor
            var j = i + 1
            while j < b.count, b[j] == 32 || b[j] == 9 || b[j] == 13 { j += 1 }
            if j >= b.count { break }
            if b[j] == 10 { i = j + 1 } else { out.append(b[i]); i += 1 }
        }
        return out
    }
    private static func hex(_ c: UInt8) -> UInt8? {
        switch c {
        case 48...57: c - 48
        case 65...70: c - 55
        case 97...102: c - 87
        default: nil
        }
    }
}

extension MailText {
    /// Fertige Nachricht nach RFC 5322. Alle Werte werden bereinigt, damit keine weitere Kopfzeile entsteht.
    /// `from` braucht nur SMTP und IMAP, Gmail setzt Absender, Datum und Kennung selbst.
    public static func compose(from: String? = nil, to: String, subject: String, text: String, inReplyTo: String = "", references: String = "",
                               date: Date = Date(), id: UUID = UUID()) throws -> Data {
        let recipients = addresses(to)
        guard !recipients.isEmpty else { throw ReplyError.noRecipient }
        var lines: [String] = []
        if let from {
            guard let sender = addresses(from).first else { throw ReplyError.noRecipient }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
            let domain = sender.address.split(separator: "@").last ?? "localhost"
            let key = id.uuidString.lowercased()
            lines.append("From: " + mailbox(sender))
            lines.append("Date: " + f.string(from: date))
            lines.append("Message-ID: <\(key)@\(domain)>")
        }
        lines.append("To: " + recipients.map(mailbox).joined(separator: ",\r\n "))
        lines.append("Subject: " + encodeHeader(subject))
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

    /// Betreff einer Antwort, ohne doppeltes Re oder AW.
    public static func replySubject(_ subject: String) -> String {
        let title = headerSafe(decodeHeader(subject))
        let low = title.lowercased()
        if low.hasPrefix("re:") || low.hasPrefix("aw:") { return title }
        return title.isEmpty ? "Re:" : "Re: " + title
    }

    private static func mailbox(_ r: (name: String, address: String)) -> String {
        guard !r.name.isEmpty else { return r.address }
        let encoded = encodeHeader(r.name)
        if encoded != r.name { return encoded + " <" + r.address + ">" }
        let escaped = r.name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"" + escaped + "\" <" + r.address + ">"
    }

    public static func messageIDs(_ s: String) -> [String] {
        s.matches(of: #/<[!-~&&[^<>]]+>/#).map { String($0.0) }
    }
}
