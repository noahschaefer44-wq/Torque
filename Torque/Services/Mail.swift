import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security
import TorqueCore
import UIKit

enum MailError: LocalizedError, Equatable {
    case clientID, cancelled, noWindow, denied, state, scopes, notSignedIn, expired, apiDisabled, forbidden, rateLimit, notFound, offline, noRecipient
    case server(Int)
    var errorDescription: String? {
        switch self {
        case .clientID: "Die Client-ID passt nicht. Sie endet auf .apps.googleusercontent.com und gehört zu einem Client vom Typ iOS."
        case .cancelled: "Anmeldung abgebrochen."
        case .noWindow: "Das Anmeldefenster konnte nicht geöffnet werden."
        case .denied: "Google hat den Zugriff nicht erlaubt. Prüfe, ob dein Konto für das Projekt zugelassen ist."
        case .state: "Die Antwort von Google passte nicht zur Anfrage. Bitte noch einmal anmelden."
        case .scopes: "Bitte setze bei der Anmeldung beide Häkchen: Mails lesen und Entwürfe verwalten."
        case .notSignedIn: "Du bist nicht bei Gmail angemeldet."
        case .expired: "Die Gmail-Anmeldung ist abgelaufen. Bitte melde dich neu an. Im Google-Status „Testing“ passiert das alle 7 Tage."
        case .apiDisabled: "Die Gmail API ist in deinem Google-Projekt noch nicht aktiviert."
        case .forbidden: "Google erlaubt diesen Zugriff nicht."
        case .rateLimit: "Zu viele Anfragen an Gmail. Versuche es gleich noch einmal."
        case .notFound: "Diese Mail gibt es nicht mehr."
        case .offline: "Keine Verbindung zu Google. Prüfe dein Internet."
        case .noRecipient: "Diese Mail hat keine gültige Antwortadresse."
        case .server(let code): "Google hat mit einem Fehler geantwortet (\(code))."
        }
    }
}

/// Gmail lesen und Antworten als Entwurf ablegen. Senden ist absichtlich nicht vorhanden.
@Observable @MainActor final class Mail: MailProtocol {
    private(set) var threads: [MailThread] = []
    private(set) var signedIn = false
    var clientID: String { didSet { UserDefaults.standard.set(clientID, forKey: Self.clientKey) } }

    private struct Tokens: Codable { var client: String; var access: String; var refresh: String; var expiry: Date }

    @ObservationIgnored private var tokens: Tokens?
    @ObservationIgnored private var refreshing: Task<String, Error>?
    @ObservationIgnored private var authSession: ASWebAuthenticationSession?
    @ObservationIgnored private var anchor: AuthAnchor?
    @ObservationIgnored private let web: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    private static let clientKey = "mail.clientID"
    private static let tokenKey = "gmail.tokens"
    private static let suffix = ".apps.googleusercontent.com"
    private static let readScope = "https://www.googleapis.com/auth/gmail.readonly"
    private static let draftScope = "https://www.googleapis.com/auth/gmail.compose"

    init() {
        clientID = UserDefaults.standard.string(forKey: Self.clientKey) ?? ""
        if let data = Keychain.get(Self.tokenKey), let saved = try? JSONDecoder().decode(Tokens.self, from: data) {
            tokens = saved
            signedIn = true
        }
    }

    // MARK: Anmeldung

    func signIn() async throws {
        guard NetGate.shared.allowed else { throw MailError.offline }
        let client = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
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
            URLQueryItem(name: "scope", value: Self.readScope + " " + Self.draftScope),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        let callback = try await authorize(url.url!, scheme: scheme)
        let answer = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { answer.first { $0.name == name }?.value }
        guard value("state") == state else { throw MailError.state }
        if value("error") != nil { throw MailError.denied }
        guard let code = value("code"), !code.isEmpty else { throw MailError.state }

        let grant = try await token(["grant_type": "authorization_code", "client_id": client, "code": code,
                                     "code_verifier": verifier, "redirect_uri": redirect])
        guard let refresh = grant.refresh_token else { throw MailError.server(0) }
        // Google lässt einzelne Häkchen abwählen.
        let granted = Set((grant.scope ?? "").split(separator: " ").map(String.init))
        guard granted.isSuperset(of: [Self.readScope, Self.draftScope]) else {
            revoke(refresh)
            throw MailError.scopes
        }
        refreshing?.cancel()
        refreshing = nil
        try store(Tokens(client: client, access: grant.access_token, refresh: refresh, expiry: .now.addingTimeInterval(grant.expires_in)))
        threads = []
        signedIn = true
    }

