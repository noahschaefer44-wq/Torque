import CryptoKit
import Foundation
import Observation
import TorqueCore
import UIKit

enum BackupError: LocalizedError {
    case noFolder, folder, noKey, code, locked, empty, storage, newer
    var errorDescription: String? {
        switch self {
        case .noFolder: "Wähle zuerst einen Ordner für die Sicherung."
        case .folder: "Der Ordner für die Sicherung ist nicht mehr erreichbar. Wähle ihn noch einmal."
        case .noKey: "Auf diesem iPhone fehlt der Schlüssel für die Sicherung. Wähle den Ordner noch einmal, dann entsteht ein neuer Code."
        case .code: "Der Code stimmt nicht. Prüfe jede Gruppe."
        case .locked: "Entsperre das iPhone und versuche es noch einmal."
        case .empty: "Es gibt noch nichts zu sichern."
        case .storage: "Es konnte nicht alles wiederhergestellt werden. Prüfe den freien Speicher und versuche es noch einmal."
        case .newer: "Diese Sicherung stammt aus einer neueren Fassung von Torque. Aktualisiere die App."
        }
    }
}

/// Inhalt einer geöffneten Sicherung. Gezählt wird, was auf diesem Gerät fehlt oder älter ist.
struct RestorePreview: Identifiable, Sendable {
    let id = UUID()
    var created: Date
    var chats = 0, entries = 0, nodes = 0, habits = 0, documents = 0
    var hasCard = false          // Notrufkarte, wird nur übernommen, wenn hier keine ausgefüllt ist
    var isEmpty: Bool { chats + entries + nodes + habits + documents == 0 && !hasCard }
    fileprivate var content: Backup.Content
    fileprivate var folder: URL
}

/// Einmal täglich eine verschlüsselte Datei in einen Ordner, den der Nutzer aussucht, zum Beispiel in iCloud Drive.
/// Tokens, Passwörter und der Schlüssel selbst sind nie dabei. Ohne den Code kann niemand die Datei öffnen, auch wir nicht.
@Observable @MainActor final class Backup {
    private(set) var folderName: String? = UserDefaults.standard.string(forKey: "backup.folderName")
    private(set) var last: Date? = UserDefaults.standard.object(forKey: "backup.last") as? Date
    private(set) var running = false
    private(set) var problem: String?
    /// Anhänge und Dokumente, die in der letzten Sicherung nicht mehr unter die Grenze passten.
    private(set) var leftOut: Int = UserDefaults.standard.integer(forKey: "backup.leftOut")
    /// Höchstens so viel Platz für Anhänge und Dokumente je Sicherung. Die neuesten kommen zuerst.
    var limitMB: Int = UserDefaults.standard.object(forKey: "backup.limit") as? Int ?? 100 { didSet { UserDefaults.standard.set(limitMB, forKey: "backup.limit") } }
    /// Nach dem Übernehmen von Einstellungen aufgerufen. Die Oberfläche liest sie dann neu aus UserDefaults.
    @ObservationIgnored var onSettings: (() -> Void)?

    /// Code zum Aufschreiben. Ohne ihn ist die Sicherung auf einem anderen iPhone nicht zu öffnen.
    var code: String? { folderName == nil ? nil : Keychain.get(Self.keyName).map(RecoveryCode.text(for:)) }

    @ObservationIgnored private let chats: ChatStore
    @ObservationIgnored private let journal: Journal
    @ObservationIgnored private let memory: Memory
    @ObservationIgnored private let habits: Habits
    @ObservationIgnored private let documents: Documents
    @ObservationIgnored private let kit: OfflineKit

    private static let keyName = "backup.key"
    private static let bookmarkKey = "backup.folder"
    private nonisolated static let keep = 7
    /// Nur diese Einstellungen. Alles andere, vor allem Zugänge, bleibt draußen.
    private static let settingKeys = [
        "nick", "theme", "rig", "persona", "dossier", "learns", "morning", "memory.autolink", "sounds", "island", "speaker.voice", "listener.engine", "brain.automatic",
        "nudge.soon", "nudge.postponed", "nudge.evening", "nudge.streak", "nudge.minutes",
    ]

