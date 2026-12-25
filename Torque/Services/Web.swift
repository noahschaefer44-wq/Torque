import Foundation

/// Kleine Anfragen an fremde Dienste. Tokens stehen nur im Header und folgen keiner Weiterleitung.
enum Web {
    struct Failure: LocalizedError {
        let service: String; let status: Int
        var errorDescription: String? {
            switch status {
            case 401: "\(service) nimmt den Schlüssel nicht an. Prüfe, ob er vollständig ist und noch gilt."
            case 403: "\(service) erlaubt diesen Zugriff nicht. Prüfe die Rechte des Schlüssels."
            case 404: "\(service) kennt das nicht mehr."
            case 429: "Zu viele Anfragen an \(service). Versuche es in ein paar Minuten noch einmal."
            default: "\(service) hat mit einem Fehler geantwortet (\(status))."
            }
        }
    }

    /// Wikipedia und OpenFreeMap verlangen, dass sich die App zu erkennen gibt.
    nonisolated static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 25
        c.httpMaximumConnectionsPerHost = 4
        c.httpAdditionalHeaders = ["User-Agent": "Timely/1.0 (iOS; app.torque.assistant)"]
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    @MainActor static func load(_ url: URL, service: String, method: String = "GET", token: String? = nil) async throws -> Data {
        try NetGate.shared.check()
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request, delegate: token == nil ? nil : NoRedirect())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure(service: service, status: status) }
        return data
    }
}
