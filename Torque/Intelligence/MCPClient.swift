import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Werkzeug eines MCP-Servers, auf das gekürzt, was Torque braucht. Alle Texte stammen vom Server und gelten als fremd.
struct MCPTool: Codable, Hashable, Sendable {
    struct Param: Codable, Hashable, Sendable {
        enum Kind: String, Codable, Sendable { case string, integer, number, boolean }
        var name: String; var kind: Kind; var summary: String; var required: Bool
        var choices: [String]?
        var header: String?      // x-mcp-header
    }
    var name: String; var summary: String; var params: [Param]

    /// Nur Werkzeuge mit einfachen Feldern. Verschachteltes füllt ein kleines Modell nicht zuverlässig aus.
    init?(_ json: [String: Any]) {
        guard let name = json["name"] as? String, (1...128).contains(name.count),
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-./".contains($0)) }) else { return nil }
        self.name = name
        summary = Untrusted.clean(json["description"] as? String ?? json["title"] as? String ?? "", limit: 160)
        let schema = json["inputSchema"] as? [String: Any] ?? [:]
        let required = Set(schema["required"] as? [String] ?? [])
        var params: [Param] = [], headers: Set<String> = []
        for (key, value) in (schema["properties"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            let field = value as? [String: Any] ?? [:]
            guard let kind = (field["type"] as? String).flatMap(Param.Kind.init), key.count <= 64, !key.contains(where: \.isWhitespace) else {
                if required.contains(key) { return nil }
                continue
            }
            var header: String?
            if let wanted = field["x-mcp-header"] {
                // Ungültige Angaben machen laut Spezifikation das ganze Werkzeug ungültig
                guard let wanted = wanted as? String, !wanted.isEmpty, kind != .number, headers.insert(wanted.lowercased()).inserted,
                      wanted.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "!#$%&'*+-.^_`|~".contains($0)) }) else { return nil }
                header = wanted
            }
            let choices = (field["enum"] as? [String])?.prefix(12).map { String($0.prefix(60)) }
            params.append(Param(name: key, kind: kind, summary: Untrusted.clean(field["description"] as? String ?? "", limit: 100),
                                required: required.contains(key), choices: choices, header: header))
        }
        guard required.isSubset(of: params.map(\.name)) else { return nil }
        self.params = Array(params.filter(\.required) + params.filter { !$0.required }.prefix(6))
    }

    /// Übernimmt nur bekannte Felder im richtigen Typ. `nil`, wenn ein Pflichtfeld fehlt.
    func arguments(from raw: [String: Any]) -> [String: Value]? {
        var result: [String: Value] = [:]
        for param in params {
            guard let given = raw[param.name], !(given is NSNull), let value = Value(given, kind: param.kind) else {
                if param.required { return nil }
                continue
            }
            if let choices = param.choices, case .string(let text) = value, !choices.contains(text) {
                if param.required { return nil }
                continue
            }
            result[param.name] = value
        }
        return result
    }

    enum Value: Equatable, Sendable {
        case string(String), integer(Int), number(Double), boolean(Bool)

        init?(_ given: Any, kind: Param.Kind) {
            let text = given as? String
            switch kind {
            case .string:
                guard let string = text ?? (given as? NSNumber)?.stringValue else { return nil }
                self = .string(Untrusted.clean(string, limit: 500))
            case .integer:
                guard let number = (given as? Int) ?? text.flatMap(Int.init), abs(number) < 1 << 53 else { return nil }
                self = .integer(number)
            case .number:
                guard let number = (given as? Double) ?? (given as? Int).map(Double.init) ?? text.flatMap(Double.init), number.isFinite else { return nil }
                self = .number(number)
            case .boolean:
                guard let flag = (given as? Bool) ?? text.flatMap({ Bool($0.lowercased()) }) else { return nil }
                self = .boolean(flag)
            }
        }

        var json: Any {
            switch self { case .string(let v): v; case .integer(let v): v; case .number(let v): v; case .boolean(let v): v }
        }
        var text: String {
            switch self { case .string(let v): v; case .integer(let v): String(v); case .number(let v): String(v); case .boolean(let v): v ? "true" : "false" }
        }
    }
}

