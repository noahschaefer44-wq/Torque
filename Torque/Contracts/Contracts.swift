import Foundation
import TorqueCore

/// Zustand des Kerns. Steuert Partikelform, Farbe und Ton.
enum CoreState: Int, Sendable { case idle = 0, listening = 1, thinking = 2, speaking = 3, alert = 4 }

// MARK: Intelligence (Torque/Intelligence)

/// Einheitliche Schnittstelle auf die lokale KI. Implementierung: `Brain`.
@MainActor protocol BrainProtocol: AnyObject {
    var status: BrainStatus { get }
    var activeModelName: String { get }
    /// Streamt die GESAMTE bisherige Antwort (nicht das Delta). Denktext ist entfernt.
    func stream(system: String, messages: [ChatTurn], maxTokens: Int) -> AsyncThrowingStream<String, Error>
    /// Einmalige Antwort, niedrige Temperatur, für JSON-Aufgaben.
    func complete(system: String, prompt: String, maxTokens: Int) async throws -> String
    func cancel()
    // Modellverwaltung
    var catalog: [ModelOption] { get }
    var selectedModelID: String? { get }
    func download(_ option: ModelOption) async
    func cancelDownload()
    func deleteModel(id: String) throws
    func isDownloaded(_ id: String) -> Bool
}

enum BrainStatus: Equatable, Sendable {
    case missing                       // weder Apple-KI noch Modell nutzbar
    case downloading(progress: Double, detail: String)
    case loading                       // Gewichte werden in den Speicher geladen
    case ready
    case failed(String)
}

struct ChatTurn: Identifiable, Hashable, Codable, Sendable {
    enum Role: String, Codable, Sendable { case user, assistant }
    var id = UUID(); var role: Role; var text: String; var date = Date()
}

struct ModelOption: Identifiable, Hashable, Codable, Sendable {
    var id: String            // Hugging-Face-Repo, z. B. "mlx-community/Qwen3.5-4B-MLX-4bit"
    var name: String; var detail: String; var sizeGB: Double
}

/// Zuhören. Implementierung: `Listener`.
@MainActor protocol ListenerProtocol: AnyObject {
    var level: Float { get }           // 0…1, geglättet, für die Partikel
    var transcript: String { get }     // laufender Text
    var isRunning: Bool { get }
    /// `autoStop`: endet nach ca. 1,4 s Stille (Befehl). Sonst läuft es bis `stop()` (Tagebuch).
    func start(autoStop: Bool, onFinish: @escaping (String) -> Void) async throws
    func stop()                        // liefert onFinish mit dem Endtext
    func cancel()                      // ohne onFinish
}

/// Sprechen. Implementierung: `Speaker`.
@MainActor protocol SpeakerProtocol: AnyObject {
    var level: Float { get }
    var isSpeaking: Bool { get }
    func speak(_ text: String)
    /// Satzweise mitsprechen, während die Antwort noch läuft. `full` = gesamte bisherige Antwort.
    func feed(_ full: String, finished: Bool)
    func stop()
}

// MARK: Services (Torque/Services)

struct DayEvent: Identifiable, Hashable, Sendable {
    var id: String; var title: String; var start: Date; var end: Date
    var isAllDay: Bool; var location: String; var calendar: String; var colorHex: UInt32
}
struct DayReminder: Identifiable, Hashable, Sendable {
    var id: String; var title: String; var due: Date?; var hasTime: Bool; var done: Bool
}

@MainActor protocol AgendaProtocol: AnyObject {
    var events: [DayEvent] { get }        // geladener Bereich: heute 0 Uhr bis +14 Tage, sortiert
    var reminders: [DayReminder] { get }  // offene + heute erledigte
    var access: Bool { get }
    func requestAccess() async -> Bool
    func refresh() async
    func events(on day: Date) -> [DayEvent]
    /// Schreibt den bestätigten Plan. Gibt Anzahl angelegter Einträge zurück.
    func commit(_ plan: [PlacedItem]) async throws -> Int
    func toggle(_ reminder: DayReminder) async throws
}

