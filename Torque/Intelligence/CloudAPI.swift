import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Fehler der Cloud-Anbieter, für die Oberfläche übersetzt.
enum CloudError: LocalizedError, Equatable {
    case badKey, noAccess, billing, limit, region, offline, timeout, blocked, tooLong, noModels
    case modelMissing(String)
    case badAddress, insecureAddress, unreachable
    case server(Int)
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .badKey: "Der API-Schlüssel stimmt nicht oder ist abgelaufen. Trag ihn in den Einstellungen neu ein."
        case .noAccess: "Dein API-Schlüssel darf das nicht benutzen. Prüf die Rechte beim Anbieter."
        case .billing: "Das Guthaben oder Ausgabenlimit beim Anbieter ist aufgebraucht."
        case .limit: "Das Anfragelimit beim Anbieter ist erreicht. Warte kurz oder prüf dein Kontingent."
        case .region: "Der Anbieter erlaubt das kostenlose Kontingent in deinem Land nicht. Aktiviere dort die Abrechnung."
        case .offline: "Keine Internetverbindung. Ohne Netz antworten nur die Modelle auf dem iPhone."
        case .timeout: "Der Anbieter hat zu lange nicht geantwortet. Versuch es noch mal."
        case .blocked: "Der Anbieter hat diese Antwort blockiert. Formulier es anders."
        case .tooLong: "Der Text ist zu lang. Kürz ihn oder teil ihn auf."
        case .noModels: "Unter dieser Adresse gibt es kein Textmodell."
        case .modelMissing(let id): "Das Modell \(id) gibt es dort nicht mehr. Wähl in den Einstellungen ein anderes."
        case .badAddress: "Die Serveradresse stimmt nicht. Sie sieht so aus: https://api.beispiel.de/v1"
        case .insecureAddress: "Die Adresse muss mit https beginnen. http geht nur im eigenen Netzwerk."
        case .unreachable: "Der Server ist nicht erreichbar. Prüf die Adresse und ob er läuft."
        case .server(let code): "Der Anbieter hat gerade eine Störung (Fehler \(code)). Versuch es später noch mal."
        case .rejected(let text): text.isEmpty ? "Der Anbieter hat die Anfrage abgelehnt." : "Der Anbieter hat die Anfrage abgelehnt: \(text)"
        }
    }
}

/// Zugang zu einem Anbieter. Der Schlüssel steckt nur in Headern, nie in der Adresse.
struct CloudAccess: Sendable {
    var kind: CloudKind
    var key: String
    var base: URL

    static func defaultBase(_ kind: CloudKind) -> URL? {
        switch kind {
        case .gemini: URL(string: "https://generativelanguage.googleapis.com/v1beta")
        case .claude: URL(string: "https://api.anthropic.com/v1")
        case .custom: nil
        }
    }

