import SwiftUI
import TorqueCore

/// Die Akte: was Slimely nach dem Kennenlernen über dich notiert hat.
struct Dossier: Codable, Equatable {
    var title = ""; var text = ""; var answers = 0; var date = Date()
    var version = 0                  // ältere Fassungen wurden nicht geprüft
    var fingerprint = ""             // Name und Antworten, aus denen der Text entstand
    init(title: String = "", text: String = "", answers: Int = 0, date: Date = Date(), version: Int = 0, fingerprint: String = "") {
        self.title = title; self.text = text; self.answers = answers; self.date = date; self.version = version; self.fingerprint = fingerprint
    }
    /// Ältere Fassungen haben weder Version noch Fingerabdruck.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""; text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        answers = try c.decodeIfPresent(Int.self, forKey: .answers) ?? 0; date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date()
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0; fingerprint = try c.decodeIfPresent(String.self, forKey: .fingerprint) ?? ""
    }
}

extension Conductor {
    // MARK: Akte

    /// Spitzname aus dem Profil, sonst der Vorname aus dem Konto.
    private var humanName: String {
        let own = nick.trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? account.user?.name.split(separator: " ").first.map(String.init) ?? "" : own
    }

    /// Schreibt die Akte neu, wenn sich Name oder Antworten geändert haben. Die KI läuft nur auf dem iPhone oder in einer freigegebenen Cloud.
    func writeDossier(again: Bool = false) async {
        let name = humanName, answers = meet.answers, print = DossierLogic.fingerprint(name: name, answers: answers)
        guard meet.answered > 2, !writingDossier else { return }
        let current = dossier.version == DossierLogic.version && dossier.fingerprint == print
        guard again || !current else { return }
        writingDossier = true; defer { writingDossier = false }
        var found: (title: String, text: String)?
        if brain.canAnswerPersonal {
            for strict in [false, true] where found == nil {
                let p = DossierLogic.prompt(name: name, answers: answers, strict: strict)
                guard let out = try? await brain.completePersonal(system: p.system, prompt: p.prompt, maxTokens: 260) else { break }
                found = DossierLogic.check(out, name: name, answers: answers)
            }
        }
        // Lieber den guten alten Text behalten als ihn durch Bausteine zu ersetzen
        if found == nil, current, !dossier.text.isEmpty { say("Slimely ist nichts Besseres eingefallen."); return }
        guard let new = found ?? DossierLogic.fallback(name: name, answers: answers) else { return }
        dossier = Dossier(title: new.title, text: new.text, answers: meet.answered, date: Date(), version: DossierLogic.version, fingerprint: print)
    }

    // MARK: Quellen des Gedächtnisses

    /// Was außerhalb des Gedächtnisses liegt und trotzdem dazugehört. Wird jedes Mal frisch gelesen und nicht gespeichert.
    func liveNodes() -> [WebNode] {
        let now = Date(), locked = needsKey(.journal)
        var out = MemorySources.appointments(agenda.events.filter { $0.end > now }.map { .init(id: $0.id, title: $0.title, start: $0.start, allDay: $0.isAllDay, location: $0.location) })
        out += links.birthdays.prefix(20).map { b in
            WebNode(live: .birthday, key: b.name, target: b.id, title: "Geburtstag \(b.name)", text: "\(b.name) hat am \(MemorySources.day(b.next)) Geburtstag\(b.turns.map { " und wird \($0)" } ?? "").", touched: now, dates: [b.next])
        }
        let tasks = agenda.reminders.filter { !$0.done }.map { ($0.id, $0.title, $0.due) } + links.todos.map { ($0.id, $0.title, $0.due) }
        out += tasks.prefix(30).map { id, title, due in
            WebNode(live: .task, key: id, target: id, title: String(title.prefix(80)), text: due.map { "Offen, fällig am \(MemorySources.day($0))" } ?? "Offene Aufgabe ohne Datum.", touched: due ?? now, dates: due.map { [$0] } ?? [])
        }
        let names = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]
        out += habits.habits.prefix(15).map { h in
            WebNode(live: .habit, key: h.id.uuidString, target: h.id.uuidString, title: h.title, text: "Serie an \(h.weekdays.sorted().compactMap { names.indices.contains($0 - 1) ? names[$0 - 1] : nil }.joined(separator: ", ")). \(habits.streak(h, now: now)) in Folge.", touched: h.created)
        }
        out += chats.chats.filter { !$0.title.isEmpty && !$0.messages.isEmpty }.prefix(20).map { chat in
            WebNode(live: .chat, key: chat.id.uuidString, target: chat.id.uuidString, title: String(chat.title.prefix(60)), text: String(chat.messages.filter { $0.role == .user }.prefix(3).map { String($0.text.prefix(150)) }.joined(separator: " ")), touched: chat.updated)
        }
        guard !locked else { return out }
        out += documents.documents.prefix(25).map { d in
            WebNode(live: .document, key: d.id.uuidString, target: d.id.uuidString, title: String(d.title.prefix(80)), text: String((d.summary ?? d.text).prefix(500)), touched: d.added, dates: d.findings.compactMap(\.date))
        }
        out += journal.entries.prefix(25).map { e in
            WebNode(live: .journal, key: e.id.uuidString, target: e.id.uuidString, title: String(e.title.prefix(60)), text: String(e.text.prefix(500)), touched: e.date, dates: [e.date])
        }
        return out
    }

    /// Alles, was das Netz braucht. Rechnen darf ein Hintergrundfaden.
    func webParts() -> (graph: MemoryGraph, live: [WebNode], me: UUID?) {
        let name = humanName.isEmpty ? "Du" : humanName, graph = memory.graph
        var live = liveNodes()
        if let known = graph.node(titled: name) { return (graph, live, known.id) }
        guard graph.nodes.contains(where: { $0.source == "Kennenlernen" }) else { return (graph, live, nil) }
        let me = WebNode(live: .person, key: "ich", target: "ich", title: name, text: "Das bist du.", touched: .distantPast)
        live.append(me)
        return (graph, live, me.id)
    }
    func buildWeb() async -> MemoryWeb {
        let p = webParts()
        return await Task.detached(priority: .userInitiated) { MemoryWeb(graph: p.graph, live: p.live, me: p.me) }.value
    }

    /// Erinnerungen zu einer Frage, auch aus Kalender, Dokumenten und Gesprächen und über Verbindungen hinweg.
    func recall(_ asked: String, limit: Int) async -> [MemoryNode] {
        let p = webParts(), open = chat.id.uuidString
        let live = p.live.filter { $0.ref?.id != open }
        return await Task.detached(priority: .userInitiated) {
            MemoryWeb(graph: p.graph, live: live, me: p.me).relevant(to: asked, limit: limit).map {
                MemoryNode(id: $0.id, title: $0.title, kind: MemoryKind(rawValue: $0.kind.rawValue) ?? ($0.dates.isEmpty ? .topic : .event), text: $0.text, touched: $0.touched, source: $0.source)
            }
        }.value
    }

    func openSource(_ ref: LiveRef) {
        switch ref.kind {
        case .appointment, .birthday, .task: open(.day)
        case .habit: open(.habits)
        case .document: open(.documents)
        case .journal: open(.journal)
        case .chat: if let old = chats.chats.first(where: { $0.id.uuidString == ref.id }) { openChat(old) }
        default: open(.system)
        }
    }
}

