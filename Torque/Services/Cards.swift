import Foundation
import Observation
import TorqueCore
import UIKit

/// Text, aus dem Karten werden sollen.
struct CardSource: Identifiable, Sendable { let id = UUID(); var title: String; var text: String; var origin: String }

/// Stapel mit Lernkarten. Alles liegt auf dem iPhone, eine Datei je Stapel.
@Observable @MainActor final class Cards {
    private(set) var decks: [CardDeck] = []           // neueste zuerst
    private(set) var isLoaded = false
    /// Welcher Abschnitt gerade gelesen wird
    private(set) var making: (done: Int, total: Int)?
    /// Von einem anderen Bereich hergereicht, öffnet auf der Kartenseite gleich das Blatt zum Anlegen
    var pending: CardSource?
    /// Ergebnis des letzten Laufs
    private(set) var report: String?
    private(set) var problem: String?
    @ObservationIgnored private var job: Task<Void, Never>?
    /// An Prüfungen aus dem Kalender erinnern. Ohne Prüfung meldet sich Slimely nie.
    var reminds: Bool { didSet { UserDefaults.standard.set(reminds, forKey: "cards.reminds") } }
    /// Zuordnungen des Nutzers: Termin zu Stapel, nil heißt „ist keine Prüfung“
    private(set) var chosen: [String: UUID?] { didSet { Store.save("cards.chosen", chosen) } }
    /// Tag, an dem der Nutzer genug von Sprüchen hatte
    private(set) var gentleDay: String { didSet { UserDefaults.standard.set(gentleDay, forKey: "cards.gentle") } }

    @ObservationIgnored private let brain: Brain
    @ObservationIgnored private let folder = LocalFiles.folder("Cards")

    init(brain: Brain) {
        self.brain = brain
        reminds = UserDefaults.standard.object(forKey: "cards.reminds") as? Bool ?? true
        chosen = Store.load("cards.chosen", [:])
        gentleDay = UserDefaults.standard.string(forKey: "cards.gentle") ?? ""
        load()
        LocalFiles.whenUnlocked { [weak self] in self?.load() }
    }

    func deck(_ id: UUID) -> CardDeck? { decks.first { $0.id == id } }
    var due: Int { let now = Date(); return decks.reduce(0) { $0 + $1.due(now: now) } }

    // MARK: Ton

    var isGentle: Bool { gentleDay == DayKey.of(Date()) }
    func calmDown() { gentleDay = DayKey.of(Date()) }
    func bringBack() { gentleDay = "" }

    // MARK: Karten machen

    /// Läuft weiter, auch wenn das Blatt zugeht.
    func start(_ source: CardSource, count: Int, into id: UUID?) {
        guard job == nil else { return }
        report = nil; problem = nil
        job = Task {
            defer { job = nil }
            do {
                let made = try await make(from: source.text, title: source.title, source: source.origin, count: count, into: id)
                let new = made.added == 1 ? "1 neue Karte" : "\(made.added) neue Karten"
                report = made.dropped == 0 ? "\(new)." : "\(new). \(made.dropped) \(made.dropped == 1 ? "Vorschlag" : "Vorschläge") verworfen: doppelt oder nicht im Text belegt."
            } catch { if !Task.isCancelled, !(error is CancellationError) { problem = error.localizedDescription } }
        }
    }
    func cancelMaking() { job?.cancel() }
    func dismissReport() { report = nil; problem = nil }

    /// Liest den Text in Abschnitten und behält nur Karten, deren Antwort dort steht. Kommt in einen vorhandenen Stapel oder einen neuen.
    func make(from text: String, title: String, source: String, count: Int, into id: UUID? = nil) async throws -> (deck: UUID, added: Int, dropped: Int) {
        guard making == nil else { throw Problem("Ich mache schon Karten. Eine Sache nach der anderen.") }
        let plain = Untrusted.clean(text, limit: 600_000, lines: true)
        guard plain.count > 80 else { throw Problem("In dem Text steht zu wenig für Karten.") }
        // Kleiner als beim Lesen, damit auch kleine Modelle den Satz zur Antwort wiederfinden
        let sections = Reading.sections(plain, size: 3500), plan = CardMaker.plan(sections: sections.count, cards: count)
        making = (0, plan.count)
        defer { making = nil }
        var known = id.flatMap(deck)?.cards ?? [], fresh: [Flashcard] = [], dropped = 0
        for (i, step) in plan.enumerated() {
            let part = sections[step.section]
            do {
                let out = try await brain.finish(BrainRequest(task: .plan, system: CardMaker.prompt(count: step.count), messages: [ChatTurn(role: .user, text: Untrusted.fenced(part, tag: "lerntext"))],
                                                              maxTokens: 150 + step.count * 110, personal: true))
                try Task.checkCancellation()
                let drafts = CardMaker.parse(out), good = CardMaker.verified(drafts, in: part, known: known)
                dropped += drafts.count - good.count
                known += good; fresh += good
            } catch {
                // Was schon fertig ist, geht durch einen Fehler nicht verloren
                if fresh.isEmpty || Task.isCancelled { throw error }
                break
            }
            making = (i + 1, plan.count)
            if fresh.count >= count { break }
        }
        fresh = Array(fresh.prefix(count))
        guard !fresh.isEmpty else {
            throw Problem(dropped > 0 ? "Keine Karte hat die Prüfung bestanden: Die Antworten standen so nicht im Text. Versuch es mit einer stärkeren KI oder schreib sie selbst." : "Aus dem Text kam keine brauchbare Karte.")
        }
        // Neu lesen: Der Stapel kann sich inzwischen geändert haben
        if let id, var old = deck(id) { old.cards += fresh; try save(old); return (id, fresh.count, dropped) }
        let new = CardDeck(title: title.isEmpty ? "Neuer Stapel" : String(title.prefix(80)), source: source, cards: fresh)
        try save(new)
        return (new.id, fresh.count, dropped)
    }

