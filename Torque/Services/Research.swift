import Foundation
import Observation
import TorqueCore

/// Gründliche Recherche: suchen, lesen, Aussagen mit wörtlichem Beleg sammeln, Bericht schreiben. Nach jedem Schritt gesichert.
@Observable @MainActor final class Research {
    static let shared = Research()

    struct Page: Codable, Equatable { var number: Int; var title: String; var url: String }
    struct Run: Codable, Identifiable {
        enum Phase: String, Codable { case plan, search, read, write, done }
        var id = UUID()
        var question: String
        var depth: ResearchDepth
        var started = Date()
        var phase = Phase.plan
        var queries: [String] = [], points: [String] = []
        var asked = 0                                      // beantwortete Suchanfragen
        var hits: [ResearchLogic.Candidate] = []
        var queue: [ResearchLogic.Candidate] = []          // noch zu lesen
        var pages: [Page] = []
        var claims: [ResearchClaim] = []
        var dropped = 0, unread = 0
        var seconds = 0.0                                  // reine Arbeitszeit, ohne Pausen durch den Nutzer
        var tools: [String] = []
        var report: ResearchReport?
        var isDone: Bool { phase == .done }
    }

    private(set) var runs: [Run] = []          // neueste zuerst
    private(set) var active: UUID?
    private(set) var line = ""                 // was gerade geschieht
    private(set) var cooling = false
    var problem: String?

    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private let folder = LocalFiles.folder("Research")
    private var brain: Brain { Conductor.shared.brain }
    private var extensions: Extensions { Conductor.shared.extensions }

