import Foundation
import Observation
import TorqueCore

/// Gespräche: eine Datei je Chat, Anhänge daneben.
@Observable @MainActor final class ChatStore: ChatStoreProtocol {
    private(set) var chats: [Chat] = []
    private(set) var revision = 0
    private(set) var isLoaded = false
    /// true, wenn die letzte Sicherung nicht geklappt hat.
    private(set) var saveFailed = false
    /// Meldet nur Löschungen durch den Nutzer.
    @ObservationIgnored var onDelete: ((UUID) -> Void)?
    @ObservationIgnored private let store = LocalFiles.folder("Chats")
    @ObservationIgnored let folder = LocalFiles.folder("Chats/Anhaenge")

    init() {
        load()
        LocalFiles.whenUnlocked { [weak self] in self?.load() }
    }

    private func load() {
        guard !isLoaded, let found = LocalFiles.readAll(Chat.self, in: store) else { return }
        // Was vor dem Laden schon neu war, bleibt.
        let early = Set(chats.map(\.id))
        chats = Self.sorted(chats + found.filter { !early.contains($0.id) })
        isLoaded = true
        revision += 1
    }

    func save(_ chat: Chat) {
        let old = chats.first { $0.id == chat.id }
        guard old != chat else { return }
        write(chat)
        if let old { cleanUp(files(old).subtracting(files(chat))) }
    }

    func delete(_ id: UUID) {
        guard remove(id) else { return }
        onDelete?(id)
    }

    func search(_ query: String) -> [(chat: Chat, snippet: String)] {
        chats.compactMap { chat in
            for m in chat.messages.reversed() {
                for text in [m.text] + m.attachments.flatMap({ [$0.name, $0.text] }) {
                    if let s = TextSearch.snippet(for: query, in: text) { return (chat, s) }
                }
            }
            return TextSearch.snippet(for: query, in: chat.title) == nil ? nil : (chat, String((chat.messages.last?.text ?? "").prefix(120)))
        }
    }

    /// Legt eine Datei im Anhänge-Ordner ab. Sie gehört dem Chat, sobald er mit dem Anhang gesichert wird.
    func attach(_ data: Data, name: String, kind: ChatAttachment.Kind, text: String = "") throws -> ChatAttachment {
        let ending = (name as NSString).pathExtension.filter { $0.isLetter || $0.isNumber }
        let file = UUID().uuidString + (ending.isEmpty ? "" : "." + ending)
        try LocalFiles.write(data: data, to: folder.appending(path: file))
        return ChatAttachment(kind: kind, name: name, file: file, text: text)
    }
    func url(of attachment: ChatAttachment) -> URL { folder.appending(path: (attachment.file as NSString).lastPathComponent) }

    /// Übernimmt Stand vom Server, ohne Löschungen zurückzumelden. false, wenn das Sichern nicht geklappt hat.
    @discardableResult func apply(_ incoming: [Chat], deleting gone: Set<UUID>) -> Bool {
        var ok = true
        for chat in incoming { write(chat); ok = ok && !saveFailed }
        for id in gone where chats.contains(where: { $0.id == id }) { ok = remove(id) && ok }
        return ok
    }

    // MARK: Intern

    private func write(_ chat: Chat) {
        do { try LocalFiles.write(chat, to: file(chat.id)); saveFailed = false } catch { saveFailed = true }
        chats = Self.sorted(chats.filter { $0.id != chat.id } + [chat])
        revision += 1
    }

    private func remove(_ id: UUID) -> Bool {
        guard let old = chats.first(where: { $0.id == id }) else { return false }
        do { try FileManager.default.removeItem(at: file(id)) } catch CocoaError.fileNoSuchFile {} catch { saveFailed = true; return false }
        chats.removeAll { $0.id == id }
        cleanUp(files(old))
        revision += 1
        return true
    }

    private func files(_ chat: Chat) -> Set<String> {
        Set(chat.messages.flatMap(\.attachments).map { ($0.file as NSString).lastPathComponent }.filter { !["", ".", "..", "/"].contains($0) })
    }

    /// Löscht Anhänge, die kein anderer Chat mehr benutzt.
    private func cleanUp(_ names: Set<String>) {
        guard !names.isEmpty else { return }
        let used = chats.reduce(into: Set<String>()) { $0.formUnion(files($1)) }
        for name in names.subtracting(used) { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
    }

    private func file(_ id: UUID) -> URL { store.appending(path: id.uuidString + ".json") }
    private static func sorted(_ list: [Chat]) -> [Chat] { list.sorted { $0.pinned != $1.pinned ? $0.pinned : $0.updated > $1.updated } }
}
