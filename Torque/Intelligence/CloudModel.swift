import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Spricht mit den Cloud-Anbietern. Nur URLSession, keine Mitschnitte, kein Zwischenspeicher.
enum CloudModel {
    static let characterBudget = 60_000   // rund 15.000 Token, hält Kosten und Wartezeit klein

    // MARK: Modelle

    /// Prüft den Schlüssel, indem die Modellliste geladen wird.
    static func models(_ access: CloudAccess) async throws -> (all: [String], vision: [String]) {
        if let check = try access.keyCheckRequest() { _ = try await load(check, access: access) }
        let data = try await load(access.modelsRequest(), access: access)
        let ids = try CloudReader.models(access.kind, data)
        return (ids, CloudReader.vision(access.kind, data, ids: ids))
    }

    private static func load(_ request: URLRequest, access: CloudAccess) async throws -> Data {
        var request = request
        request.timeoutInterval = 30
        let transfer = HTTPTransfer()
        var body = Data()
        do {
            let (status, chunks) = try await transfer.start(request)
            for try await chunk in chunks { body.append(chunk) }
            guard status == 200 else { throw CloudReader.failure(access.kind, status: status, body: body) }
            return body
        } catch { throw translated(error, access: access) }
    }

    // MARK: Antworten

    /// `control` ist beim Abbruch schon gesetzt, bevor der Task endet.
    static func generate(access: CloudAccess, model: String, system: String, turns: [ChatTurn], images: [Data] = [], maxTokens: Int, precise: Bool,
                         isCancelled: @escaping @Sendable () -> Bool, onText: @escaping @Sendable (String) -> Void) async throws -> String {
        let prepared = try prepare(system: system, turns: turns)
        var tuning = CloudTuning(access: access)
        var retried = false
        do {
            while true {
                let request = try access.chatRequest(model: model, system: system, turns: prepared, images: images, maxTokens: maxTokens, precise: precise, tuning: tuning)
                let (status, chunks) = try await HTTPTransfer().start(request)
                if status == 200 {
                    return try await read(chunks, kind: access.kind, isCancelled: isCancelled, onText: onText)
                }
                var body = Data()
                for try await chunk in chunks where body.count < 200_000 { body.append(chunk) }
                if tuning.adapt(kind: access.kind, status: status, body: body) { continue }
                if status >= 500, !retried {
                    // Kurze Überlastung, einmal nachfassen
                    retried = true
                    try await Task.sleep(nanoseconds: 1_500_000_000)
                    continue
                }
                throw CloudReader.failure(access.kind, status: status, body: body, model: model)
            }
        } catch { throw translated(error, access: access) }
    }

    /// Ohne leere Nachrichten, abwechselnd und passend gekürzt. Die letzte Nachricht wird nie beschnitten.
    static func prepare(system: String, turns: [ChatTurn]) throws -> [ChatTurn] {
        let merged = TextTools.merged(turns)
        guard let last = merged.last, last.role == .user else { throw CloudError.rejected("Es fehlt eine Frage.") }
        let budget = characterBudget - system.count
        guard last.text.count <= budget else { throw CloudError.tooLong }
        let first = TextTools.firstKept(costs: merged.map(\.text.count), isUser: merged.map { $0.role == .user }, budget: budget)
        return Array(merged[first...])
    }

