import Foundation
import Observation
import UserNotifications

/// Gibt Aufgaben an Claude weiter. Sie liegen auf dem eigenen Server, bis Claude sie über den Anschluss abholt und die Lösung zurückschickt.
/// Sobald die Lösung hier gespeichert ist, wird die Aufgabe dort gelöscht.
@Observable @MainActor final class Relay {
    struct Pending: Codable, Identifiable, Hashable { var id: UUID; var chat: UUID; var title: String; var sent = Date() }
    struct Access: Decodable, Hashable { var client_id: String; var client_secret: String }
    enum Problem: LocalizedError {
        case account, full, tooLong
        var errorDescription: String? {
            switch self {
            case .account: "Dafür brauchst du ein Torque-Konto. Über den Server findet Claude deine Aufgaben."
            case .full: "Es warten schon 50 Aufgaben auf Claude. Lass erst welche lösen."
            case .tooLong: "Das ist zu viel Text für eine Aufgabe."
            }
        }
    }

    private(set) var pending: [Pending] { didSet { Store.save("relay", pending) } }
    /// Ist in Torque ein Anschluss eingerichtet, und wann hat Claude ihn zuletzt benutzt?
    private(set) var connected = false
    private(set) var lastUse: Date?
    /// Speichert die Lösung im Gespräch. Erst danach verschwindet die Aufgabe vom Server.
    @ObservationIgnored var deliver: (Pending, String) -> Void = { _, _ in }
    @ObservationIgnored private let account: Account
    @ObservationIgnored private var watch: Task<Void, Never>?

    static let phrase = "Erledige meine Torque-Aufgaben"
    static let connectors = URL(string: "https://claude.ai/customize/connectors")!
    static var claude: URL { var u = URLComponents(string: "https://claude.ai/new")!; u.queryItems = [URLQueryItem(name: "q", value: phrase)]; return u.url! }
    var address: String { (Bundle.main.object(forInfoDictionaryKey: "TorqueAuthURL") as? String ?? "") + "/functions/v1/relay" }

    init(account: Account) { self.account = account; pending = Store.load("relay", []) }

    // MARK: Anschluss

    /// Neuer Zugang. Das Geheimnis zeigt der Server nur dieses eine Mal, hier wird es nicht gespeichert.
    func connect() async throws -> Access {
        guard let id = account.user?.id else { throw Problem.account }
        let data = try await call("rpc/relay_connect", as: id, body: Data("{}".utf8))
        guard let access = try JSONDecoder().decode([Access].self, from: data).first else { throw AccountError.server(200) }
        connected = true; lastUse = nil
        return access
    }
    func disconnect() async throws {
        guard let id = account.user?.id else { throw Problem.account }
        _ = try await call("rpc/relay_disconnect", as: id, body: Data("{}".utf8))
        connected = false; lastUse = nil
    }
    func look() async {
        guard let id = account.user?.id else { connected = false; return }
        struct Status: Decodable { var client_id: String; var used_at: String? }
        guard let data = try? await call("rpc/relay_status", as: id, body: Data("{}".utf8)), let list = try? JSONDecoder().decode([Status].self, from: data) else { return }
        connected = !list.isEmpty
        lastUse = list.first?.used_at.flatMap { try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .colon)) }
    }

    // MARK: Aufgaben

    func send(title: String, task: String, chat: UUID) async throws -> Pending {
        guard let id = account.user?.id else { throw Problem.account }
        guard task.count < 60_000 else { throw Problem.tooLong }
        struct Row: Encodable { var id: UUID; var title: String; var task: String }
        let p = Pending(id: UUID(), chat: chat, title: String(title.prefix(120)))
        _ = try await call("relay_tasks", as: id, body: JSONEncoder().encode(Row(id: p.id, title: p.title.isEmpty ? "Aufgabe" : p.title, task: task)))
        pending.append(p); keepWatch()
        return p
    }
    func withdraw(_ p: Pending) async throws {
        guard let id = account.user?.id else { throw Problem.account }
        try await remove(p.id, as: id)
        pending.removeAll { $0.id == p.id }
    }

    /// Holt fertige Lösungen ab. `quiet` aus: im Hintergrund meldet sich Watt mit einer Mitteilung.
    @discardableResult func collect(notify: Bool = false) async -> Int {
        guard !pending.isEmpty, let id = account.user?.id else { return 0 }
        struct Row: Decodable { var id: UUID; var answer: String }
        guard let data = try? await call("relay_tasks", method: "GET", as: id, query: [URLQueryItem(name: "select", value: "id,answer"), URLQueryItem(name: "answer", value: "not.is.null")]),
              let rows = try? JSONDecoder().decode([Row].self, from: data) else { return 0 }
        var count = 0
        for r in rows {
            guard let p = pending.first(where: { $0.id == r.id }) else { continue }
            deliver(p, r.answer)
            pending.removeAll { $0.id == p.id }
            try? await remove(r.id, as: id)
            count += 1
            guard notify else { continue }
            let n = UNMutableNotificationContent()
            n.title = "Claude ist fertig"; n.body = p.title; n.sound = .default
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "relay.\(p.id)", content: n, trigger: nil))
        }
        return count
    }

    /// Solange etwas offen und Torque vorne ist, alle 20 Sekunden nachsehen.
    func keepWatch() {
        guard watch == nil, !pending.isEmpty else { return }
        watch = Task { [weak self] in
            while !Task.isCancelled, let self, !self.pending.isEmpty { await self.collect(); try? await Task.sleep(for: .seconds(20)) }
            self?.watch = nil
        }
    }
    func rest() { watch?.cancel(); watch = nil }

    private func remove(_ task: UUID, as id: String) async throws { _ = try await call("relay_tasks", method: "DELETE", as: id, query: [URLQueryItem(name: "id", value: "eq.\(task.uuidString.lowercased())")]) }
    private func call(_ path: String, method: String = "POST", as id: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        do { return try await account.request("rest/v1/" + path, method: method, as: id, query: query, body: body, headers: path.hasPrefix("rpc") ? [:] : ["Prefer": "return=minimal"]) }
        catch let e as Account.ServerError { throw e.code == "P0001" ? Problem.full : e.readable }
    }
}
