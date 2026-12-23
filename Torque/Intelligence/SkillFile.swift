import Foundation

enum ExtensionError: LocalizedError, Equatable {
    case address, insecure, secretInAddress, notFound, redirect, tooBig, notASkill, badKey, limit, noAccess, server(Int), answer, unreachable, timeout
    case notMCP, noTools, privateAddress, notText, needsInput, sessionLost, unknownItem, keyMissing
    case tool(String)

    var errorDescription: String? {
        switch self {
        case .address: "Die Adresse stimmt nicht."
        case .insecure: "Die Adresse muss mit https beginnen. http geht nur bei Servern im eigenen Netzwerk."
        case .secretInAddress: "Der Schlüssel gehört nicht in die Adresse. Trag ihn als Zugangstoken ein."
        case .notFound: "Unter dieser Adresse liegt nichts."
        case .redirect: "Die Adresse leitet weiter. Nimm die Zieladresse direkt."
        case .tooBig: "Die Datei ist zu groß. Erlaubt sind 60 KB."
        case .notASkill: "Das ist keine SKILL.md. Am Anfang müssen name und description zwischen zwei Zeilen mit --- stehen."
        case .badKey: "Der Schlüssel wird nicht angenommen."
        case .limit: "Das Anfragelimit oder Guthaben ist aufgebraucht."
        case .noAccess: "Der Zugang ist gesperrt oder braucht eine andere Anmeldung."
        case .server(let code): "Der Dienst hat gerade eine Störung (Fehler \(code))."
        case .answer: "Der Dienst hat unverständlich geantwortet."
        case .unreachable: "Der Dienst ist nicht erreichbar."
        case .timeout: "Der Dienst hat zu lange nicht geantwortet."
        case .notMCP: "Dort antwortet kein MCP-Server mit Streamable HTTP."
        case .noTools: "Der Server bietet keine Werkzeuge an, die Torque benutzen kann."
        case .privateAddress: "Adressen im eigenen Netzwerk liest Torque nicht."
        case .notText: "Dort liegt keine lesbare Webseite."
        case .needsInput: "Der Server will Rückfragen stellen. Das kann Torque noch nicht."
        case .sessionLost: "Der Server hat die Verbindung beendet."
        case .unknownItem: "Diesen Eintrag kennt der Store nicht."
        case .keyMissing: "Dafür fehlt noch der Schlüssel."
        case .tool(let text): "Das Werkzeug meldet: \(text)"
        }
    }

    static func from(_ error: Error) -> Error {
        guard let error = error as? URLError else { return error }
        switch error.code {
        case .cancelled: return CancellationError()
        case .timedOut: return ExtensionError.timeout
        case .dataLengthExceedsMaximum: return ExtensionError.tooBig
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return NetError.noNetwork
        default: return ExtensionError.unreachable
        }
    }
}

/// Text von Fremden, bevor er angezeigt oder einer KI gegeben wird.
enum Untrusted {
    /// Ohne Steuerzeichen, unsichtbare Zeichen und Schreibrichtungstricks.
    static func clean(_ text: String, limit: Int, lines: Bool = false) -> String {
        let scalars = text.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars.filter { s in
            if s == "\n" || s == "\t" { return true }
            if s.properties.generalCategory == .control || s.properties.generalCategory == .format { return s.value == 0x200D }
            return true
        }
        var result = String(String.UnicodeScalarView(scalars))
        if !lines { result = result.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.count > limit ? String(result.prefix(limit)) + "…" : result
    }

    /// In ein Tag gepackt, aus dem der Text nicht ausbrechen kann.
    static func fenced(_ text: String, tag: String) -> String {
        let inner = TextTools.neutralized(text).replacingOccurrences(of: "<\\s*/?\\s*\(tag)[^>]*>?", with: "", options: [.regularExpression, .caseInsensitive])
        return "<\(tag)>\n\(inner)\n</\(tag)>"
    }

    static func withoutHTML(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "<[^>]{1,300}>", with: "", options: .regularExpression)
        for (entity, value) in [("&nbsp;", " "), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        return result
    }

    static func webAddress(_ text: String?) -> String? {
        guard let text, text.count < 2000, let parts = URLComponents(string: text), parts.scheme == "https" || parts.scheme == "http",
              parts.host?.isEmpty == false, parts.user == nil, parts.password == nil else { return nil }
        return parts.url?.absoluteString
    }
}

/// Liest eine fremde SKILL.md. Sie wird nur angezeigt, nie von selbst aktiv.
enum SkillFile {
    static let maxBytes = 60 * 1024

