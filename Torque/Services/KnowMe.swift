import Foundation
import Observation
import TorqueCore

/// Kennenlern-Quiz. Der Verlauf liegt nur auf dem Gerät, Merksätze gehen über `MemoryProtocol.merge` ins Gedächtnis.
@Observable @MainActor final class KnowMe {
    private(set) var answers: [KnowMeAnswer] = []
    private var extra: [KnowMeQuestion] = []        // geprüfte Fragen der KI
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private let file = LocalFiles.folder("KnowMe").appending(path: "antworten.json")

    var answered: Int { answers.count }

    init() {
        load()
        LocalFiles.whenUnlocked { [weak self] in self?.load() }
    }

    private func load() {
        guard !isLoaded else { return }
        switch LocalFiles.read([KnowMeAnswer].self, at: file) {
        case .locked: return
        case .missing: break
        case .value(let found): answers = KnowMeLogic.latest(found + answers)
        }
        isLoaded = true
    }

    /// nil heißt: Mit `followUps` und `add` neue Fragen von der KI holen.
    func next() -> QuizQuestion? {
        (KnowMeLogic.next(after: answers) ?? extra.first).map { QuizQuestion(text: $0.text, options: $0.options, topic: $0.topic) }
    }

    /// Merkt die Antwort im Verlauf, je Frage nur die letzte, und gibt den Merksatz zurück. Eine leere Antwort überspringt die Frage.
    func answer(_ q: QuizQuestion, _ text: String) -> MemoryDraft? {
        let item = KnowMeAnswer(question: KnowMeQuestion(text: q.text, options: q.options, topic: q.topic), answer: text)
        answers = KnowMeLogic.latest(answers + [item])
        extra.removeAll { $0.text == q.text }
        save()
        return KnowMeLogic.fact(from: item)
    }

    /// Auftrag für Folgefragen. Enthält persönliche Antworten, also nur mit `completePersonal` oder `personal: true` schicken.
    func followUps() -> (system: String, prompt: String) { KnowMeLogic.prompt(for: answers) }

    /// Hängt geprüfte Fragen aus der KI-Antwort an. Bleibt `next()` danach nil, war nichts Brauchbares dabei.
    func add(_ output: String) {
        let known = Set(extra.map(\.text))
        extra += KnowMeLogic.parse(output, asked: answers).filter { !known.contains($0.text) }
    }

    func reset() { answers = []; extra = []; save() }

    private func save() { if isLoaded { try? LocalFiles.write(answers, to: file) } }
}