    init(kind: CloudKind, key: String, baseURL: String?) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        // Ein lokaler Server braucht oft keinen Schlüssel
        guard kind == .custom || !key.isEmpty, key.unicodeScalars.allSatisfy({ $0.value > 32 && $0.value < 127 }) else { throw CloudError.badKey }
        self.kind = kind
        self.key = key
        if let fixed = Self.defaultBase(kind) { base = fixed } else { base = try Self.normalized(baseURL ?? "") }
    }

    // MARK: Eigene Adresse

    static func normalized(_ input: String) throws -> URL {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw CloudError.badAddress }
        if !text.contains("://") {
            let local = URLComponents(string: "http://" + text)?.host.map(isLocal) ?? false
            text = (local ? "http://" : "https://") + text
        }
        guard var parts = URLComponents(string: text), let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil
        else { throw CloudError.badAddress }
        switch parts.scheme?.lowercased() {
        case "https": break
        case "http": guard isLocal(host) else { throw CloudError.insecureAddress }
        default: throw CloudError.badAddress
        }
        parts.query = nil
        parts.fragment = nil
        var path = parts.path
        for ending in ["/chat/completions", "/models"] where path.hasSuffix(ending) { path.removeLast(ending.count) }
        while path.hasSuffix("/") { path.removeLast() }
        parts.path = path.isEmpty ? "/v1" : path
        guard let url = parts.url else { throw CloudError.badAddress }
        return url
    }

    /// Nur eigene Netze. Dort darf es unverschlüsselt sein.
    static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".local") { return true }
        if host.contains(":") {
            return host == "::1" || ["fe8", "fe9", "fea", "feb", "fc", "fd"].contains { host.hasPrefix($0) }
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        guard parts.count == 4, octets.count == 4 else {
            return parts.count == 1 && host.contains(where: \.isLetter) && !host.hasPrefix("0x")
        }
        switch (octets[0], octets[1]) {
        case (127, _), (10, _), (192, 168), (169, 254), (172, 16...31): return true
        default: return false
        }
    }

    // MARK: Anfragen

    func request(_ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil) throws -> URLRequest {
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw CloudError.badAddress }
        parts.percentEncodedPath += "/" + path
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw CloudError.badAddress }
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        switch kind {
        case .gemini:
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        case .claude:
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        case .custom:
            if !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    func modelsRequest() throws -> URLRequest {
        switch kind {
        case .gemini: try request("models", query: [URLQueryItem(name: "pageSize", value: "1000")])
        case .claude: try request("models", query: [URLQueryItem(name: "limit", value: "1000")])
        case .custom: try request("models")
        }
    }

    /// OpenRouter zeigt die Modellliste auch ohne gültigen Schlüssel, deshalb dort extra prüfen.
    func keyCheckRequest() throws -> URLRequest? {
        guard kind == .custom, base.host == "openrouter.ai" else { return nil }
        return try request("key")
    }

    /// `images` sind JPEGs und gehören zur letzten Nachricht.
    func chatRequest(model: String, system: String, turns: [ChatTurn], images: [Data] = [], maxTokens: Int, precise: Bool, tuning: CloudTuning) throws -> URLRequest {
        // Denkende Modelle zählen ihr Nachdenken mit, ohne Reserve käme oft nichts Sichtbares an
        let limit = maxTokens + 4096
        let pictures = images.map { $0.base64EncodedString() }
        func isLast(_ index: Int) -> Bool { index == turns.count - 1 && !pictures.isEmpty }
        switch kind {
        case .gemini:
            var config: [String: Any] = ["maxOutputTokens": limit]
            if tuning.limitsThinking { config["thinkingConfig"] = ["thinkingLevel": "LOW"] }
            var body: [String: Any] = [
                "contents": turns.enumerated().map { index, turn -> [String: Any] in
                    let shown: [[String: Any]] = isLast(index) ? pictures.map { ["inlineData": ["mimeType": "image/jpeg", "data": $0]] } : []
                    return ["role": turn.role == .user ? "user" : "model", "parts": shown + [["text": turn.text]]]
                },
                "generationConfig": config,
            ]
            if !system.isEmpty { body["systemInstruction"] = ["parts": [["text": system]]] }
            let name = model.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? model
            return try request("models/\(name):streamGenerateContent", query: [URLQueryItem(name: "alt", value: "sse")], body: body)
        case .claude:
            // temperature und top_p nimmt diese API-Version nicht mehr an
            var body: [String: Any] = [
                "model": model, "max_tokens": limit, "stream": true,
                "messages": turns.enumerated().map { index, turn -> [String: Any] in
                    guard isLast(index) else { return ["role": turn.role.rawValue, "content": turn.text] }
                    let shown: [[String: Any]] = pictures.map { ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": $0]] }
                    return ["role": turn.role.rawValue, "content": shown + [["type": "text", "text": turn.text]]]
                },
            ]
            if !system.isEmpty { body["system"] = system }
            if tuning.limitsThinking { body["thinking"] = ["type": "disabled"] }
            return try request("messages", body: body)
        case .custom:
            var messages = turns.enumerated().map { index, turn -> [String: Any] in
                guard isLast(index) else { return ["role": turn.role.rawValue, "content": turn.text] }
                let shown: [[String: Any]] = pictures.map { ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0]] }
                return ["role": turn.role.rawValue, "content": [["type": "text", "text": turn.text]] + shown]
            }
            if !system.isEmpty { messages.insert(["role": "system", "content": system], at: 0) }
            var body: [String: Any] = ["model": model, "stream": true, "messages": messages]
            body[tuning.usesNewTokenField ? "max_completion_tokens" : "max_tokens"] = limit
            if precise, tuning.sendsTemperature { body["temperature"] = 0.1 }
            return try request("chat/completions", body: body)
        }
    }
}

