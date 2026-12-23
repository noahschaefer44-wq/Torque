import AVFoundation
import UIKit

/// Kurze, selbst erzeugte Töne plus passende Haptik. Folgt dem Stummschalter.
@MainActor final class Sounds {
    enum Cue: String, CaseIterable { case boot, shift, open, done, warn }
    private var players: [Cue: AVAudioPlayer] = [:]
    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "sounds") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "sounds") }
    }
    init() {
        for c in Cue.allCases {
            guard let url = Bundle.main.url(forResource: c.rawValue, withExtension: "wav") else { continue }
            let p = try? AVAudioPlayer(contentsOf: url)
            p?.volume = 0.5; p?.prepareToPlay()
            players[c] = p
        }
    }
    func play(_ cue: Cue) {
        switch cue {
        case .boot: UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        case .shift: UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        case .open: UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.6)
        case .done: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warn: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
        // Beim Zuhören keinen Ton, sonst hört das Mikrofon ihn mit
        guard enabled, cue != .open else { return }
        if AVAudioSession.sharedInstance().category == .soloAmbient { try? AVAudioSession.sharedInstance().setCategory(.ambient) }
        players[cue]?.currentTime = 0
        players[cue]?.play()
    }
}