    func signOut() {
        if let refresh = tokens?.refresh { revoke(refresh) }
        forget()
    }

    private func forget() {
        refreshing?.cancel()
        refreshing = nil
        tokens = nil
        Keychain.delete(Self.tokenKey)
        threads = []
        signedIn = false
    }

    private func store(_ t: Tokens) throws {
        try Keychain.set(JSONEncoder().encode(t), for: Self.tokenKey)
        tokens = t
    }

    private func authorize(_ url: URL, scheme: String) async throws -> URL {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = (scenes.filter { $0.activationState == .foregroundActive } + scenes).flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { throw MailError.noWindow }
        authSession?.cancel()
        let anchor = AuthAnchor(window: window)
        self.anchor = anchor
        defer { authSession = nil; self.anchor = nil }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            // start() kann scheitern und zusätzlich den Handler aufrufen, daher nur einmal antworten.
            let once = Once(continuation)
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

    private static func random() throws -> String {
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

    private func token(_ fields: [String: String]) async throws -> Grant {
        let (data, status) = try await load(Self.form("https://oauth2.googleapis.com/token", fields))
        if status == 200 { return try JSONDecoder().decode(Grant.self, from: data) }
        switch (try? JSONDecoder().decode(GrantError.self, from: data))?.error {
        case "invalid_grant": throw MailError.expired
        case "invalid_client", "unauthorized_client": throw MailError.clientID
        default: throw status == 429 ? MailError.rateLimit : MailError.server(status)
        }
    }

    private func revoke(_ token: String) {
        guard NetGate.shared.allowed else { return }
        let request = Self.form("https://oauth2.googleapis.com/revoke", ["token": token])
        let web = web
        Task { _ = try? await web.data(for: request) }
    }

    /// Gültiges Zugriffstoken. `rejected` ist eins, das Google gerade abgelehnt hat.
    private func accessToken(rejected: String? = nil) async throws -> String {
        guard let current = tokens else { throw MailError.notSignedIn }
        if current.access != rejected, current.expiry > .now.addingTimeInterval(60) { return current.access }
        // Parallele Anfragen teilen sich eine Erneuerung.
        if let refreshing { return try await refreshing.value }
        let task = Task { () throws -> String in
            do {
                let grant = try await self.token(["grant_type": "refresh_token", "client_id": current.client, "refresh_token": current.refresh])
                // Inzwischen abgemeldet oder neu angemeldet: Ergebnis verwerfen.
                guard self.tokens?.refresh == current.refresh else { throw MailError.notSignedIn }
                try self.store(Tokens(client: current.client, access: grant.access_token, refresh: grant.refresh_token ?? current.refresh,
                                      expiry: .now.addingTimeInterval(grant.expires_in)))
                self.refreshing = nil
                return grant.access_token
            } catch {
                if self.tokens?.refresh == current.refresh {
                    self.refreshing = nil
                    if error as? MailError == .expired { self.forget() }
                }
                throw error
            }
        }
        refreshing = task
        return try await task.value
    }

    // MARK: Gmail

    private func load(_ request: URLRequest) async throws -> (Data, Int) {
        guard NetGate.shared.allowed else { throw MailError.offline }
        do {
            let (data, response) = try await web.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError {
            throw error.code == .cancelled ? CancellationError() : MailError.offline
        }
    }

    private func gmail(_ path: String, query: [URLQueryItem] = [], post: Data? = nil) async throws -> Data {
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
        var (data, status) = try await load(request)
        if status == 401 {
            access = try await accessToken(rejected: access)
            request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
            (data, status) = try await load(request)
        }
        switch status {
        case 200..<300: return data
        case 401: throw MailError.expired
        case 403:
            let reason = String(decoding: data, as: UTF8.self)
            if reason.contains("accessNotConfigured") || reason.contains("SERVICE_DISABLED") { throw MailError.apiDisabled }
            if reason.contains("ateLimitExceeded") { throw MailError.rateLimit }
            throw MailError.forbidden
        case 404: throw MailError.notFound
        case 429: throw MailError.rateLimit
        default: throw MailError.server(status)
        }
    }

    private struct ThreadList: Decodable { struct Ref: Decodable { var id: String }; var threads: [Ref]? }
    private struct GmailThread: Decodable, Sendable { var id: String; var messages: [Message]? }
    private struct Message: Decodable, Sendable {
        var labelIds: [String]?; var snippet: String?; var internalDate: String?; var payload: MailPart?
        func has(_ label: String) -> Bool { labelIds?.contains(label) ?? false }
    }

    /// Letzte empfangene Mail, sonst die letzte überhaupt. Entwürfe zählen nicht.
    private nonisolated static func latest(_ t: GmailThread) -> Message? {
        let real = (t.messages ?? []).filter { !$0.has("DRAFT") }
        return real.last { !$0.has("SENT") } ?? real.last
    }

    func refresh() async throws {
        let owner = tokens?.refresh
        let data = try await gmail("threads", query: [
            URLQueryItem(name: "q", value: "in:inbox newer_than:7d -category:promotions -category:social"),
            URLQueryItem(name: "maxResults", value: "15"),
        ])
        let ids = (try JSONDecoder().decode(ThreadList.self, from: data).threads ?? []).map(\.id)
        var loaded: [MailThread] = [], failure: Error?
        await withTaskGroup(of: Result<MailThread?, Error>.self) { group in
            for id in ids {
                group.addTask {
                    do { return .success(try await self.summary(id)) } catch { return .failure(error) }
                }
            }
            for await result in group {
                switch result {
                case .success(let thread): if let thread { loaded.append(thread) }
                case .failure(let error): if error as? MailError != .notFound { failure = error }
                }
            }
        }
        try Task.checkCancellation()
        // Lieber den alten Stand behalten als eine lückenhafte Liste zeigen.
        if let failure { throw failure }
        guard signedIn, tokens?.refresh == owner else { return }
        threads = loaded.sorted { $0.date > $1.date }
    }

    private func summary(_ id: String) async throws -> MailThread? {
        let data = try await gmail("threads/" + id, query: [URLQueryItem(name: "format", value: "metadata")]
            + ["Subject", "From"].map { URLQueryItem(name: "metadataHeaders", value: $0) })
        let thread = try JSONDecoder().decode(GmailThread.self, from: data)
        guard let mail = Self.latest(thread) else { return nil }
        let from = mail.payload?.header("From") ?? ""
        let sender = MailText.addresses(from).first
        let address = sender?.address ?? ""
        let subject = MailText.decodeHeader(mail.payload?.header("Subject") ?? "")
        return MailThread(id: id, subject: subject.isEmpty ? "Ohne Betreff" : subject,
                          fromName: sender.map { $0.name.isEmpty ? $0.address : $0.name } ?? MailText.decodeHeader(from),
                          fromAddress: address, snippet: MailText.decodeEntities(mail.snippet ?? ""),
                          date: Date(timeIntervalSince1970: (Double(mail.internalDate ?? "") ?? 0) / 1000),
                          unread: thread.messages?.contains { $0.has("UNREAD") } ?? false)
    }

    func body(of thread: MailThread) async throws -> MailBody {
        let data = try await gmail("threads/" + thread.id, query: [URLQueryItem(name: "format", value: "full")])
        let id = thread.id
        // Große HTML-Mails nicht auf dem Hauptthread zerlegen.
        return try await Task.detached(priority: .userInitiated) {
            let full = try JSONDecoder().decode(GmailThread.self, from: data)
            guard let mail = Self.latest(full), let payload = mail.payload else { throw MailError.notFound }
            let text = MailText.plainText(from: payload)
            let replyTo = [payload.header("Reply-To"), payload.header("From")].compactMap { $0 }
                .first { !MailText.addresses($0).isEmpty } ?? ""
            return MailBody(threadID: id, messageIDHeader: payload.header("Message-ID") ?? "", references: payload.header("References") ?? "",
                            replyTo: replyTo, subject: MailText.decodeHeader(payload.header("Subject") ?? ""),
                            text: text.isEmpty ? MailText.decodeEntities(mail.snippet ?? "") : text)
        }.value
    }

    func createDraft(replyingTo body: MailBody, text: String) async throws {
        let raw: Data
        do {
            raw = try MailText.reply(to: body.replyTo, subject: body.subject, text: text,
                                     inReplyTo: body.messageIDHeader, references: body.references)
        } catch { throw MailError.noRecipient }
        struct Draft: Encodable { struct Message: Encodable { var raw: String; var threadId: String }; var message: Message }
        _ = try await gmail("drafts", post: JSONEncoder().encode(Draft(message: .init(raw: MailText.base64url(raw), threadId: body.threadID))))
    }
}

@MainActor private final class AuthAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let window: UIWindow
    init(window: UIWindow) { self.window = window }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }
}

private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    init(_ c: CheckedContinuation<URL, Error>) { continuation = c }
    func finish(_ result: Result<URL, Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(with: result)
    }
}