    // MARK: Verwalten

    func save(_ deck: CardDeck) throws {
        try LocalFiles.write(deck, to: file(deck.id))
        decks = (decks.filter { $0.id != deck.id } + [deck]).sorted { $0.created > $1.created }
    }
    func delete(_ id: UUID) throws {
        do { try FileManager.default.removeItem(at: file(id)) } catch CocoaError.fileNoSuchFile {}
        decks.removeAll { $0.id == id }
        chosen = chosen.filter { $0.value != id }
    }
    func put(_ card: Flashcard, in id: UUID) throws {
        guard var d = deck(id) else { return }
        if let i = d.cards.firstIndex(where: { $0.id == card.id }) { d.cards[i] = card } else { d.cards.append(card) }
        try save(d)
    }
    func remove(_ card: UUID, from id: UUID) throws {
        guard var d = deck(id) else { return }
        d.cards.removeAll { $0.id == card }
        try save(d)
    }

    private func load() {
        guard !isLoaded, let found = LocalFiles.readAll(CardDeck.self, in: folder) else { return }
        isLoaded = true
        decks = (decks + found.filter { f in !decks.contains { $0.id == f.id } }).sorted { $0.created > $1.created }
    }
    private func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".json") }

    // MARK: Prüfungen

    func exams(in events: [DayEvent], now: Date = Date()) -> [Exam] {
        ExamFinder.exams(in: events.map { ($0.id, $0.title, $0.start) }, decks: decks, chosen: chosen, now: now)
    }
    func assign(_ exam: Exam, to deck: UUID?) {
        // Die Kennung endet auf den Beginn des Termins. Vergangenes braucht keine Zuordnung mehr.
        let old = Date().timeIntervalSinceReferenceDate - 86_400
        var next = chosen.filter { pair in pair.key.split(separator: "@").last.flatMap { Double($0) }.map { $0 > old } ?? true }
        next[exam.id] = .some(deck)
        chosen = next
    }

    /// Was Slimely vor Prüfungen schicken möchte. Ob es rausgeht, entscheidet `NoticeBudget`.
    func notices(events: [DayEvent], bite: Int, now: Date = Date()) -> [Notice] {
        guard reminds else { return [] }
        return exams(in: events, now: now).flatMap { exam -> [Notice] in
            guard let id = exam.deck, let d = deck(id) else { return [] }
            let open = d.shaky(on: exam.start)
            guard open > 0 else { return [] }
            return ExamFinder.reminders(for: exam, now: now).map { r in
                let text = DrillLines.reminder(exam: exam.title, deck: d.title, daysLeft: r.daysLeft, open: open, bite: isGentle || Watt.serious(exam.title) ? 0 : bite)
                return Notice(id: "cards.\(exam.id).\(r.daysLeft)", at: r.at, title: text.title, body: text.body, rank: .soon, info: ["kind": "cards", "id": id.uuidString])
            }
        }
    }
    func remind(events: [DayEvent], bite: Int) async { await Signals.shared.plan(["cards": notices(events: events, bite: bite)]) }
}

/// Eine Lernrunde, zum Wischen oder mündlich.
@Observable @MainActor final class Drill {
    enum Step: Equatable { case question, listening, checking, deciding, answer, stopped, done }