/// Felder, die nicht jedes Modell kennt. Lehnt der Anbieter eins ab, geht es einmal ohne weiter.
struct CloudTuning: Sendable, Equatable {
    var limitsThinking = true
    var sendsTemperature = true
    var usesNewTokenField = false

    init(access: CloudAccess) { usesNewTokenField = access.base.host == "api.openai.com" }

    /// Passt sich an eine 400-Antwort an. `false`, wenn es daran nicht lag.
    mutating func adapt(kind: CloudKind, status: Int, body: Data) -> Bool {
        guard status == 400 || status == 422 else { return false }
        let text = String(decoding: body, as: UTF8.self).lowercased()
        if kind != .custom {
            guard limitsThinking, text.contains("thinking") else { return false }
            limitsThinking = false
            return true
        }
        if sendsTemperature, text.contains("temperature") { sendsTemperature = false; return true }
        if !usesNewTokenField, text.contains("max_completion_tokens") { usesNewTokenField = true; return true }
        return false
    }
}

// MARK: Antworten lesen

/// Zerlegt Server-Sent Events. Verträgt beliebig zerteilte Pakete, CRLF und Kommentare.
struct SSEParser {
    private var buffer: [UInt8] = []
    private var lines: [String] = []

    mutating func append(_ data: Data) -> [String] {
        var events: [String] = []
        for byte in data {
            if byte == 10 {
                if buffer.last == 13 { buffer.removeLast() }
                take(String(decoding: buffer, as: UTF8.self), into: &events)
                buffer.removeAll(keepingCapacity: true)
            } else {
                buffer.append(byte)
            }
        }
        return events
    }

    /// Manche Server schließen ohne Leerzeile am Ende.
    mutating func finish() -> [String] {
        var events: [String] = []
        if !buffer.isEmpty { take(String(decoding: buffer, as: UTF8.self), into: &events) }
        buffer = []
        take("", into: &events)
        return events
    }

    private mutating func take(_ line: String, into events: inout [String]) {
        if line.isEmpty || line == "\r" {
            if !lines.isEmpty { events.append(lines.joined(separator: "\n")) }
            lines = []
        } else if line.hasPrefix("data:") {
            let value = line.dropFirst(5)
            lines.append(String(value.hasPrefix(" ") ? value.dropFirst() : value))
        }
    }
}

enum CloudReader {
    enum Piece: Equatable { case text(String), blocked, done, nothing }

