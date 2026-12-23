import Foundation
import Observation

enum AccountError: LocalizedError, Equatable {
    case notConfigured, email, name, shortPassword, weakPassword, samePassword, credentials, code, unconfirmed, signUpFailed, closed, rateLimit, blocked, expired, offline, notSignedIn, deletion
    case server(Int)
    var errorDescription: String? {
        switch self {
        case .notConfigured: "In dieser Version sind keine Konten eingerichtet. Du kannst Torque ohne Konto nutzen."
        case .email: "Bitte gib eine gültige E-Mail-Adresse ein."
        case .name: "Bitte gib deinen Namen ein."
        case .shortPassword: "Das Passwort braucht mindestens 8 Zeichen."
        case .weakPassword: "Dieses Passwort ist zu leicht zu erraten. Nimm ein längeres."
        case .samePassword: "Das ist dein bisheriges Passwort. Nimm ein anderes."
        case .code: "Der Code stimmt nicht oder ist abgelaufen."
        case .credentials: "E-Mail oder Passwort stimmt nicht."
        case .unconfirmed: "Bitte bestätige zuerst deine Adresse mit dem Code aus der E-Mail."
        case .signUpFailed: "Die Registrierung hat nicht geklappt. Prüfe deine Angaben oder versuche, dich anzumelden."
        case .closed: "Neue Konten sind gerade nicht möglich."
        case .rateLimit: "Zu viele Versuche. Warte kurz und probiere es noch einmal."
        case .blocked: "Dieses Konto ist gesperrt."
        case .expired: "Deine Anmeldung ist abgelaufen. Bitte melde dich neu an."
        case .offline: "Keine Verbindung zum Server. Prüfe dein Internet."
        case .notSignedIn: "Du bist nicht angemeldet."
        case .deletion: "Das Konto konnte nicht gelöscht werden. Versuche es später noch einmal."
        case .server(let code): "Der Server hat mit einem Fehler geantwortet (\(code))."
        }
    }
}

/// Konto bei Supabase Auth. Gespeichert werden nur Name und E-Mail. Inhalte lädt nur `Sync` hoch, und nur verschlüsselt.
@Observable @MainActor final class Account: AccountProtocol {
    private(set) var user: AccountUser?
    let isConfigured: Bool

