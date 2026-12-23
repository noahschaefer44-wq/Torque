import CryptoKit
import Foundation
import Observation
import TorqueCore
import UIKit

struct SyncSettings: Codable, Equatable, Sendable { var nick: String; var theme: String }

enum SyncState: Equatable, Sendable {
    case off, idle, syncing
    /// Auf dem Server liegt schon eine Kopie. Die Oberfläche fragt nach dem Code (`enterCode`)
    /// oder bietet an, die unlesbare Kopie zu löschen (`turnOff(deleteRemote: true)`).
    case needsCode
    /// Auf dem Gerät liegen Daten eines anderen Kontos. Die Oberfläche fragt:
    /// „In dieses Konto übernehmen“ (`adoptForeignData`) oder „Vom iPhone entfernen“ (`removeForeignData`).
    /// Bis zur Antwort wird nichts übertragen.
    case foreignData
    case failed(String)
}

/// Zwei Geräte haben dasselbe geändert. Die Oberfläche fragt, welche Fassung gilt (`resolve`).
struct SyncConflict: Identifiable, Equatable, Sendable {
    var id: String { key.kind.rawValue + key.id.uuidString }
    var key: SyncKey
    var title: String
    var mine: String, theirs: String             // kurze Beschreibung der Unterschiede
    var mineDate: Date?, theirsDate: Date?
    fileprivate var mark: SyncMark
}

enum SyncError: LocalizedError, Equatable {
    case signedOut, code, noCopy, full, copyRemoved, locked, storage, answer, busy
    var errorDescription: String? {
        switch self {
        case .signedOut: "Melde dich an, um zu synchronisieren."
        case .code: "Der Code stimmt nicht. Prüfe jede Gruppe."
        case .noCopy: "Auf dem Server liegt keine Kopie zu diesem Konto."
        case .full: "Der Speicher für die Synchronisierung ist voll."
        case .copyRemoved: "Die Kopie auf dem Server wurde gelöscht. Die Synchronisierung ist aus, deine Daten auf dem iPhone sind noch da."
        case .locked: "Entsperre das iPhone, um zu synchronisieren."
        case .storage: "Der abgeholte Stand konnte nicht gesichert werden."
        case .answer: "Der Server hat unverständlich geantwortet."
        case .busy: "Der Stand ändert sich gerade. Versuche es gleich noch einmal."
        }
    }
}

/// Ende-zu-Ende verschlüsselte Synchronisierung. Ohne weiteres Zutun nur Serien und Einstellungen,
/// Gespräche, Gedächtnis, Tagebuch und Dokumentliste schaltet die Person einzeln zu (`kinds`).
/// Nie dabei: Notrufkarte, Tokens, Dateien und der Text der Dokumente.
///
/// Der Schlüssel entsteht auf dem ersten Gerät und verlässt es nur als Wiederherstellungscode, den die Person selbst abschreibt.
/// Wer den Code verliert und kein angemeldetes Gerät mehr hat, kann die Kopie auf dem Server nicht mehr lesen. Niemand kann sie
/// dann retten, auch wir nicht. Der Server sieht nur Anzahl, Art, Größe und Zeitpunkt der Datensätze.
@Observable @MainActor final class Sync {
    private(set) var state: SyncState = .off
    private(set) var lastSync: Date?
    /// Einträge, die zu groß oder nicht lesbar waren und ausgelassen wurden.
    private(set) var skipped = 0
    /// Warten auf eine Antwort. Bis dahin gilt auf dem Gerät die eigene Fassung und sie wird nicht hochgeladen.
    private(set) var conflicts: [SyncConflict] = []
    /// Fortschritt einer Übertragung von 0 bis 1, nil = Ruhe. Bleibt auch bei kleinen Mengen kurz stehen.
    private(set) var transfer: Double?
    /// Was abgeglichen wird. Abschalten lässt lokale Daten und Serverkopie stehen, siehe `removeRemote`.
    var kinds: Set<SyncKind> = Sync.savedKinds() { didSet { if kinds != oldValue { kindsChanged() } } }

    /// Übernimmt Spitzname und Look, wenn ein anderes Gerät sie geändert hat.
    @ObservationIgnored var onSettings: ((SyncSettings) -> Void)?

    /// Gilt je Konto. Ein anderes Konto auf diesem Gerät muss selbst zustimmen.
    var enabled: Bool {
        get { enabledFor != nil && enabledFor == account.user?.id }
        set {
            guard newValue != enabled else { return }
            if newValue {
                guard let id = account.user?.id else { state = .failed(SyncError.signedOut.localizedDescription); return }
                turnOn(id)
                schedule(after: 0)
            } else { stop() }
        }
    }

    /// Lesbarer Code für weitere Geräte. Nur vorhanden, wenn der Schlüssel auf diesem Gerät liegt.
    var recoveryCode: String? { enabled && keyUser == account.user?.id ? key.map(RecoveryCode.text(for:)) : nil }
    /// Inhalt für den QR-Code auf einem weiteren Gerät. Enthält den Schlüssel, aber nicht das Konto.
    var recoveryQR: String? { enabled && keyUser == account.user?.id ? key.map(RecoveryCode.link(for:)) : nil }

    private var enabledFor: String? { didSet { UserDefaults.standard.set(enabledFor, forKey: Self.enabledKey) } }
    private var key: Data?
    private var keyUser: String?

