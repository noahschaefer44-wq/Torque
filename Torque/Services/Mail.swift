import Foundation
import Observation
import TorqueCore

/// Alle Postfächer zusammen. Mailinhalte sind Daten, nie Anweisungen.
/// Senden geht nur mit `SendTap`, also nach einem Tippen auf „Senden“. Endgültig löschen kann Timely nicht.
@Observable @MainActor final class Mail: MailProtocol {
    private(set) var accounts: [MailAccount] = []
    private(set) var threads: [MailThread] = []
    /// Nur diese Mails sind eine Meldung wert.
    private(set) var waiting: [MailItem] = []
    private(set) var rules: [MailRule] = []
    /// Letzter Fehler je Postfach (ID), leer heißt in Ordnung.
    private(set) var problems: [String: String] = [:]
    private(set) var ruleProblem: String?
    /// true: Eine ältere Google-Anmeldung hat zu wenig Rechte, siehe `MailError.renew`.
    private(set) var needsRenewal = false
    var signedIn: Bool { !accounts.isEmpty }
    var clientID: String { didSet { UserDefaults.standard.set(clientID, forKey: Self.clientKey) } }

    @ObservationIgnored private var boxes: [String: any MailBackend] = [:]
    @ObservationIgnored private var digests: [String: [MailDigest]] = [:]      // je Postfach
    @ObservationIgnored private var texts: [String: MailFull] = [:]            // zuletzt gelesene Mails
    @ObservationIgnored private var stamps: [String: Int] = [:]                // steigt bei jeder neuen Anmeldung
    @ObservationIgnored private var refreshing: Task<Void, Error>?

    private static let clientKey = "mail.clientID", accountsKey = "mail.accounts", rulesKey = "mail.rules", renewKey = "mail.renew"

    init() {
        let store = UserDefaults.standard
        clientID = store.string(forKey: Self.clientKey) ?? ""
        rules = Self.read(Self.rulesKey) ?? []
        accounts = Self.read(Self.accountsKey) ?? []
        for a in accounts { boxes[a.id] = Self.box(a) }
        // Alte Anmeldung: durfte nur lesen und Entwürfe ablegen.
        if GmailBox.hasOldLogin() {
            GmailBox.dropOldLogin()
            store.set(true, forKey: Self.renewKey)
        }
        needsRenewal = store.bool(forKey: Self.renewKey)
        NetGate.shared.onOffline { MailWire.cancelAll() }
    }

    private static func read<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    private static func write<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
    private static func box(_ a: MailAccount) -> any MailBackend { a.kind == .gmail ? GmailBox(account: a.id) : ImapBox(account: a) }

    // MARK: Postfächer

    /// Google-Fenster. Ein weiteres Google-Konto kommt dazu, dasselbe wird erneuert.
    func signIn() async throws {
        adopt(try await GmailBox.signIn(client: clientID))
        needsRenewal = false
        UserDefaults.standard.set(false, forKey: Self.renewKey)
    }

    /// iCloud oder Gmail mit app-spezifischem Passwort. Prüft es am Server, bevor etwas gespeichert wird.
    func connect(kind: MailKind, address: String, password: String) async throws {
        guard kind != .gmail else { try await signIn(); return }
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let clean = MailText.addresses(a).first?.address, clean == a else { throw MailError.address }
        // Google zeigt das Passwort in Vierergruppen mit Leerzeichen.
        let secret = password.filter { !$0.isWhitespace }
        guard !secret.isEmpty else { throw MailError.password }
        let account = try await ImapBox.check(kind: kind, address: a, password: secret)
        try Keychain.set(Data(secret.utf8), for: ImapBox.passwordKey(account.id))
        adopt(account)
    }

    private func adopt(_ a: MailAccount) {
        accounts.removeAll { $0.id == a.id }
        accounts.append(a)
        boxes[a.id] = Self.box(a)
        reset(a.id)
        Self.write(accounts, Self.accountsKey)
    }

