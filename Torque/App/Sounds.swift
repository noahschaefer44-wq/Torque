import AVFoundation
import UIKit

/// Kurze, selbst erzeugte Töne plus passende Haptik. Folgt dem Stummschalter.
@MainActor final class Sounds {
    enum Cue: String, CaseIterable { case boot, shift, open, done, warn, squish }
    var strength = 0.6      // 0 = keine Haptik
    private var players: [Cue: AVAudioPlayer] = [:]
    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "sounds") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "sounds") }
    }
    init() {
        for c in Cue.allCases {
            guard let url = Bundle.main.url(forResource: c.rawValue, withExtension: "wav") else { continue }
            let p = try? AVAudioPlayer(contentsOf: url)
            p?.volume = 0.22; p?.prepareToPlay()
            players[c] = p
        }
    }
    /// Anlaufen beim Start: nur Vibration, die stärker wird.
    func rumble() {
        guard strength > 0.02 else { return }
        let g = UIImpactFeedbackGenerator(style: .rigid), h = UIImpactFeedbackGenerator(style: .heavy), s = strength
        Task { @MainActor in
            for i in 0..<9 { g.impactOccurred(intensity: s * (0.2 + 0.08 * Double(i))); try? await Task.sleep(for: .milliseconds(95 - i * 6)) }
            h.impactOccurred(intensity: min(1, s * 1.5))
        }
    }
    func play(_ cue: Cue) {
        if strength > 0.02 {
            switch cue {
            case .boot: UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: strength)
            case .shift: UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: strength)
            case .squish: break       // Slimely vibriert selbst
            case .open: UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: strength)
            case .done: UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .warn: UINotificationFeedbackGenerator().notificationOccurred(.warning)
            }
        }
        // Beim Zuhören keinen Ton, sonst hört das Mikrofon ihn mit
        guard enabled, cue != .open else { return }
        if AVAudioSession.sharedInstance().category == .soloAmbient { try? AVAudioSession.sharedInstance().setCategory(.ambient) }
        players[cue]?.currentTime = 0
        players[cue]?.play()
    }
}