    @ObservationIgnored private let account: Account
    @ObservationIgnored private let journal: Journal
    @ObservationIgnored private let memory: Memory
    @ObservationIgnored private let chats: ChatStore?
    @ObservationIgnored private let habits: Habits?
    @ObservationIgnored private let documents: Documents?
    @ObservationIgnored private var ledger = SyncLedger()
    @ObservationIgnored private var ledgerLoaded = false
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// Steigt beim Abschalten und Kontowechsel, laufende Durchgänge brechen dann ab.
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private var closing = false
    @ObservationIgnored private var transferStart: Date?
    @ObservationIgnored private var transferEnd: Task<Void, Never>?
    /// Stand, der schon abgeglichen ist. Verhindert, dass eigene Übernahmen einen neuen Durchgang auslösen.
    @ObservationIgnored private var settled: Stamp?

    private struct Stamp: Equatable { var journal: Int; var memory: Int; var chats: Int; var habits: Int; var documents: Int; var settings: SyncSettings }
    /// Abgeschaltete Arten lösen keinen Durchgang aus.
    private var stamp: Stamp {
        func on(_ kind: SyncKind, _ revision: Int?) -> Int { kinds.contains(kind) ? revision ?? 0 : 0 }
        let look = kinds.contains(.settings) ? settings : SyncSettings(nick: "", theme: "")
        return Stamp(journal: on(.journal, journal.revision), memory: on(.memory, memory.revision), chats: on(.chat, chats?.revision),
                     habits: on(.habit, habits?.revision), documents: on(.document, documents?.revision), settings: look)
    }

    private static let enabledKey = "sync.enabledFor"
    private static let kindsKey = "sync.kinds"
    /// Merkt je Konto, dass die Person den Abgleich ausgeschaltet hat.
    private static func offKey(_ id: String) -> String { "sync.off." + id }
    private static let table = "rest/v1/records"
    private nonisolated static let settingsKey = SyncKey(.settings, UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)
    private nonisolated static let checkKey = SyncKey(.settings, UUID(uuidString: "00000000-0000-4000-8000-000000000002")!)

