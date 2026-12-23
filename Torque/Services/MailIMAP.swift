import Foundation
import TorqueCore

/// Ein IMAP-Gespräch. Befehle laufen streng nacheinander, wer es öffnet, benutzt es allein.
final class IMAPSession {
    private let wire: MailWire
    private var reader = MailIMAP.Reader(limit: 4_000_000)
    private var counter = 0
    private(set) var can: Set<String> = []

    private init(_ w: MailWire) { wire = w }

    static func open(host: String, login: String, password: String) async throws -> IMAPSession {
        let s = IMAPSession(MailWire(host: host, port: 993))
        do {
            try await s.wire.open()
            guard let hello = try await s.next(), hello.name == "OK" else { throw MailError.rateLimit }
            let user = try MailIMAP.quote(login), secret = try MailIMAP.quote(password)
            do { _ = try await s.run("LOGIN \(user) \(secret)") } catch let no as Refusal {
                let busy = ["UNAVAILABLE", "INUSE", "LIMIT"].contains(no.code.uppercased())
                throw busy ? MailError.rateLimit : MailError.password
            }
            let answer = try await s.run("CAPABILITY")
            for r in answer where r.name == "CAPABILITY" { s.can.formUnion(r.values.compactMap { $0.string?.uppercased() }) }
            return s
        } catch {
            s.wire.close()
            if error is MailIMAP.Failure { throw MailError.password }
            throw error
        }
    }

    struct Refusal: Error { var code: String }

    /// Antworten ohne Marke bis zur Bestätigung. `literal` folgt erst nach der Freigabe des Servers.
    @discardableResult func run(_ command: String, literal: Data? = nil) async throws -> [MailIMAP.Response] {
        counter += 1
        let tag = "t\(counter)"
        let end = Date().addingTimeInterval(90)
        try await wire.send(Data("\(tag) \(command)\r\n".utf8))
        var out: [MailIMAP.Response] = []
        while let r = try await next() {
            guard Date() < end else { wire.close(); throw MailError.timeout }
            if r.tag == "+" {
                guard let literal else { wire.close(); throw MailError.refused }
                try await wire.send(literal + Data("\r\n".utf8))
            } else if r.tag == tag {
                guard r.name == "OK" else { throw Refusal(code: r.code) }
                return out
            } else {
                if r.name == "BYE" { wire.close(); throw MailError.rateLimit }
                out.append(r)
                guard out.count < 20_000 else { wire.close(); throw MailError.refused }
            }
        }
        throw MailError.offline
    }

    private func next() async throws -> MailIMAP.Response? {
        while true {
            if let r = try reader.next() { return r }
            reader.append(try await wire.receive())
        }
    }

    /// Verabschiedet sich und wartet nicht auf die Antwort.
    func logout() async {
        try? await wire.send(Data("zz LOGOUT\r\n".utf8))
        wire.close()
    }
}

/// iCloud Mail und Gmail mit app-spezifischem Passwort.
struct ImapBox: MailBackend {
    let account: MailAccount

    static func passwordKey(_ id: String) -> String { "mail.password." + id }
    private static func host(_ k: MailKind) -> String { k == .icloud ? "imap.mail.me.com" : "imap.gmail.com" }

    /// Prüft die Zugangsdaten und gibt das Postfach zurück. iCloud will meist nur den Teil vor dem @.
    static func check(kind: MailKind, address: String, password: String) async throws -> MailAccount {
        var logins = [address]
        if kind == .icloud, let local = address.split(separator: "@").first { logins.insert(String(local), at: 0) }
        for (i, login) in logins.enumerated() {
            do {
                let s = try await IMAPSession.open(host: host(kind), login: login, password: password)
                await s.logout()
                return MailAccount(id: kind.rawValue + ":" + address, kind: kind, address: address, login: login)
            } catch MailError.password where i + 1 < logins.count { continue }
        }
        throw MailError.password
    }

    private func password() throws -> String {
        guard let d = Keychain.get(Self.passwordKey(account.id)) else { throw MailError.password }
        return String(decoding: d, as: UTF8.self)
    }

