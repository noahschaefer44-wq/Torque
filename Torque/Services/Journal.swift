import Foundation
import Observation
import UIKit

/// Tagebuch: eine verschlüsselt abgelegte JSON-Datei je Eintrag.
@Observable @MainActor final class Journal: JournalProtocol {
    private(set) var entries: [JournalEntry] = []
    /// Dateien, die gerade nicht lesbar sind. Sie bleiben unangetastet liegen.
    private(set) var unreadableCount = 0
    /// Steigt bei jeder Änderung.
    private(set) var revision = 0
    /// Erst true, wenn der Bestand bei entsperrtem Gerät gelesen wurde.
    private(set) var isLoaded = false
    /// Meldet nur Löschungen durch den Nutzer.
    @ObservationIgnored var onDelete: ((UUID) -> Void)?

    @ObservationIgnored private let folder = URL.applicationSupportDirectory.appending(path: "Journal", directoryHint: .isDirectory)

    init() {
        reload()
        // Bei gesperrtem Gerät sind die Dateien nicht lesbar, danach noch einmal laden.
        _ = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.reload() }
        }
        // Beim Start gibt es UIApplication eventuell noch nicht, dann gilt der Bestand erst ab hier als gelesen.
        _ = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in if self?.isLoaded == false { self?.reload() } }
        }
    }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var loaded: [JournalEntry] = [], failed = 0
        for file in files where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file), let entry = try? JSONDecoder().decode(JournalEntry.self, from: data) {
                loaded.append(entry)
            } else { failed += 1 }
        }
        entries = loaded.sorted { $0.date > $1.date }
        unreadableCount = failed
        isLoaded = UIApplication.shared.isProtectedDataAvailable
        revision += 1
    }

    /// Speichert eine Bearbeitung, ohne zu überschreiben, was sich seit dem Öffnen woanders geändert hat (KI oder Sync).
    /// Feldweise: Was hier nicht angefasst wurde, bleibt auf dem gespeicherten Stand.
    /// `yielding`: Bei Konflikt gewinnt der gespeicherte Stand, so überschreibt die KI keine Eingabe von Hand.
    @discardableResult
    func save(_ edited: JournalEntry, basedOn original: JournalEntry, yielding: Bool = false) throws -> JournalEntry? {
        // Inzwischen gelöscht: nicht wieder anlegen.
        guard let stored = entries.first(where: { $0.id == edited.id }) else { return nil }
        func pick<T: Equatable>(_ field: WritableKeyPath<JournalEntry, T>, _ result: inout JournalEntry) {
            let mine = edited[keyPath: field], base = original[keyPath: field]
            if mine != base, !yielding || stored[keyPath: field] == base { result[keyPath: field] = mine }
        }
        var result = stored
        pick(\.title, &result); pick(\.text, &result); pick(\.mood, &result); pick(\.date, &result); pick(\.raw, &result)
        if result != stored { try save(result) }
        return result
    }

    func save(_ entry: JournalEntry) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        let data = try JSONEncoder().encode(entry)
        try data.write(to: file(entry), options: [.atomic, .completeFileProtection])
        entries = (entries.filter { $0.id != entry.id } + [entry]).sorted { $0.date > $1.date }
        revision += 1
    }

    func delete(_ entry: JournalEntry) throws {
        try remove(entry)
        onDelete?(entry.id)
    }

    /// Übernimmt Stand vom Server, ohne Löschungen zurückzumelden.
    func apply(_ incoming: [JournalEntry], deleting gone: Set<UUID>) throws {
        for entry in incoming {
            // Eine beschädigte Datei beiseitelegen statt überschreiben.
            let target = file(entry)
            if !entries.contains(where: { $0.id == entry.id }), FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.moveItem(at: target, to: target.appendingPathExtension("defekt-\(Int(Date.now.timeIntervalSince1970))"))
            }
            try save(entry)
        }
        for entry in entries where gone.contains(entry.id) { try remove(entry) }
    }

    private func remove(_ entry: JournalEntry) throws {
        do { try FileManager.default.removeItem(at: file(entry)) }
        catch CocoaError.fileNoSuchFile {}
        entries.removeAll { $0.id == entry.id }
        revision += 1
    }

    private func file(_ entry: JournalEntry) -> URL { folder.appending(path: entry.id.uuidString + ".json") }
}