    /// Ein Ereignis aus dem Antwortstrom. Wirft, wenn der Anbieter mittendrin einen Fehler schickt.
    static func piece(_ kind: CloudKind, _ payload: String) throws -> Piece {
        if payload == "[DONE]" { return .done }
        guard let event = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else { return .nothing }
        if let problem = event["error"] as? [String: Any] { throw failure(kind, status: (problem["code"] as? Int) ?? 0, problem: problem) }
        switch kind {
        case .gemini:
            if let feedback = event["promptFeedback"] as? [String: Any], feedback["blockReason"] != nil { return .blocked }
            guard let candidate = (event["candidates"] as? [[String: Any]])?.first else { return .nothing }
            if let reason = candidate["finishReason"] as? String,
               ["SAFETY", "RECITATION", "BLOCKLIST", "PROHIBITED_CONTENT", "SPII", "ESCALATION", "PUP_LIMITED_DISABLED"].contains(reason) { return .blocked }
            let parts = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            return text(parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined())
        case .claude:
            let delta = event["delta"] as? [String: Any]
            switch event["type"] as? String {
            case "content_block_delta": return delta?["type"] as? String == "text_delta" ? text(delta?["text"] as? String) : .nothing
            case "message_delta": return delta?["stop_reason"] as? String == "refusal" ? .blocked : .nothing
            case "message_stop": return .done
            default: return .nothing
            }
        case .custom:
            guard let choice = (event["choices"] as? [[String: Any]])?.first else { return .nothing }
            if choice["finish_reason"] as? String == "content_filter" { return .blocked }
            let delta = choice["delta"] as? [String: Any]
            if let refusal = delta?["refusal"] as? String, !refusal.isEmpty { return .blocked }
            return text(delta?["content"] as? String)
        }
    }

    private static func text(_ value: String?) -> Piece {
        guard let value, !value.isEmpty else { return .nothing }
        return .text(value)
    }

    // MARK: Fehler

    static func failure(_ kind: CloudKind, status: Int, body: Data, model: String? = nil) -> CloudError {
        let object = try? JSONSerialization.jsonObject(with: body)
        // Gemini verpackt Fehler im Strom teils in eine Liste
        let root = object as? [String: Any] ?? (object as? [[String: Any]])?.first
        return failure(kind, status: status, problem: root?["error"] as? [String: Any] ?? [:], model: model)
    }