/// Lässt Slimely Zusammenhänge suchen: auf Knopfdruck alles, sonst still nur neue Einträge.
@Observable @MainActor final class MemoryLinker {
    static let shared = MemoryLinker()
    /// Geprüfte und alle Pakete, nil wenn nichts läuft
    private(set) var progress: (done: Int, total: Int)?
    private(set) var added = 0
    var auto = UserDefaults.standard.object(forKey: "memory.autolink") as? Bool ?? true {
        didSet { UserDefaults.standard.set(auto, forKey: "memory.autolink"); if !auto { waiting?.cancel() } }
    }
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Neuer Eintrag: abwarten, bis Timely nichts anderes zu tun hat.
    func noticed() {
        guard auto else { return }
        waiting?.cancel()
        waiting = Task {
            for _ in 0..<30 {
                try? await Task.sleep(for: .seconds(20))
                if Task.isCancelled { return }
                if isCalm, work == nil { await quietly(); return }
            }
        }
    }
    private var isCalm: Bool {
        let c = Conductor.shared
        return c.state == .idle && !c.meeting && !c.writingDossier && c.brain.canAnswerPersonal && !c.brain.room.isSaving && !c.brain.room.isHalted
    }
    private func quietly() async {
        let c = Conductor.shared, web = await c.buildWeb(), seen = c.memory.graph.checked
        let fresh = web.nodes.filter { !seen.contains($0.id) && ($0.ref == nil || $0.kind == .appointment) }
        for pack in LinkPrompt.batches(fresh: fresh, all: web.nodes).prefix(3) {
            guard isCalm, auto, !Task.isCancelled, await check(pack, quiet: true) != nil else { return }
        }
    }

    /// Alles Ungeprüfte. Ist alles geprüft, noch einmal von vorn.
    func start() {
        guard work == nil else { return }
        let c = Conductor.shared
        guard c.brain.canAnswerPersonal else { c.say("Dafür braucht Slimely eine KI auf dem iPhone oder eine freigegebene Cloud. Beides stellst du in den Einstellungen ein."); return }
        waiting?.cancel(); added = 0; progress = (0, 1)
        work = Task {
            defer { work = nil; progress = nil }
            let web = await c.buildWeb(), seen = c.memory.graph.checked
            let open = web.nodes.filter { !seen.contains($0.id) }
            let packs = LinkPrompt.batches(fresh: open.isEmpty ? web.nodes : open, all: web.nodes)
            guard !packs.isEmpty else { c.say("Es braucht mindestens zwei Einträge."); return }
            var failed = 0
            for (i, pack) in packs.enumerated() {
                progress = (i, packs.count)
                if let n = await check(pack, quiet: false) { added += n } else { failed += 1 }
                if Task.isCancelled { return }
                if failed > 1, added == 0 { break }
            }
            c.sounds.play(.done)
            c.say(failed == packs.count || (failed > 1 && added == 0) ? "Das hat nicht geklappt. Versuch es gleich noch einmal." : added == 0 ? "Nichts Neues gefunden." : added == 1 ? "Eine neue Verbindung." : "\(added) neue Verbindungen.")
        }
    }
    func stop() { work?.cancel() }

    /// Ein Paket. nil bei Fehler oder Abbruch, dann gilt es als ungeprüft.
    private func check(_ pack: [WebNode], quiet: Bool) async -> Int? {
        let c = Conductor.shared, p = LinkPrompt.make(pack)
        let call = Task { try await c.brain.finish(BrainRequest(task: .quick, system: p.system, messages: [ChatTurn(role: .user, text: p.prompt)], maxTokens: 500, personal: true)) }
        // Eine Frage des Nutzers hat immer Vorrang.
        let watch = Task { while quiet, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)); if c.state != .idle { call.cancel(); return } } }
        defer { watch.cancel() }
        let out = await withTaskCancellationHandler { try? await call.value } onCancel: { call.cancel() }
        guard let out, !call.isCancelled, !Task.isCancelled else { return nil }
        return c.memory.suggest(LinkPrompt.parse(out, nodes: pack, now: Date()), checked: pack.map(\.id))
    }
}
