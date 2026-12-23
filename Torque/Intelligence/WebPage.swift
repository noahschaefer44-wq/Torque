import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Liest eine Webseite, deren Adresse der Nutzer genannt hat. Der Inhalt ist Material, nie Anweisung.
enum WebPage {
    static let toolID = "tool.page"
    private static let maxBytes = 2_000_000
    private static let maxHops = 4

    /// Adressen aus dem Text des Nutzers, höchstens zwei. Die KI darf sich keine ausdenken.
    static func addresses(in text: String) -> [URL] {
        guard let regex = try? NSRegularExpression(pattern: #"(?:https?://|www\.)[^\s<>"„“”»«]+"#, options: .caseInsensitive) else { return [] }
        var found: [URL] = []
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            var address = String(text[range])
            while let last = address.last, ".,;:!?'*".contains(last) || (last == ")" && !address.contains("(")) { address.removeLast() }
            if !address.lowercased().hasPrefix("http") { address = "https://" + address }
            if let url = try? checked(address), !found.contains(url) { found.append(url) }
        }
        return Array(found.prefix(2))
    }

    static func read(_ url: URL) async throws -> WebHit {
        var url = try checked(url.absoluteString)
        for _ in 0...maxHops {
            // Vor jedem Sprung neu prüfen, sonst führt eine Weiterleitung ins eigene Netz
            guard await isPublic(url.host ?? "") else { throw ExtensionError.privateAddress }
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.setValue("text/html, text/plain;q=0.9, application/json;q=0.8", forHTTPHeaderField: "Accept")
            request.setValue("de, en;q=0.7", forHTTPHeaderField: "Accept-Language")
            request.setValue("Torque/1.0 (iOS app; personal assistant)", forHTTPHeaderField: "User-Agent")
            let transfer = HTTPTransfer()
            let (status, chunks) = try await transfer.start(request)
            if (300..<400).contains(status), let next = transfer.response?.value(forHTTPHeaderField: "Location"), let target = URL(string: next, relativeTo: url) {
                url = try checked(target.absoluteString)
                continue
            }
            switch status {
            case 200..<300: break
            case 401, 402, 403: throw ExtensionError.noAccess
            case 404, 410: throw ExtensionError.notFound
            case 429: throw ExtensionError.limit
            case 500...: throw ExtensionError.server(status)
            default: throw ExtensionError.answer
            }
            let type = transfer.response?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? "text/html"
            guard ["text/", "application/xhtml", "application/json", "application/xml"].contains(where: type.hasPrefix) else { throw ExtensionError.notText }
            var body = Data()
            for try await chunk in chunks {
                body.append(chunk)
                // Der Anfang reicht, der Rest wird nicht mehr geladen
                if body.count >= maxBytes { break }
            }
            try Task.checkCancellation()
            return try hit(body.prefix(maxBytes), type: type, url: url)
        }
        throw ExtensionError.redirect
    }

    static func hit(_ body: Data, type: String, url: URL) throws -> WebHit {
        let source = decode(body, type: type)
        let isPage = type.contains("html") || source.prefix(500).lowercased().contains("<html")
        let text = Untrusted.clean(isPage ? plainText(source) : source, limit: 12_000, lines: true)
        guard !text.isEmpty else { throw ExtensionError.notText }
        let title = isPage ? Untrusted.clean(entities(first(#"<title[^>]*>([\s\S]{1,400}?)</title>"#, in: source) ?? ""), limit: 120) : ""
        return WebHit(title: title.isEmpty ? url.host ?? "Webseite" : title, url: url.absoluteString, text: text)
    }

    // MARK: Adresse

    /// Nur http und https. http wird zu https, unverschlüsselt lässt iOS ohnehin nicht zu.
    static func checked(_ address: String) throws -> URL {
        guard var parts = URLComponents(string: address), let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              address.count < 2000 else { throw ExtensionError.address }
        switch parts.scheme?.lowercased() {
        case "https": break
        case "http": if parts.port == 80 { parts.port = nil }
        default: throw ExtensionError.address
        }
        parts.scheme = "https"
        parts.fragment = nil
        guard !CloudAccess.isLocal(host), host.contains(".") || host.contains(":") else { throw ExtensionError.privateAddress }
        guard let url = parts.url else { throw ExtensionError.address }
        return url
    }

    /// Löst den Namen auf. Zeigt auch nur eine Adresse ins eigene Netz, wird nichts geladen.
    static func isPublic(_ host: String) async -> Bool {
        let name = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: resolvesPublic(name)) }
        }
    }