    private static func failure(_ kind: CloudKind, status: Int, problem: [String: Any], model: String? = nil) -> CloudError {
        let message = problem["message"] as? String ?? ""
        let lower = message.lowercased()
        let details = (problem["details"] as? [[String: Any]] ?? []).compactMap { $0["reason"] as? String }
        let labels = Set(details + [problem["type"], problem["code"], problem["status"]].compactMap { $0 as? String })
        func has(_ names: String...) -> Bool { !labels.isDisjoint(with: names) }

        if has("API_KEY_INVALID", "authentication_error", "invalid_api_key", "UNAUTHENTICATED") || status == 401 { return .badKey }
        if has("billing_error", "insufficient_quota") || status == 402 || lower.contains("credit balance") { return .billing }
        if has("RESOURCE_EXHAUSTED", "rate_limit_error", "rate_limit_exceeded") || status == 429 { return .limit }
        if has("PERMISSION_DENIED", "permission_error") || status == 403 {
            return lower.contains("leaked") ? .badKey : .noAccess
        }
        if has("FAILED_PRECONDITION"), lower.contains("location") || lower.contains("billing") || lower.contains("region") { return .region }
        if has("NOT_FOUND", "not_found_error", "model_not_found") || status == 404 { return model.map(CloudError.modelMissing) ?? .unreachable }
        if has("context_length_exceeded", "request_too_large") || status == 413 || lower.contains("prompt is too long")
            || lower.contains("exceeds the maximum number of tokens") { return .tooLong }
        if has("overloaded_error", "UNAVAILABLE") { return .server(status == 0 ? 503 : status) }
        if has("api_error", "INTERNAL", "server_error") || status >= 500 { return .server(status == 0 ? 500 : status) }
        if has("timeout_error", "DEADLINE_EXCEEDED") { return .timeout }
        // Der Text des Anbieters hilft beim Suchen, darf aber nie den Schlüssel zeigen
        let safe = message.replacingOccurrences(of: #"[A-Za-z0-9_\-]{24,}"#, with: "…", options: .regularExpression)
        return .rejected(String(safe.prefix(160)))
    }

    // MARK: Modelllisten

    static func models(_ kind: CloudKind, _ data: Data) throws -> [String] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw CloudError.noModels }
        var ids: [String]
        switch kind {
        case .gemini:
            ids = (root["models"] as? [[String: Any]] ?? []).compactMap { model in
                guard let name = model["name"] as? String,
                      (model["supportedGenerationMethods"] as? [String] ?? []).contains("generateContent") else { return nil }
                return name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
            }
        case .claude, .custom:
            ids = (root["data"] as? [[String: Any]] ?? []).compactMap { model in
                if let output = (model["architecture"] as? [String: Any])?["output_modalities"] as? [String], output != ["text"] { return nil }
                return model["id"] as? String
            }
        }
        var seen: Set<String> = []
        ids = ids.filter { isText($0) && seen.insert($0).inserted }
        guard !ids.isEmpty else { throw CloudError.noModels }
        return ids
    }

    /// Welche Modelle Bilder annehmen. Manche Anbieter schreiben es in die Liste, sonst zählt die Baureihe.
    static func vision(_ kind: CloudKind, _ data: Data, ids: [String]) -> [String] {
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        var stated: [String: Bool] = [:]
        for model in root?["data"] as? [[String: Any]] ?? [] {
            guard let id = model["id"] as? String, let input = (model["architecture"] as? [String: Any])?["input_modalities"] as? [String] else { continue }
            stated[id] = input.contains("image")
        }
        return ids.filter { stated[$0] ?? seesImages(kind, $0) }
    }

    static func seesImages(_ kind: CloudKind, _ id: String) -> Bool {
        let low = id.lowercased()
        switch kind {
        case .gemini: return low.hasPrefix("gemini")
        case .claude: return low.hasPrefix("claude")
        case .custom:
            return ["gpt-4o", "gpt-4.1", "gpt-5", "claude", "gemini", "gemma-3", "gemma3", "gemma-4", "gemma4", "llava", "pixtral", "vision", "qwen3.5"].contains(where: low.contains)
                || words(id).contains { $0 == "vl" || $0 == "o3" || $0 == "o4" }
        }
    }

    private static let otherUses: Set<String> = [
        "embedding", "embeddings", "embed", "tts", "whisper", "audio", "image", "images", "imagen", "veo", "lyria", "sora", "dall", "banana",
        "moderation", "realtime", "transcribe", "live", "robotics", "rerank", "reranker", "aqa", "video", "computer", "instruct-vision",
    ]

    private static func words(_ id: String) -> [String] {
        id.lowercased().split(whereSeparator: { "-/:_ ".contains($0) }).map(String.init)
    }

    private static func isText(_ id: String) -> Bool { otherUses.isDisjoint(with: words(id)) }

    /// Schnelles, günstiges Modell aus der Liste. Kennt nur Baureihen, keine festen Modellnamen.
    static func preferred(_ kind: CloudKind, from ids: [String]) -> String? {
        switch kind {
        case .gemini:
            let flash = ids.filter { words($0).contains("flash") && !words($0).contains("lite") }
            if let latest = flash.first(where: { $0.hasSuffix("flash-latest") }) { return latest }
            let stable = flash.filter { id in !["preview", "exp", "experimental"].contains { words(id).contains($0) } }
            let pool = stable.isEmpty ? flash : stable
            // Höchste Version, bei Gleichstand der kürzeste Name (ohne Datumsanhang)
            return pool.max { version($0) != version($1) ? version($0) < version($1) : $0.count > $1.count } ?? ids.first
        case .claude:
            // Neueste Modelle stehen oben
            return ids.first { words($0).contains("sonnet") } ?? ids.first { words($0).contains("haiku") } ?? ids.first
        case .custom:
            return ids.first { words($0).contains("mini") } ?? ids.first
        }
    }

    private static func version(_ id: String) -> Double { words(id).lazy.compactMap(Double.init).first ?? 0 }
}