/// Kleiner MCP-Client für Streamable HTTP. Spricht zuerst die Fassung 2026-07-28 ohne Sitzung,
/// bei älteren Servern den Weg über `initialize` mit Sitzungsnummer.
actor MCPClient {
    static let modern = "2026-07-28"
    static let legacy = ["2025-11-25", "2025-06-18", "2025-03-26"]
    private static let limit = 1_000_000

    private enum Era { case unknown, modern, legacy(version: String, session: String?) }
    private struct RPCError: Error { var code: Int; var message: String; var status: Int; var supported: [String] }

    private let url: URL
    private let token: String?
    private var era = Era.unknown
    private var nextID = 0
    private(set) var serverName: String?

    init(url: URL, token: String?) {
        self.url = url
        self.token = token
    }

    static func checkedURL(_ address: String) throws -> URL {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: text), let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil
        else { throw ExtensionError.address }
        switch parts.scheme?.lowercased() {
        case "https": break
        case "http": guard CloudAccess.isLocal(host) else { throw ExtensionError.insecure }
        default: throw ExtensionError.insecure
        }
        let secret = ["key", "token", "secret", "auth", "password", "sig"]
        if (parts.queryItems ?? []).contains(where: { item in secret.contains { item.name.lowercased().contains($0) } }) { throw ExtensionError.secretInAddress }
        parts.fragment = nil
        guard let url = parts.url else { throw ExtensionError.address }
        return url
    }

    // MARK: Aufrufe

    func tools() async throws -> [MCPTool] {
        var found: [MCPTool] = [], cursor: String?
        for _ in 0..<5 {
            let result = try await request("tools/list", params: cursor.map { ["cursor": $0] } ?? [:])
            found += (result["tools"] as? [[String: Any]] ?? []).compactMap(MCPTool.init)
            cursor = result["nextCursor"] as? String
            if cursor == nil || found.count >= 20 { break }
        }
        return Array(found.prefix(20))
    }

    func call(_ tool: MCPTool, arguments: [String: MCPTool.Value]) async throws -> [WebHit] {
        var headers: [String: String] = [:]
        for param in tool.params {
            if let name = param.header, let value = arguments[param.name] { headers["Mcp-Param-" + name] = Self.headerValue(value.text) }
        }
        let result = try await request("tools/call", params: ["name": tool.name, "arguments": arguments.mapValues(\.json)], name: tool.name, headers: headers)
        if let kind = result["resultType"] as? String, kind != "complete" { throw ExtensionError.needsInput }
        var text: [String] = [], links: [WebHit] = []
        for part in result["content"] as? [[String: Any]] ?? [] {
            switch part["type"] as? String {
            case "text": text.append(part["text"] as? String ?? "")
            case "resource": text.append((part["resource"] as? [String: Any])?["text"] as? String ?? "")
            case "resource_link":
                guard let address = Untrusted.webAddress(part["uri"] as? String) else { continue }
                let title = Untrusted.clean(part["title"] as? String ?? part["name"] as? String ?? address, limit: 120)
                links.append(WebHit(title: title, url: address, text: Untrusted.clean(part["description"] as? String ?? "", limit: 300)))
            default: break
            }
        }
        if text.allSatisfy(\.isEmpty), let data = result["structuredContent"], JSONSerialization.isValidJSONObject(data),
           let json = try? JSONSerialization.data(withJSONObject: data) { text = [String(decoding: json, as: UTF8.self)] }
        let body = Untrusted.clean(text.joined(separator: "\n"), limit: 8000, lines: true)
        if result["isError"] as? Bool == true { throw ExtensionError.tool(String(body.prefix(200))) }
        return (body.isEmpty ? [] : [WebHit(title: tool.name, url: nil, text: body)]) + links
    }

    // MARK: Protokoll

    private func request(_ method: String, params: [String: Any], name: String? = nil, headers: [String: String] = [:]) async throws -> [String: Any] {
        do {
            if case .unknown = era { try await detect() }
            do {
                return try await send(method, params: params, name: name, headers: headers)
            } catch ExtensionError.sessionLost {
                // 404 mit Sitzungsnummer heißt: neu anmelden, einmal
                try await initialize()
                return try await send(method, params: params, name: name, headers: headers)
            }
        } catch let error as RPCError {
            throw ExtensionError.tool(Untrusted.clean(error.message, limit: 200))
        } catch { throw ExtensionError.from(error) }
    }

    private func detect() async throws {
        era = .modern
        do {
            let result = try await send("server/discover", params: [:], name: nil, headers: [:])
            guard let versions = result["supportedVersions"] as? [String] else { return try await initialize() }
            remember(result["_meta"] as? [String: Any], key: "io.modelcontextprotocol/serverInfo")
            if !versions.contains(Self.modern) { try await initialize() }
        } catch let error as RPCError {
            // -32022: Server kennt das neue Protokoll, aber andere Fassungen. Alles Übrige deutet auf einen älteren Server.
            if error.code == -32022, !error.supported.contains(where: Self.legacy.contains) { throw ExtensionError.notMCP }
            try await initialize()
        } catch let error as ExtensionError where [.answer, .notFound, .sessionLost, .server(500), .server(501)].contains(error) {
            try await initialize()
        }
    }

    private func initialize() async throws {
        era = .unknown
        let params: [String: Any] = ["protocolVersion": Self.legacy[0], "capabilities": [String: Any](), "clientInfo": Self.clientInfo]
        do {
            let (result, session) = try await post(id: newID(), method: "initialize", params: params, headers: [:])
            guard let version = result["protocolVersion"] as? String, Self.legacy.contains(version) else { throw ExtensionError.notMCP }
            if let info = result["serverInfo"] as? [String: Any] { remember(["info": info], key: "info") }
            era = .legacy(version: version, session: session)
            _ = try await post(id: nil, method: "notifications/initialized", params: [:], headers: legacyHeaders)
        } catch let error as ExtensionError where [.answer, .notFound].contains(error) {
            era = .unknown
            throw ExtensionError.notMCP
        } catch {
            era = .unknown
            throw error
        }
    }

    private static let clientInfo: [String: Any] = ["name": "Torque", "version": "1.0"]

    private func remember(_ box: [String: Any]?, key: String) {
        let name = (box?[key] as? [String: Any])?["title"] as? String ?? (box?[key] as? [String: Any])?["name"] as? String
        serverName = name.map { Untrusted.clean($0, limit: 60) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    private var legacyHeaders: [String: String] {
        guard case .legacy(let version, let session) = era else { return [:] }
        var headers = ["MCP-Protocol-Version": version]
        if let session { headers["Mcp-Session-Id"] = session }
        return headers
    }

    private func newID() -> Int { nextID += 1; return nextID }

    private func send(_ method: String, params: [String: Any], name: String?, headers: [String: String]) async throws -> [String: Any] {
        guard case .modern = era else { return try await post(id: newID(), method: method, params: params, headers: legacyHeaders).0 }
        var params = params
        params["_meta"] = ["io.modelcontextprotocol/protocolVersion": Self.modern, "io.modelcontextprotocol/clientInfo": Self.clientInfo,
                           "io.modelcontextprotocol/clientCapabilities": [String: Any]()] as [String: Any]
        var headers = headers
        headers["MCP-Protocol-Version"] = Self.modern
        headers["Mcp-Method"] = method
        if let name { headers["Mcp-Name"] = Self.headerValue(name) }
        return try await post(id: newID(), method: method, params: params, headers: headers).0
    }

    /// Eine Nachricht. Ohne `id` ist es eine Benachrichtigung, auf die nichts zurückkommt.
    private func post(id: Int?, method: String, params: [String: Any], headers: [String: String]) async throws -> ([String: Any], String?) {
        var message: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let id { message["id"] = id }
        if !params.isEmpty { message["params"] = params }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.httpBody = try JSONSerialization.data(withJSONObject: message)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }

        let transfer = HTTPTransfer()
        let (status, chunks) = try await transfer.start(request)
        let session = transfer.response?.value(forHTTPHeaderField: "Mcp-Session-Id").flatMap { value in
            value.unicodeScalars.allSatisfy { (0x21...0x7E).contains($0.value) } ? value : nil
        }
        let isStream = transfer.response?.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("text/event-stream") ?? false

        var body = Data(), size = 0, parser = SSEParser(), reply: [String: Any]?
        for try await chunk in chunks {
            size += chunk.count
            guard size <= Self.limit else { throw ExtensionError.answer }
            if isStream, status == 200 {
                // Zwischenmeldungen überlesen, bis die Antwort mit unserer Nummer kommt
                reply = parser.append(chunk).lazy.compactMap { Self.reply($0, id: id) }.first
                if reply != nil { break }
            } else { body.append(chunk) }
        }
        try Task.checkCancellation()
        if isStream, reply == nil { reply = parser.finish().lazy.compactMap { Self.reply($0, id: id) }.first }
        if !isStream { reply = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] }

        if status == 401 || status == 403 { throw status == 401 ? ExtensionError.badKey : .noAccess }
        if status == 404, headers["Mcp-Session-Id"] != nil { throw ExtensionError.sessionLost }
        if let problem = reply?["error"] as? [String: Any] {
            throw RPCError(code: problem["code"] as? Int ?? 0, message: problem["message"] as? String ?? "", status: status,
                           supported: (problem["data"] as? [String: Any])?["supported"] as? [String] ?? [])
        }
        switch status {
        case 200..<300: break
        case 300..<400: throw ExtensionError.redirect
        case 404: throw ExtensionError.notFound
        case 429: throw ExtensionError.limit
        case 500...: throw ExtensionError.server(status)
        default: throw ExtensionError.answer
        }
        guard id != nil else { return ([:], session) }
        guard let result = reply?["result"] as? [String: Any] else { throw ExtensionError.answer }
        return (result, session)
    }

    private static func reply(_ event: String, id: Int?) -> [String: Any]? {
        guard let id, let message = (try? JSONSerialization.jsonObject(with: Data(event.utf8))) as? [String: Any], message["method"] == nil,
              (message["id"] as? Int) == id || (message["id"] as? String) == String(id) else { return nil }
        return message
    }

    /// Kopfzeilen dürfen nur sichtbares ASCII enthalten, alles andere kommt als Base64.
    static func headerValue(_ text: String) -> String {
        let plain = text.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) } && text == text.trimmingCharacters(in: .whitespaces)
            && !(text.hasPrefix("=?base64?") && text.hasSuffix("?="))
        return plain ? text : "=?base64?" + Data(text.utf8).base64EncodedString() + "?="
    }
}