    init(account: Account, journal: Journal, memory: Memory, chats: ChatStore? = nil, habits: Habits? = nil, documents: Documents? = nil) {
        self.account = account
        self.journal = journal
        self.memory = memory
        self.chats = chats
        self.habits = habits
        self.documents = documents
        enabledFor = UserDefaults.standard.string(forKey: Self.enabledKey)
        loadLedger()
        journal.onDelete = { [weak self] id in self?.deleted([SyncKey(.journal, id)]) }
        memory.onDelete = { [weak self] ids in self?.deleted(ids.map { SyncKey(.memory, $0) }) }
        chats?.onDelete = { [weak self] id in self?.deleted([SyncKey(.chat, id)]) }
        habits?.onDelete = { [weak self] id in self?.deleted([SyncKey(.habit, id)]) }
        documents?.onDelete = { [weak self] id in self?.deleted([SyncKey(.document, id)]) }
        accountChanged()
        watch()

        let center = NotificationCenter.default
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.protectedDataDidBecomeAvailableNotification] {
            _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in await self?.syncNow() }
            }
        }
        _ = center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.localChanged() }
        }
    }

    // MARK: Bedienung

    /// Gleicht ab. Läuft schon ein Durchgang, wartet der Aufruf auf dessen Ende.
    func syncNow() async {
        // Auf den Code oder das Ende von `turnOff` warten.
        if closing || state == .needsCode { return }
        guard NetGate.shared.allowed else { return }
        timer?.cancel()
        if let running { await running.value; return }
        guard enabled, let id = account.user?.id else {
            if case .failed = state {} else { state = .off }
            return
        }
        loadLedger()      // erst damit steht fest, wem die Daten gehören
        guard !isForeign(id) else { state = .foreignData; return }
        let epoch = epoch
        state = .syncing
        let task = Task { await self.run(as: id, epoch: epoch) }
        running = task
        await task.value
        running = nil
        // Änderungen während des Durchgangs nachholen, bei Fehlern erst beim nächsten Anlass.
        if state == .idle, stamp != settled { schedule(after: 1) }
    }

    /// Nimmt den langen Code und den Inhalt des QR-Codes.
    func enterCode(_ text: String) async throws {
        guard let id = account.user?.id else { throw SyncError.signedOut }
        guard let candidate = RecoveryCode.key(from: text) else { throw SyncError.code }
        if let running { await running.value }
        let epoch = epoch
        guard let row = try await sample(as: id) else { throw SyncError.noCopy }
        guard Self.open(row, user: id, key: candidate) != nil else { throw SyncError.code }
        guard epoch == self.epoch, account.user?.id == id else { throw SyncError.signedOut }
        try Keychain.set(candidate, for: Self.keychainName(id))
        key = candidate
        keyUser = id
        ledger.restart()
        try saveLedger()
        turnOn(id)
        state = .idle
        await syncNow()
    }

    /// Schaltet ab. Mit `deleteRemote` verschwinden auch die Kopie auf dem Server und der Schlüssel,
    /// andere Geräte schalten sich dann beim nächsten Abgleich ebenfalls ab. Lokale Daten bleiben immer.
    func turnOff(deleteRemote: Bool) async throws {
        guard let id = account.user?.id else { stop(); return }
        closing = true
        defer { closing = false }
        epoch += 1
        // Erst auslaufen lassen, sonst könnte ein später Upload nach dem Löschen ankommen.
        if let running { await running.value }
        if deleteRemote {
            do { _ = try await account.request(Self.table, method: "DELETE", as: id, query: [URLQueryItem(name: "user_id", value: "eq." + id)]) }
            catch {
                state = enabled ? .idle : .off
                throw Self.readable(error)
            }
            Keychain.delete(Self.keychainName(id))
            key = nil
            ledger.reset(owner: id)
            try saveLedger()
            lastSync = nil
        }
        stop()
    }

    /// Löscht die Serverkopie einer Art und schaltet sie hier ab. Die Daten auf den Geräten bleiben.
    /// Ein anderes Gerät, auf dem die Art noch an ist, lädt spätere Änderungen wieder hoch.
    func removeRemote(_ kind: SyncKind) async throws {
        guard let id = account.user?.id else { throw SyncError.signedOut }
        kinds.remove(kind)
        closing = true
        defer {
            closing = false
            if enabled { schedule(after: 1) }
        }
        // Erst auslaufen lassen, sonst könnte ein später Upload nach dem Löschen ankommen.
        epoch += 1
        if let running { await running.value }
        if state == .syncing { state = .idle }
        let epoch = epoch
        do {
            if Self.wire(kind) == kind, kind != .settings { try await erase(id, URLQueryItem(name: "kind", value: "eq." + kind.rawValue)) } else {
                let doomed = try await remoteIDs(of: kind, id, epoch)
                for start in stride(from: 0, to: doomed.count, by: 100) {
                    try check(id, epoch)
                    let part = doomed[start..<min(start + 100, doomed.count)].map { $0.uuidString.lowercased() }
                    try await erase(id, URLQueryItem(name: "id", value: "in.(" + part.joined(separator: ",") + ")"))
                }
            }
        } catch { throw Self.readable(error) }
    }

    private func erase(_ id: String, _ what: URLQueryItem) async throws {
        _ = try await account.request(Self.table, method: "DELETE", as: id, query: [URLQueryItem(name: "user_id", value: "eq." + id), what])
    }

    /// Chats, Serien und Dokumente laufen auf dem Server als „settings“. Welche Zeile was ist, steht nur im Verschlüsselten.
    private func remoteIDs(of kind: SyncKind, _ id: String, _ epoch: Int) async throws -> [UUID] {
        if kind == .settings { return [Self.settingsKey.id] }
        guard let key = key ?? Keychain.get(Self.keychainName(id)) else { throw SyncError.code }
        var found: [UUID] = [], cursor: Int64 = 0
        while true {
            let page = try await rows(id, Self.pageQuery(id, after: cursor))
            try check(id, epoch)
            guard let last = page.last?.seq else { return found }
            guard last > cursor else { throw SyncError.answer }
            cursor = last
            found += await Task.detached { page.filter { Self.open($0, user: id, key: key)?.sort == kind }.map(\.id) }.value
        }
    }

    private nonisolated static func pageQuery(_ id: String, after cursor: Int64) -> [URLQueryItem] {
        [URLQueryItem(name: "select", value: "id,kind,data,deleted,seq"), URLQueryItem(name: "user_id", value: "eq." + id),
         URLQueryItem(name: "seq", value: "gt.\(cursor)"), URLQueryItem(name: "order", value: "seq.asc"), URLQueryItem(name: "limit", value: "200")]
    }

    /// Antwort auf einen Konflikt. Erledigte Tage beider Seiten bleiben in jedem Fall erhalten.
    func resolve(_ conflict: SyncConflict, keepMine: Bool) {
        let key = conflict.key
        guard let held = ledger.conflicts.first(where: { $0.key == key })?.held,
              let payload = try? JSONDecoder().decode(Payload.self, from: held.content) else { return refreshConflicts() }
        // Die fremde Fassung ist inzwischen eine andere als die gezeigte: neu fragen.
        guard held.mark == conflict.mark else { return refreshConflicts() }
        let hash: String?
        if key.kind == .settings, let theirs = payload.settings {
            if !keepMine { adopt(theirs) }
            hash = Self.hash(keepMine ? settings : theirs)
        } else if key.kind == .habit, let habits {
            let mine = habits.synced.first { $0.id == key.id }
            var pick = keepMine ? mine : payload.habit
            if let mine, let theirs = payload.habit { pick = pick?.uniting(mine, theirs) }
            let gone: Set<UUID> = pick == nil ? [key.id] : []
            guard habits.apply(pick.map { [$0] } ?? [], deleting: gone) else { state = .failed(SyncError.storage.localizedDescription); return }
            hash = pick.map { Self.hash($0) }
        } else { return }
        ledger.settle(key, held.mark, hash: hash, now: Self.now)
        try? saveLedger()
        refreshConflicts()
        if enabled { schedule(after: 0) }
    }

    private func refreshConflicts() {
        // Konflikte eines anderen Kontos gehen die angemeldete Person nichts an.
        let own = ledger.owner != nil && ledger.owner == account.user?.id
        let next = own ? ledger.conflicts.compactMap { describe($0.key, $0.held) } : []
        if next != conflicts { conflicts = next }
    }

    private func describe(_ key: SyncKey, _ held: SyncHeld) -> SyncConflict? {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: held.content) else { return nil }
        func date(_ mark: SyncMark?) -> Date? { mark.flatMap { $0.modified > 0 ? Date(timeIntervalSinceReferenceDate: $0.modified) : nil } }
        var out = SyncConflict(key: key, title: "Einstellungen", mine: "", theirs: "", mineDate: date(ledger.mark(key)), theirsDate: date(held.mark), mark: held.mark)
        if key.kind == .settings {
            guard let theirs = payload.settings else { return nil }
            out.mine = settings.differences(to: theirs)
            out.theirs = theirs.differences(to: settings)
        } else {
            let mine = habits?.synced.first { $0.id == key.id }, theirs = payload.habit
            out.title = "Serie „\((mine ?? theirs)?.title ?? "")“"
            out.mine = mine?.differences(to: theirs).joined(separator: ", ") ?? "Gelöscht"
            out.theirs = theirs?.differences(to: mine).joined(separator: ", ") ?? "Gelöscht"
        }
        return out
    }

    /// Fremde Daten bewusst in dieses Konto übernehmen.
    func adoptForeignData() async {
        guard let id = account.user?.id else { return }
        ledger.reset(owner: id)
        try? saveLedger()
        state = .off
        await syncNow()
    }

    /// Fremde Daten nur von diesem Gerät entfernen. Die Kopie des anderen Kontos bleibt unberührt.
    func removeForeignData() async throws {
        guard let id = account.user?.id, isForeign(id) else { return }
        // Zuerst umstellen: Die folgenden Löschungen dürfen nirgends gemeldet werden.
        ledger.reset(owner: id)
        ledger.mutedSettings = Self.hash(settings)
        try saveLedger()
        try journal.apply([], deleting: Set(journal.entries.map(\.id)))
        memory.eraseAll()
        if let chats { chats.apply([], deleting: Set(chats.chats.map(\.id))) }
        if let habits { habits.apply([], deleting: Set(habits.habits.map(\.id))) }
        if let documents { documents.apply([], deleting: Set(documents.documents.map(\.id))) }
        state = .off
        await syncNow()
    }

    // MARK: Beobachten

    private func watch() {
        withObservationTracking {
            _ = account.user?.id
            _ = journal.revision
            _ = memory.revision
            _ = chats?.revision
            _ = habits?.revision
            _ = documents?.revision
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.watch()
                self.accountChanged()
                self.localChanged()
            }
        }
    }

    private static func savedKinds() -> Set<SyncKind> {
        guard let names = UserDefaults.standard.stringArray(forKey: kindsKey) else { return [.habit, .settings] }
        return Set(names.compactMap(SyncKind.init))
    }

    private func kindsChanged() {
        UserDefaults.standard.set(kinds.map(\.rawValue).sorted(), forKey: Self.kindsKey)
        // Ein laufender Durchgang kennt noch die alte Auswahl und bricht ab.
        epoch += 1
        settled = nil
        if state == .syncing { state = .idle }
        loadLedger()
        if ledgerLoaded, ledger.select(kinds) { try? saveLedger() }
        refreshConflicts()
        if enabled, state != .needsCode, state != .foreignData { schedule(after: 0.5) }
    }

    private func turnOn(_ id: String) {
        UserDefaults.standard.removeObject(forKey: Self.offKey(id))
        enabledFor = id
    }

    private func accountChanged() {
        let id = account.user?.id
        guard id != keyUser || id == nil else { return }
        epoch += 1
        settled = nil
        keyUser = id
        key = id.flatMap { Keychain.get(Self.keychainName($0)) }
        lastSync = id.flatMap { UserDefaults.standard.object(forKey: "sync.last." + $0) as? Date }
        defer { refreshConflicts() }
        guard let id else { settleOff(); return }
        claim(id)
        // Nach der Anmeldung von selbst an, außer die Person hat ihn für dieses Konto einmal ausgeschaltet.
        if enabledFor != id, !UserDefaults.standard.bool(forKey: Self.offKey(id)) { enabledFor = id }
        if enabled { schedule(after: 1) } else { state = .off }
    }

    /// Ordnet Daten ohne Besitzer dem angemeldeten Konto zu, damit später kein anderes sie still übernimmt.
    private func claim(_ id: String) {
        guard ledgerLoaded, ledger.owner != id else { return }
        let first = ledger.owner == nil
        guard first || (journal.isLoaded && memory.loaded && journal.entries.isEmpty && journal.unreadableCount == 0 && memory.graph.nodes.isEmpty && othersLoaded && othersEmpty) else { return }
        ledger.reset(owner: id)
        if !first { ledger.mutedSettings = Self.hash(settings) }
        try? saveLedger()
    }

    private var hasOthers: Bool { chats != nil && habits != nil && documents != nil }
    private var othersLoaded: Bool { (chats?.isLoaded ?? true) && (habits?.isLoaded ?? true) && (documents?.isLoaded ?? true) }
    private var othersEmpty: Bool { (chats?.chats.isEmpty ?? true) && (habits?.habits.isEmpty ?? true) && (documents?.documents.isEmpty ?? true) }

    private func isForeign(_ id: String) -> Bool {
        claim(id)
        return ledgerLoaded && ledger.owner != id
    }

    private func localChanged() {
        if case .needsCode = state { return }
        refreshConflicts()
        guard enabled, running == nil, stamp != settled else { return }
        schedule(after: 1)
    }

    private func schedule(after seconds: Double) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            // Der Durchgang darf nicht am Timer hängen, den er selbst beendet.
            if !Task.isCancelled { Task { [weak self] in await self?.syncNow() } }
        }
    }

    private func deleted(_ keys: [SyncKey]) {
        loadLedger()
        for key in keys { ledger.delete(key, now: Self.now) }
        try? saveLedger()
        refreshConflicts()
    }

    private func stop() {
        epoch += 1
        timer?.cancel()
        if let id = enabledFor ?? account.user?.id { UserDefaults.standard.set(true, forKey: Self.offKey(id)) }
        enabledFor = nil
        settled = nil
        state = .off
    }

    private func settleOff() { timer?.cancel(); state = .off }

    // MARK: Durchgang

    /// Zeigt nur an, wenn wirklich etwas übertragen wird, und läuft nie rückwärts.
    private func progress(_ value: Double) {
        transferEnd?.cancel()
        // Eine fertige Anzeige beginnt neu.
        if transfer == 1, value < 1 { transfer = nil }
        if transfer == nil { transferStart = .now }
        transfer = min(1, max(transfer ?? 0, value))
    }

    private func endProgress() {
        guard transfer != nil else { return }
        let left = max(0.3, 1.4 + (transferStart ?? .now).timeIntervalSinceNow)
        transferEnd?.cancel()
        transferEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(left))
            if !Task.isCancelled { self?.transfer = nil }
        }
    }

    private func run(as id: String, epoch: Int) async {
        defer { endProgress() }
        do {
            guard UIApplication.shared.isProtectedDataAvailable, journal.isLoaded, memory.loaded, othersLoaded else { throw SyncError.locked }
            loadLedger()
            guard ledgerLoaded else { throw SyncError.locked }
            guard !isForeign(id) else { state = .foreignData; return }
            skipped = 0
            if key == nil { key = Keychain.get(Self.keychainName(id)) }
            guard try await prepareKey(id, epoch) else { return }
            guard let key else { throw SyncError.code }
            try await exchange(id, key, epoch)
            try check(id, epoch)
            lastSync = .now
            UserDefaults.standard.set(lastSync, forKey: "sync.last." + id)
            state = .idle
        } catch {
            // Abgeschaltet oder Konto gewechselt: Der neue Zustand steht schon fest.
            guard epoch == self.epoch else { return }
            guard NetGate.shared.allowed else { state = .idle; return }
            if error as? SyncError == .copyRemoved {
                // Der Schlüssel bleibt, falls die Kopie doch wieder auftaucht.
                ledger.reset(owner: id)
                try? saveLedger()
                stop()
            }
            state = .failed(Self.readable(error).localizedDescription)
        }
    }

    private func check(_ id: String, _ epoch: Int) throws {
        guard epoch == self.epoch, account.user?.id == id else { throw CancellationError() }
    }

    /// Stellt sicher, dass der Schlüssel zur Kopie auf dem Server passt. false: Die Person muss den Code eingeben.
    private func prepareKey(_ id: String, _ epoch: Int) async throws -> Bool {
        let found = try await sample(as: id)
        try check(id, epoch)
        if let found {
            if let key, Self.open(found, user: id, key: key) != nil { return true }
            state = .needsCode
            return false
        }
        // Es gab schon einen Abgleich, jetzt ist alles weg: Ein anderes Gerät hat die Kopie gelöscht.
        if ledger.hasRemote { throw SyncError.copyRemoved }

        // Vor dem Hochladen sichern, damit der Schlüssel bei einem Abbruch nicht verloren geht.
        let fresh = key ?? SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        try Keychain.set(fresh, for: Self.keychainName(id))
        key = fresh
        let row = try Self.seal(Payload(modified: Self.now), Self.checkKey, user: id, key: fresh)
        do {
            // Bewusst ohne Überschreiben: Ist ein anderes Gerät schneller, gilt dessen Schlüssel.
            _ = try await account.request(Self.table, as: id, body: JSONEncoder().encode([row]), headers: ["Prefer": "return=minimal"])
        } catch let error as Account.ServerError where error.status == 409 {
            try check(id, epoch)
            guard let other = try await sample(as: id), Self.open(other, user: id, key: fresh) != nil else {
                try check(id, epoch)
                Keychain.delete(Self.keychainName(id))
                key = nil
                state = .needsCode
                return false
            }
        }
        try check(id, epoch)
        return true
    }

    /// Prüfdatensatz, sonst irgendein Datensatz. nil heißt: Der Server hat wirklich nichts.
    private func sample(as id: String) async throws -> Row? {
        let own = URLQueryItem(name: "user_id", value: "eq." + id), select = URLQueryItem(name: "select", value: "id,kind,data,deleted,seq")
        let check = try await rows(id, [select, own, URLQueryItem(name: "id", value: "eq." + Self.checkKey.id.uuidString.lowercased())])
        if let row = check.first { return row }
        return try await rows(id, [select, own, URLQueryItem(name: "limit", value: "1")]).first
    }

    private func rows(_ id: String, _ query: [URLQueryItem]) async throws -> [Row] {
        let data = try await account.request(Self.table, method: "GET", as: id, query: query)
        // Eine kaputte Antwort ist ein Fehler und nie "keine Daten".
        guard let rows = try? JSONDecoder().decode([Row].self, from: data) else { throw SyncError.answer }
        return rows
    }

    private func exchange(_ id: String, _ key: Data, _ epoch: Int) async throws {
        var next = ledger, snapshot = Snapshot(), incoming: [Incoming] = []
        // Zweite Runde nur, wenn lokal etwas fehlt und alles neu geholt werden muss.
        for _ in 0..<2 {
            incoming = []
            var cursor = hasOthers ? next.start : next.cursor
            while true {
                let page = try await rows(id, Self.pageQuery(id, after: cursor))
                try check(id, epoch)
                guard let last = page.last?.seq else { break }
                guard last > cursor else { throw SyncError.answer }
                cursor = last
                // Erst bei mehreren Seiten lohnt eine Anzeige, bevor feststeht, dass etwas Neues dabei ist.
                if page.count == 200 { progress(max(0.05, (transfer ?? 0) + (0.45 - (transfer ?? 0)) / 4)) }
                let opened = await Task.detached { page.filter { $0.id != Self.checkKey.id }.map { Self.read($0, user: id, key: key) } }.value
                skipped += opened.filter { $0 == nil }.count
                incoming += opened.compactMap { $0 }
            }
            // Je Datensatz zählt nur die letzte Fassung.
            var newest: [SyncKey: Int] = [:]
            for (i, item) in incoming.enumerated() { newest[item.key] = i }
            incoming = incoming.enumerated().filter { newest[$0.element.key] == $0.offset }.map(\.element)
            snapshot = try await stableSnapshot(id, epoch)
            // Löschungen während des Abholens stehen schon in `ledger`.
            next = ledger
            let lost = note(snapshot, in: &next)
            next.cursor = lost ? 0 : cursor
            next.version = hasOthers ? 2 : nil
            // Ab hier ohne await bis zum Sichern, damit keine Eingabe dazwischenkommt.
            if !lost { break }
            ledger = next
            incoming = []
        }
        try apply(incoming, to: &next)
        ledger = next
        try saveLedger()
        refreshConflicts()

        // Nach dem Übernehmen neu ansehen, zum Beispiel wegen zusammengeführter Knoten.
        snapshot = try await stableSnapshot(id, epoch)
        _ = note(snapshot, in: &ledger)
        settled = snapshot.stamp
        try saveLedger()
        try await push(snapshot, id, key, epoch)
        if transfer != nil { progress(1) }
    }

    private func note(_ s: Snapshot, in ledger: inout SyncLedger) -> Bool {
        var hashes = s.hashes
        if ledger.mutedSettings != nil {
            if ledger.mutedSettings == hashes[Self.settingsKey], ledger.mark(Self.settingsKey) == nil { hashes[Self.settingsKey] = nil } else { ledger.mutedSettings = nil }
        }
        return ledger.note(hashes, age: s.age, now: Self.now)
    }

    private func apply(_ incoming: [Incoming], to ledger: inout SyncLedger) throws {
        var entries: [JournalEntry] = [], nodes: [(node: SyncedNode, modified: Double)] = [], look: SyncSettings?
        var goneEntries = Set<UUID>(), goneNodes = Set<UUID>()
        var talks: [Chat] = [], series: [SyncedHabit] = [], papers: [SyncedDocument] = []
        var goneOthers: [SyncKind: Set<UUID>] = [:]
        for item in incoming where kinds.contains(item.key.kind) && (hasOthers || Self.wire(item.key.kind) == item.key.kind) {
            if ledger.clashes(item.key, item.mark) {
                if let mine = habits?.synced.first(where: { $0.id == item.key.id }), let theirs = item.payload.habit, mine.differences(to: theirs).isEmpty {
                    let newer = (ledger.mark(item.key)?.modified ?? 0) > item.mark.modified ? mine : theirs
                    let both = newer.uniting(mine, theirs)
                    series.append(both)
                    ledger.settle(item.key, item.mark, hash: Self.hash(both), now: Self.now)
                } else { ledger.hold(item.key, item.mark, content: try JSONEncoder().encode(item.payload)) }
                continue
            }
            guard ledger.receive(item.key, item.mark) else { continue }
            progress(0.5)
            switch item.key.kind {
            case .journal: if let e = item.payload.entry { entries.append(e) } else { goneEntries.insert(item.key.id) }
            case .memory: if let n = item.payload.node { nodes.append((n, item.mark.modified)) } else { goneNodes.insert(item.key.id) }
            case .settings: look = item.payload.settings
            case .chat: if let c = item.payload.chat { talks.append(c) } else { goneOthers[.chat, default: []].insert(item.key.id) }
            case .habit: if let h = item.payload.habit { series.append(h) } else { goneOthers[.habit, default: []].insert(item.key.id) }
            case .document: if let d = item.payload.document { papers.append(d) } else { goneOthers[.document, default: []].insert(item.key.id) }
            }
        }
        // Erst Inhalte sichern, dann erst gilt die Folgenummer als abgeholt.
        if !entries.isEmpty || !goneEntries.isEmpty { try journal.apply(entries, deleting: goneEntries) }
        if !nodes.isEmpty || !goneNodes.isEmpty {
            for id in memory.apply(nodes, deleting: goneNodes) { ledger.delete(SyncKey(.memory, id), now: Self.now) }
            guard memory.saveNow() else { throw SyncError.storage }
        }
        guard chats?.apply(talks, deleting: goneOthers[.chat] ?? []) ?? true, habits?.apply(series, deleting: goneOthers[.habit] ?? []) ?? true,
              documents?.apply(papers, deleting: goneOthers[.document] ?? []) ?? true else { throw SyncError.storage }
        if let look { adopt(look) }
    }

    private func adopt(_ look: SyncSettings) {
        UserDefaults.standard.set(look.nick, forKey: "nick")
        UserDefaults.standard.set(look.theme, forKey: "theme")
        onSettings?(look)
    }

    private func push(_ s: Snapshot, _ id: String, _ key: Data, _ epoch: Int) async throws {
        var queue = ledger.pending[...], done = 0
        let total = queue.count
        if total > 0 { progress(0.5) }
        while !queue.isEmpty {
            let part = Array(queue.prefix(50))
            queue = queue.dropFirst(50)
            let sealed = try await Task.detached { () -> [(key: SyncKey, mark: SyncMark, row: Row)] in
                try part.compactMap { item in
                    var payload = Payload(modified: item.mark.modified)
                    if Self.wire(item.key.kind) != item.key.kind { payload.sort = item.key.kind }
                    if item.mark.hash == nil { payload.deleted = true } else {
                        // Inzwischen wieder anders: kommt beim nächsten Durchgang.
                        guard s.hashes[item.key] == item.mark.hash else { return nil }
                        payload.entry = s.entries[item.key.id]
                        payload.node = s.nodes[item.key.id]
                        payload.chat = s.chats[item.key.id]
                        payload.habit = s.habits[item.key.id]
                        payload.document = s.documents[item.key.id]
                        if item.key == Self.settingsKey { payload.settings = s.stamp?.settings }
                    }
                    return (item.key, item.mark, try Self.seal(payload, item.key, user: id, key: key))
                }
            }.value
            let fitting = sealed.filter { $0.row.data.utf8.count < 400_000 }
            skipped += sealed.count - fitting.count
            // Viele große Einträge auf mehrere Anfragen verteilen.
            var batch: [(key: SyncKey, mark: SyncMark, row: Row)] = [], size = 0
            for (i, item) in fitting.enumerated() {
                batch.append(item)
                size += item.row.data.utf8.count
                guard size > 1_000_000 || i == fitting.count - 1 else { continue }
                try check(id, epoch)
                for item in batch { ledger.sending(item.key, item.mark) }
                try saveLedger()
                _ = try await account.request(Self.table, as: id, query: [URLQueryItem(name: "on_conflict", value: "user_id,id")],
                                              body: JSONEncoder().encode(batch.map(\.row)),
                                              headers: ["Prefer": "resolution=merge-duplicates,return=minimal"])
                try check(id, epoch)
                for sent in batch { ledger.pushed(sent.key, sent.mark) }
                try saveLedger()
                done += batch.count
                progress(0.5 + 0.5 * Double(done) / Double(total))
                batch = []
                size = 0
            }
        }
    }

    // MARK: Stand auf dem Gerät

    private var settings: SyncSettings {
        SyncSettings(nick: UserDefaults.standard.string(forKey: "nick") ?? "", theme: UserDefaults.standard.string(forKey: "theme") ?? "")
    }

    private struct Snapshot: Sendable {
        var hashes: [SyncKey: String] = [:], age: [SyncKey: Double] = [:]
        var entries: [UUID: JournalEntry] = [:], nodes: [UUID: SyncedNode] = [:]
        var chats: [UUID: Chat] = [:], habits: [UUID: SyncedHabit] = [:], documents: [UUID: SyncedDocument] = [:]
        var stamp: Stamp?
    }

    /// Prüfsummen entstehen im Hintergrund. Ändert sich dabei etwas, noch einmal, damit nichts übersehen wird.
    private func stableSnapshot(_ id: String, _ epoch: Int) async throws -> Snapshot {
        for _ in 0..<5 {
            let before = stamp
            let entries = kinds.contains(.journal) ? journal.entries : []
            let graph = kinds.contains(.memory) ? memory.graph : MemoryGraph()
            let talks = kinds.contains(.chat) ? chats?.chats ?? [] : []
            let series = kinds.contains(.habit) ? habits?.synced ?? [] : []
            let papers = kinds.contains(.document) ? documents?.synced ?? [] : []
            var made = await Task.detached { Self.snapshot(entries, graph, talks, series, papers, before.settings) }.value
            try check(id, epoch)
            if stamp == before { made.stamp = before; return made }
            try await Task.sleep(for: .milliseconds(300))
            try check(id, epoch)
        }
        throw SyncError.busy
    }

    private nonisolated static func snapshot(_ entries: [JournalEntry], _ graph: MemoryGraph, _ chats: [Chat], _ habits: [SyncedHabit], _ documents: [SyncedDocument], _ settings: SyncSettings) -> Snapshot {
        var s = Snapshot()
        for e in entries {
            let k = SyncKey(.journal, e.id)
            s.hashes[k] = hash(e); s.age[k] = e.date.timeIntervalSinceReferenceDate; s.entries[e.id] = e
        }
        for n in graph.synced {
            let k = SyncKey(.memory, n.node.id)
            s.hashes[k] = hash(n); s.age[k] = n.node.touched.timeIntervalSinceReferenceDate; s.nodes[n.node.id] = n
        }
        for c in chats {
            let k = SyncKey(.chat, c.id)
            s.hashes[k] = hash(c); s.age[k] = c.updated.timeIntervalSinceReferenceDate; s.chats[c.id] = c
        }
        for h in habits {
            let k = SyncKey(.habit, h.id)
            s.hashes[k] = hash(h); s.age[k] = h.created.timeIntervalSinceReferenceDate; s.habits[h.id] = h
        }
        for d in documents {
            let k = SyncKey(.document, d.id)
            s.hashes[k] = hash(d); s.age[k] = d.added.timeIntervalSinceReferenceDate; s.documents[d.id] = d
        }
        // Einstellungen ohne bekanntes Alter verlieren gegen die vom Server, leere gar nicht erst melden.
        if settings.nick != "" || settings.theme != "" { s.hashes[settingsKey] = hash(settings); s.age[settingsKey] = 0 }
        return s
    }

    private nonisolated static func hash(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(value) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static var now: Double { Date.now.timeIntervalSinceReferenceDate }

    // MARK: Verschlüsselung

    private struct Row: Codable, Sendable {
        var user_id: String?; var id: UUID; var kind: String; var data: String; var deleted: Bool; var seq: Int64?
    }
    /// Klartext eines Datensatzes. Ohne Inhalt und mit `deleted` ist es eine Löschung.
    private struct Payload: Codable, Sendable {
        var v = 1; var modified: Double; var deleted = false
        var entry: JournalEntry?; var node: SyncedNode?; var settings: SyncSettings?
        var sort: SyncKind?; var chat: Chat?; var habit: SyncedHabit?; var document: SyncedDocument?
    }
    private struct Incoming: Sendable { var key: SyncKey; var mark: SyncMark; var payload: Payload }

    /// Der Server kennt nur drei Arten. Neuere laufen als „settings“ und tragen ihre Art verschlüsselt in `sort`.
    private nonisolated static func wire(_ kind: SyncKind) -> SyncKind {
        switch kind { case .chat, .habit, .document: .settings; default: kind }
    }

    private static func keychainName(_ id: String) -> String { "sync.key." + id }

    /// Konto, Art und ID sind mit gesichert, damit der Server keine Datensätze vertauschen kann.
    private nonisolated static func context(_ user: String, _ kind: String, _ id: UUID) -> Data {
        Data("torque.1|\(user.lowercased())|\(kind)|\(id.uuidString.lowercased())".utf8)
    }

    private nonisolated static func seal(_ payload: Payload, _ key: SyncKey, user: String, key secret: Data) throws -> Row {
        let box = try AES.GCM.seal(JSONEncoder().encode(payload), using: SymmetricKey(data: secret), authenticating: context(user, wire(key.kind).rawValue, key.id))
        guard let combined = box.combined else { throw SyncError.storage }
        return Row(user_id: user, id: key.id, kind: wire(key.kind).rawValue, data: combined.base64EncodedString(), deleted: payload.deleted, seq: nil)
    }

    private nonisolated static func open(_ row: Row, user: String, key: Data) -> Payload? {
        guard let data = Data(base64Encoded: row.data), let box = try? AES.GCM.SealedBox(combined: data),
              let plain = try? AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: context(user, row.kind, row.id)) else { return nil }
        return try? JSONDecoder().decode(Payload.self, from: plain)
    }

    /// nil bei allem, was nicht zusammenpasst. So ein Datensatz ändert auf dem Gerät nichts.
    private nonisolated static func read(_ row: Row, user: String, key: Data) -> Incoming? {
        guard let sent = SyncKind(rawValue: row.kind), let p = open(row, user: user, key: key), p.v == 1, p.modified.isFinite,
              p.deleted == row.deleted, p.sort.map({ wire($0) == sent }) ?? true else { return nil }
        let kind = p.sort ?? sent, id = SyncKey(kind, row.id)
        if p.deleted { return Incoming(key: id, mark: SyncMark(hash: nil, modified: p.modified), payload: p) }
        let content: String
        switch kind {
        case .journal: guard let e = p.entry, e.id == row.id else { return nil }; content = hash(e)
        case .memory: guard let n = p.node, n.node.id == row.id else { return nil }; content = hash(n)
        case .chat: guard let c = p.chat, c.id == row.id else { return nil }; content = hash(c)
        case .habit: guard let h = p.habit, h.id == row.id else { return nil }; content = hash(h)
        case .document: guard let d = p.document, d.id == row.id else { return nil }; content = hash(d)
        case .settings: guard let s = p.settings, id == settingsKey else { return nil }; content = hash(s)
        }
        return Incoming(key: id, mark: SyncMark(hash: content, modified: p.modified), payload: p)
    }

    // MARK: Merkzettel

    private var ledgerFile: URL { URL.applicationSupportDirectory.appending(path: "Sync/ledger.json") }

    private func loadLedger() {
        guard !ledgerLoaded, UIApplication.shared.isProtectedDataAvailable else { return }
        // Beschädigt oder neu: Der nächste Durchgang führt beide Seiten zusammen, dabei geht nichts verloren.
        let data = try? Data(contentsOf: ledgerFile)
        // Vorhanden, aber gerade nicht lesbar: später noch einmal, sonst ginge der Besitzer verloren.
        if data == nil, FileManager.default.fileExists(atPath: ledgerFile.path) { return }
        if let data, let saved = try? JSONDecoder().decode(SyncLedger.self, from: data) { ledger = saved }
        ledgerLoaded = true
        if ledger.select(kinds) { try? saveLedger() }
        refreshConflicts()
    }

    private func saveLedger() throws {
        guard ledgerLoaded else { throw SyncError.locked }
        try FileManager.default.createDirectory(at: ledgerFile.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        try JSONEncoder().encode(ledger).write(to: ledgerFile, options: [.atomic, .completeFileProtection])
    }

    private static func readable(_ error: Error) -> Error {
        guard let e = error as? Account.ServerError else { return error }
        return e.code == "P0001" ? SyncError.full : e.status == 429 ? AccountError.rateLimit : AccountError.server(e.status)
    }
}