    private struct Session: Codable { var access: String; var refresh: String; var expiry: Date; var user: AccountUser }

    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var refreshing: Task<String, Error>?
    /// Bestätigter Code, falls das neue Passwort abgelehnt wurde und ein zweiter Versuch folgt.
    @ObservationIgnored private var recovery: (email: String, code: String, grant: Grant)?
    @ObservationIgnored private let base: URL?
    @ObservationIgnored private let key: String
    @ObservationIgnored private let web: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.urlCache = nil
        return URLSession(configuration: c)
    }()
    private static let sessionKey = "account.session"

    init() {
        func info(_ name: String) -> String {
            let v = (Bundle.main.object(forInfoDictionaryKey: name) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return v.hasPrefix("$(") ? "" : v
        }
        key = info("TorqueAuthKey")
        let address = URL(string: info("TorqueAuthURL"))
        // Passwörter gehen nur verschlüsselt raus.
        let usable = address?.scheme == "https" && address?.host() != nil && !key.isEmpty
        base = usable ? address : nil
        isConfigured = usable
        guard usable, let data = Keychain.get(Self.sessionKey), let saved = try? JSONDecoder().decode(Session.self, from: data) else { return }
        // Ohne Netz bleibt die Person angemeldet, geprüft wird im Hintergrund.
        session = saved
        user = saved.user
        Task { [weak self] in await self?.verify() }
    }

    // MARK: Protokoll

    func signUp(name: String, email: String, password: String) async throws -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw AccountError.name }
        let email = try Self.checked(email)
        guard password.count >= 8 else { throw AccountError.shortPassword }
        struct Body: Encodable { var email: String; var password: String; var data: [String: String] }
        let reply = try await auth("signup", body: Body(email: email, password: password, data: ["name": String(name.prefix(80))]))
        // Ohne Sitzung muss erst die Mail bestätigt werden. Bei bekannten Adressen antwortet der Server genauso.
        guard let grant = try? JSONDecoder().decode(Grant.self, from: reply) else { return false }
        try adopt(grant)
        return true
    }

    func signIn(email: String, password: String) async throws {
        struct Body: Encodable { var email: String; var password: String }
        let email = try Self.checked(email)
        guard !password.isEmpty else { throw AccountError.credentials }
        let reply = try await auth("token", query: [URLQueryItem(name: "grant_type", value: "password")], body: Body(email: email, password: password))
        try adopt(try decode(reply))
    }

    func confirm(email: String, code: String) async throws {
        try adopt(try await verifyCode(type: "signup", email: Self.checked(email), code: code))
    }

    func setNewPassword(email: String, code: String, password: String) async throws {
        let email = try Self.checked(email)
        guard password.count >= 8 else { throw AccountError.shortPassword }
        let digits = code.filter(\.isNumber)
        // Ein Code gilt nur einmal, der zweite Versuch nutzt die schon geprüfte Sitzung.
        if recovery?.email != email || recovery?.code != digits {
            recovery = (email, digits, try await verifyCode(type: "recovery", email: email, code: digits))
        }
        guard let grant = recovery?.grant else { throw AccountError.code }
        struct Body: Encodable { var password: String }
        do { _ = try await send("auth/v1/user", method: "PUT", body: JSONEncoder().encode(Body(password: password)), access: grant.access_token) }
        catch let error as ServerError {
            if error.status == 401 || error.status == 403 { recovery = nil; throw AccountError.code }
            throw error.readable
        }
        recovery = nil
        try adopt(grant)
    }

    private func verifyCode(type: String, email: String, code: String) async throws -> Grant {
        let digits = code.filter(\.isNumber)
        guard (6...10).contains(digits.count) else { throw AccountError.code }
        struct Body: Encodable { var type: String; var email: String; var token: String }
        do { return try decode(try await send("auth/v1/verify", body: JSONEncoder().encode(Body(type: type, email: email, token: digits)))) }
        catch let error as ServerError {
            if error.status == 429 || error.status >= 500 || error.code == "user_banned" { throw error.readable }
            throw AccountError.code
        }
    }

    func sendReset(email: String) async throws {
        struct Body: Encodable { var email: String }
        let email = try Self.checked(email)
        do { _ = try await auth("recover", body: Body(email: email)) }
        catch let error as ServerError where error.code == "over_email_send_rate_limit" || error.code == "user_not_found" {
            // Diese Fehler gibt es nur bei bekannten oder unbekannten Adressen, also nicht verraten.
        }
    }

    func signOut() async {
        let old = session
        forget()
        guard let old else { return }
        // Auf dem Gerät ist die Person schon abgemeldet, die Sitzung am Server folgt nach Möglichkeit.
        var access = old.access
        if old.expiry < .now.addingTimeInterval(30) {
            guard let grant = try? await renew(old.refresh) else { return }
            access = grant.access_token
        }
        _ = try? await send("auth/v1/logout", query: [URLQueryItem(name: "scope", value: "local")], body: Data(), access: access)
    }

    func deleteAccount() async throws {
        guard let id = user?.id else { throw AccountError.notSignedIn }
        do { _ = try await request("functions/v1/delete-account", as: id, body: Data("{}".utf8)) }
        catch is ServerError { throw AccountError.deletion }
        forget()
    }

    /// Anfrage im Namen genau dieser Person. Wechselt das Konto zwischendurch, bricht sie ab.
    func request(_ path: String, method: String = "POST", as id: String, query: [URLQueryItem] = [], body: Data? = nil,
                 headers: [String: String] = [:]) async throws -> Data {
        guard user?.id == id else { throw AccountError.notSignedIn }
        var access = try await accessToken()
        guard user?.id == id else { throw AccountError.notSignedIn }
        do { return try await send(path, method: method, query: query, body: body, access: access, headers: headers) }
        catch let error as ServerError where error.status == 401 {
            access = try await accessToken(rejected: access)
            guard user?.id == id else { throw AccountError.notSignedIn }
            return try await send(path, method: method, query: query, body: body, access: access, headers: headers)
        }
    }

    // MARK: Sitzung

    private struct RemoteUser: Decodable {
        struct Meta: Decodable { var name: String? }
        var id: String; var email: String?; var user_metadata: Meta?
        var local: AccountUser { AccountUser(id: id, email: email ?? "", name: user_metadata?.name ?? "") }
    }
    private struct Grant: Decodable { var access_token: String; var refresh_token: String; var expires_in: Double; var user: RemoteUser }

    private func decode(_ data: Data) throws -> Grant {
        do { return try JSONDecoder().decode(Grant.self, from: data) } catch { throw AccountError.server(200) }
    }

    private func adopt(_ g: Grant) throws {
        let new = Session(access: g.access_token, refresh: g.refresh_token, expiry: .now.addingTimeInterval(g.expires_in), user: g.user.local)
        try Keychain.set(JSONEncoder().encode(new), for: Self.sessionKey)
        session = new
        if user != new.user { user = new.user }
    }

    private func forget() {
        refreshing?.cancel()
        refreshing = nil
        session = nil
        user = nil
        Keychain.delete(Self.sessionKey)
    }

    private func verify() async {
        guard let session, session.expiry < .now.addingTimeInterval(300) else { return }
        _ = try? await accessToken(rejected: session.access)
    }

    private func renew(_ token: String) async throws -> Grant {
        struct Body: Encodable { var refresh_token: String }
        return try decode(try await send("auth/v1/token", query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
                                         body: JSONEncoder().encode(Body(refresh_token: token))))
    }

    private func accessToken(rejected: String? = nil) async throws -> String {
        guard let current = session else { throw AccountError.notSignedIn }
        if current.access != rejected, current.expiry > .now.addingTimeInterval(60) { return current.access }
        if let refreshing { return try await refreshing.value }
        let task = Task { () throws -> String in
            do {
                let grant = try await self.renew(current.refresh)
                guard self.session?.refresh == current.refresh else { throw AccountError.notSignedIn }
                self.refreshing = nil
                try self.adopt(grant)
                return grant.access_token
            } catch {
                guard self.session?.refresh == current.refresh else { throw error }
                self.refreshing = nil
                guard let known = error as? ServerError else { throw error }
                // Nur abmelden, wenn der Server die Sitzung wirklich ablehnt, nicht bei Störungen.
                if ["refresh_token_not_found", "refresh_token_already_used", "session_expired", "session_not_found", "user_not_found", "user_banned", "invalid_grant"].contains(known.code) {
                    self.forget()
                    throw AccountError.expired
                }
                throw known.readable
            }
        }
        refreshing = task
        return try await task.value
    }

    // MARK: Netz

    struct ServerError: Error {
        var status: Int; var code: String
        var readable: AccountError {
            switch code {
            case "invalid_credentials", "invalid_grant", "user_not_found": return .credentials
            case "email_not_confirmed": return .unconfirmed
            case "same_password": return .samePassword
            case "weak_password": return .weakPassword
            case "email_address_invalid", "validation_failed": return .email
            // Absichtlich ohne Hinweis, dass es die Adresse schon gibt.
            case "user_already_exists", "email_exists": return .signUpFailed
            case "signup_disabled", "email_provider_disabled": return .closed
            case "user_banned": return .blocked
            default: return status == 429 ? .rateLimit : .server(status)
            }
        }
    }

    private static func checked(_ email: String) throws -> String {
        let e = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard e.count <= 254, e.wholeMatch(of: #/[^\s@]+@[^\s@]+\.[^\s@.]{2,}/#) != nil else { throw AccountError.email }
        return e
    }

    /// Aufruf ohne Anmeldung, Fehler schon übersetzt. Nur `sendReset` braucht vorher den Rohfehler.
    private func auth(_ path: String, query: [URLQueryItem] = [], body: some Encodable) async throws -> Data {
        do { return try await send("auth/v1/" + path, query: query, body: JSONEncoder().encode(body)) }
        catch let error as ServerError {
            if path == "recover", error.code == "over_email_send_rate_limit" || error.code == "user_not_found" { throw error }
            throw error.readable
        }
    }

    private func send(_ path: String, method: String = "POST", query: [URLQueryItem] = [], body: Data? = nil, access: String? = nil,
                      headers: [String: String] = [:]) async throws -> Data {
        guard let base else { throw AccountError.notConfigured }
        guard NetGate.shared.allowed else { throw AccountError.offline }
        var url = base.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        // Der öffentliche Schlüssel gehört nur in apikey, Authorization ist für das Token der Person.
        request.setValue(key, forHTTPHeaderField: "apikey")
        if let access { request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization") }
        let data: Data, response: URLResponse
        do { (data, response) = try await web.data(for: request) }
        catch let error as URLError { throw error.code == .cancelled ? CancellationError() : AccountError.offline }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw ServerError(status: status, code: Self.code(in: data)) }
        return data
    }

    /// Je nach API-Version steht der Fehlername in error_code, code oder error.
    private static func code(in data: Data) -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return ["error_code", "code", "error"].lazy.compactMap { json?[$0] as? String }.first ?? ""
    }
}