    private func session<T>(_ work: (IMAPSession) async throws -> T) async throws -> T {
        let s = try await IMAPSession.open(host: Self.host(account.kind), login: account.login, password: try password())
        do {
            let result = try await work(s)
            await s.logout()
            return result
        } catch {
            await s.logout()
            if error is IMAPSession.Refusal || error is MailIMAP.Failure { throw MailError.refused }
            throw error
        }
    }

    // MARK: Ordner

    private func boxes(_ s: IMAPSession) async throws -> [MailIMAP.Mailbox] {
        try await s.run("LIST \"\" \"*\"").compactMap(MailIMAP.mailbox).filter(\.selectable)
    }
    /// Öffnet einen Ordner und gibt seine UIDVALIDITY zurück. Ändert sie sich, gelten alte UIDs nicht mehr.
    private func select(_ s: IMAPSession, _ raw: String, readOnly: Bool = false) async throws -> String {
        let answer = try await s.run((readOnly ? "EXAMINE " : "SELECT ") + MailIMAP.quote(raw))
        return answer.first { $0.code.uppercased().hasPrefix("UIDVALIDITY ") }?.code.split(separator: " ").last.map(String.init) ?? ""
    }
    private func inbox(_ s: IMAPSession, for d: MailDigest) async throws -> String {
        guard try await select(s, "INBOX") == d.validity, !d.uids.isEmpty else { throw MailError.notFound }
        return Self.set(d.uids)
    }
    private static func set(_ uids: [UInt32]) -> String { uids.map(String.init).joined(separator: ",") }

    func folders() async throws -> [MailFolder] {
        try await session { s in
            try await boxes(s).filter { ($0.role == .other || $0.role == .archive) && !$0.name.hasPrefix("[G") }
                .map { MailFolder(account: account.id, key: $0.raw, name: $0.name) }
        }
    }