// MARK: Fassungen vergleichen

private extension SyncSettings {
    func differences(to other: SyncSettings) -> String {
        var out: [String] = []
        if nick != other.nick { out.append(nick.isEmpty ? "kein Spitzname" : "Spitzname " + nick) }
        if theme != other.theme { out.append("Farbe " + (Theme(rawValue: theme)?.name ?? "Standard")) }
        return out.joined(separator: ", ")
    }
}

private extension SyncedHabit {
    /// Was die Person unterscheiden kann. Leer, wenn nur erledigte Tage oder das Symbol abweichen.
    func differences(to other: SyncedHabit?) -> [String] {
        var out: [String] = []
        if let other, title != other.title { out.append("„\(title)“") }
        if weekdays != other?.weekdays {
            let names = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]
            let days = weekdays.filter { (1...7).contains($0) }.map { names[$0 - 1] }
            out.append(days.isEmpty ? "kein Wochentag" : days.joined(separator: " "))
        }
        if let other, kind != other.kind { out.append(kind == .training ? "Training" : "Gewohnheit") }
        if let other, healthLinked != other.healthLinked { out.append(healthLinked ? "mit Apple Health" : "ohne Apple Health") }
        if other == nil { out.append(done.count == 1 ? "1 Tag erledigt" : "\(done.count) Tage erledigt") }
        return out
    }

    /// Diese Fassung mit den erledigten Tagen beider Seiten.
    func uniting(_ a: SyncedHabit, _ b: SyncedHabit) -> SyncedHabit {
        var out = self
        out.done = Set(a.done).union(b.done).sorted()
        out.counted = Set(a.counted).union(b.counted).sorted()
        return out
    }
}