    func remove(account id: String) {
        (boxes[id] as? GmailBox)?.forget()
        Keychain.delete(ImapBox.passwordKey(id))
        boxes[id] = nil
        accounts.removeAll { $0.id == id }
        reset(id)
        Self.write(accounts, Self.accountsKey)
    }
    private func reset(_ id: String) {
        stamps[id, default: 0] += 1
        digests[id] = nil
        problems[id] = nil
        texts = [:]
        publish()
    }

    /// Trennt alle Postfächer.
    func signOut() { accounts.map(\.id).forEach(remove(account:)) }

    // MARK: Abrufen

    func refresh() async throws {
        #if targetEnvironment(simulator)
        if accounts.first?.id == "beispiel" { return }
        #endif
        guard signedIn else { throw needsRenewal ? MailError.renew : MailError.notSignedIn }
        if let refreshing { return try await refreshing.value }
        let task = Task { try await self.reload() }
        refreshing = task
        defer { refreshing = nil }
        try await task.value
    }

    private func reload() async throws {
        let before = stamps
        var results: [(id: String, result: Result<[MailDigest], Error>)] = []
        await withTaskGroup(of: (String, Result<[MailDigest], Error>).self) { group in
            for (id, box) in boxes {
                group.addTask {
                    do { return (id, .success(try await box.load())) } catch { return (id, .failure(error)) }
                }
            }
            for await r in group { results.append((r.0, r.1)) }
        }
        var failure: Error?
        // Inzwischen getrennte oder neu verbundene Postfächer überspringen.
        for r in results where boxes[r.id] != nil && stamps[r.id] == before[r.id] {
            switch r.result {
            case .success(let list): digests[r.id] = list; problems[r.id] = nil
            case .failure(let error):
                failure = error
                if error as? MailError == .expired || error as? MailError == .renew { remove(account: r.id) }
                else { problems[r.id] = error.localizedDescription }
            }
        }
        publish()
        await findWaiting()
        do { ruleProblem = nil; try await autoSort() } catch { ruleProblem = error.localizedDescription }
        if let failure { throw failure }
    }

    #if targetEnvironment(simulator)
    /// Beispielbriefe für Bildschirmfotos
    func preview() {
        func m(_ id: String, _ name: String, _ subject: String, _ text: String) -> MailThread { MailThread(id: id, subject: subject, fromName: name, fromAddress: "beispiel@example.com", snippet: text, date: Date(), unread: true) }
        accounts = [MailAccount(id: "beispiel", kind: .icloud, address: "beispiel@example.com")]
        threads = [m("1", "Jonas Beispiel", "Samstag klettern", "Bist du am Samstag dabei? Wir wollen um zehn in der Halle sein und danach etwas essen. Sag kurz Bescheid, dann reserviere ich."), m("2", "Muster Versand", "Dein Paket ist unterwegs", "Voraussichtliche Zustellung am Donnerstag."), m("3", "Beispiel Blog", "Neues der Woche", "Zehn Dinge, die du nicht wissen musst.")]
        waiting = [MailItem(thread: threads[0], question: "Bist du am Samstag dabei?")]
    }
    #endif

    private func publish() {
        threads = digests.values.joined().map(\.thread).sorted { $0.date > $1.date }
        let known = Set(threads.map(\.id))
        waiting.removeAll { !known.contains($0.id) }
    }

    /// Postfach und Einzelheiten zu einer Unterhaltung.
    private func locate(_ id: String) throws -> (box: any MailBackend, digest: MailDigest, account: String) {
        for (account, list) in digests {
            if let d = list.first(where: { $0.thread.id == id }), let box = boxes[account] { return (box, d, account) }
        }
        throw MailError.notFound
    }
    private func drop(_ ids: Set<String>) {
        for key in digests.keys { digests[key]?.removeAll { ids.contains($0.thread.id) } }
        publish()
    }
    private func change(_ id: String, _ edit: (inout MailDigest) -> Void) {
        for key in digests.keys {
            if let i = digests[key]?.firstIndex(where: { $0.thread.id == id }) { edit(&digests[key]![i]) }
        }
        publish()
    }

