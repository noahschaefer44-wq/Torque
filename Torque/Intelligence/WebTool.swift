import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct WebHit: Equatable, Sendable { var title: String; var url: String?; var text: String }

/// Eingebaute Suchdienste. Rausgehen darf nur die Suchanfrage.
enum WebTool: String, CaseIterable, Sendable {
    case wikipedia = "tool.wikipedia", brave = "tool.brave", perplexity = "tool.perplexity"

    /// Kurzname für die KI
    var name: String {
        switch self { case .wikipedia: "wikipedia"; case .brave: "brave"; case .perplexity: "perplexity" }
    }
    var title: String {
        switch self { case .wikipedia: "Wikipedia"; case .brave: "Brave"; case .perplexity: "Perplexity" }
    }
    var hint: String {
        switch self {
        case .wikipedia: "Lexikon: Personen, Orte, Begriffe, Geschichte. Nichts Tagesaktuelles."
        case .brave: "Websuche: Aktuelles, Preise, Öffnungszeiten, Nachrichten."
        case .perplexity: "Websuche mit längeren Auszügen: Aktuelles, Vergleiche, Anleitungen."
        }
    }

    static func cleanQuery(_ text: String) -> String {
        let line = Untrusted.clean(text, limit: 200).replacingOccurrences(of: "…", with: "")
        return line.split(separator: " ").prefix(40).joined(separator: " ")
    }

    // MARK: Anfragen

    func request(query: String, key: String) throws -> URLRequest {
        switch self {
        case .wikipedia:
            var parts = URLComponents(string: "https://de.wikipedia.org/w/api.php")!
            parts.queryItems = [
                ("action", "query"), ("format", "json"), ("formatversion", "2"), ("generator", "search"), ("gsrsearch", query), ("gsrlimit", "3"),
                ("prop", "extracts|info"), ("exintro", "1"), ("explaintext", "1"), ("exlimit", "max"), ("exchars", "1200"), ("inprop", "url"), ("redirects", "1"),
            ].map { URLQueryItem(name: $0.0, value: $0.1) }
            // URLComponents lässt + stehen, der Server läse es als Leerzeichen
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            var request = URLRequest(url: parts.url!)
            request.setValue("Timely/1.0 (iOS app; personal assistant)", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 15
            return request
        case .brave:
            return try post("https://api.search.brave.com/res/v1/web/search", header: ("X-Subscription-Token", key),
                            body: ["q": query, "count": 5, "country": "DE", "search_lang": "de", "text_decorations": false])
        case .perplexity:
            return try post("https://api.perplexity.ai/search", header: ("Authorization", "Bearer " + key),
                            body: ["query": query, "max_results": 5, "search_type": "fast", "max_tokens_per_page": 400, "country": "DE"])
        }
    }

    /// Absichtlich ungültig: Der Dienst prüft zuerst den Schlüssel, eine Suche wird nicht berechnet.
    func keyCheck(_ key: String) throws -> URLRequest? {
        switch self {
        case .wikipedia: nil
        case .brave: try post("https://api.search.brave.com/res/v1/web/search", header: ("X-Subscription-Token", key), body: ["q": ""])
        case .perplexity: try post("https://api.perplexity.ai/search", header: ("Authorization", "Bearer " + key), body: ["query": [String]()])
        }
    }

    private func post(_ address: String, header: (String, String), body: [String: Any]) throws -> URLRequest {
        var request = URLRequest(url: URL(string: address)!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(header.1, forHTTPHeaderField: header.0)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    // MARK: Antworten

    static func failure(status: Int, body: Data) -> ExtensionError? {
        if status == 200 { return nil }
        let text = String(decoding: body.prefix(4000), as: UTF8.self).lowercased()
        if status == 401 || text.contains("subscription_token_invalid") || text.contains("invalid_api_key") { return .badKey }
        if status == 429 || status == 402 { return .limit }
        if status == 403 { return .noAccess }
        if status >= 500 || status == 0 { return .server(status) }
        return .answer
    }

    /// `nil`, wenn der Schlüssel gilt. Eine Beschwerde über die leere Suche heißt: Schlüssel angenommen.
    static func keyProblem(status: Int, body: Data) -> ExtensionError? {
        guard let problem = failure(status: status, body: body), !(problem == .answer && (status == 400 || status == 422)) else { return nil }
        return problem
    }

    func hits(_ data: Data) throws -> [WebHit] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw ExtensionError.answer }
        switch self {
        case .wikipedia:
            let pages = (root["query"] as? [String: Any])?["pages"] as? [[String: Any]] ?? []
            return pages.sorted { ($0["index"] as? Int ?? 99) < ($1["index"] as? Int ?? 99) }
                .compactMap { Self.hit($0["title"], $0["fullurl"], [$0["extract"]]) }
        case .brave:
            let results = (root["web"] as? [String: Any])?["results"] as? [[String: Any]] ?? []
            return results.compactMap { Self.hit($0["title"], $0["url"], [$0["description"]] + ($0["extra_snippets"] as? [Any] ?? []).map { $0 }) }
        case .perplexity:
            return (root["results"] as? [[String: Any]] ?? []).compactMap { result in
                let date = (result["date"] as? String).map { "(\($0)) " } ?? ""
                return Self.hit(result["title"], result["url"], [(result["snippet"] as? String).map { date + $0 }])
            }
        }
    }

    private static func hit(_ title: Any?, _ url: Any?, _ texts: [Any?]) -> WebHit? {
        guard let address = Untrusted.webAddress(url as? String) else { return nil }
        let text = Untrusted.clean(Untrusted.withoutHTML(texts.compactMap { $0 as? String }.joined(separator: " ")), limit: 2500)
        let title = Untrusted.clean(Untrusted.withoutHTML(title as? String ?? ""), limit: 120)
        guard !text.isEmpty else { return nil }
        return WebHit(title: title.isEmpty ? address : title, url: address, text: text)
    }
}
