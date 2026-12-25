import Foundation
import TorqueCore

enum BodyError: LocalizedError {
    case off, scopes, expired, notInvited, server(Int), offline
    var errorDescription: String? {
        switch self {
        case .off: "Die Google Health API ist in deinem Google-Projekt noch nicht eingeschaltet."
        case .scopes: "Bitte setze bei Google alle drei Häkchen. Ohne sie fehlen HRV, Schlaf oder Schritte."
        case .expired: "Die Anmeldung bei Google Health ist abgelaufen. Melde dich neu an. Steht dein Projekt auf „Testing“, passiert das alle 7 Tage."
        case .notInvited: "Google lässt dein Konto nicht zu. Trag es im Projekt unter „Audience“ als Testnutzer ein."
        case .server(let n): "Google Health antwortet mit Fehler \(n). Versuch es später noch einmal."
        case .offline: "Keine Verbindung zu Google Health."
        }
    }
}

/// Liest Werte aus der Google Health API, darunter HRV und Hauttemperatur, die Google nicht an Apple Health gibt. Nur Lesen.
@MainActor final class GoogleBody {
    private static let key = "health.tokens"
    private static let scopes = ["activity_and_fitness", "health_metrics_and_measurements", "sleep"].map { "https://www.googleapis.com/auth/googlehealth.\($0).readonly" }
    private static let base = "https://health.googleapis.com/v4/users/me/dataTypes/"
    private static let web: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 25; c.urlCache = nil
        return URLSession(configuration: c)
    }()
    private var tokens: GmailBox.Tokens?

    init() { tokens = Keychain.get(Self.key).flatMap { try? JSONDecoder().decode(GmailBox.Tokens.self, from: $0) } }
    var isOn: Bool { tokens != nil }

    func signIn(client: String) async throws {
        do { try store(await GmailBox.consent(client: client, scopes: Self.scopes)) } catch let error as MailError { throw Self.translate(error) }
    }
    func signOut() {
        if let tokens { GmailBox.revoke(tokens.refresh) }
        tokens = nil
        Keychain.delete(Self.key)
    }
    private func store(_ t: GmailBox.Tokens) throws { try Keychain.set(JSONEncoder().encode(t), for: Self.key); tokens = t }

    private static func translate(_ e: MailError) -> Error {
        switch e {
        case .scopes: BodyError.scopes
        case .expired: BodyError.expired
        case .denied: BodyError.notInvited
        case .offline, .timeout: BodyError.offline
        case .server(let n): BodyError.server(n)
        default: e
        }
    }

    /// Tageswerte der letzten Wochen und der neueste VO2-max-Wert.
    func load(calendar: Calendar = .current) async throws -> (days: [String: BodyDay], vo2: Double?) {
        var days: [String: BodyDay] = [:], vo2: Double?, failure: Error?, worked = false
        func put(_ day: String, _ change: (inout BodyDay) -> Void) { var d = days[day] ?? BodyDay(day: day); change(&d); days[day] = d }
        // Neueste zuerst, deshalb ohne Filter. Fehlt ein Wert, soll der Rest trotzdem ankommen.
        for kind in GoogleHealth.Daily.allCases {
            do {
                let data = try await call(kind.rawValue + "/dataPoints?pageSize=30")
                worked = true
                let list = GoogleHealth.daily(kind, data)
                if kind == .vo2 { vo2 = list.max { $0.key < $1.key }?.value; continue }
                for (day, v) in list {
                    put(day) { d in
                        switch kind { case .resting: d.resting = v; case .hrv: d.hrv = v; case .breath: d.breath = v; case .oxygen: d.oxygen = v; case .warmth: d.warmth = v; case .vo2: break }
                    }
                }
            } catch { failure = error; if Self.fatal(error) { throw error } }
        }
        do {
            for (day, night) in GoogleHealth.nights(try await call("sleep/dataPoints?pageSize=25"), calendar: calendar) { put(day) { $0.night = night } }
            worked = true
        } catch { failure = error; if Self.fatal(error) { throw error } }
        do {
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: .now)) ?? .now, start = calendar.date(byAdding: .day, value: -14, to: end) ?? end
            for (day, n) in GoogleHealth.steps(try await call("steps/dataPoints:dailyRollUp", post: GoogleHealth.stepsRequest(from: start, to: end, calendar: calendar))) { put(day) { $0.steps = n } }
            worked = true
        } catch { failure = error }
        if !worked, let failure { throw failure }
        return (days, vo2)
    }
    private static func fatal(_ e: Error) -> Bool {
        switch e as? BodyError { case .off, .scopes, .expired, .notInvited, .offline: true; default: e is NetError || e is CancellationError }
    }

    private func call(_ path: String, post: Data? = nil, again: Bool = true) async throws -> Data {
        try NetGate.shared.check()
        guard var t = tokens else { throw BodyError.expired }
        if t.expiry < .now.addingTimeInterval(60) {
            do { t = try await GmailBox.renew(t) } catch let error as MailError { throw Self.translate(error) }
            guard tokens != nil else { throw BodyError.expired }
            try store(t)
        }
        guard let url = URL(string: Self.base + path) else { throw BodyError.server(0) }
        var r = URLRequest(url: url)
        r.setValue("Bearer " + t.access, forHTTPHeaderField: "Authorization")
        if let post { r.httpMethod = "POST"; r.httpBody = post; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let answer: (Data, URLResponse)
        do { answer = try await Self.web.data(for: r) } catch is CancellationError { throw CancellationError() } catch { throw BodyError.offline }
        let status = (answer.1 as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200 { return answer.0 }
        if status == 401, again {
            t.expiry = .distantPast; tokens = t
            return try await call(path, post: post, again: false)
        }
        let text = String(decoding: answer.0.prefix(4000), as: UTF8.self)
        if status == 403 {
            if text.contains("SERVICE_DISABLED") || text.contains("has not been used") { throw BodyError.off }
            if text.contains("SCOPE") { throw BodyError.scopes }
        }
        throw status == 401 ? BodyError.expired : BodyError.server(status)
    }
}
