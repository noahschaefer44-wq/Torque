import Foundation
import TorqueCore

/// iOS beendet Apps, die im Hintergrund die GPU benutzen. Das Tor schließt sich schon, sobald die App
/// nicht mehr aktiv ist (Kontrollzentrum, App-Wechsler), und öffnet beim Zurückkommen wieder.
final class GPUGate: @unchecked Sendable {
    fileprivate let condition = NSCondition()
    fileprivate var isOpen = true

    func set(open: Bool) {
        condition.lock()
        isOpen = open
        condition.broadcast()
        condition.unlock()
    }
}

/// Wie viel Pause nach jedem Rechenschritt. Gilt sofort, auch mitten in einer Antwort.
final class Pace: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = 0.0
    var ratio: Double {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// Kein Abbruch: Die laufende Frage beantwortet ab jetzt ein kleineres Modell.
struct Reroute: Error {}

/// Steuert eine laufende Antwort von außen.
final class RunControl: @unchecked Sendable {
    private let gate: GPUGate
    private let pace: Pace
    // Alles darunter geschützt durch gate.condition
    private var stored: Error?
    private var actions: [Int: @Sendable () -> Void] = [:]
    private var ticket = 0
    private var waited = false
    private var lastSign = Date()
    private var patience = 60.0

    init(gate: GPUGate, pace: Pace = Pace()) { self.gate = gate; self.pace = pace }

    func cancel(_ reason: Error = CancellationError()) {
        gate.condition.lock()
        // Ein echter Abbruch gilt auch, wenn gerade nur gewechselt werden sollte
        if stored == nil || stored is Reroute { stored = reason }
        let all = actions.values
        actions = [:]
        gate.condition.broadcast()
        gate.condition.unlock()
        for run in all { run() }
    }

    /// Für Laufzeiten, die sich nur über einen eigenen Aufruf anhalten lassen. Läuft höchstens einmal, nach einem Abbruch sofort.
    @discardableResult func onCancel(_ run: @escaping @Sendable () -> Void) -> Int {
        gate.condition.lock()
        ticket += 1
        let mine = ticket, late = stored != nil
        if !late { actions[mine] = run }
        gate.condition.unlock()
        if late { run() }
        return mine
    }

    func clearOnCancel(_ ticket: Int) {
        gate.condition.lock()
        actions[ticket] = nil
        gate.condition.unlock()
    }

    /// Steuerung für einen einzelnen Versuch. Endet er vorzeitig, bleibt diese hier für den nächsten frei.
    func leg() -> RunControl { RunControl(gate: gate, pace: pace) }

    // MARK: Lebenszeichen

    /// Ab jetzt darf es höchstens so lange still sein.
    func expect(within seconds: Double) {
        gate.condition.lock()
        patience = seconds; lastSign = Date()
        gate.condition.unlock()
    }
    func touch() {
        gate.condition.lock()
        lastSign = Date()
        gate.condition.unlock()
    }
    /// Solange die App nicht vorne ist, darf es dauern.
    var isOverdue: Bool {
        gate.condition.lock()
        defer { gate.condition.unlock() }
        if !gate.isOpen { lastSign = Date() }
        return stored == nil && Date().timeIntervalSince(lastSign) > patience
    }

    /// Nach einem Wechsel des Modells geht es mit derselben Steuerung weiter. false, wenn inzwischen richtig abgebrochen wurde.
    func acceptReroute() -> Bool {
        gate.condition.lock()
        defer { gate.condition.unlock() }
        guard stored is Reroute else { return false }
        stored = nil
        return true
    }

    var reason: Error? {
        gate.condition.lock()
        defer { gate.condition.unlock() }
        return stored
    }

    /// Mit Pausen gemessene Zeiten sagen nichts über das Tempo des Modells.
    var wasHeldUp: Bool {
        gate.condition.lock()
        defer { gate.condition.unlock() }
        return waited
    }

    /// Wartet, solange die App nicht aktiv ist. Wirft nach einem Abbruch, ohne noch die GPU anzufassen.
    func waitForTurn() throws {
        gate.condition.lock()
        defer { gate.condition.unlock() }
        while !gate.isOpen, stored == nil { waited = true; gate.condition.wait() }
        if let stored { throw stored }
    }

    /// Für den Prompt-Aufbau: der letzte Schritt lässt sich nicht mehr abbrechen, also auch nach einem
    /// Abbruch warten, bis die App wieder vorne ist.
    func waitUntilOpen() {
        gate.condition.lock()
        while !gate.isOpen { waited = true; gate.condition.wait() }
        gate.condition.unlock()
    }

    /// Lässt das iPhone nach einem Rechenschritt durchatmen. Ein Abbruch beendet die Pause sofort.
    func rest(after seconds: TimeInterval) {
        let ratio = pace.ratio
        guard ratio > 0, seconds > 0 else { return }
        let end = Date().addingTimeInterval(min(0.6, seconds * ratio))
        gate.condition.lock()
        waited = true
        while stored == nil, gate.condition.wait(until: end) {}
        gate.condition.unlock()
    }
}

/// Fertige Antwort samt Messwerten, falls sie etwas taugen.
struct Generated: Sendable {
    var text: String
    var stats: RunStats?
}

enum BrainError: LocalizedError, Equatable {
    case missing, background, tooLong, refused, language, busy, noTemplate, appleNotReady, empty, noPrivateModel, noVision, noPrivateVision, badImage, tooHot, saving, stumbled, silent, memory

    var errorDescription: String? {
        switch self {
        case .missing: "Es ist noch keine KI bereit. Lade ein Modell oder schalte Apple Intelligence ein."
        case .background: "Unterbrochen, weil Torque in den Hintergrund ging."
        case .tooLong: "Der Text ist zu lang für das aktive Modell. Kürz ihn oder teil ihn auf."
        case .refused: "Apple Intelligence beantwortet das nicht. Mit einem geladenen Modell geht es vielleicht."
        case .language: "Apple Intelligence unterstützt diese Sprache hier noch nicht."
        case .busy: "Die KI ist gerade überlastet. Versuch es gleich noch mal."
        case .noTemplate: "Das ist ein Basismodell ohne Chatvorlage. Nimm eine Instruct-Variante."
        case .appleNotReady: "Apple Intelligence wird noch geladen. Versuch es später noch mal."
        case .noPrivateModel: "Termine, Mails und Tagebuch bleiben auf dem iPhone. Lade dafür ein Modell, schalte Apple Intelligence ein oder erlaube in den Einstellungen das Teilen mit der Cloud-KI."
        case .noVision: "Gerade kann keine KI Bilder ansehen. Lade Gemma 4 E2B (LiteRT), dann geht es auf dem iPhone. Oder verbinde Gemini oder Claude."
        case .noPrivateVision: "Dieses Bild bleibt auf dem iPhone, dort fehlt aber noch ein Modell dafür. Lade Gemma 4 E2B (LiteRT) oder erlaube das Teilen mit der Cloud-KI."
        case .tooHot: "Das iPhone ist zu heiß. Ich halte an, bis es abgekühlt ist."
        case .saving: "Unter 40 % Akku ohne Ladekabel lasse ich lange Aufgaben liegen. Steck das iPhone an, dann geht es weiter."
        case .stumbled: "Das Modell ist mittendrin ausgestiegen. Versuch es noch mal."
        case .silent: "Die KI hat zu lange geschwiegen. Stell die Frage noch mal oder nimm im Menü ein anderes Modell."
        case .memory: "Der Arbeitsspeicher reicht gerade nicht. Schließ andere Apps oder nimm ein kleineres Modell."
        case .badImage: "Das Bild lässt sich nicht lesen."
        case .empty: "Es kam keine Antwort. Versuch es noch mal."
        }
    }
}

/// Wartet auf das Ergebnis oder auf den Abbruch, je nachdem, was zuerst kommt.
/// Eine Laufzeit, die nicht mehr reagiert, hält so nie die ganze App auf.
@MainActor
func raced<T: Sendable>(_ control: RunControl, _ work: @escaping @MainActor @Sendable () async throws -> T) async throws -> T {
    let once = Once<T>()
    return try await withCheckedThrowingContinuation { continuation in
        once.arm(continuation)
        let task = Task { @MainActor in
            do { once.finish(.success(try await work())) } catch { once.finish(.failure(control.reason ?? error)) }
        }
        let ticket = control.onCancel {
            task.cancel()
            // Meist räumt die Laufzeit in dieser Zeit selbst auf und meldet sich
            DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) { once.finish(.failure(control.reason ?? CancellationError())) }
        }
        Task { await task.value; control.clearOnCancel(ticket) }
    }
}

private final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    func arm(_ new: CheckedContinuation<T, Error>) { lock.withLock { continuation = new } }
    func finish(_ result: Result<T, Error>) {
        let waiting = lock.withLock { defer { continuation = nil }; return continuation }
        waiting?.resume(with: result)
    }
}