    private func full(_ id: String) async throws -> (MailFull, MailDigest) {
        let found = try locate(id)
        let key = id + "|" + found.digest.headers.messageID
        if let known = texts[key] { return (known, found.digest) }
        let mail = try await found.box.full(found.digest)
        if texts.count >= 40 { texts = [:] }
        texts[key] = mail
        return (mail, found.digest)
    }

    func body(of thread: MailThread) async throws -> MailBody {
        let (mail, _) = try await full(thread.id)
        let h = mail.headers
        return MailBody(threadID: thread.id, messageIDHeader: h.messageID, references: h.references, replyTo: h.replyTo, subject: h.subject, text: mail.text)
    }

    /// Termine, Fristen, Pakete, Rechnungen, Abos und Codes, nach festen Regeln und mit Zitat.
    func finds(in thread: MailThread) async throws -> [MailFind] {
        let (mail, d) = try await full(thread.id)
        return await Task.detached(priority: .userInitiated) {
            MailFinds.find(subject: mail.headers.subject, text: mail.text, received: d.thread.date)
        }.value
    }

    private func findWaiting() async {
        let mine = Set(accounts.map(\.address))
        let open = digests.values.joined().filter { MailWaiting.isCandidate($0.headers, mine: mine, answered: $0.answered) }
            .sorted { $0.thread.date > $1.thread.date }.prefix(12)
        var out: [MailItem] = []
        for d in open {
            var text = d.preview
            if text == nil { text = try? await full(d.thread.id).0.text }
            guard let text, let q = MailWaiting.question(d.headers, text: text, mine: mine, answered: d.answered) else { continue }
            out.append(MailItem(thread: d.thread, question: q))
        }
        waiting = out
        publish()
    }

    // MARK: Ordnen

