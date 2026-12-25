import Foundation
import Observation
import UIKit

/// Live-Gespräch: zuhören, denken, sprechen, wieder zuhören. Kennt weder Listener noch Brain, alles kommt über Closures.
@Observable @MainActor
final class Talk {
    enum Phase: Equatable { case idle, listening, thinking, speaking }

    private(set) var phase = Phase.idle
    /// Gespräch läuft. Kann auch bei `phase == .idle` wahr sein: Dann wartet Slimely auf ein Antippen.
    private(set) var isOn = false
    /// Mikrofontaste wird gehalten
    private(set) var isHolding = false
    private(set) var problem: String?
    /// 0…1, je nach Phase vom Mikrofon oder von der Stimme
    var level: Float {
        switch phase { case .listening: inputLevel(); case .speaking: outputLevel(); case .idle, .thinking: 0 }
    }

    // Verdrahtung
    /// Startet die Aufnahme, die bei Stille selbst endet, und meldet den Endtext.
    @ObservationIgnored var listen: @MainActor (@escaping (String) -> Void) async throws -> Void = { _ in }
    /// Wie `listen`, aber ohne Ende bei Stille, für „Halten zum Sprechen“. Fehlt sie, gilt `listen`.
    @ObservationIgnored var listenHeld: (@MainActor (@escaping (String) -> Void) async throws -> Void)?
    /// Beendet die Aufnahme und lässt den Text noch ankommen.
    @ObservationIgnored var stopListening: @MainActor () -> Void = {}
    @ObservationIgnored var cancelListening: @MainActor () -> Void = {}
    /// Stellt die Frage und kehrt zurück, wenn die Antwort fertig gesprochen ist.
    @ObservationIgnored var ask: @MainActor (String) async throws -> Void = { _ in }
    /// Bricht Denken und Sprechen sofort ab.
    @ObservationIgnored var interrupt: @MainActor () -> Void = {}
    @ObservationIgnored var isSpeaking: @MainActor () -> Bool = { false }
    @ObservationIgnored var inputLevel: @MainActor () -> Float = { 0 }
    @ObservationIgnored var outputLevel: @MainActor () -> Float = { 0 }
    @ObservationIgnored var onPhase: @MainActor (Phase) -> Void = { _ in }

    @ObservationIgnored private var round = 0        // macht verspätete Rückrufe erkennbar
    @ObservationIgnored private var silent = 0       // Aufnahmen ohne Text in Folge
    @ObservationIgnored private var job: Task<Void, Never>?

    init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    // MARK: Bedienung

    func start() {
        guard !isOn else { return }
        isOn = true
        silent = 0
        KeepAwake.set("talk", true)
        hear(held: false)
    }

    func stop() {
        guard isOn else { return }
        halt()
        isOn = false
        isHolding = false
        problem = nil
        KeepAwake.set("talk", false)
        enter(.idle)
    }

    /// Antippen: unterbricht Slimely und hört zu. Beim Zuhören schickt es sofort ab.
    func tap() {
        guard isOn else { start(); return }
        if phase == .listening { stopListening(); return }
        silent = 0
        halt()
        hear(held: false)
    }

    func press() {
        guard !isHolding else { return }
        if !isOn { isOn = true; KeepAwake.set("talk", true) }
        isHolding = true
        silent = 0
        halt()
        hear(held: true)
    }

    func release() {
        guard isHolding else { return }
        isHolding = false
        if phase == .listening { stopListening() }
    }

    // MARK: Ablauf

    private func enter(_ new: Phase) {
        guard new != phase else { return }
        phase = new
        onPhase(new)
    }

    private func halt() {
        round += 1
        job?.cancel()
        job = nil
        switch phase {
        case .listening: cancelListening()
        case .thinking, .speaking: interrupt()
        case .idle: break
        }
    }

    private func hear(held: Bool) {
        round += 1
        let mine = round
        problem = nil
        enter(.listening)
        job = Task {
            do {
                let open = held ? listenHeld ?? listen : listen
                try await open { [weak self] text in
                    guard let self, self.round == mine else { return }
                    self.heard(text)
                }
                // Losgelassen, bevor das Mikrofon offen war
                if held, !isHolding, round == mine { stopListening() }
            } catch {
                guard round == mine, !(error is CancellationError) else { return }
                problem = error.localizedDescription
                enter(.idle)
            }
        }
    }

    private func heard(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            silent += 1
            // Nach zweimal Stille bleibt das Mikrofon zu, bis jemand tippt
            if silent < 2, !isHolding { hear(held: false) } else { round += 1; enter(.idle) }
            return
        }
        silent = 0
        round += 1
        let mine = round
        enter(.thinking)
        job = Task {
            let watcher = Task {
                while !Task.isCancelled {
                    if round == mine, phase == .thinking || phase == .speaking { enter(isSpeaking() ? .speaking : phase) }
                    try? await Task.sleep(for: .milliseconds(80))
                }
            }
            defer { watcher.cancel() }
            do {
                try await ask(text)
                guard round == mine, isOn, !Task.isCancelled else { return }
                hear(held: false)
            } catch {
                guard round == mine, !(error is CancellationError) else { return }
                problem = error.localizedDescription
                enter(.idle)
            }
        }
    }
}
