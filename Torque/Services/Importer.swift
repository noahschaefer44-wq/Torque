import Foundation
import Observation
import TorqueCore

enum ImporterError: LocalizedError {
    case locked, storage, nothing
    var errorDescription: String? {
        switch self {
        case .locked: "Entsperre das iPhone und versuche es noch einmal."
        case .storage: "Es konnte nicht alles gespeichert werden. Prüfe den freien Speicher und starte den Import noch einmal, Vorhandenes wird übersprungen."
        case .nothing: "In der Auswahl ist nichts, was Torque lesen kann."
        }
    }
}

/// Holt Daten aus anderen Apps. Erst `read` für die Vorschau, dann `apply`. Alles bleibt auf dem Gerät.
@Observable @MainActor final class Importer {
    /// 0 bis 1 beim Lesen oder Übernehmen, nil = Ruhe.
    private(set) var progress: Double?

    @ObservationIgnored private let chats: ChatStore
    @ObservationIgnored private let journal: Journal
    @ObservationIgnored private let memory: Memory
    private nonisolated static let maxFiles = 20_000

    init(chats: ChatStore, journal: Journal, memory: Memory) {
        self.chats = chats
        self.journal = journal
        self.memory = memory
    }

    /// Liest Dateien, ZIP-Archive und ganze Ordner aus dem Dateidialog. Speichert noch nichts.
    func read(_ urls: [URL]) async throws -> ImportPreview {
        guard journal.isLoaded, memory.loaded, chats.isLoaded else { throw ImporterError.locked }
        progress = 0
        defer { progress = nil }
        let report: @Sendable (Double) -> Void = { value in Task { @MainActor [weak self] in if self?.progress != nil { self?.progress = value } } }
        var preview = await Task.detached(priority: .userInitiated) { Self.collect(urls, report) }.value
        guard !preview.isEmpty || !preview.problems.isEmpty else { throw ImporterError.nothing }

        let old = Dictionary(chats.chats.map { ($0.id, Set($0.messages.map(\.id))) }, uniquingKeysWith: { a, _ in a })
        // Ein Gespräch gilt nur als vorhanden, wenn auch keine Nachricht dazugekommen ist.
        for chat in preview.chats where old[chat.id].map({ $0.isSuperset(of: chat.messages.map(\.id)) }) ?? false { preview.known.insert(chat.id) }
        preview.known.formUnion(journal.entries.map(\.id))
        preview.known.formUnion(memory.graph.nodes.map(\.id))
        return preview
    }

    /// Speichert den Inhalt der Vorschau. Vorhandenes wird nicht überschrieben, Gespräche bekommen nur fehlende Nachrichten.
    func apply(_ preview: ImportPreview) async throws {
        guard journal.isLoaded, memory.loaded, chats.isLoaded else { throw ImporterError.locked }
        progress = 0
        defer { progress = nil }
        let entries = preview.journal, total = Double(max(1, preview.chats.count + entries.count))
        var done = 0.0

        for start in stride(from: 0, to: preview.chats.count, by: 20) {
            let part = preview.chats[start..<min(start + 20, preview.chats.count)]
            let current = Dictionary(chats.chats.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            guard chats.apply(part.compactMap { Self.merged($0, into: current[$0.id]) }, deleting: []) else { throw ImporterError.storage }
            done += Double(part.count)
            progress = 0.9 * done / total
            await Task.yield()
        }
        for start in stride(from: 0, to: entries.count, by: 20) {
            let part = entries[start..<min(start + 20, entries.count)], known = Set(journal.entries.map(\.id))
            let fresh = part.filter { !known.contains($0.id) }.map { JournalEntry(id: $0.id, date: $0.date, raw: $0.text, title: $0.title, text: $0.text, mood: 0) }
            do { try journal.apply(fresh, deleting: []) } catch { throw ImporterError.storage }
            done += Double(part.count)
            progress = 0.9 * done / total
            await Task.yield()
        }
        let now = Date.now.timeIntervalSinceReferenceDate
        let nodes = memory.graph.importing(preview.notes).map { (node: $0, modified: now) }
        if !nodes.isEmpty {
            let merged = memory.apply(nodes, deleting: [])
            if !merged.isEmpty { memory.onDelete?(merged) }
            guard memory.saveNow() else { throw ImporterError.storage }
        }
    }

    private static func merged(_ new: ImportedChat, into old: Chat?) -> Chat? {
        // Eingelesenes gilt als persönlich und geht nur mit Erlaubnis an eine Cloud-KI.
        let messages = new.messages.map { m in
            ChatMessage(id: m.id, role: m.mine ? .user : .assistant, text: m.text, date: m.date, model: m.mine ? "" : m.model.isEmpty ? new.origin : m.model, personal: true)
        }
        guard var chat = old else { return Chat(id: new.id, title: new.title, created: new.created, updated: new.updated, messages: messages) }
        let known = Set(chat.messages.map(\.id)), fresh = messages.filter { !known.contains($0.id) }
        guard !fresh.isEmpty else { return nil }
        chat.messages = (chat.messages + fresh).sorted { $0.date < $1.date }
        chat.updated = max(chat.updated, new.updated)
        return chat
    }

    // MARK: Dateien

    private nonisolated static func collect(_ urls: [URL], _ report: @Sendable (Double) -> Void) -> ImportPreview {
        var reader = ImportReader()
        for (i, url) in urls.enumerated() {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            // Lädt Dateien aus iCloud, falls sie noch nicht auf dem Gerät sind.
            var failure: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { place in
                let isFolder = (try? place.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                let files = isFolder ? contents(of: place, &reader) : [place]
                for (n, file) in files.enumerated() {
                    autoreleasepool { add(file, picked: !isFolder, to: &reader) }
                    if n % 20 == 0 { report((Double(i) + Double(n) / Double(files.count)) / Double(urls.count)) }
                }
            }
            if let failure { reader.problem("\(url.lastPathComponent): \(failure.localizedDescription)") }
        }
        return reader.finish()
    }

    private nonisolated static func contents(of folder: URL, _ reader: inout ImportReader) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [URL] = []
        for case let file as URL in walker where ImportReader.wants(file.lastPathComponent) {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            if found.count == maxFiles { reader.problem("Der Ordner enthält sehr viele Dateien. Gelesen wurden die ersten \(maxFiles)."); break }
            found.append(file)
        }
        return found.sorted { $0.path < $1.path }
    }

    private nonisolated static func add(_ file: URL, picked: Bool, to reader: inout ImportReader) {
        let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
        // Bei kopierten Dateien ist mal das eine, mal das andere Datum neu.
        let dates = [values?.contentModificationDate, values?.creationDate].compactMap { $0 }
        do {
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            reader.add(name: file.lastPathComponent, data: data, modified: dates.min() ?? .now, picked: picked)
        } catch { reader.problem("\(file.lastPathComponent): \(error.localizedDescription)") }
    }
}