struct MailThread: Identifiable, Hashable, Sendable {
    var id: String; var subject: String; var fromName: String; var fromAddress: String
    var snippet: String; var date: Date; var unread: Bool
}
struct MailBody: Sendable {
    var threadID: String; var messageIDHeader: String; var references: String
    var replyTo: String; var subject: String; var text: String   // letzte Mail als Klartext
}

@MainActor protocol MailProtocol: AnyObject {
    var threads: [MailThread] { get }
    var signedIn: Bool { get }
    var clientID: String { get set }      // Google-iOS-Client-ID, vom Nutzer eingetragen
    func signIn() async throws
    func signOut()
    func refresh() async throws
    func body(of thread: MailThread) async throws -> MailBody
    /// Legt NUR einen Entwurf an. Es gibt bewusst keine Sende-Funktion.
    func createDraft(replyingTo body: MailBody, text: String) async throws
}

struct JournalEntry: Identifiable, Hashable, Codable, Sendable {
    var id = UUID(); var date = Date()
    var raw: String                       // gesprochener Text, unverändert
    var title: String; var text: String   // von der KI geglättet
    var mood: Int                         // 1…5, 0 = unbekannt
}
@MainActor protocol JournalProtocol: AnyObject {
    var entries: [JournalEntry] { get }   // neueste zuerst
    func save(_ entry: JournalEntry) throws
    func delete(_ entry: JournalEntry) throws
}

struct Vitals: Sendable, Equatable {
    var battery: Double = 0; var charging = false; var lowPower = false
    var storageFree: Double = 0           // GB
    var storageUsedFraction: Double = 0
    var memoryUsed: Double = 0            // MB dieser App
    var memoryFraction: Double = 0        // Anteil am erlaubten Speicher
    var thermal: Int = 0                  // 0…3
    var network: String = "Offline"       // WLAN, Mobilfunk, Offline
}
struct WeatherNow: Sendable, Equatable {
    var temperature: Double; var high: Double; var low: Double
    var symbol: String                    // SF-Symbol
    var text: String; var rainChance: Int; var place: String
}
@MainActor protocol SystemProtocol: AnyObject {
    var vitals: Vitals { get }
    var weather: WeatherNow? { get }
    func start()
    func refreshWeather() async
}

// MARK: KI-Quellen

/// Woher Antworten kommen. Genau eine Quelle ist aktiv.
enum BrainSource: Hashable, Codable, Sendable {
    case apple                       // Apple Intelligence
    case local(String)               // geladenes MLX-Modell, Repo-ID
    case cloud(CloudKind)            // eigener API-Schlüssel des Nutzers
}
enum CloudKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case gemini, claude, custom      // custom = OpenAI-kompatibel (OpenAI, OpenRouter, eigener Server)
    var id: String { rawValue }
}
/// Zusätzliche Verwaltung in `Brain`.
@MainActor protocol BrainSourcesProtocol: AnyObject {
    var source: BrainSource { get }
    func use(_ source: BrainSource)
    /// Schlüssel liegt im Schlüsselbund. Prüft ihn, indem die Modellliste geladen wird, und gibt sie zurück.
    func connect(_ kind: CloudKind, key: String, baseURL: String?) async throws -> [String]
    func disconnect(_ kind: CloudKind)
    func isConnected(_ kind: CloudKind) -> Bool
    func cloudModels(_ kind: CloudKind) -> [String]      // zuletzt geladene Liste
    func cloudModel(_ kind: CloudKind) -> String?        // gewähltes Modell
    func setCloudModel(_ kind: CloudKind, _ id: String)
    /// Dürfen Termine, Mails, Tagebuch und Gedächtnis an die Cloud-KI? Standard: nein.
    var shareWithCloud: Bool { get set }
    /// true, wenn persönliche Daten in den Prompt dürfen (Quelle ist auf dem Gerät oder Nutzer hat es erlaubt).
    var mayUsePersonalData: Bool { get }
    /// Wie stream/complete, aber für persönliche Inhalte: Ist die Cloud aktiv und nicht freigegeben,
    /// antwortet ein lokales Modell oder Apple. Gibt es keins, kommt ein verständlicher Fehler.
    func streamPersonal(system: String, messages: [ChatTurn], maxTokens: Int) -> AsyncThrowingStream<String, Error>
    func completePersonal(system: String, prompt: String, maxTokens: Int) async throws -> String
}

