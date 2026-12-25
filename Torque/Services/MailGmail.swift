import AuthenticationServices
import CryptoKit
import Foundation
import Security
import TorqueCore
import UIKit

/// Gmail über die Google-Anmeldung. Der Umfang gmail.modify deckt Lesen, Labels, Papierkorb, Entwürfe und Senden ab,
/// aber kein endgültiges Löschen.
@MainActor final class GmailBox: MailBackend {
    struct Tokens: Codable, Sendable { var client: String; var access: String; var refresh: String; var expiry: Date }

    private let account: String
    private var tokens: Tokens?
    private var refreshing: Task<String, Error>?
    private static let web: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.urlCache = nil
        return URLSession(configuration: c)
    }()
    private static let window = GoogleWindow()
    private static let suffix = ".apps.googleusercontent.com"
    private static let scope = "https://www.googleapis.com/auth/gmail.modify"
    /// Bis Version 2 gab es nur ein Konto mit Lesen und Entwürfen.
    static let oldKey = "gmail.tokens"

    init(account: String) { self.account = account }
    private nonisolated static func key(_ account: String) -> String { "gmail.tokens." + account }

    // MARK: Anmeldung

    /// Öffnet das Google-Fenster und fragt nach genau diesen Rechten. Gmail und Google Health benutzen denselben Weg.
    static func consent(client raw: String, scopes: [String]) async throws -> Tokens {
        try NetGate.shared.check()
        let client = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard client.wholeMatch(of: #/[0-9]+-[A-Za-z0-9]+\.apps\.googleusercontent\.com/#) != nil else { throw MailError.clientID }
        let scheme = "com.googleusercontent.apps." + client.dropLast(Self.suffix.count)
        let redirect = scheme + ":/oauth2redirect"
        let verifier = try Self.random(), state = try Self.random()
        let challenge = MailText.base64url(Data(SHA256.hash(data: Data(verifier.utf8))))

        var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        url.queryItems = [
            URLQueryItem(name: "client_id", value: client),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        let callback = try await window.authorize(url.url!, scheme: scheme)
        let answer = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { answer.first { $0.name == name }?.value }
        guard value("state") == state else { throw MailError.state }
        if value("error") != nil { throw MailError.denied }
        guard let code = value("code"), !code.isEmpty else { throw MailError.state }

        let grant = try await Self.token(["grant_type": "authorization_code", "client_id": client, "code": code,
                                          "code_verifier": verifier, "redirect_uri": redirect])
        guard let refresh = grant.refresh_token else { throw MailError.server(0) }
        // Google lässt einzelne Häkchen abwählen.
        let granted = Set((grant.scope ?? "").split(separator: " ").map(String.init))
        guard granted.isSuperset(of: scopes) else {
            Self.revoke(refresh)
            throw MailError.scopes
        }
        return Tokens(client: client, access: grant.access_token, refresh: refresh, expiry: .now.addingTimeInterval(grant.expires_in))
    }

    /// Meldet sich bei Google an und legt die Tokens im Schlüsselbund ab.
    static func signIn(client: String) async throws -> MailAccount {
        let fresh = try await consent(client: client, scopes: [Self.scope])
        // Erst die Adresse holen, sie benennt das Postfach.
        let probe = GmailBox(account: "")
        probe.tokens = fresh
        struct Profile: Decodable { var emailAddress: String }
        let address = try JSONDecoder().decode(Profile.self, from: try await probe.gmail("profile")).emailAddress.lowercased()
        let account = MailAccount(id: "gmail:" + address, kind: .gmail, address: address)
        try Keychain.set(JSONEncoder().encode(fresh), for: key(account.id))
        return account
    }

    static func hasOldLogin() -> Bool { Keychain.get(oldKey) != nil }
    static func dropOldLogin() { Keychain.delete(oldKey) }

    /// Meldet bei Google ab und vergisst die Tokens.
    func forget() {
        if let t = try? saved() { Self.revoke(t.refresh) }
        refreshing?.cancel()
        refreshing = nil
        tokens = nil
        Keychain.delete(Self.key(account))
    }

    private func saved() throws -> Tokens? {
        if tokens == nil, let data = Keychain.get(Self.key(account)) { tokens = try? JSONDecoder().decode(Tokens.self, from: data) }
        return tokens
    }
    private func store(_ t: Tokens) throws {
        if !account.isEmpty { try Keychain.set(JSONEncoder().encode(t), for: Self.key(account)) }
        tokens = t
    }

    fileprivate static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw Keychain.Failure(status: status) }
        return MailText.base64url(Data(bytes))
    }

    // MARK: Tokens

    private struct Grant: Decodable {
        var access_token: String; var expires_in: Double; var refresh_token: String?; var scope: String?
    }
    private struct GrantError: Decodable { var error: String }

    private static func form(_ url: String, _ fields: [String: String]) -> URLRequest {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~")
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(fields.map { $0.key + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") }.joined(separator: "&").utf8)
        return r
    }

    private static func token(_ fields: [String: String]) async throws -> Grant {
        let (data, status) = try await load(form("https://oauth2.googleapis.com/token", fields))
        if status == 200 { return try JSONDecoder().decode(Grant.self, from: data) }
        switch (try? JSONDecoder().decode(GrantError.self, from: data))?.error {
        case "invalid_grant": throw MailError.expired
        case "invalid_client", "unauthorized_client": throw MailError.clientID
        default: throw status == 429 ? MailError.rateLimit : MailError.server(status)
        }
    }

    static func renew(_ old: Tokens) async throws -> Tokens {
        let grant = try await token(["grant_type": "refresh_token", "client_id": old.client, "refresh_token": old.refresh])
        return Tokens(client: old.client, access: grant.access_token, refresh: grant.refresh_token ?? old.refresh, expiry: .now.addingTimeInterval(grant.expires_in))
    }

    static func revoke(_ token: String) {
        guard NetGate.shared.allowed else { return }
        let request = form("https://oauth2.googleapis.com/revoke", ["token": token]), web = web
        Task { _ = try? await web.data(for: request) }
    }

    /// Gültiges Zugriffstoken. `rejected` ist eins, das Google gerade abgelehnt hat.
    private func accessToken(rejected: String? = nil) async throws -> String {
        guard let current = try saved() else { throw MailError.notSignedIn }
        if current.access != rejected, current.expiry > .now.addingTimeInterval(60) { return current.access }
        // Parallele Anfragen teilen sich eine Erneuerung.
        if let refreshing { return try await refreshing.value }
        let task = Task { () throws -> String in
            do {
                let grant = try await Self.token(["grant_type": "refresh_token", "client_id": current.client, "refresh_token": current.refresh])
                // Inzwischen abgemeldet oder neu angemeldet: Ergebnis verwerfen.
                guard self.tokens?.refresh == current.refresh else { throw MailError.notSignedIn }
                try self.store(Tokens(client: current.client, access: grant.access_token, refresh: grant.refresh_token ?? current.refresh,
                                      expiry: .now.addingTimeInterval(grant.expires_in)))
                self.refreshing = nil
                return grant.access_token
            } catch {
                if self.tokens?.refresh == current.refresh { self.refreshing = nil }
                throw error
            }
        }
        refreshing = task
        return try await task.value
    }

    // MARK: Anfragen

    private static func load(_ request: URLRequest, sending: Bool = false) async throws -> (Data, Int) {
        try NetGate.shared.check()
        do {
            let (data, response) = try await web.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError {
            let never: Set<URLError.Code> = [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed]
            if sending, !never.contains(error.code) { throw MailError.unsure }
            throw error.code == .cancelled ? CancellationError() : MailError.offline
        }
    }

    private func gmail(_ path: String, query: [URLQueryItem] = [], post: Data? = nil, sending: Bool = false) async throws -> Data {
        var url = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/" + path)!
        if !query.isEmpty { url.queryItems = query }
        var request = URLRequest(url: url.url!)
        if let post {
            request.httpMethod = "POST"
            request.httpBody = post
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        var access = try await accessToken()
        request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
        var (data, status) = try await Self.load(request, sending: sending)
        if status == 401 {
            access = try await accessToken(rejected: access)
            request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
            (data, status) = try await Self.load(request, sending: sending)
        }
        switch status {
        case 200..<300: return data
        case 401: throw MailError.expired
        case 403:
            let reason = String(decoding: data, as: UTF8.self)
            if reason.contains("accessNotConfigured") || reason.contains("SERVICE_DISABLED") { throw MailError.apiDisabled }
            if reason.contains("ateLimitExceeded") { throw MailError.rateLimit }
            if reason.contains("insufficientPermissions") || reason.contains("ACCESS_TOKEN_SCOPE_INSUFFICIENT") { throw MailError.renew }
            throw MailError.forbidden
        case 404: throw MailError.notFound
        case 429: throw MailError.rateLimit
        case 500...: throw sending ? MailError.unsure : MailError.server(status)
        default: throw MailError.server(status)
        }
    }

    // MARK: Lesen

    private struct ThreadList: Decodable { struct Ref: Decodable { var id: String }; var threads: [Ref]? }
    private struct GmailThread: Decodable, Sendable { var id: String; var messages: [Message]? }
    private struct Message: Decodable, Sendable {
        var labelIds: [String]?; var snippet: String?; var internalDate: String?; var payload: MailPart?
        func has(_ label: String) -> Bool { labelIds?.contains(label) ?? false }
    }

    /// Entwürfe zählen nicht.
    private nonisolated static func real(_ t: GmailThread) -> [Message] { (t.messages ?? []).filter { !$0.has("DRAFT") } }
    /// Letzte empfangene Mail, sonst die letzte überhaupt.
    private nonisolated static func latest(_ t: GmailThread) -> Message? {
        let all = real(t)
        return all.last { !$0.has("SENT") } ?? all.last
    }

    func load() async throws -> [MailDigest] {
        let data = try await gmail("threads", query: [
            URLQueryItem(name: "q", value: "in:inbox newer_than:7d -category:promotions -category:social"),
            URLQueryItem(name: "maxResults", value: "15"),
        ])
        let ids = (try JSONDecoder().decode(ThreadList.self, from: data).threads ?? []).map(\.id)
        var loaded: [MailDigest] = [], failure: Error?
        await withTaskGroup(of: Result<MailDigest?, Error>.self) { group in
            for id in ids {
                group.addTask {
                    do { return .success(try await self.digest(id)) } catch { return .failure(error) }
                }
            }
            for await result in group {
                switch result {
                case .success(let d): if let d { loaded.append(d) }
                case .failure(let error): if error as? MailError != .notFound { failure = error }
                }
            }
        }
        // Lieber den alten Stand behalten als eine lückenhafte Liste zeigen.
        if let failure { throw failure }
        return loaded
    }

    private func digest(_ id: String) async throws -> MailDigest? {
        var query = [URLQueryItem(name: "format", value: "metadata")]
        query += MailHeaders.wanted.map { URLQueryItem(name: "metadataHeaders", value: $0) }
        let data = try await gmail("threads/" + id, query: query)
        let all = try JSONDecoder().decode(GmailThread.self, from: data)
        guard let mail = Self.latest(all), let payload = mail.payload else { return nil }
        let h = MailHeaders(payload)
        let date = Date(timeIntervalSince1970: (Double(mail.internalDate ?? "") ?? 0) / 1000)
        let thread = MailThread(id: account + "|" + id, subject: h.subject.isEmpty ? "Ohne Betreff" : h.subject, fromName: h.fromName, fromAddress: h.fromAddress,
                                snippet: MailText.decodeEntities(mail.snippet ?? ""), date: date, unread: Self.real(all).contains { $0.has("UNREAD") })
        return MailDigest(thread: thread, remote: id, headers: h, preview: nil, answered: Self.real(all).last?.has("SENT") ?? false)
    }

    func full(_ d: MailDigest) async throws -> MailFull {
        let data = try await gmail("threads/" + d.remote, query: [URLQueryItem(name: "format", value: "full")])
        // Große HTML-Mails nicht auf dem Hauptthread zerlegen.
        return try await Task.detached(priority: .userInitiated) {
            let all = try JSONDecoder().decode(GmailThread.self, from: data)
            guard let mail = Self.latest(all), let payload = mail.payload else { throw MailError.notFound }
            let text = MailText.plainText(from: payload)
            return MailFull(headers: MailHeaders(payload), text: text.isEmpty ? MailText.decodeEntities(mail.snippet ?? "") : text)
        }.value
    }

    // MARK: Ordnen

    private struct Labels: Encodable { var addLabelIds: [String] = []; var removeLabelIds: [String] = [] }
    private struct Label: Codable { var id: String?; var name: String; var type: String? }

    private func modify(_ d: MailDigest, _ change: Labels) async throws {
        _ = try await gmail("threads/" + d.remote + "/modify", post: JSONEncoder().encode(change))
    }
    func markRead(_ d: MailDigest) async throws { try await modify(d, Labels(removeLabelIds: ["UNREAD"])) }
    /// Papierkorb, Gmail leert ihn selbst nach 30 Tagen.
    func trash(_ d: MailDigest) async throws { _ = try await gmail("threads/" + d.remote + "/trash", post: Data()) }

    func folders() async throws -> [MailFolder] {
        struct List: Decodable { var labels: [Label]? }
        let list = try JSONDecoder().decode(List.self, from: try await gmail("labels")).labels ?? []
        return list.compactMap { l in l.type == "user" ? l.id.map { MailFolder(account: account, key: $0, name: l.name) } : nil }
    }
    func createFolder(_ name: String) async throws -> MailFolder {
        do {
            let label = try JSONDecoder().decode(Label.self, from: try await gmail("labels", post: JSONEncoder().encode(Label(name: name))))
            guard let id = label.id else { throw MailError.server(0) }
            return MailFolder(account: account, key: id, name: label.name)
        } catch MailError.server(let code) where code == 400 || code == 409 { throw MailError.folderName }
    }
    func move(_ list: [MailDigest], to folder: MailFolder) async throws {
        for d in list { try await modify(d, Labels(addLabelIds: [folder.key], removeLabelIds: ["INBOX"])) }
    }

    // MARK: Schreiben

    private struct Raw: Encodable { var raw: String; var threadId: String? }
    private func raw(_ d: MailDraft) throws -> Raw {
        let data: Data
        do { data = try MailText.compose(to: d.to, subject: d.subject, text: d.text, inReplyTo: d.inReplyTo, references: d.references) }
        catch { throw MailError.noRecipient }
        return Raw(raw: MailText.base64url(data), threadId: d.thread.isEmpty ? nil : d.thread)
    }
    func save(_ draft: MailDraft) async throws {
        _ = try await gmail("drafts", post: JSONEncoder().encode(["message": try raw(draft)]))
    }
    func deliver(_ draft: MailDraft) async throws {
        _ = try await gmail("messages/send", post: JSONEncoder().encode(try raw(draft)), sending: true)
    }
}

/// Das Anmeldefenster von iOS, wie bei großen Apps.
@MainActor private final class GoogleWindow {
    private var authSession: ASWebAuthenticationSession?
    private var anchor: AuthAnchor?

    fileprivate func authorize(_ url: URL, scheme: String) async throws -> URL {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = (scenes.filter { $0.activationState == .foregroundActive } + scenes).flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { throw MailError.noWindow }
        authSession?.cancel()
        let anchor = AuthAnchor(window: window)
        self.anchor = anchor
        defer { authSession = nil; self.anchor = nil }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            // start() kann scheitern und zusätzlich den Handler aufrufen, daher nur einmal antworten.
            let once = MailOnce(continuation)
            let session = ASWebAuthenticationSession(url: url, callback: .customScheme(scheme)) { @Sendable callback, error in
                if let callback { once.finish(.success(callback)); return }
                let code = (error as? ASWebAuthenticationSessionError)?.code
                once.finish(.failure(code == .canceledLogin ? MailError.cancelled : MailError.noWindow))
            }
            session.presentationContextProvider = anchor
            authSession = session
            if !session.start() { once.finish(.failure(MailError.noWindow)) }
        }
    }
}

@MainActor private final class AuthAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let window: UIWindow
    init(window: UIWindow) { self.window = window }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }
}