    private static func read(_ chunks: AsyncThrowingStream<Data, Error>, kind: CloudKind, isCancelled: () -> Bool,
                             onText: (String) -> Void) async throws -> String {
        var parser = SSEParser()
        var raw = ""
        var lastUpdate = Date.distantPast

        func handle(_ events: [String]) throws -> Bool {
            for event in events {
                switch try CloudReader.piece(kind, event) {
                case .text(let piece): raw += piece
                case .blocked: throw CloudError.blocked
                case .done: return true
                case .nothing: break
                }
            }
            return false
        }

        for try await chunk in chunks {
            if isCancelled() { throw CancellationError() }
            if try handle(parser.append(chunk)) { break }
            if Date().timeIntervalSince(lastUpdate) > 0.05 {
                lastUpdate = Date()
                let visible = TextTools.stripThinking(raw)
                if !visible.isEmpty { onText(visible) }
            }
        }
        _ = try handle(parser.finish())
        try Task.checkCancellation()
        let answer = TextTools.stripThinking(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { throw BrainError.empty }
        onText(answer)
        return answer
    }

    static func translated(_ error: Error, access: CloudAccess) -> Error {
        guard let error = error as? URLError else { return error }
        switch error.code {
        case .cancelled: return CancellationError()
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: return CloudError.offline
        case .timedOut: return CloudError.timeout
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed, .serverCertificateUntrusted,
             .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .appTransportSecurityRequiresSecureConnection:
            return access.kind == .custom ? CloudError.unreachable : CloudError.offline
        default: return CloudError.offline
        }
    }
}

/// Eine Anfrage, deren Antwort stückweise ankommt. Folgt keinen Weiterleitungen, sonst wanderte der Schlüssel mit.
final class HTTPTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    // Nur in der Delegate-Warteschlange benutzt
    private var waiting: CheckedContinuation<(Int, AsyncThrowingStream<Data, Error>), Error>?
    private var output: AsyncThrowingStream<Data, Error>.Continuation?
    private var status = 0
    /// Gültig, sobald `start` zurückkehrt
    private(set) var response: HTTPURLResponse?

    // Letzte Sperre für den Offline-Modus: gilt für alles, was über diese Klasse läuft
    private static let lock = NSLock()
    nonisolated(unsafe) private static var blocked = false
    nonisolated(unsafe) private static var active: [ObjectIdentifier: URLSessionTask] = [:]

    static func setBlocked(_ value: Bool) {
        lock.lock()
        blocked = value
        let running = value ? Array(active.values) : []
        lock.unlock()
        running.forEach { $0.cancel() }
    }

    private static func register(_ id: ObjectIdentifier, _ task: URLSessionTask) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if !blocked { active[id] = task }
        return !blocked
    }

    private static func unregister(_ id: ObjectIdentifier) {
        lock.lock()
        active[id] = nil
        lock.unlock()
    }

    func start(_ request: URLRequest) async throws -> (Int, AsyncThrowingStream<Data, Error>) {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        let task = session.dataTask(with: request)
        defer { session.finishTasksAndInvalidate() }
        guard Self.register(ObjectIdentifier(self), task) else { throw NetError.offlineMode }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.addOperation {
                    self.waiting = continuation
                    task.resume()
                }
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        // Hinter einem Proxy kann vorher eine Zwischenantwort kommen, deshalb zählt der Status erst mit den ersten Daten
        self.response = response as? HTTPURLResponse
        status = self.response?.statusCode ?? 0
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        begin(dataTask)
        output?.yield(data)
    }

    private func begin(_ task: URLSessionTask) {
        guard let waiting else { return }
        self.waiting = nil
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: Data.self, throwing: Error.self)
        // Endet der Leser vorzeitig, soll auch die Verbindung enden
        continuation.onTermination = { _ in task.cancel() }
        output = continuation
        waiting.resume(returning: (status, stream))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        Self.unregister(ObjectIdentifier(self))
        if let error, let waiting {
            self.waiting = nil
            waiting.resume(throwing: error)
        }
        begin(task)   // Antwort ohne Inhalt
        if let error { output?.finish(throwing: error) } else { output?.finish() }
        output = nil
    }
}

extension HTTPTransfer {
    struct Reply: Sendable { var status: Int; var body: Data; var response: HTTPURLResponse? }

    /// Ganze Antwort mit Größenlimit.
    static func load(_ request: URLRequest, limit: Int) async throws -> Reply {
        let transfer = HTTPTransfer()
        let (status, chunks) = try await transfer.start(request)
        var body = Data()
        for try await chunk in chunks {
            body.append(chunk)
            if body.count > limit { throw URLError(.dataLengthExceedsMaximum) }
        }
        try Task.checkCancellation()
        return Reply(status: status, body: body, response: transfer.response)
    }
}