    let deckID: UUID
    let aloud: Bool
    private(set) var queue: DrillQueue
    private(set) var step = Step.question
    private(set) var line = ""               // was Slimely gerade sagt
    private(set) var pose = WattPose.suitUp
    private(set) var said = ""               // verstandene Antwort
    private(set) var knew: Bool?
    /// Es geht dem Nutzer nicht gut. Dann ist Schluss mit Sprüchen und mit Abfragen.
    private(set) var needsCare = false
    private(set) var problem: String?

    @ObservationIgnored private let c: Conductor
    @ObservationIgnored private let exam: Date?
    @ObservationIgnored private var undo: (queue: DrillQueue, card: Flashcard)?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var turn = Int.random(in: 0..<12)
    @ObservationIgnored private var seen: Set<UUID> = []
    @ObservationIgnored private var silent = 0
    @ObservationIgnored private var leaving: NSObjectProtocol?

    init(deck: CardDeck, all: Bool, aloud: Bool, exam: Date?, conductor: Conductor) {
        deckID = deck.id; self.aloud = aloud; self.exam = exam; c = conductor
        queue = DrillQueue(deck.cards, now: Date(), all: all)
        // Ging es im Chat eben noch um etwas Ernstes, fängt Slimely nicht mit Spott an
        let recent = conductor.chat.updated.timeIntervalSinceNow > -12 * 3600 ? conductor.chat.messages.suffix(8).map { ChatTurn(role: $0.role, text: $0.text) } : []
        if Watt.isSerious(recent) { conductor.cards.calmDown() }
        if queue.isDone { step = .done } else { comment(.start) }
        if aloud {
            leaving = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.halt() } }
        }
    }

    var card: Flashcard? { queue.current.flatMap { id in c.cards.deck(deckID)?.cards.first { $0.id == id } } }
    var canUndo: Bool { undo != nil && !aloud }

    // MARK: Beide Arten

    /// Speichert die Antwort sofort, jede Karte zählt auch bei Abbruch.
    func mark(_ known: Bool) {
        guard step != .done, let card else { return }
        undo = (queue, card)
        var next = card
        next.memory = FSRS.review(card.memory, known: known, now: Date(), before: exam)
        do { try c.cards.put(next, in: deckID) } catch { problem = error.localizedDescription }
        let again = !known && seen.contains(card.id)
        seen.insert(card.id)
        queue.answer(known)
        knew = known
        if queue.isDone { finish(); return }
        comment(known ? (queue.run >= 3 && queue.run % 3 == 0 ? .run : .right) : again ? .again : .wrong, about: card)
        if !aloud { step = .question }
    }
    func takeBack() {
        guard let undo, !aloud else { return }
        do { try c.cards.put(undo.card, in: deckID) } catch { problem = error.localizedDescription; return }
        queue = undo.queue; self.undo = nil; knew = nil; step = .question; line = "Zurückgenommen. Hab nichts gesehen."; pose = .peek
    }
    func skipDeleted() { if card == nil, let id = queue.current { queue.drop(id); if queue.isDone { finish() } } }

    private func finish() {
        step = .done; knew = nil
        comment(queue.total > 0 && Double(queue.clean) / Double(queue.total) >= 0.7 ? .good : .bad)
    }
    private func comment(_ moment: DrillLines.Moment, about card: Flashcard? = nil) {
        // Kommt auf der Karte selbst Ernstes vor, macht Slimely keine Witze darüber
        let gentle = needsCare || c.cards.isGentle || card.map { Watt.serious($0.front + " " + $0.back) } == true
        turn += 1
        line = DrillLines.pick(moment, bite: c.persona.bite, gentle: gentle, turn: turn)
        guard !gentle else { pose = .listen; return }
        pose = switch moment { case .start: .suitUp; case .right: .sip; case .run, .good: .smirk; case .wrong, .bad: .point; case .again, .pass: .hide; case .unsure: .think; case .silence: .peek }
    }

    // MARK: Mündlich

    func begin() { guard aloud, job == nil, step != .done else { return }; job = Task { await talk() } }

    /// Antwort selbst bewerten, wenn Slimely unsicher ist
    func decide(_ known: Bool) {
        guard step == .deciding else { return }
        decision?(known); decision = nil
    }
    @ObservationIgnored private var decision: ((Bool) -> Void)?
    @ObservationIgnored private var heard: ((String?) -> Void)?

    /// Antippen: nicht weiter vorlesen beziehungsweise fertig geantwortet
    func hurry() { if c.speaker.isSpeaking { c.speaker.stop() } else if step == .listening { c.listener.stop() } }

    func halt() {
        job?.cancel(); job = nil
        if aloud {
            c.speaker.stop()
            if step == .listening { c.listener.cancel() }
            heard?(nil); heard = nil
            decision?(false); decision = nil
            c.state = .idle
        }
        if step != .done { step = .stopped }
    }
    func close() { halt(); if let leaving { NotificationCenter.default.removeObserver(leaving) }; leaving = nil }

    private func talk() async {
        problem = nil
        let opener = line
        var first = true
        while !Task.isCancelled, let card {
            step = .question; said = ""; knew = nil
            await speak(first ? "\(opener) \(card.front)" : card.front)
            first = false
            guard let reply = await listen(to: card) else { break }
            guard !Task.isCancelled else { return }
            switch reply {
            case .stop: pauseTalk(); return
            case .again: continue
            case .silence:
                silent += 1
                comment(.silence)
                if silent > 1 { await speak(line); pauseTalk(); return }
                await speak(line); continue
            case .pass: silent = 0; settle(false, card, moment: .pass)
            case .answer:
                silent = 0
                guard let right = await judge(card) else { return }
                settle(right, card)
            }
            guard !Task.isCancelled else { return }
            if step == .done { await speak("\(knew == false ? "Die Lösung war: \(card.back). " : "")\(line)"); c.state = .idle; job = nil; return }
            step = .answer
            await speak(knew == true ? line : "\(line) Die Lösung: \(card.back)")
        }
        guard !Task.isCancelled else { return }
        if step != .done { pauseTalk() }
        job = nil
    }

    private func settle(_ right: Bool, _ card: Flashcard, moment: DrillLines.Moment? = nil) {
        mark(right)
        knew = right
        if let moment, step != .done { comment(moment, about: card) }
    }
    private func pauseTalk() { c.state = .idle; if step != .done { step = .stopped }; job = nil }

    /// nil, wenn abgebrochen oder wenn es dem Nutzer nicht gut geht
    private func listen(to card: Flashcard) async -> AnswerCheck.Reply? {
        step = .listening
        guard !c.recorder.isOn else { problem = "Es läuft eine Aufnahme. Mündlich geht erst danach."; return nil }
        c.state = .listening
        let text: String? = await withCheckedContinuation { k in
            var open: CheckedContinuation<String?, Never>? = k
            heard = { open?.resume(returning: $0); open = nil }
            Task {
                do { try await c.listener.start(autoStop: true) { [weak self] t in self?.heard?(t); self?.heard = nil } }
                catch { problem = error.localizedDescription; heard?(nil); heard = nil }
            }
        }
        if c.state == .listening { c.state = .idle }
        guard let text, !Task.isCancelled else { return nil }
        said = text
        // Klingt es ernst, steht es aber wörtlich auf der Karte, ist es die Antwort
        if Watt.serious(text), !Watt.serious(card.front + " " + card.back) {
            needsCare = true; c.cards.calmDown()
            line = "Wir hören hier auf. Das Lernen läuft nicht weg. Wenn du reden magst: TelefonSeelsorge, 0800 1110111, kostenlos und rund um die Uhr. In Lebensgefahr die 112."
            pose = .worry; step = .stopped
            await speak(line)
            return nil
        }
        return AnswerCheck.reply(text, expected: card.back)
    }

    private func judge(_ card: Flashcard) async -> Bool? {
        switch AnswerCheck.check(said, against: card.back) {
        case .right: return true
        case .wrong: return false
        case .unsure: break
        }
        step = .checking; c.state = .thinking; pose = .think
        if c.brain.canAnswerPersonal, let verdict = await ask(card) { return Task.isCancelled ? nil : verdict }
        guard !Task.isCancelled else { return nil }
        c.state = .idle
        comment(.unsure, about: card)
        step = .deciding
        c.speaker.speak("\(line) Die Lösung: \(card.back)")
        let answer = await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
            var open: CheckedContinuation<Bool, Never>? = k
            decision = { open?.resume(returning: $0); open = nil }
        }
        c.speaker.stop()
        return Task.isCancelled ? nil : answer
    }

    /// Fragt die KI, wartet aber höchstens zwölf Sekunden. Danach entscheidet der Nutzer.
    private func ask(_ card: Flashcard) async -> Bool? {
        let request = BrainRequest(task: .quick, system: AnswerCheck.judge, messages: [ChatTurn(role: .user, text: AnswerCheck.question(front: card.front, back: card.back, said: TextTools.neutralized(said)))], maxTokens: 12, personal: true)
        let brain = c.brain
        let work = Task { try await brain.finish(request) }
        let alarm = Task { try? await Task.sleep(for: .seconds(12)); work.cancel() }
        defer { alarm.cancel() }
        return await withTaskCancellationHandler { (try? await work.value).flatMap(AnswerCheck.parse) } onCancel: { work.cancel() }
    }

    private func speak(_ text: String) async {
        c.state = .speaking
        c.speaker.speak(text)
        while c.speaker.isSpeaking, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) }
        if c.state == .speaking { c.state = .idle }
    }
}
