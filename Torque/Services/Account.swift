import Foundation
import AuthenticationServices
import CryptoKit
import Observation
import TorqueCore
import UIKit

enum AccountError: LocalizedError, Equatable {
    case notConfigured, link, deadLink, otherPerson, email, name, shortPassword, weakPassword, samePassword, credentials, code, unconfirmed, signUpFailed, closed, rateLimit, blocked, expired, offline, notSignedIn, deletion, secondFactor, google, googleOff
    case server(Int)
    var errorDescription: String? {
        switch self {
        case .notConfigured: "In dieser Version sind keine Konten eingerichtet. Du kannst Torque ohne Konto nutzen."
        case .link: "In der Zwischenablage liegt kein Link aus der Anmelde-Mail."
        case .deadLink: "Dieser Link ist abgelaufen oder schon benutzt. Hast du ein Passwort, melde dich damit an. Sonst schick dir eine neue Mail."
        case .otherPerson: "Der Link gehört zu einer anderen Adresse."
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
        case .secondFactor: "Gib den Code aus deiner Authenticator-App ein."
        case .google: "Die Anmeldung mit Google hat nicht geklappt. Versuche es noch einmal."
        case .googleOff: "Die Anmeldung mit Google ist auf dem Server noch nicht eingerichtet."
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

    /// Passwort stimmt, aber der zweite Faktor fehlt noch.
    private(set) var needsSecond = false
    /// Ist ein zweiter Faktor eingerichtet?
    private(set) var hasSecond = false
    @ObservationIgnored private var half: Grant?
    @ObservationIgnored private var browser: ASWebAuthenticationSession?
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
    /// Wohin ein Link aus der Mail führt, sobald der Server diese Adresse erlaubt.
    private static let back = [URLQueryItem(name: "redirect_to", value: "torque://auth")]
    /// Bietet der Server die Anmeldung mit Google an? nil, solange das nicht bekannt ist.
    private(set) var google: Bool?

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
        let reply = try await auth("signup", query: Self.back, body: Body(email: email, password: password, data: ["name": String(name.prefix(80))]))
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
        let digits = code.contains("://") ? code : code.filter(\.isNumber)
        // Ein Code gilt nur einmal, der zweite Versuch nutzt die schon geprüfte Sitzung.
        if recovery?.email != email || recovery?.code != digits {
            recovery = (email, digits, code.contains("://") ? try await grant(link: code, email: email) : try await verifyCode(type: "recovery", email: email, code: digits))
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

    /// Schickt einen Anmeldecode. Neue Adressen bekommen dabei ein Konto.
    func sendCode(email: String, name: String) async throws {
        struct Body: Encodable { var email: String; var create_user = true; var data: [String: String] }
        _ = try await auth("otp", query: Self.back, body: Body(email: try Self.checked(email), data: name.isEmpty ? [:] : ["name": String(name.prefix(80))]))
    }
    func enterCode(email: String, code: String) async throws { try adopt(try await verifyCode(type: "email", email: Self.checked(email), code: code)) }

    /// Für Mails, in denen ein Link statt eines Codes steht. Er muss zu der Adresse gehören, die gerade angemeldet wird,
    /// sonst könnte ein fremder Link in ein fremdes Konto führen.
    func enterLink(_ text: String, email: String) async throws { try adopt(try await grant(link: text, email: Self.checked(email))) }

    private func grant(link text: String, email: String) async throws -> Grant {
        guard let host = base?.host() else { throw AccountError.notConfigured }
        let grant: Grant
        switch SignInLink(text, host: host) {
        case .hash(let type, let token):
            struct Body: Encodable { var type: String; var token_hash: String }
            do { grant = try decode(try await send("auth/v1/verify", body: JSONEncoder().encode(Body(type: type, token_hash: token)))) }
            catch let e as ServerError { throw e.status == 429 || e.status >= 500 ? e.readable : AccountError.deadLink }
        case .session(let refresh):
            do { grant = try await renew(refresh) }
            catch let e as ServerError { throw e.status == 429 || e.status >= 500 ? e.readable : AccountError.deadLink }
        case .dead: throw AccountError.deadLink
        case nil: throw AccountError.link
        }
        guard grant.user.email?.lowercased() == email else { throw AccountError.otherPerson }
        return grant
    }

    // MARK: Google

    /// Fragt den Server, damit kein Knopf dasteht, der ins Leere führt.
    func lookForGoogle() async {
        struct Settings: Decodable { var external: [String: Bool] }
        guard google == nil, let data = try? await send("auth/v1/settings", method: "GET"), let s = try? JSONDecoder().decode(Settings.self, from: data) else { return }
        google = s.external["google"] == true
    }

    /// Öffnet das Google-Fenster von iOS. Zurück kommt ein Einmalcode, der nur mit unserem Prüfwert gilt (PKCE).
    func signInWithGoogle() async throws {
        guard let base else { throw AccountError.notConfigured }
        google = nil
        await lookForGoogle()
        if google == false { throw AccountError.googleOff }
        func plain(_ d: Data) -> String { d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
        let secret = plain(SymmetricKey(size: .init(bitCount: 384)).withUnsafeBytes { Data($0) })
        var url = base.appending(path: "auth/v1/authorize")
        url.append(queryItems: [URLQueryItem(name: "provider", value: "google"), URLQueryItem(name: "redirect_to", value: "torque://auth"),
                                URLQueryItem(name: "code_challenge", value: plain(Data(SHA256.hash(data: Data(secret.utf8))))), URLQueryItem(name: "code_challenge_method", value: "s256"),
                                URLQueryItem(name: "prompt", value: "select_account")])
        let back: URL = try await withCheckedThrowingContinuation { k in
            let s = ASWebAuthenticationSession(url: url, callback: .customScheme("torque")) { found, error in
                if let found { k.resume(returning: found) }
                else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { k.resume(throwing: CancellationError()) }
                else { k.resume(throwing: AccountError.google) }
            }
            s.presentationContextProvider = Anchor.shared
            browser = s
            if !s.start() { browser = nil; k.resume(throwing: AccountError.google) }
        }
        browser = nil
        guard back.host() == "auth", let code = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else { throw AccountError.google }
        struct Body: Encodable { var auth_code: String; var code_verifier: String }
        try adopt(try decode(try await auth("token", query: [URLQueryItem(name: "grant_type", value: "pkce")], body: Body(auth_code: code, code_verifier: secret))))
    }
    private final class Anchor: NSObject, ASWebAuthenticationPresentationContextProviding {
        static let shared = Anchor()
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            MainActor.assumeIsolated { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor() }
        }
    }

    // MARK: Zweiter Faktor

    struct Enrolment: Identifiable, Sendable { var id: String; var secret: String; var uri: String }
    private struct Challenge: Decodable { var id: String }

    /// Schließt die Anmeldung mit dem Code aus der Authenticator-App ab.
    func finishSecond(code: String) async throws {
        guard let half, let factor = half.user.factor else { throw AccountError.notSignedIn }
        let grant = try await check(factor, code, access: half.access_token)
        self.half = nil; needsSecond = false
        try adopt(grant)
    }
    func cancelSecond() { half = nil; needsSecond = false }

    func enrolSecond() async throws -> Enrolment {
        struct Body: Encodable { var factor_type = "totp"; var friendly_name: String; var issuer = "Torque" }
        struct Reply: Decodable { struct Totp: Decodable { var secret: String; var uri: String }; var id: String; var totp: Totp }
        let access = try await accessToken()
        do {
            let data = try await send("auth/v1/factors", body: JSONEncoder().encode(Body(friendly_name: "iPhone \(Int(Date.now.timeIntervalSince1970))")), access: access)
            let r = try JSONDecoder().decode(Reply.self, from: data)
            return Enrolment(id: r.id, secret: r.totp.secret, uri: r.totp.uri)
        } catch let e as ServerError { throw e.readable }
    }
    func confirmSecond(_ e: Enrolment, code: String) async throws { try adopt(try await check(e.id, code, access: try await accessToken())); hasSecond = true }
    func removeSecond() async throws {
        guard let id = user?.id else { throw AccountError.notSignedIn }
        struct Me: Decodable { var factors: [RemoteUser.Factor]? }
        do {
            let me = try JSONDecoder().decode(Me.self, from: try await request("auth/v1/user", method: "GET", as: id))
            for f in me.factors ?? [] { _ = try await request("auth/v1/factors/" + f.id, method: "DELETE", as: id) }
        } catch let e as ServerError { throw e.readable }
        hasSecond = false
    }
    private func check(_ factor: String, _ code: String, access: String) async throws -> Grant {
        let digits = code.filter(\.isNumber)
        guard digits.count == 6, factor.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { throw AccountError.code }
        struct Body: Encodable { var challenge_id: String; var code: String }
        do {
            let c = try JSONDecoder().decode(Challenge.self, from: try await send("auth/v1/factors/\(factor)/challenge", body: Data("{}".utf8), access: access))
            return try decode(try await send("auth/v1/factors/\(factor)/verify", body: JSONEncoder().encode(Body(challenge_id: c.id, code: digits)), access: access))
        } catch let e as ServerError { throw e.status == 429 || e.status >= 500 ? e.readable : AccountError.code }
    }

    func sendReset(email: String) async throws {
        struct Body: Encodable { var email: String }
        let email = try Self.checked(email)
        do { _ = try await auth("recover", query: Self.back, body: Body(email: email)) }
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
        struct Meta: Decodable { var name: String?; var full_name: String? }
        struct Factor: Decodable { var id: String; var status: String?; var factor_type: String? }
        var id: String; var email: String?; var user_metadata: Meta?; var factors: [Factor]?
        var factor: String? { factors?.first { $0.status == "verified" && $0.factor_type == "totp" }?.id }
        var local: AccountUser { AccountUser(id: id, email: email ?? "", name: user_metadata?.name ?? user_metadata?.full_name ?? "") }
    }
    private struct Grant: Decodable { var access_token: String; var refresh_token: String; var expires_in: Double; var user: RemoteUser }

    private func decode(_ data: Data) throws -> Grant {
        do { return try JSONDecoder().decode(Grant.self, from: data) } catch { throw AccountError.server(200) }
    }

    /// Sicherheitsstufe aus dem Token. Geprüft wird sie vom Server, hier entscheidet sie nur, ob wir nach dem Code fragen.
    private static func level(_ token: String) -> String {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return "" }
        var b = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b += String(repeating: "=", count: (4 - b.count % 4) % 4)
        struct Claims: Decodable { var aal: String? }
        return Data(base64Encoded: b).flatMap { try? JSONDecoder().decode(Claims.self, from: $0) }?.aal ?? ""
    }

    private func adopt(_ g: Grant) throws {
        if g.user.factor != nil, Self.level(g.access_token) == "aal1" { half = g; needsSecond = true; throw AccountError.secondFactor }
        hasSecond = g.user.factor != nil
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
