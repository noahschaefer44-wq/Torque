import AVFoundation
import UIKit

/// Verwaltet die eine Audiositzung der App. Listener und Speaker melden sich an und ab,
/// damit keiner dem anderen den Ton abdreht. Läuft auf eigener Warteschlange, weil das Umschalten dauert.
final class AudioSession: @unchecked Sendable {
    enum Use: Hashable { case listening, speaking, recording, playing }
    static let shared = AudioSession()

    let queue = DispatchQueue(label: "torque.audio", qos: .userInitiated)
    private var uses: Set<Use> = []   // nur auf `queue`

    func acquire(_ use: Use) async throws {
        try await onQueue { try self.apply(self.uses.union([use])) }
    }

    func release(_ use: Use) async {
        try? await onQueue { try self.apply(self.uses.subtracting([use])) }
    }

    func onQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    private func apply(_ new: Set<Use>) throws {
        guard new != uses else { return }
        func mic(_ s: Set<Use>) -> Bool { s.contains(.listening) || s.contains(.recording) }
        let session = AVAudioSession.sharedInstance()
        if new.isEmpty {
            uses = []
            try session.setActive(false, options: .notifyOthersOnDeactivation)
        } else if mic(new) {
            if !mic(uses) {
                try session.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP])
                try session.setActive(true)
            }
            uses = new
        } else {
            try session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
            try session.setActive(true)
            uses = new
        }
    }
}

enum Loudness {
    /// RMS in Dezibel, von -52 dB (still) bis -12 dB (laut) auf 0…1
    static func of(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) {
            let sample = samples[index * buffer.stride]
            sum += sample * sample
        }
        let decibels = 10 * log10(max(sum / Float(buffer.frameLength), 1e-10))
        return min(1, max(0, (decibels + 52) / 40))
    }
}

/// Hält den Bildschirm an, solange jemand einen Grund dafür hat (Download, Diktat).
@MainActor enum KeepAwake {
    private static var reasons: Set<String> = []
    static func set(_ reason: String, _ on: Bool) {
        if on { reasons.insert(reason) } else { reasons.remove(reason) }
        UIApplication.shared.isIdleTimerDisabled = !reasons.isEmpty
    }
}