// MARK: Gedächtnis (Logik in TorqueCore, Speicherung in Services)

@MainActor protocol MemoryProtocol: AnyObject {
    var graph: MemoryGraph { get }
    var revision: Int { get }                         // steigt bei jeder Änderung
    func upsert(_ node: MemoryNode)
    func link(_ a: UUID, _ b: UUID)
    func unlink(_ a: UUID, _ b: UUID)
    func delete(_ id: UUID)
    func merge(_ facts: [MemoryDraft], source: String) -> [UUID]   // neue und berührte Knoten
    func eraseAll()
}

// MARK: Konto (Services)

struct AccountUser: Codable, Equatable, Sendable { var id: String; var email: String; var name: String }
@MainActor protocol AccountProtocol: AnyObject {
    var isConfigured: Bool { get }                    // Server hinterlegt? Sonst gibt es nur „Ohne Konto“
    var user: AccountUser? { get }
    /// Liefert false, wenn erst der Code aus der Bestätigungsmail nötig ist (`confirm`).
    func signUp(name: String, email: String, password: String) async throws -> Bool
    func signIn(email: String, password: String) async throws
    /// Bestätigt die Registrierung mit dem Code aus der Mail und meldet an.
    func confirm(email: String, code: String) async throws
    /// Schickt einen Code zum Zurücksetzen. Verrät nicht, ob es die Adresse gibt.
    func sendReset(email: String) async throws
    /// Setzt mit diesem Code ein neues Passwort und meldet an.
    func setNewPassword(email: String, code: String, password: String) async throws
    func signOut() async
    func deleteAccount() async throws
}

// MARK: Offline

/// Einziger Ort, der über das Netz entscheidet. Implementierung: `NetGate` in Intelligence.
/// Jeder Netzzugriff der App fragt vorher `NetGate.shared.allowed`.
@MainActor protocol NetGateProtocol: AnyObject {
    var offlineMode: Bool { get set }     // vom Nutzer eingeschaltet, gespeichert
    var hasNetwork: Bool { get }          // NWPathMonitor
    var allowed: Bool { get }             // hasNetwork && !offlineMode
}

// MARK: Store

enum ExtensionKind: String, Codable, CaseIterable, Sendable { case skill, tool, plugin }
/// Eintrag im Store. Skills sind Anweisungen, Werkzeuge rufen Dienste auf, Plugins sind MCP-Server.
struct ExtensionItem: Identifiable, Codable, Hashable, Sendable {
    var id: String; var kind: ExtensionKind; var name: String; var summary: String
    var symbol: String                    // SF-Symbol
    var needsKey: Bool; var keyURL: String?
    var worksOffline: Bool
    var note: String                      // Kosten, Datenschutz: ein ehrlicher Satz
    var instructions: String?             // nur Skills
    var url: String?                      // nur Plugins und importierte Skills
}
@MainActor protocol ExtensionsProtocol: AnyObject {
    var catalog: [ExtensionItem] { get }                  // mitgeliefert + selbst hinzugefügt
    func isInstalled(_ id: String) -> Bool
    var activeSkill: ExtensionItem? { get set }           // höchstens einer, gilt für das Gespräch
    func install(_ item: ExtensionItem, key: String?) async throws   // prüft Schlüssel bzw. Server
    func remove(_ item: ExtensionItem)
    /// SKILL.md per https-Adresse (auch GitHub-Seitenlink) laden und zur Ansicht zurückgeben, noch nicht installieren.
    func previewSkill(from address: String) async throws -> ExtensionItem
    func previewPlugin(address: String, token: String?) async throws -> (item: ExtensionItem, tools: [String])
    /// Beantwortet mit Werkzeugen, wenn welche installiert und sinnvoll sind.
    /// `confirm` fragt den Nutzer vor jedem Plugin-Aufruf. `onStep` meldet z. B. „Brave: Wetter Alpen“.
    func answer(question: String, system: String, messages: [ChatTurn], maxTokens: Int,
                confirm: @escaping @MainActor (String) async -> Bool,
                onStep: @escaping @MainActor (String) -> Void) -> AsyncThrowingStream<String, Error>
    /// Quellen der letzten Antwort
    var lastSources: [(title: String, url: String)] { get }
}