    func createFolder(_ name: String) async throws -> MailFolder {
        try await session { s in
            let all = try await boxes(s)
            if let there = all.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                guard there.role == .other || there.role == .archive else { throw MailError.folderName }
                return MailFolder(account: account.id, key: there.raw, name: there.name)
            }
            let raw = MailIMAP.encodeUTF7(name)
            // Platzhalter und Trennzeichen könnten anderswo etwas anlegen.
            let split = all.first { !$0.delimiter.isEmpty }?.delimiter ?? "/"
            guard !raw.contains(split), !raw.contains("*"), !raw.contains("%") else { throw MailError.folderName }
            let quoted = try MailIMAP.quote(raw)
            do { try await s.run("CREATE " + quoted) } catch is IMAPSession.Refusal { throw MailError.folderName }
            _ = try? await s.run("SUBSCRIBE " + quoted)
            return MailFolder(account: account.id, key: raw, name: name)
        }
    }

    // MARK: Lesen

    func load() async throws -> [MailDigest] {
        try await session { s in
            let validity = try await select(s, "INBOX", readOnly: true)
            let since = MailIMAP.day(Date().addingTimeInterval(-7 * 86_400))
            let found = MailIMAP.search(try await s.run("UID SEARCH UNDELETED SINCE " + since)).sorted().suffix(30)
            guard !found.isEmpty else { return [] }
            let fields = (MailHeaders.wanted + ["MIME-Version", "Content-Type", "Content-Transfer-Encoding"]).joined(separator: " ")
            // PEEK, damit die Mail ungelesen bleibt. Vom Text reicht der Anfang.
            let items = "(UID FLAGS INTERNALDATE BODY.PEEK[HEADER.FIELDS (\(fields.uppercased()))] BODY.PEEK[TEXT]<0.6000>)"
            let mails = try await s.run("UID FETCH \(Self.set(Array(found))) \(items)").compactMap(MailIMAP.fetched)
            let replied = try await answeredIDs(s, since)
            return digests(mails, validity, replied)
        }
    }

    /// Worauf ich in den letzten Tagen geantwortet habe, laut Gesendet-Ordner.
    private func answeredIDs(_ s: IMAPSession, _ since: String) async throws -> Set<String> {
        guard let sent = try await boxes(s).first(where: { $0.role == .sent }) else { return [] }
        _ = try await select(s, sent.raw, readOnly: true)
        let found = MailIMAP.search(try await s.run("UID SEARCH SINCE " + since)).sorted().suffix(80)
        guard !found.isEmpty else { return [] }
        let answer = try await s.run("UID FETCH \(Self.set(Array(found))) (UID BODY.PEEK[HEADER.FIELDS (IN-REPLY-TO REFERENCES)])")
        let heads = answer.compactMap(MailIMAP.fetched).map { MailHeaders(MailMIME.parse($0.header)) }
        return Set(heads.flatMap(\.parents))
    }

    private func digests(_ mails: [MailIMAP.Fetched], _ validity: String, _ replied: Set<String>) -> [MailDigest] {
        let read = mails.map { m in (mail: m, part: MailMIME.parse(m.header + m.body)) }
        let groups = Dictionary(grouping: read) { r -> String in
            let key = MailHeaders(r.part).conversation
            return key.isEmpty ? "uid\(r.mail.uid)" : key
        }
        return groups.compactMap { key, group in
            guard let last = group.max(by: { ($0.mail.date ?? .distantPast, $0.mail.uid) < ($1.mail.date ?? .distantPast, $1.mail.uid) }) else { return nil }
            let h = MailHeaders(last.part)
            let text = MailText.plainText(from: last.part, truncated: true)
            let snippet = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let unread = group.contains { !$0.mail.flags.contains("\\seen") }
            let thread = MailThread(id: account.id + "|" + key, subject: h.subject.isEmpty ? "Ohne Betreff" : h.subject, fromName: h.fromName,
                                    fromAddress: h.fromAddress, snippet: String(snippet.prefix(200)), date: last.mail.date ?? .distantPast, unread: unread)
            let answered = last.mail.flags.contains("\\answered") || replied.contains(h.messageID)
            // Neueste zuletzt, `full` liest die letzte.
            let uids = group.map(\.mail.uid).filter { $0 != last.mail.uid }.sorted() + [last.mail.uid]
            return MailDigest(thread: thread, remote: key, uids: uids, validity: validity, headers: h, preview: text, answered: answered)
        }
    }

    func full(_ d: MailDigest) async throws -> MailFull {
        guard let uid = d.uids.last else { throw MailError.notFound }
        let raw = try await session { s -> Data in
            guard try await select(s, "INBOX", readOnly: true) == d.validity else { throw MailError.notFound }
            // Anhänge stehen hinten, der Text passt fast immer in 600 KB.
            let answer = try await s.run("UID FETCH \(uid) (UID BODY.PEEK[]<0.600000>)")
            guard let mail = answer.compactMap(MailIMAP.fetched).first(where: { $0.uid == uid }) else { throw MailError.notFound }
            return mail.body
        }
        let part = MailMIME.parse(raw)
        return MailFull(headers: MailHeaders(part), text: MailText.plainText(from: part, truncated: raw.count >= 600_000))
    }

    // MARK: Ordnen

    func markRead(_ d: MailDigest) async throws {
        try await session { s in
            let set = try await inbox(s, for: d)
            try await s.run("UID STORE \(set) +FLAGS.SILENT (\\Seen)")
        }
    }
    func trash(_ d: MailDigest) async throws {
        try await session { s in
            guard let bin = try await boxes(s).first(where: { $0.role == .trash }) else { throw MailError.noFolder }
            let set = try await inbox(s, for: d)
            try await shift(s, set, to: bin.raw)
        }
    }
    func move(_ list: [MailDigest], to folder: MailFolder) async throws {
        guard let first = list.first else { return }
        try await session { s in
            var all = first
            all.uids = list.filter { $0.validity == first.validity }.flatMap(\.uids)
            let set = try await inbox(s, for: all)
            try await shift(s, set, to: folder.key)
        }
    }
    /// Verschiebt. Ohne MOVE erst kopieren, und nur nach geglückter Kopie das Original im Eingang entfernen.
    private func shift(_ s: IMAPSession, _ set: String, to raw: String) async throws {
        let target = try MailIMAP.quote(raw)
        if s.can.contains("MOVE") { try await s.run("UID MOVE \(set) \(target)"); return }
        try await s.run("UID COPY \(set) \(target)")
        try await s.run("UID STORE \(set) +FLAGS.SILENT (\\Deleted)")
        // Nur genau diese Mails. Ohne UIDPLUS bleiben sie ausgeblendet stehen, ein blankes EXPUNGE träfe auch andere.
        if s.can.contains("UIDPLUS") { try await s.run("UID EXPUNGE \(set)") }
    }

    // MARK: Schreiben

    private func raw(_ d: MailDraft) throws -> Data {
        do { return try MailText.compose(from: account.address, to: d.to, subject: d.subject, text: d.text, inReplyTo: d.inReplyTo, references: d.references) }
        catch { throw MailError.noRecipient }
    }
    private func append(_ data: Data, to role: MailIMAP.Role, flags: String) async throws {
        try await session { s in
            guard let box = try await boxes(s).first(where: { $0.role == role }) else { throw MailError.noFolder }
            try await s.run("APPEND \(try MailIMAP.quote(box.raw)) (\(flags)) {\(data.count)}", literal: data)
        }
    }
    func save(_ draft: MailDraft) async throws { try await append(raw(draft), to: .drafts, flags: "\\Draft \\Seen") }

    func deliver(_ draft: MailDraft) async throws {
        let data = try raw(draft)
        let to = MailText.addresses(draft.to).map(\.address)
        try await SMTPSender(kind: account.kind).send(data, from: account.address, to: to, password: try password())
        // Gmail legt Gesendetes selbst ab. Scheitert die Kopie, ist die Mail trotzdem raus.
        if account.kind == .icloud { try? await append(data, to: .sent, flags: "\\Seen") }
    }
}

