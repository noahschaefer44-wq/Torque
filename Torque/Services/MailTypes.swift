import Foundation
import TorqueCore

enum MailKind: String, Codable, Sendable { case gmail, icloud, imapGmail }

struct MailAccount: Identifiable, Codable, Hashable, Sendable {
    var id: String; var kind: MailKind; var address: String
    var login = ""               // Name am IMAP-Server, bei iCloud meist ohne @icloud.com
}
struct MailFolder: Identifiable, Hashable, Sendable {
    var id: String { account + "|" + key }
    var account: String; var key: String; var name: String     // key: Label-ID oder roher Ordnername
}
/// Fertige Mail zum Ansehen. `account` ist die ID des Postfachs, aus dem sie geht.
struct MailDraft: Hashable, Sendable {
    var account: String; var to: String; var subject: String; var text: String
    var inReplyTo = ""; var references = ""; var thread = ""    // thread nur bei Gmail
}
/// Jemand wartet auf Antwort. `question` ist ein Zitat aus der Mail.
struct MailItem: Identifiable, Hashable, Sendable {
    var id: String { thread.id }
    var thread: MailThread; var question: String
}
enum MailUnsubscribeResult: Hashable, Sendable {
    case done
    case confirm(MailDraft)      // zeigen und erst nach Tippen auf „Senden“ schicken
    case open(URL)               // Abmeldeseite, im Browser öffnen
}

/// Beleg für ein Tippen auf „Senden“. NUR in der Aktion dieses Knopfs erzeugen (Torque/Screens), nie aus KI-Text,
/// Router, Werkzeugen, Timern oder Aufgaben. Ein Test in TorqueCore bricht, wenn der Name woanders auftaucht.
/// Gilt einmal, eine Minute und nur für genau die gezeigte Mail.
@MainActor final class SendTap {
    private let draft: MailDraft
    private let made = Date()
    private var used = false
    init(_ shown: MailDraft) { draft = shown }
    func use(for d: MailDraft) -> Bool {
        guard !used, d == draft, Date().timeIntervalSince(made) < 60 else { return false }
        used = true
        return true
    }
}

enum MailError: LocalizedError, Equatable {
    case clientID, cancelled, noWindow, denied, state, scopes, renew, notSignedIn, expired, apiDisabled, forbidden, rateLimit, notFound, offline, noRecipient
    case address, password, tls, timeout, refused, noFolder, folderName, noUnsubscribe, notConfirmed, unsure
    case server(Int)
    var errorDescription: String? {
        switch self {
        case .clientID: "Die Client-ID passt nicht. Sie endet auf .apps.googleusercontent.com und gehört zu einem Client vom Typ iOS."
        case .cancelled: "Anmeldung abgebrochen."
        case .noWindow: "Das Anmeldefenster konnte nicht geöffnet werden."
        case .denied: "Google hat den Zugriff nicht erlaubt. Prüfe, ob dein Konto für das Projekt zugelassen ist."
        case .state: "Die Antwort von Google passte nicht zur Anfrage. Bitte noch einmal anmelden."
        case .scopes: "Bitte setze bei der Anmeldung das Häkchen für Gmail. Ohne diese Erlaubnis kann Torque nicht sortieren und nicht antworten."
        case .renew: "Torque kann Gmail jetzt auch sortieren und auf dein Tippen senden. Dafür braucht Google einmal deine neue Zustimmung. Melde dich bitte neu an."
        case .notSignedIn: "Es ist kein Postfach verbunden."
        case .expired: "Die Gmail-Anmeldung ist abgelaufen. Bitte melde dich neu an. Im Google-Status „Testing“ passiert das alle 7 Tage."
        case .apiDisabled: "Die Gmail API ist in deinem Google-Projekt noch nicht aktiviert."
        case .forbidden: "Google erlaubt diesen Zugriff nicht."
        case .rateLimit: "Der Mailserver nimmt gerade keine weiteren Anfragen an. Versuche es gleich noch einmal."
        case .notFound: "Diese Mail gibt es hier nicht mehr."
        case .offline: "Keine Verbindung zum Mailserver. Prüfe dein Internet."
        case .noRecipient: "Diese Mail hat keine gültige Empfängeradresse."
        case .address: "Bitte gib eine gültige Mailadresse ein."
        case .password: "Der Server nimmt Adresse oder Passwort nicht an. Du brauchst ein app-spezifisches Passwort, nicht dein normales."
        case .tls: "Es kam keine sichere Verbindung zustande. Torque hat nichts übertragen."
        case .timeout: "Der Mailserver antwortet nicht. Versuche es später noch einmal."
        case .refused: "Der Mailserver hat das abgelehnt."
        case .noFolder: "Der passende Ordner fehlt in diesem Postfach."
        case .folderName: "Dieser Ordnername geht nicht. Nimm einen anderen."
        case .noUnsubscribe: "In dieser Mail steht kein sicherer Weg zum Abbestellen."
        case .notConfirmed: "Nicht gesendet. Tippe bei der angezeigten Mail auf Senden."
        case .unsure: "Die Verbindung brach beim Senden ab. Sieh unter Gesendet nach, bevor du es noch einmal versuchst."
        case .server(let code): "Der Server hat mit einem Fehler geantwortet (\(code))."
        }
    }
}

/// Eine Unterhaltung mit dem, was zum Bearbeiten nötig ist.
struct MailDigest: Sendable {
    var thread: MailThread; var remote: String
    var uids: [UInt32] = []; var validity = ""                 // nur IMAP
    var headers: MailHeaders; var preview: String?; var answered: Bool
}
struct MailFull: Sendable { var headers: MailHeaders; var text: String }

/// Ein Postfach. Endgültiges Löschen gibt es absichtlich nicht.
protocol MailBackend: Sendable {
    func load() async throws -> [MailDigest]
    func full(_ d: MailDigest) async throws -> MailFull
    func markRead(_ d: MailDigest) async throws
    func trash(_ d: MailDigest) async throws
    func folders() async throws -> [MailFolder]
    func createFolder(_ name: String) async throws -> MailFolder
    func move(_ list: [MailDigest], to folder: MailFolder) async throws
    func save(_ draft: MailDraft) async throws
    /// Nur `Mail.send` ruft das auf, nach Prüfung des `SendTap`.
    func deliver(_ draft: MailDraft) async throws
}

/// Antwortet genau einmal, auch wenn mehrere Rückrufe kommen.
final class MailOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    init(_ c: CheckedContinuation<T, Error>) { continuation = c }
    @discardableResult func finish(_ result: Result<T, Error>) -> Bool {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(with: result)
        return c != nil
    }
}