    /// Macht aus einem GitHub-Seitenlink die Adresse der Rohdatei.
    static func rawURL(_ address: String) throws -> URL {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: text), let host = parts.host?.lowercased(), !host.isEmpty, parts.user == nil, parts.password == nil
        else { throw ExtensionError.address }
        guard parts.scheme?.lowercased() == "https" else { throw ExtensionError.insecure }
        parts.fragment = nil
        if host == "github.com" || host == "www.github.com" {
            var path = parts.percentEncodedPath.split(separator: "/").map(String.init)
            guard path.count > 4, ["blob", "tree", "raw"].contains(path[2]) else { throw ExtensionError.address }
            if path[2] == "tree" { path.append("SKILL.md") }
            path.remove(at: 2)
            parts.host = "raw.githubusercontent.com"
            parts.percentEncodedPath = "/" + path.joined(separator: "/")
            parts.query = nil
        }
        guard let url = parts.url else { throw ExtensionError.address }
        return url
    }

    static func parse(_ data: Data, from url: URL) throws -> ExtensionItem {
        guard data.count <= maxBytes else { throw ExtensionError.tooBig }
        guard let text = String(data: data, encoding: .utf8) else { throw ExtensionError.notASkill }
        let lines = text.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { throw ExtensionError.notASkill }
        let head = fields(Array(lines[1..<end]))
        let name = Untrusted.clean(head["name"] ?? "", limit: 60)
        let summary = Untrusted.clean(head["description"] ?? "", limit: 400)
        // Der ganze Text bleibt sichtbar, gekürzt wird erst für die KI
        let body = Untrusted.clean(lines[(end + 1)...].joined(separator: "\n"), limit: maxBytes, lines: true)
        guard !name.isEmpty, !summary.isEmpty, !body.isEmpty else { throw ExtensionError.notASkill }
        return ExtensionItem(id: "import." + url.absoluteString, kind: .skill, name: name, summary: summary, symbol: "doc.text", needsKey: false, keyURL: nil,
                             worksOffline: true, note: "Von \(url.host ?? "") geladen, nicht von Torque geprüft. Der Text kann keine Werkzeuge starten und keine Freigaben ändern.",
                             instructions: body, url: url.absoluteString)
    }

    /// Kleiner Ausschnitt von YAML: einfache Werte, Anführungszeichen und mehrzeilige Blöcke mit > oder |.
    static func fields(_ lines: [String]) -> [String: String] {
        var result: [String: String] = [:]
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            guard let first = line.first, !first.isWhitespace, first != "#", let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            var more: [String] = []
            while index < lines.count, lines[index].isEmpty || lines[index].first!.isWhitespace {
                more.append(lines[index].trimmingCharacters(in: .whitespaces))
                index += 1
            }
            if value.hasPrefix(">") || value.hasPrefix("|") {
                value = more.joined(separator: value.hasPrefix("|") ? "\n" : " ")
            } else if !more.isEmpty, !value.isEmpty {
                value += " " + more.joined(separator: " ")
            }
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.count >= 2, let quote = value.first, quote == "\"" || quote == "'", value.last == quote {
                value = String(value.dropFirst().dropLast())
                value = quote == "'" ? value.replacingOccurrences(of: "''", with: "'") : value.replacingOccurrences(of: "\\\"", with: "\"")
            }
            result[key] = value
        }
        return result
    }
}