/// Verschickt genau eine Mail. Gmail auf 465 mit TLS von Anfang an, iCloud auf 587 mit STARTTLS.
private final class SMTPSender {
    private let wire: MailWire
    private let greeted: Bool
    private var reader = MailSMTP.Reader()

    init(kind: MailKind) {
        greeted = kind == .icloud        // Die Begrüßung hat dort schon `StartTLS` gelesen.
        wire = kind == .icloud ? MailWire(host: "smtp.mail.me.com", port: 587, startTLS: true) : MailWire(host: "smtp.gmail.com", port: 465)
    }

    func send(_ message: Data, from: String, to: [String], password: String) async throws {
        defer { wire.close() }
        guard !to.isEmpty, to.count <= 50 else { throw MailError.noRecipient }
        try await wire.open()
        if !greeted { try await expect(220, else: .rateLimit) }
        try await say("EHLO [127.0.0.1]", 250, else: .refused)
        try await say("AUTH PLAIN " + MailSMTP.authPlain(user: from, password: password), 235, else: .password)
        try await say("MAIL FROM:<\(from)>", 250, else: .refused)
        for a in to { try await say("RCPT TO:<\(a)>", 250, else: .noRecipient) }
        try await say("DATA", 354, else: .refused)
        do { try await wire.send(MailSMTP.dotStuffed(message)) } catch { throw MailError.unsure }
        let last: MailSMTP.Reply
        do { last = try await reply() } catch { throw MailError.unsure }
        guard last.code == 250 else { throw MailError.refused }
        try? await wire.send(Data("QUIT\r\n".utf8))
    }

    private func say(_ line: String, _ code: Int, else error: MailError) async throws {
        try await wire.send(Data((line + "\r\n").utf8))
        try await expect(code, else: error)
    }
    private func expect(_ code: Int, else error: MailError) async throws {
        let r = try await reply()
        if r.code == 421 || r.code == 454 { throw MailError.rateLimit }
        guard r.code == code || (code == 250 && r.code == 251) else { throw error }
    }
    private func reply() async throws -> MailSMTP.Reply {
        while true {
            do { if let r = try reader.next() { return r } } catch { throw MailError.refused }
            reader.append(try await wire.receive())
        }
    }
}