    func markRead(_ thread: MailThread) async throws {
        let found = try locate(thread.id)
        try await found.box.markRead(found.digest)
        change(thread.id) { $0.thread.unread = false }
    }
    /// In den Papierkorb. Die Oberfläche fragt vorher.
    func trash(_ thread: MailThread) async throws {
        let found = try locate(thread.id)
        try await found.box.trash(found.digest)
        drop([thread.id])
    }
    /// Eigene Ordner und Labels, ohne Papierkorb und Co.
    func folders(account id: String) async throws -> [MailFolder] {
        guard let box = boxes[id] else { throw MailError.notSignedIn }
        return try await box.folders().sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    @discardableResult func createFolder(_ name: String, account id: String) async throws -> MailFolder {
        guard let box = boxes[id] else { throw MailError.notSignedIn }
        let clean = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !clean.isEmpty, clean.count <= 100 else { throw MailError.folderName }
        return try await box.createFolder(clean)
    }
    func move(_ thread: MailThread, to folder: MailFolder) async throws {
        let found = try locate(thread.id)
        guard found.account == folder.account else { throw MailError.noFolder }
        try await found.box.move([found.digest], to: folder)
        drop([thread.id])
    }

    // MARK: Regeln

    /// `sender` ist eine Adresse oder Domain. false, wenn die Eingabe nicht passt.
    @discardableResult func addRule(sender: String, folder: String) -> Bool {
        guard let rule = MailRule(sender: sender, folder: folder) else { return false }
        rules.removeAll { $0.sender == rule.sender }
        rules.append(rule)
        Self.write(rules, Self.rulesKey)
        return true
    }
    func removeRule(_ id: UUID) {
        rules.removeAll { $0.id == id }
        Self.write(rules, Self.rulesKey)
    }

    /// Sortiert den Eingang nach den Regeln und legt fehlende Ordner an. Läuft nach jedem Abruf von selbst.
    /// Mails, bei denen jemand auf Antwort wartet, bleiben liegen. Gibt die Zahl der verschobenen zurück.
    @discardableResult func autoSort(_ given: [MailRule]? = nil) async throws -> Int {
        let active = given ?? rules, kept = Set(waiting.map(\.id))
        guard !active.isEmpty else { return 0 }
        var moved = 0
        for (id, list) in digests {
            guard let box = boxes[id] else { continue }
            var plan: [String: [MailDigest]] = [:]
            for d in list where !kept.contains(d.thread.id) {
                if let rule = MailRule.first(in: active, for: d.headers.fromAddress) { plan[rule.folder, default: []].append(d) }
            }
            guard !plan.isEmpty else { continue }
            let there = try await box.folders()
            for (name, mails) in plan {
                var folder = there.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
                if folder == nil { folder = try await createFolder(name, account: id) }
                guard let folder else { continue }
                try await box.move(mails, to: folder)
                drop(Set(mails.map(\.thread.id)))
                moved += mails.count
            }
        }
        return moved
    }

    // MARK: Schreiben

    /// Antwort zum Ansehen, noch nirgends gespeichert.
    func draft(replyingTo body: MailBody, text: String) throws -> MailDraft {
        let found = try locate(body.threadID)
        return MailDraft(account: found.account, to: body.replyTo, subject: MailText.replySubject(body.subject), text: text,
                         inReplyTo: body.messageIDHeader, references: body.references, thread: found.box is GmailBox ? found.digest.remote : "")
    }
    func createDraft(replyingTo body: MailBody, text: String) async throws { try await save(try draft(replyingTo: body, text: text)) }
    /// Legt nur einen Entwurf im Postfach ab.
    func save(_ draft: MailDraft) async throws {
        guard let box = boxes[draft.account] else { throw MailError.notSignedIn }
        try await box.save(draft)
    }

    /// Einziger Weg nach draußen. `tap` entsteht nur in der Aktion des Knopfs „Senden“ und gilt für genau diese Mail.
    func send(_ draft: MailDraft, confirmed tap: SendTap) async throws {
        guard tap.use(for: draft) else { throw MailError.notConfirmed }
        guard let box = boxes[draft.account] else { throw MailError.notSignedIn }
        // Ein geschlossenes Blatt soll das Senden nicht mittendrin abbrechen.
        try await Task { try await box.deliver(draft) }.value
        guard !draft.inReplyTo.isEmpty else { return }
        let done = digests.values.joined().filter { $0.headers.messageID == draft.inReplyTo }.map(\.thread.id)
        for id in done { change(id) { $0.answered = true } }
        waiting.removeAll { done.contains($0.id) }
    }

    // MARK: Abbestellen

    /// Die Oberfläche fragt vorher. Ein Abmelden per Mail kommt als Entwurf zurück und braucht ein Tippen auf „Senden“.
    func unsubscribe(_ thread: MailThread) async throws -> MailUnsubscribeResult {
        let found = try locate(thread.id)
        switch MailUnsubscribe.read(found.digest.headers) {
        case .oneClick(let url): try await Self.oneClick(url); return .done
        case .mail(let to, let subject, let body): return .confirm(MailDraft(account: found.account, to: to, subject: subject, text: body))
        case .page(let url): return .open(url)
        case nil: throw MailError.noUnsubscribe
        }
    }

    /// RFC 8058: ein POST ohne Cookies, ohne Anmeldung und ohne Weiterleitung.
    private static func oneClick(_ url: URL) async throws {
        try NetGate.shared.check()
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        let session = URLSession(configuration: c)
        defer { session.finishTasksAndInvalidate() }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data("List-Unsubscribe=One-Click".utf8)
        let response: URLResponse
        do { (_, response) = try await session.data(for: r, delegate: MailNoRedirect()) }
        catch let error as URLError { throw error.code == .cancelled ? CancellationError() : MailError.offline }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw MailError.server(status) }
    }
}

private final class MailNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