    init(chats: ChatStore, journal: Journal, memory: Memory, habits: Habits, documents: Documents, kit: OfflineKit) {
        self.chats = chats
        self.journal = journal
        self.memory = memory
        self.habits = habits
        self.documents = documents
        self.kit = kit
        Self.clearLeftovers()
        _ = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                // Dem Start den Vortritt lassen.
                try? await Task.sleep(for: .seconds(6))
                await self?.backupIfDue()
            }
        }
    }

    // MARK: Ordner

    /// Ordner aus dem Dateidialog merken. Danach `code` zeigen, damit er aufgeschrieben wird.
    func choose(folder: URL) throws {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        guard UIApplication.shared.isProtectedDataAvailable else { throw BackupError.locked }
        let bookmark = try folder.bookmarkData()
        if Keychain.get(Self.keyName) == nil {
            try Keychain.set(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }, for: Self.keyName)
        }
        UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
        UserDefaults.standard.set(folder.lastPathComponent, forKey: "backup.folderName")
        folderName = folder.lastPathComponent
        problem = nil
        last = nil
        UserDefaults.standard.removeObject(forKey: "backup.last")
    }

    /// Beendet die Sicherung. Vorhandene Dateien und der Schlüssel bleiben.
    func forgetFolder() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        UserDefaults.standard.removeObject(forKey: "backup.folderName")
        folderName = nil
        problem = nil
    }

    /// Sicherungen im gewählten Ordner, neueste zuerst, auch die anderer Geräte.
    func available() async -> [URL] {
        guard let folder = try? resolve() else { return [] }
        return await Task.detached {
            Self.scoped(folder) { (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
                .filter { $0.pathExtension == "torquebackup" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        }.value
    }

    private func resolve() throws -> URL {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { throw BackupError.noFolder }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else { throw BackupError.folder }
        if stale, let fresh = Self.scoped(url, { try? url.bookmarkData() }) { UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey) }
        return url
    }

    private nonisolated static func scoped<T>(_ url: URL, _ work: () throws -> T) rethrows -> T {
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        return try work()
    }

    // MARK: Sichern

    func backupIfDue() async {
        guard folderName != nil, !running, ready, !nothing else { return }
        if let last, HabitLogic.key(last) == HabitLogic.key(.now) { return }
        do { try await run(automatic: true) } catch { problem = error.localizedDescription }
    }

    func backupNow() async throws {
        guard !running else { return }
        guard ready else { throw BackupError.locked }
        guard !nothing else { throw BackupError.empty }
        try await run(automatic: false)
    }

    private var ready: Bool {
        UIApplication.shared.isProtectedDataAvailable && journal.isLoaded && memory.loaded && chats.isLoaded && habits.isLoaded && documents.isLoaded
    }
    /// Eine frische App soll keine volle Sicherung verdrängen.
    private var nothing: Bool {
        chats.chats.isEmpty && journal.entries.isEmpty && memory.graph.nodes.isEmpty && habits.habits.isEmpty && documents.documents.isEmpty
    }

    private func run(automatic: Bool) async throws {
        guard let key = Keychain.get(Self.keyName) else { throw BackupError.noKey }
        let folder = try resolve()
        running = true
        defer { running = false }
        let tag = Self.tag(key), name = BackupFiles.name(day: HabitLogic.key(.now), tag: tag), first = last == nil
        let content = collect(), sources = sources(content), limit = limitMB * 1_000_000
        let left = try await Task.detached(priority: .utility) { () throws -> Int? in
            try Self.scoped(folder) { () throws -> Int? in
                // Nach einer Neuinstallation die Datei von heute nicht ungefragt ersetzen.
                if automatic, first, FileManager.default.fileExists(atPath: folder.appending(path: name).path) { return nil }
                let temporary = FileManager.default.temporaryDirectory.appending(path: Self.prefix + UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: temporary) }
                let left = try Self.write(content, sources, limit: limit, key: key, to: temporary)
                try Self.place(temporary, in: folder, name: name)
                Self.cleanUp(folder, tag: tag)
                return left
            }
        }.value
        last = .now
        UserDefaults.standard.set(last, forKey: "backup.last")
        if let left { leftOut = left; UserDefaults.standard.set(left, forKey: "backup.leftOut") }
        problem = nil
    }

    struct Content: Codable, Sendable {
        struct File: Codable, Hashable, Sendable { var folder: String; var name: String; var size: Int }
        var v = 1; var created = Date()
        var chats: [Chat]; var entries: [JournalEntry]; var graph: MemoryGraph; var habits: [SyncedHabit]; var documents: [TorqueDocument]
        var card: EmergencyCard; var settings: Data
        /// Folgen in dieser Reihenfolge auf den Inhalt.
        var files: [File] = []
    }
    private struct Source: Sendable { var folder: String; var url: URL; var date: Date }
    private nonisolated static let chatFolder = "chats", documentFolder = "documents"

    private func collect() -> Content {
        let defaults = UserDefaults.standard
        let found = Self.settingKeys.compactMap { key in defaults.object(forKey: key).map { (key, $0) } }
        let settings = Dictionary(uniqueKeysWithValues: found)
        let packed = try? PropertyListSerialization.data(fromPropertyList: settings, format: .binary, options: 0)
        return Content(chats: chats.chats, entries: journal.entries, graph: memory.graph, habits: habits.synced, documents: documents.documents, card: kit.card, settings: packed ?? Data())
    }

    private func sources(_ content: Content) -> [Source] {
        var out: [Source] = []
        for chat in content.chats {
            for message in chat.messages {
                for a in message.attachments { out.append(Source(folder: Self.chatFolder, url: chats.url(of: a), date: message.date)) }
            }
        }
        for d in content.documents where documents.hasFile(d) { out.append(Source(folder: Self.documentFolder, url: documents.url(of: d), date: d.added)) }
        return out.sorted { $0.date > $1.date }
    }

    /// Schreibt Stück für Stück. Gibt zurück, wie viele Dateien nicht mehr hineinpassten.
    private nonisolated static func write(_ content: Content, _ sources: [Source], limit: Int, key: Data, to target: URL) throws -> Int {
        var content = content, chosen: [URL] = [], used = 0, left = 0, seen = Set<String>()
        for s in sources where seen.insert(s.url.path).inserted {
            guard let size = try? s.url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { continue }
            guard used + size <= limit else { left += 1; continue }
            used += size
            chosen.append(s.url)
            content.files.append(Content.File(folder: s.folder, name: s.url.lastPathComponent, size: size))
        }
        try LocalFiles.write(data: Data(), to: target)
        let handle = try FileHandle(forWritingTo: target)
        defer { try? handle.close() }
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }, secret = SymmetricKey(data: key)
        var writer = try BackupFrames.Writer(salt: salt, seal: { data, context in
            guard let sealed = try AES.GCM.seal(data, using: secret, authenticating: context).combined else { throw BackupError.storage }
            return sealed
        }, sink: { try handle.write(contentsOf: $0) })
        let head = try JSONEncoder().encode(content)
        try writer.write(withUnsafeBytes(of: UInt64(head.count).bigEndian) { Data($0) })
        try writer.write(head)
        for (url, file) in zip(chosen, content.files) {
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            var missing = file.size
            while missing > 0 {
                try autoreleasepool {
                    // Wurde die Datei inzwischen kürzer, stimmt der Aufbau nicht mehr: abbrechen, die alte Sicherung bleibt.
                    guard let part = try input.read(upToCount: min(missing, BackupFrames.chunk)), !part.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                    try writer.write(part)
                    missing -= part.count
                }
            }
        }
        try writer.finish()
        return left
    }

    private nonisolated static func place(_ file: URL, in folder: URL, name: String) throws {
        var outer: NSError?, inner: Error?
        NSFileCoordinator().coordinate(writingItemAt: folder.appending(path: name), options: .forReplacing, error: &outer) { url in
            // Eingeblendet statt geladen, und erst am Ende sichtbar: Eine halbe Datei ersetzt nie eine ganze.
            do { try Data(contentsOf: file, options: .alwaysMapped).write(to: url, options: .atomic) } catch { inner = error }
        }
        if let error = inner ?? outer { throw error }
    }

    /// Löscht nur eigene Dateien, und nur die, die über die letzten sieben hinausgehen.
    private nonisolated static func cleanUp(_ folder: URL, tag: String) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in BackupFiles.outdated(names, tag: tag, keep: keep) {
            NSFileCoordinator().coordinate(writingItemAt: folder.appending(path: name), options: .forDeleting, error: nil) { try? FileManager.default.removeItem(at: $0) }
        }
    }

    /// Kennung des Schlüssels für den Dateinamen. Verrät nichts über ihn.
    private static func tag(_ key: Data) -> String {
        SHA256.hash(data: Data("torque.backup.tag".utf8) + key).prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Wiederherstellen

    /// Öffnet und prüft die ganze Datei, ändert aber noch nichts. Danach `apply`.
    func restore(from url: URL, code: String) async throws -> RestorePreview {
        guard ready else { throw BackupError.locked }
        guard let key = RecoveryCode.key(from: code) else { throw BackupError.code }
        // Dateien aus dem gemerkten Ordner sind nur über ihn erreichbar.
        let parent = try? resolve()
        let (content, folder) = try await Task.detached(priority: .userInitiated) { () throws -> (Content, URL) in
            let outer = parent?.startAccessingSecurityScopedResource() ?? false
            defer { if outer { parent?.stopAccessingSecurityScopedResource() } }
            return try Self.scoped(url) { try Self.unpack(url, key) }
        }.value
        var preview = RestorePreview(created: content.created, content: content, folder: folder)
        let news = news(content)
        preview.chats = news.chats.count
        preview.entries = news.entries.count
        preview.nodes = news.nodes.count
        preview.habits = news.habits.count
        preview.documents = news.documents.count
        preview.hasCard = content.card != EmergencyCard() && kit.card == EmergencyCard()
        return preview
    }

    /// Übernimmt, was fehlt oder hier älter ist. Neueres bleibt. Einstellungen nur auf Wunsch, sie haben kein Datum.
    func apply(_ preview: RestorePreview, settings: Bool) async throws {
        guard ready else { throw BackupError.locked }
        let content = preview.content, folder = preview.folder, news = news(content)
        defer { try? FileManager.default.removeItem(at: folder) }

        // Erst die Dateien, damit kein Eintrag auf etwas Fehlendes zeigt.
        let wanted = Set(news.chats.flatMap(\.messages).flatMap(\.attachments).map { chats.url(of: $0).lastPathComponent })
        for name in wanted { try move(folder, Self.chatFolder, name, to: chats.folder.appending(path: name)) }
        guard chats.apply(news.chats, deleting: []) else { throw BackupError.storage }
        try journal.apply(news.entries, deleting: [])
        if !news.nodes.isEmpty {
            let nodes = news.nodes.map { (node: $0, modified: $0.node.touched.timeIntervalSinceReferenceDate) }
            let merged = memory.apply(nodes, deleting: [])
            if !merged.isEmpty { memory.onDelete?(merged) }
            guard memory.saveNow() else { throw BackupError.storage }
        }
        guard habits.apply(news.habits, deleting: []) else { throw BackupError.storage }
        for var d in news.documents {
            let target = documents.url(of: d)
            try move(folder, Self.documentFolder, target.lastPathComponent, to: target)
            d.file = target.lastPathComponent
            guard documents.apply([SyncedDocument(d)], deleting: []) else { throw BackupError.storage }
            documents.update(d)
        }
        if content.card != EmergencyCard(), kit.card == EmergencyCard() { kit.card = content.card }
        if settings, let saved = try? PropertyListSerialization.propertyList(from: content.settings, format: nil) as? [String: Any] {
            for key in Self.settingKeys { if let value = saved[key] { UserDefaults.standard.set(value, forKey: key) } }
            onSettings?()
        }
    }

    /// Verwirft eine Vorschau, ohne etwas zu übernehmen.
    func discard(_ preview: RestorePreview) { try? FileManager.default.removeItem(at: preview.folder) }

    private struct News { var chats: [Chat]; var entries: [JournalEntry]; var nodes: [SyncedNode]; var habits: [SyncedHabit]; var documents: [TorqueDocument] }

    private func news(_ content: Content) -> News {
        let talks = Dictionary(chats.chats.map { ($0.id, $0.updated) }, uniquingKeysWith: { a, _ in a })
        let entries = Set(journal.entries.map(\.id)), series = Set(habits.synced.map(\.id))
        let here = Dictionary(memory.graph.synced.map { ($0.node.id, $0) }, uniquingKeysWith: { a, _ in a })
        var nodes: [SyncedNode] = []
        for var n in content.graph.synced {
            if let mine = here[n.node.id] {
                guard mine.node.touched < n.node.touched else { continue }
                n.links = Set(n.links).union(mine.links).sorted { $0.uuidString < $1.uuidString }
            }
            nodes.append(n)
        }
        let papers = content.documents.filter { d in
            guard let mine = documents.documents.first(where: { $0.id == d.id }) else { return true }
            return mine.text.isEmpty && !d.text.isEmpty
        }
        return News(chats: content.chats.filter { c in talks[c.id].map { $0 < c.updated } ?? true },
                    entries: content.entries.filter { !entries.contains($0.id) }, nodes: nodes,
                    habits: content.habits.filter { !series.contains($0.id) }, documents: papers)
    }

    private func move(_ folder: URL, _ part: String, _ name: String, to target: URL) throws {
        let source = folder.appending(path: part).appending(path: name)
        guard FileManager.default.fileExists(atPath: source.path), !FileManager.default.fileExists(atPath: target.path) else { return }
        try FileManager.default.moveItem(at: source, to: target)
    }

    private nonisolated static func unpack(_ url: URL, _ key: Data) throws -> (Content, URL) {
        var outer: NSError?, result: Result<(Content, URL), Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &outer) { place in result = Result { try extract(place, key) } }
        if let outer { throw outer }
        guard let result else { throw BackupError.folder }
        return try result.get()
    }

    private nonisolated static func extract(_ url: URL, _ key: Data) throws -> (Content, URL) {
        let input = try FileHandle(forReadingFrom: url), secret = SymmetricKey(data: key)
        defer { try? input.close() }
        let size = Int(try input.seekToEnd())
        try input.seek(toOffset: 0)
        var reader = try BackupFrames.Reader(size: size, open: { try AES.GCM.open(AES.GCM.SealedBox(combined: $0), using: secret, authenticating: $1) },
                                             source: { try input.read(upToCount: $0) ?? Data() })
        let length = try reader.read(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard length < UInt64(size) else { throw BackupFrames.Failure.damaged }
        let head = try reader.read(Int(length))
        struct Version: Decodable { var v: Int }
        guard try JSONDecoder().decode(Version.self, from: head).v == 1 else { throw BackupError.newer }
        let content = try JSONDecoder().decode(Content.self, from: head)

        let folder = FileManager.default.temporaryDirectory.appending(path: prefix + UUID().uuidString, directoryHint: .isDirectory)
        do {
            for part in [chatFolder, documentFolder] { try FileManager.default.createDirectory(at: folder.appending(path: part), withIntermediateDirectories: true) }
            for file in content.files {
                // Nur einfache Namen in den beiden bekannten Ordnern.
                guard file.size >= 0, [chatFolder, documentFolder].contains(file.folder), !file.name.hasPrefix("."), !file.name.contains("/"), !file.name.isEmpty else { throw BackupFrames.Failure.damaged }
                let target = folder.appending(path: file.folder).appending(path: file.name)
                try LocalFiles.write(data: Data(), to: target)
                let output = try FileHandle(forWritingTo: target)
                defer { try? output.close() }
                var missing = file.size
                while missing > 0 {
                    try autoreleasepool {
                        let part = try reader.read(min(missing, BackupFrames.chunk))
                        try output.write(contentsOf: part)
                        missing -= part.count
                    }
                }
            }
            try reader.finish()
        } catch { try? FileManager.default.removeItem(at: folder); throw error }
        return (content, folder)
    }

    /// Reste eines abgebrochenen Durchgangs, die unverschlüsselt sein können.
    private nonisolated static let prefix = "torque-sicherung-"
    private static func clearLeftovers() {
        let folder = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }
}
