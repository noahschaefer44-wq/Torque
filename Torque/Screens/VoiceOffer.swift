import AVFoundation
import SwiftUI

/// Laden, Fortschritt, Anhalten. Steht im Angebot beim Start und in den Einstellungen.
struct VoiceLoad: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        let pack = WattVoicePack.shared
        VStack(alignment: .leading, spacing: 10) {
            switch pack.state {
            case .loading(let f):
                HStack { Text("\(Int(f * 100)) %").font(.wide(20)).monospacedDigit().contentTransition(.numericText()); Spacer(); Text("von 400 MB").font(.small).foregroundStyle(Ink.secondary) }.foregroundStyle(Ink.primary)
                Meter(fraction: f).animation(.quick, value: f)
                HStack { Text("Lass Torque dabei offen.").font(.small).foregroundStyle(Ink.secondary); Spacer(); ActionButton(title: "Anhalten") { pack.cancel() } }
            case .ready, .active:
                HStack(spacing: 10) { Lamp(on: true); Text("Ist da. Ab jetzt rede ich selbst.").font(.read).foregroundStyle(Ink.primary) }
            case .absent, .failed:
                if case .failed(let why) = pack.state { Text(why).font(.small).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true) }
                ActionButton(title: "Watts Stimme laden, 400 MB", filled: true) { pack.load() }
            }
        }
    }
}

/// Einmaliges Angebot nach dem Start, auch für alle, die Torque schon eingerichtet haben.
struct VoiceOffer: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State private var sample = Sample()
    private var done: Bool { WattVoicePack.shared.isReady }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                WattFigure(pose: sample.playing ? .talk : done ? .smirk : .idle, level: sample.playing ? { sample.level } : nil).frame(width: 170, height: 214).frame(maxWidth: .infinity)
                Text(done ? "So. Jetzt klinge ich wie ich." : "Die Stimme von vorhin war nicht meine.").font(.wide(24)).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true)
                if !done {
                    Text("Meine eigene lädst du einmal, am besten im WLAN. Danach spreche ich ohne Netz, und nichts davon verlässt das iPhone.").font(.read).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
                    ActionButton(title: sample.playing ? "Still" : "Erst anhören", icon: sample.playing ? "stop.fill" : "play.fill") { sample.toggle() }
                }
                VoiceLoad()
                Button(done ? "Fertig" : loading ? "Im Hintergrund weiterladen" : "Später, unter Einstellungen, Stimme") { dismiss() }.font(.ui(16, .medium)).foregroundStyle(Ink.secondary).frame(minHeight: 44)
            }.padding(.horizontal, 24).padding(.top, 30).padding(.bottom, 16).animation(.torque, value: WattVoicePack.shared.state)
        }
        .scrollBounceBehavior(.basedOnSize)
        .buttonStyle(PressStyle())
        .onDisappear { sample.stop() }
        .onChange(of: done) { if done { sample.stop(); c.speaker.speak("Watt hier. Die Leitung steht.") } }
    }
    private var loading: Bool { if case .loading = WattVoicePack.shared.state { true } else { false } }

    /// Die Hörprobe liegt in der App, damit man vor dem Laden weiß, was man bekommt.
    @Observable @MainActor final class Sample {
        private(set) var playing = false
        @ObservationIgnored private var player: AVAudioPlayer?
        @ObservationIgnored private var watch: Task<Void, Never>?
        var level: Float { guard let player else { return 0 }; player.updateMeters(); return min(1, max(0, (player.averagePower(forChannel: 0) + 42) / 34)) }
        func toggle() { if playing { stop() } else { start() } }
        private func start() {
            guard let url = Bundle.main.url(forResource: "watt-probe", withExtension: "m4a"), let p = try? AVAudioPlayer(contentsOf: url) else { return }
            p.isMeteringEnabled = true
            player = p; playing = true
            watch = Task {
                try? await AudioSession.shared.acquire(.playing)
                guard !Task.isCancelled else { return }
                p.play()
                while p.isPlaying, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
                if !Task.isCancelled { stop() }
            }
        }
        func stop() {
            guard playing else { return }
            playing = false
            player?.stop(); player = nil
            watch?.cancel(); watch = nil
            Task { await AudioSession.shared.release(.playing) }
        }
    }
}

/// Wartet, bis nichts anderes auf dem Bildschirm liegt, und bietet die Stimme dann genau einmal an.
struct VoiceDoor: ViewModifier {
    @Environment(Conductor.self) private var c
    @State private var open = false
    private var free: Bool {
        c.welcomed && c.booted && !c.greeting && !c.meeting && !c.touring && c.outgoing == nil && c.deep == nil && !c.needsKey(.home) && c.persona.speaks
            && !WattVoicePack.shared.offered && !WattVoicePack.shared.isReady && NetGate.shared.hasNetwork && !NetGate.shared.offlineMode
    }
    func body(content: Content) -> some View {
        content
            .background {
                Color.clear.sheet(isPresented: $open) {
                    VoiceOffer().environment(c).environment(\.accent, c.accent)
                        .presentationDetents([.fraction(0.82), .large]).presentationDragIndicator(.visible).presentationBackground(Color(red: 0.045, green: 0.04, blue: 0.035)).presentationCornerRadius(28)
                }
            }
            .task(id: free) {
                guard free, UserDefaults.standard.string(forKey: "show") == nil else { return }
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, free, c.state == .idle else { return }
                WattVoicePack.shared.offered = true
                open = true
            }
    }
}