    private init() { load(); LocalFiles.whenUnlocked { [weak self] in self?.load() } }
    private func load() {
        guard !loaded, let all = LocalFiles.readAll(Run.self, in: folder) else { return }
        runs = all.sorted { $0.started > $1.started }
        loaded = true
    }
    private func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".json") }
    private func keep(_ r: Run) {
        // Während die Arbeit lief, kann der Nutzer sie gelöscht haben
        guard let i = runs.firstIndex(where: { $0.id == r.id }) else { return }
        runs[i] = r
        do { try LocalFiles.write(r, to: file(r.id)) } catch { problem = "Der Zwischenstand ließ sich nicht sichern." }
    }

    /// Suchdienste, die eingerichtet sind. Wikipedia braucht keinen Schlüssel.
    var tools: [WebTool] { [WebTool.brave, .perplexity].filter { extensions.isInstalled($0.rawValue) } + [.wikipedia] }

    /// Wie weit, 0 bis 1
    func progress(_ r: Run) -> Double {
        switch r.phase {
        case .plan: 0.03
        case .search: 0.05 + 0.15 * Double(r.asked) / Double(max(1, r.queries.count))
        case .read:
            0.2 + 0.65 * Double(r.pages.count + r.unread) / Double(max(1, r.pages.count + r.unread + r.queue.count))
        case .write: 0.88
        case .done: 1
        }
    }
    /// Wie lange eine Recherche dieser Tiefe hier zuletzt gedauert hat, in Minuten
    func usual(_ d: ResearchDepth) -> Int? { runs.first { $0.depth == d && $0.isDone }.map { max(1, Int(($0.seconds / 60).rounded())) } }

    // MARK: Steuern

    @discardableResult func start(_ question: String, depth: ResearchDepth) -> UUID {
        let r = Run(question: question.trimmingCharacters(in: .whitespacesAndNewlines), depth: depth)
        runs.insert(r, at: 0)
        keep(r)
        resume(r.id)
        return r.id
    }
    func resume(_ id: UUID) {
        guard let r = runs.first(where: { $0.id == id }), !r.isDone else { return }
        pause()
        problem = nil; active = id
        job = Task { @MainActor in
            KeepAwake.set("research", true)
            do { try await work(r) } catch {
                if !(error is CancellationError), !Task.isCancelled {
                    problem = error as? BrainError == .background ? "Im Hintergrund hält iOS mich an. Der Stand ist gesichert." : error.localizedDescription
                }
            }
            if !Task.isCancelled { active = nil; line = ""; cooling = false; KeepAwake.set("research", false) }
        }
    }
    /// Hält an, der Zwischenstand bleibt.
    func pause() { job?.cancel(); job = nil; active = nil; line = ""; cooling = false; KeepAwake.set("research", false) }
    /// Mit dem, was da ist, gleich zum Bericht
    func finishNow(_ id: UUID) {
        guard var r = runs.first(where: { $0.id == id }), !r.claims.isEmpty, !r.isDone else { return }
        pause()
        r.phase = .write; keep(r); resume(id)
    }
    func delete(_ id: UUID) { if active == id { pause() }; runs.removeAll { $0.id == id }; try? FileManager.default.removeItem(at: file(id)) }

    // MARK: Arbeit

    private func work(_ start: Run) async throws {
        var r = start
        var clock = Date()
        func tick() { r.seconds += Date().timeIntervalSince(clock); clock = Date(); keep(r) }
        let budget = Double(r.depth.minutes) * 60

        if r.phase == .plan {
            line = "Überlege, wonach ich suche"
            // Die Frage ist kein persönlicher Datenbestand. Sie geht ohnehin als Suche ins Netz.
            let out = (try? await ask(ResearchLogic.planSystem(r.depth), "Frage: \(r.question)", tokens: 300, task: .quick)) ?? ""
            try Task.checkCancellation()
            let p = ResearchLogic.queries(from: out, question: r.question, depth: r.depth)
            r.queries = p.queries; r.points = p.points; r.phase = .search
            tick()
        }
        if r.phase == .search {
            var last: Error?
            while r.asked < r.queries.count {
                try Task.checkCancellation()
                let q = r.queries[r.asked]
                line = "Suche: \(q)"
                for tool in tools {
                    do {
                        let found = try await search(tool, q)
                        for (i, h) in found.enumerated() { if let u = h.url { r.hits.append(.init(title: h.title, url: u, snippet: String(h.text.prefix(500)), rank: i)) } }
                        if !found.isEmpty, !r.tools.contains(tool.title) { r.tools.append(tool.title) }
                    } catch {
                        if error is CancellationError || Task.isCancelled { throw CancellationError() }
                        last = error
                    }
                }
                r.asked += 1
                tick()
            }
            r.queue = ResearchLogic.choose(r.hits, question: r.question + " " + r.points.joined(separator: " "), limit: r.depth.pages)
            guard !r.queue.isEmpty else { r.asked = 0; tick(); throw last ?? Problem("Zu dieser Frage habe ich nichts gefunden. Formulier sie anders.") }
            r.phase = .read
            tick()
        }
        if r.phase == .read {
            while let next = r.queue.first {
                try Task.checkCancellation()
                // Ein Siebtel der Zeit bleibt für den Bericht
                if r.seconds > budget * 0.85, !r.claims.isEmpty { break }
                try await cool()
                clock = Date()
                let host = URL(string: next.url)?.host?.replacingOccurrences(of: "www.", with: "") ?? "Seite"
                line = "Lese \(host)"
                try await study(next, &r)
                r.queue.removeFirst()
                tick()
            }
            guard !r.claims.isEmpty else { throw Problem("Auf \(r.pages.count) gelesenen Seiten stand nichts, was sich wörtlich belegen lässt. Frag enger oder nimm ein stärkeres Modell.") }
            r.phase = .write
            tick()
        }
        if r.phase == .write {
            try await cool()
            clock = Date()
            line = "Schreibe den Bericht"
            let room = CloudDesk.room(brain, task: .plan, personal: false)
            let prompt = ResearchLogic.reportPrompt(question: r.question, points: r.points, claims: r.claims, limit: room.characters)
            var out = ""
            do { out = try await ask(ResearchLogic.reportSystem, prompt, tokens: room.cloud ? 3000 : 1000, task: .plan) } catch {
                // Ohne Gliederung bleiben die belegten Aussagen, nach Quellen geordnet
                if error is CancellationError || Task.isCancelled || error as? BrainError == .background { throw error }
            }
            try Task.checkCancellation()
            r.report = ResearchLogic.report(from: out, question: r.question, claims: r.claims, sources: r.pages.map { .init(number: $0.number, title: $0.title, url: $0.url) }, dropped: r.dropped)
            r.phase = .done
            tick()
            Conductor.shared.sounds.play(.done)
        }
    }

    private func ask(_ system: String, _ prompt: String, tokens: Int, task: BrainTask) async throws -> String {
        try await brain.finish(BrainRequest(task: task, system: system, messages: [ChatTurn(role: .user, text: prompt)], maxTokens: tokens, personal: false))
    }

    /// Liest eine Seite und behält nur Aussagen, deren Zitat dort wirklich steht.
    private func study(_ c: ResearchLogic.Candidate, _ r: inout Run) async throws {
        guard let url = URL(string: c.url) else { r.unread += 1; return }
        let page: WebHit
        do { try NetGate.shared.check(); page = try await WebPage.read(url) } catch {
            let e = ExtensionError.from(error)
            if e is CancellationError || Task.isCancelled { throw CancellationError() }
            if e is NetError { throw e }
            r.unread += 1
            return
        }
        let room = CloudDesk.room(brain, task: .plan, personal: false)
        let text = ResearchLogic.passages(page.text, question: r.question, points: r.points, limit: min(12_000, room.characters))
        let number = r.pages.count + 1
        let out = try await ask(ResearchLogic.claimSystem, ResearchLogic.claimPrompt(question: r.question, points: r.points, title: page.title, text: text), tokens: room.cloud ? 1600 : 700, task: .plan)
        try Task.checkCancellation()
        let checked = ResearchLogic.claims(from: out, source: number, text: page.text, firstID: (r.claims.last?.id ?? 0) + 1)
        r.pages.append(Page(number: number, title: page.title, url: page.url ?? c.url))
        r.claims += checked.kept
        r.dropped += checked.dropped
    }

    private func search(_ tool: WebTool, _ query: String) async throws -> [WebHit] {
        try NetGate.shared.check()
        let secret = Keychain.get("extension.\(tool.rawValue).key").map { String(decoding: $0, as: UTF8.self) }
        guard tool == .wikipedia || secret != nil else { throw ExtensionError.keyMissing }
        let reply: HTTPTransfer.Reply
        do { reply = try await HTTPTransfer.load(tool.request(query: WebTool.cleanQuery(query), key: secret ?? ""), limit: 2_000_000) } catch { throw ExtensionError.from(error) }
        if let problem = WebTool.failure(status: reply.status, body: reply.body) { throw problem }
        return try tool.hits(reply.body)
    }

    /// Pausen bei Wärme. Eine Cloud rechnet woanders, da reicht die Notbremse bei „kritisch“.
    private func cool() async throws {
        let cloud = CloudDesk.room(brain, task: .plan, personal: false).cloud
        while true {
            try Task.checkCancellation()
            let level = ProcessInfo.processInfo.thermalState.rawValue
            if cloud, level < 3 { break }
            guard let gap = PowerRules.gap(thermal: level, gear: brain.room.gear, slowed: false) else {
                cooling = true; line = "Pause, das iPhone ist heiß"
                try await Task.sleep(for: .seconds(15))
                continue
            }
            if gap > 0 { cooling = level > 0; line = "Kurze Pause zum Abkühlen"; try await Task.sleep(for: .seconds(gap)) }
            break
        }
        cooling = false
    }
}