    private static func resolvesPublic(_ name: String) -> Bool {
        var list: UnsafeMutablePointer<addrinfo>?
        // Ohne Auflösung scheitert der Abruf gleich selbst, mit verständlichem Fehler
        guard getaddrinfo(name, nil, nil, &list) == 0, let start = list else { return !name.contains(":") }
        defer { freeaddrinfo(start) }
        return sequence(first: start, next: { $0.pointee.ai_next }).allSatisfy { entry in
            guard let raw = entry.pointee.ai_addr else { return false }
            switch entry.pointee.ai_family {
            case AF_INET:
                return raw.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { isPublic(withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) }) }
            case AF_INET6:
                return raw.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { isPublic(withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) }) }
            default: return false
            }
        }
    }

    /// 4 Byte für IPv4, 16 für IPv6
    static func isPublic(_ ip: [UInt8]) -> Bool {
        if ip.count == 4 {
            switch (ip[0], ip[1]) {
            case (0, _), (10, _), (127, _), (169, 254), (172, 16...31), (192, 168), (100, 64...127), (198, 18...19), (224..., _): return false
            case (192, 0): return ip[2] != 0
            default: return true
            }
        }
        guard ip.count == 16 else { return false }
        let head = ip.prefix(12)
        if head.elementsEqual([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF]) || head.elementsEqual([0, 0x64, 0xFF, 0x9B, 0, 0, 0, 0, 0, 0, 0, 0]) {
            // IPv4 im IPv6-Kleid, auch aus dem Mobilfunknetz (NAT64)
            return isPublic(Array(ip.suffix(4)))
        }
        // Öffentlich vergeben ist nur 2000::/3. Die Tunnelbereiche 6to4 und Teredo tragen wieder IPv4 in sich.
        guard ip[0] & 0xE0 == 0x20 else { return false }
        return !(ip[0] == 0x20 && ip[1] == 0x02) && !(ip[0] == 0x20 && ip[1] == 0x01 && ip[2] == 0 && ip[3] == 0)
    }

    // MARK: Text

    private static func decode(_ body: Data, type: String) -> String {
        let head = String(decoding: body.prefix(2000), as: UTF8.self)
        let charset = first(#"charset=["']?([A-Za-z0-9_\-]+)"#, in: type) ?? first(#"<meta[^>]+charset=["']?([A-Za-z0-9_\-]+)"#, in: head)
        if let charset, ["iso-8859-1", "iso-8859-15", "latin1", "windows-1252"].contains(charset.lowercased()) {
            return String(data: body, encoding: .windowsCP1252) ?? String(decoding: body, as: UTF8.self)
        }
        return String(decoding: body, as: UTF8.self)
    }

    static func plainText(_ html: String) -> String {
        func cut(_ text: String, _ pattern: String, _ with: String = " ") -> String {
            text.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive])
        }
        var text = cut(html, #"<!--[\s\S]*?-->"#)
        text = cut(text, #"<(script|style|noscript|template|svg|iframe|head)\b[\s\S]*?</\1\s*>"#)
        // Der eigentliche Beitrag, wenn die Seite ihn kennzeichnet
        if let main = first(#"<main\b[^>]*>([\s\S]*)</main>"#, in: text) ?? first(#"<article\b[^>]*>([\s\S]*)</article>"#, in: text), main.count > 600 { text = main }
        text = cut(text, #"<(nav|footer|aside|form|button|select)\b[\s\S]*?</\1\s*>"#)
        text = cut(text, #"\s+"#)
        text = cut(text, #"<li\b[^>]*>"#, "\n- ")
        text = cut(text, #"<(br|/p|/div|/li|/h[1-6]|/tr|/section|/blockquote|/pre|h[1-6]|p|tr)\b[^>]*>"#, "\n")
        text = cut(text, #"</t[dh]\s*>"#, " | ")
        text = cut(text, #"<[^>]{1,5000}>"#, "")
        text = entities(text)
        text = cut(text, #"[ \t\u00A0]+"#)
        text = cut(text, #" ?\n[ \n]*"#, "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return withoutMenus(text)
    }

    /// Lange Listen aus lauter kurzen Zeilen sind Menüs oder Sprachlinks und kosten nur Platz.
    private static func withoutMenus(_ text: String) -> String {
        var kept: [String] = [], menu: [String] = []
        func close() {
            if menu.count <= 25 { kept += menu }
            menu = []
        }
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("-"), line.count <= 30 { menu.append(line) } else { close(); kept.append(line) }
        }
        close()
        return kept.joined(separator: "\n")
    }

    private static let named = ["nbsp": " ", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö",
                                "Uuml": "Ü", "szlig": "ß", "euro": "€", "ndash": "–", "mdash": "–", "bdquo": "„", "ldquo": "“", "rdquo": "”", "hellip": "…", "shy": "", "eacute": "é"]

    static func entities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = "", rest = Substring(text)
        while let start = rest.firstIndex(of: "&") {
            result += rest[..<start]
            rest = rest[start...]
            guard let end = rest.prefix(12).firstIndex(of: ";") else { result += "&"; rest = rest.dropFirst(); continue }
            let name = String(rest[rest.index(after: start)..<end])
            var value = name == "amp" ? "&" : named[name]
            if name.hasPrefix("#") {
                let digits = name.dropFirst()
                let code = digits.lowercased().hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                value = code.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            }
            if let value { result += value; rest = rest[rest.index(after: end)...] } else { result += "&"; rest = rest.dropFirst() }
        }
        return result + rest
    }

    private static func first(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
