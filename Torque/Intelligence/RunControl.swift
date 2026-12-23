import Foundation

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

/// Steuert eine laufende Antwort von außen.
final class RunControl: @unchecked Sendable {
    private let gate: GPUGate
    private var stored: Error?   // geschützt durch gate.condition

    init(gate: GPUGate) { self.gate = gate }

    func cancel(_ reason: Error = CancellationError()) {
        gate.condition.lock()
        if stored == nil { stored = reason }
        gate.condition.broadcast()
        gate.condition.unlock()
    }

    var reason: Error? {
        gate.condition.lock()
        defer { gate.condition.unlock() }
        return stored
    }

    /// Wartet, solange die App nicht aktiv ist. Wirft nach einem Abbruch, ohne noch die GPU anzufassen.
    func waitForTurn() throws {
        gate.condition.lock()
        defer { gate.condition.unlock() }
        while !gate.isOpen, stored == nil { gate.condition.wait() }
        if let stored { throw stored }
    }

    /// Für den Prompt-Aufbau: der letzte Schritt lässt sich nicht mehr abbrechen, also auch nach einem
    /// Abbruch warten, bis die App wieder vorne ist.
    func waitUntilOpen() {
        gate.condition.lock()
        while !gate.isOpen { gate.condition.wait() }
        gate.condition.unlock()
    }
}

enum BrainError: LocalizedError, Equatable {
    case missing, background, tooLong, refused, language, busy, noTemplate, appleNotReady, empty, noPrivateModel, noVision, noPrivateVision, badImage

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
        case .noVision: "Bilder versteht gerade nur eine Cloud-KI. Verbinde in den Einstellungen Gemini oder Claude und wähl sie aus."
        case .noPrivateVision: "Auf dem iPhone kann noch kein Modell Bilder ansehen. Erlaube in den Einstellungen das Teilen mit der Cloud-KI, dann geht es."
        case .badImage: "Das Bild lässt sich nicht lesen."
        case .empty: "Es kam keine Antwort. Versuch es noch mal."
        }
    }
}
