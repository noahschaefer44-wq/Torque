import Foundation
import Observation
import TorqueCore

/// Macht aus gelungenen Gesprächen eigene Skills und holt fremde von GitHub. Übernommen wird immer nur Text.
@Observable @MainActor final class SkillMaker {
    static let shared = SkillMaker()

    /// Gespräch, zu dem Slimely einen Skill vorschlägt. Die Karte dazu steht unter der letzten Antwort.
    private(set) var offer: UUID?
    var draft: SkillDraft?
    private(set) var working = false
    var problem: String?

    /// Ein fremder Skill in der Vorschau
    struct Preview: Identifiable { var item: ExtensionItem; var findings: [SkillCheck.Finding]; var extras: [String]; var id: String { item.id } }
    private(set) var place: SkillPlace?
    private(set) var found: [SkillPlace.Found] = []
    private(set) var isCut = false             // GitHub hat die Liste gekürzt
    var preview: Preview?

    @ObservationIgnored private var job: Task<Void, Never>?
    private var brain: Brain { Conductor.shared.brain }
    private var offered: [String] {
        get { UserDefaults.standard.stringArray(forKey: "skill.offered") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(200)), forKey: "skill.offered") }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        job?.cancel()
        problem = nil; working = true
        job = Task { @MainActor in
            do { try await work() } catch { if !(error is CancellationError), !Task.isCancelled { problem = error.localizedDescription } }
            if !Task.isCancelled { working = false }
        }
    }
    func stop() { job?.cancel(); job = nil; working = false }

    // MARK: Aus einem Gespräch

    /// Nach jeder fertigen Antwort aufrufen. Schlägt je Gespräch höchstens einmal etwas vor.
    func consider(_ chat: Chat) {
        let said = chat.messages.filter { $0.role == .user }.map(\.text), answer = chat.messages.last?.text ?? ""
        if offer != nil, offer != chat.id { offer = nil }
        guard SkillDraft.worth(userTurns: said, answer: answer, offeredBefore: offered.contains(chat.id.uuidString), skillActive: Conductor.shared.extensions.activeSkill != nil) else { return }
        offered.append(chat.id.uuidString)
        offer = chat.id
    }
    func dismissOffer() { offer = nil }

    /// Gespräche können Persönliches enthalten, deshalb gilt hier die Freigabe für die Cloud.
    func makeDraft(from chat: Chat) {
        run { [self] in
            let room = CloudDesk.room(brain, task: .plan, personal: true)
            let turns = chat.messages.map { (fromUser: $0.role == .user, text: $0.text) }
            let out = try await brain.finish(BrainRequest(task: .plan, system: SkillDraft.system, messages: [ChatTurn(role: .user, text: SkillDraft.prompt(turns, limit: min(9000, room.characters)))], maxTokens: 900, personal: true))
            try Task.checkCancellation()
            guard let made = SkillDraft(from: out) else { throw Problem("Daraus wurde keine brauchbare Anleitung. Du kannst sie selbst schreiben.") }
            draft = made
        }
    }
    func save(_ d: SkillDraft) async throws {
        let name = Untrusted.clean(d.name, limit: 60), steps = Untrusted.clean(d.steps, limit: 20_000, lines: true)
        guard !name.isEmpty, steps.count > 10 else { throw Problem("Ein Skill braucht einen Namen und eine Anleitung.") }
        // Das Präfix verlangt der Store für alles, was nicht mitgeliefert ist
        let item = ExtensionItem(id: "import.eigen." + UUID().uuidString, kind: .skill, name: name, summary: Untrusted.clean(d.summary, limit: 400), symbol: "wrench.and.screwdriver", needsKey: false, keyURL: nil,
                                 worksOffline: true, note: "Aus einem deiner Gespräche gemacht. Liegt nur auf diesem iPhone.", instructions: steps, url: nil)
        try await Conductor.shared.extensions.install(item, key: nil)
        draft = nil; offer = nil
    }

    // MARK: Von GitHub

    func look(at address: String) {
        place = nil; found = []; preview = nil; isCut = false
        run { [self] in
            guard let p = SkillPlace(address) else {
                // Keine GitHub-Adresse: eine einzelne SKILL.md von woanders
                let item = try await Conductor.shared.extensions.previewSkill(from: address)
                preview = Preview(item: item, findings: SkillCheck.findings(in: item.instructions ?? ""), extras: [])
                return
            }
            if p.single { place = p; try await show(p, SkillPlace.Found(path: p.path, extras: [])); return }
            let list = try await tree(p)
            place = list.place; found = list.found; isCut = list.cut
            if found.isEmpty { throw Problem("In diesem Projekt liegt keine SKILL.md.") }
            if found.count == 1 { try await show(list.place, found[0]) }
        }
    }
    func open(_ f: SkillPlace.Found) { guard let place else { return }; run { [self] in try await show(place, f) } }

    private func tree(_ p: SkillPlace) async throws -> (place: SkillPlace, found: [SkillPlace.Found], cut: Bool) {
        var last: Error = ExtensionError.notFound
        // Kennt GitHub „HEAD“ hier nicht, helfen die zwei üblichen Namen des Hauptzweigs
        for ref in p.ref == "HEAD" ? ["HEAD", "main", "master"] : [p.ref] {
            var place = p; place.ref = ref
            guard let url = place.treeURL else { throw ExtensionError.address }
            do {
                let data = try await fetch(url, limit: 8_000_000)
                let r = try place.skills(in: data)
                return (place, r.found, r.cut)
            } catch let error as ExtensionError where error == .notFound { last = error }
        }
        throw last
    }
    private func show(_ p: SkillPlace, _ f: SkillPlace.Found) async throws {
        guard let url = p.rawURL(f.path) else { throw ExtensionError.address }
        let data = try await fetch(url, limit: SkillFile.maxBytes)
        let item = try SkillFile.parse(data, from: url)
        // Geprüft wird die Rohfassung, damit auch Unsichtbares auffällt
        preview = Preview(item: item, findings: SkillCheck.findings(in: String(decoding: data, as: UTF8.self)), extras: f.extras)
    }
    private func fetch(_ url: URL, limit: Int) async throws -> Data {
        try NetGate.shared.check()
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue("Timely/1.0", forHTTPHeaderField: "User-Agent")
        if url.host == "api.github.com" { request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept") }
        let reply: HTTPTransfer.Reply
        do { reply = try await HTTPTransfer.load(request, limit: limit) } catch { throw ExtensionError.from(error) }
        switch reply.status {
        case 200: return reply.body
        case 403, 429: throw Problem("GitHub lässt ohne Anmeldung nur 60 Abfragen je Stunde zu. Versuch es später noch einmal.")
        case 404, 409, 422: throw ExtensionError.notFound
        case 300..<400: throw Problem("Das Projekt ist umgezogen. Nimm die neue Adresse.")
        case 500...: throw ExtensionError.server(reply.status)
        default: throw ExtensionError.answer
        }
    }
    func install(_ p: Preview) async throws { try await Conductor.shared.extensions.install(p.item, key: nil) }
    func isInstalled(_ f: SkillPlace.Found) -> Bool { place?.rawURL(f.path).map { Conductor.shared.extensions.isInstalled("import." + $0.absoluteString) } ?? false }
}
