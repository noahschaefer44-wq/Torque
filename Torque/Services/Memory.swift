import Foundation
import Observation
import TorqueCore
import UIKit

/// Gedächtnis: hält den Graphen und sichert ihn verzögert auf dem Gerät.
@Observable @MainActor final class Memory: MemoryProtocol {
    private(set) var graph = MemoryGraph()
    private(set) var revision = 0
    /// true, wenn die letzte Sicherung nicht geklappt hat.
    private(set) var saveFailed = false
    /// true, wenn eine unlesbare Datei beiseitegelegt wurde.
    private(set) var recovered = false

    @ObservationIgnored private let folder = URL.applicationSupportDirectory.appending(path: "Memory", directoryHint: .isDirectory)
    @ObservationIgnored private(set) var loaded = false
    /// Meldet nur Löschungen durch den Nutzer.
    @ObservationIgnored var onDelete: (([UUID]) -> Void)?
    /// Meldet neue Einträge, damit Slimely sie in Ruhe verknüpfen kann.
    @ObservationIgnored var onGrow: (() -> Void)? = { Task { @MainActor in MemoryLinker.shared.noticed() } }
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// Eine Schlange für alle Schreibvorgänge, damit nie ein alter Stand gewinnt.
    @ObservationIgnored private let disk = DispatchQueue(label: "torque.memory", qos: .utility)

    init() {
        load()
        let center = NotificationCenter.default
        for name in [UIApplication.protectedDataDidBecomeAvailableNotification, UIApplication.didBecomeActiveNotification] {
            _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.load() }
            }
        }
        // Sofort sichern, bevor iOS die App anhält oder die Dateien sperrt.
        for name in [UIApplication.willResignActiveNotification, UIApplication.willTerminateNotification] {
            _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.flush() }
            }
        }
    }

    // MARK: Änderungen

    func upsert(_ node: MemoryNode) { change { $0.upsert(node) } }
    func link(_ a: UUID, _ b: UUID) { change { $0.link(a, b) } }
    func unlink(_ a: UUID, _ b: UUID) { change { $0.unlink(a, b) } }
    func delete(_ id: UUID) {
        let known = graph.nodes.contains { $0.id == id }
        change { $0.delete(id) }
        if known { onDelete?([id]) }
    }

    func merge(_ facts: [MemoryDraft], source: String) -> [UUID] {
        var ids: [UUID] = []
        change { ids = $0.merge(facts, source: source, now: .now) }
        return ids
    }

    /// Antwort aus dem Kennenlernen. Ersetzt die alte Antwort auf dieselbe Frage.
    func settle(_ fact: MemoryDraft) { change { $0.settle(fact, source: "Kennenlernen", now: .now) } }
    /// Vorschläge der KI. Gibt die Zahl der neuen Verbindungen zurück.
    func suggest(_ guesses: [MemoryGuess], checked: [UUID]) -> Int {
        var added = 0
        change { added = $0.suggest(guesses, checked: checked) }
        return added
    }
    func forgetGuesses() { change { $0.forgetGuesses() } }
    func restore(_ link: WebLink) { change { $0.restore(link) } }

    /// Löscht alles, auch beiseitegelegte Dateien.
    func eraseAll() {
        pending?.cancel()
        dirty = false
        let ids = graph.nodes.map(\.id)
        graph = MemoryGraph()
        revision += 1
        let folder = folder
        let gone = disk.sync { () -> Bool in
            try? FileManager.default.removeItem(at: folder)
            return !FileManager.default.fileExists(atPath: folder.path)
        }
        saveFailed = !gone
        loaded = true
        recovered = false
        if !ids.isEmpty { onDelete?(ids) }
    }

    /// Übernimmt Stand vom Server. Gibt Knoten zurück, die mit einem gleichnamigen verschmolzen wurden.
    func apply(_ incoming: [(node: SyncedNode, modified: Double)], deleting gone: Set<UUID>) -> [UUID] {
        var merged: [UUID] = []
        change {
            $0.apply(incoming, deleting: gone)
            $0.enforceCuts()
            if !incoming.isEmpty { merged = $0.mergeDuplicates() }
        }
        return merged
    }

    /// Schreibt offene Änderungen sofort. false, wenn das nicht geklappt hat.
    func saveNow() -> Bool { flush(); return !dirty }

    private func change(_ edit: (inout MemoryGraph) -> Void) {
        var next = graph
        edit(&next)
        guard next != graph else { return }
        let grown = next.nodes.count > graph.nodes.count
        graph = next
        if grown { onGrow?() }
        revision += 1
        dirty = true
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { self?.save(wait: false) }
        }
    }

    // MARK: Datei

    private var file: URL { folder.appending(path: "memory.json") }

    private func load() {
        guard !loaded else { return }
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                let data = try Data(contentsOf: file)
                if let stored = try? JSONDecoder().decode(MemoryGraph.self, from: data) {
                    adopt(stored)
                } else if !setAside() { return }
            } catch {
                // Gerät gesperrt: später noch einmal, bis dahin nichts überschreiben.
                guard UIApplication.shared.isProtectedDataAvailable, setAside() else { return }
            }
        }
        loaded = true
        if dirty { save(wait: false) }
    }

    /// Gespeicherten Stand übernehmen und behalten, was vor dem Laden schon neu dazukam.
    private func adopt(_ stored: MemoryGraph) {
        let early = graph
        graph = stored
        for node in early.nodes { graph.upsert(node) }
        for edge in early.edges where !stored.cuts.contains(edge) { graph.link(edge.a, edge.b) }
        revision += 1
    }

    /// Unlesbare Datei umbenennen statt überschreiben.
    private func setAside() -> Bool {
        let copy = folder.appending(path: "memory-unlesbar-\(Int(Date.now.timeIntervalSince1970)).json")
        do { try FileManager.default.moveItem(at: file, to: copy) } catch { saveFailed = true; return false }
        recovered = true
        return true
    }

    private func flush() {
        pending?.cancel()
        if dirty { save(wait: true) } else { disk.sync {} }
    }

    private func save(wait: Bool) {
        guard loaded else { return }
        dirty = false
        let graph = graph, folder = folder, file = file
        let write = { @Sendable () -> Bool in
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                        attributes: [.protectionKey: FileProtectionType.complete])
                try JSONEncoder().encode(graph).write(to: file, options: [.atomic, .completeFileProtection])
                return true
            } catch { return false }
        }
        if wait { finish(disk.sync(execute: write)); return }
        disk.async { [weak self] in
            let ok = write()
            Task { @MainActor [weak self] in self?.finish(ok) }
        }
    }

    private func finish(_ ok: Bool) {
        saveFailed = !ok
        // Bei einem Fehler beim nächsten Anlass erneut versuchen.
        if !ok { dirty = true }
    }
}
