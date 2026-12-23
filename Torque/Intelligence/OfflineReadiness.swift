import AVFoundation
import Foundation
import Speech

/// Was ohne Netz schon funktioniert.
struct OfflineReadiness: Equatable, Sendable {
    var model: Bool    // geladenes Modell oder Apple Intelligence
    var speech: Bool   // deutsche Erkennung auf dem Gerät
    var voice: Bool    // deutsche Stimme installiert
    var complete: Bool { model && speech && voice }
}

extension NetGate {
    func readiness() async -> OfflineReadiness {
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "de-DE"))
        // Direkt nach dem Anlegen meldet iOS manchmal kurz noch "nicht verfügbar"
        for _ in 0..<5 where recognizer?.supportsOnDeviceRecognition == false {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let voice = await Task.detached { AVSpeechSynthesisVoice.speechVoices().contains { $0.language.hasPrefix("de") } }.value
        return OfflineReadiness(model: deviceModelReady(), speech: recognizer?.supportsOnDeviceRecognition ?? false, voice: voice)
    }
}
