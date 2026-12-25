import AVFoundation
import Observation

/// Liest Antworten vor: mit Slimelys eigener Stimme, und solange die nicht geladen ist, mit der besten Männerstimme von iOS.
@Observable @MainActor
final class Speaker: SpeakerProtocol {
    /// Setzt der Conductor. Steuert hier nur das Knacken, ob überhaupt gesprochen wird, prüft er selbst.
    var persona = Persona()
    private(set) var level: Float = 0
    private(set) var isSpeaking = false
    /// Installierte deutsche Stimmen, beste zuerst
    var voices: [(id: String, name: String)] { VoiceShelf.shared.voices.map { ($0.id, $0.name) } }

    /// `nil` nimmt automatisch die beste Stimme.
    var voiceID: String? {
        get { VoiceShelf.shared.chosen }
        set { VoiceShelf.shared.chosen = newValue }
    }

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private let events = SpeechEvents()
    @ObservationIgnored private var pending: [AVSpeechUtterance] = []   // in Sprechreihenfolge, die erste läuft
    @ObservationIgnored private var waiting: [AVSpeechUtterance] = []   // bis die Audiositzung steht
    @ObservationIgnored private var sessionReady = false
    @ObservationIgnored private var generation = 0

    // Funk
    @ObservationIgnored private var radioVoice: RadioVoice?
    @ObservationIgnored private var onRadio = false        // diese Antwort läuft über den eigenen Abspieler
    @ObservationIgnored private var own = false            // und zwar mit Slimelys eigener Stimme
    @ObservationIgnored private var ownFailures = 0
    @ObservationIgnored private var signingOff: Date?
    @ObservationIgnored private var reroutes = 0
    @ObservationIgnored private var radioFailures = 0      // nach zwei Ausfällen bis zum Neustart direkt über iOS

    // Mitsprechen beim Streamen
    @ObservationIgnored private var streamed = ""
    @ObservationIgnored private var spokenSentences = 0
    @ObservationIgnored private var streamOpen = false
    @ObservationIgnored private var muted = false

    // Hüllkurve
    @ObservationIgnored private var target: Float = 0
    @ObservationIgnored private var lastActivity = Date()
    @ObservationIgnored private var ticker: Task<Void, Never>?

    init() {
        events.report = { [weak self] event in self?.handle(event) }
        synthesizer.delegate = events
        radioVoice = RadioVoice { [weak self] event in Task { @MainActor in self?.handle(event) } }
        observeSystem()
    }

    // MARK: Sprechen

    func speak(_ text: String) {
        silence()
        endStream()
        say(TextTools.sentences(in: TextTools.stripThinking(text), finished: true))
    }

    func feed(_ full: String, finished: Bool) {
        if !continues(with: full, finished: finished) {
            silence()
            endStream()
        }
        if full.count > streamed.count { streamed = full }
        streamOpen = !finished
        lastActivity = Date()
        if !muted {
            let sentences = TextTools.sentences(in: TextTools.stripThinking(streamed), finished: finished)
            if sentences.count > spokenSentences {
                say(Array(sentences[spokenSentences...]))
                spokenSentences = sentences.count
            }
        }
        if finished { endStream() }
    }

    /// Slimelys Stimme schon laden, während die KI noch nachdenkt.
    func warm() { if ownFailures < 2, VoiceShelf.shared.usesOwn { VoiceEngine.shared.warm() } }

    func stop() {
        // Der Rest einer noch laufenden Antwort bleibt auch stumm
        muted = streamOpen
        silence()
    }

    /// Gleiche Antwort wie bisher? Am Ende darf nur Leerraum fehlen, sonst ist es eine neue.
    private func continues(with full: String, finished: Bool) -> Bool {
        if full.hasPrefix(streamed) { return true }
        guard streamed.hasPrefix(full) else { return false }
        return finished || streamed.dropFirst(full.count).allSatisfy(\.isWhitespace)
    }

    private func endStream() {
        streamed = ""
        spokenSentences = 0
        streamOpen = false
        muted = false
    }

    private func silence() {
        generation += 1
        guard isSpeaking else { return }
        pending = []
        synthesizer.stopSpeaking(at: .immediate)
        finishSpeaking()
    }

    private func say(_ sentences: [String]) {
        let voice = VoiceShelf.shared.voice
        // Der Wechsel gilt ab der nächsten Antwort, nicht mitten im Satz
        if !isSpeaking {
            onRadio = radioFailures < 2
            own = onRadio && ownFailures < 2 && VoiceShelf.shared.usesOwn
            reroutes = 0
        }
        for sentence in sentences {
            let text = TextTools.speakable(sentence)
            guard !text.isEmpty else { continue }
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = voice
            utterance.postUtteranceDelay = 0.05
            pending.append(utterance)
            signingOff = nil
            if sessionReady { utter(utterance) } else { waiting.append(utterance) }
        }
        guard !pending.isEmpty, !isSpeaking else { return }
        isSpeaking = true
        lastActivity = Date()
        startTicker()
        let mine = generation
        Task {
            // Scheitert die Sitzung (z. B. Anruf), versucht die Stimme es trotzdem
            try? await AudioSession.shared.acquire(.speaking)
            guard mine == generation else { return }
            sessionReady = true
            let queued = waiting
            waiting = []
            for utterance in queued { utter(utterance) }
        }
    }

    private func utter(_ utterance: AVSpeechUtterance) {
        if onRadio, let radioVoice { radioVoice.play(utterance, run: generation, own: own, clicks: persona.radio) } else { synthesizer.speak(utterance) }
    }

    /// Spricht alles noch Offene neu, der laufende Satz beginnt von vorn. iOS nimmt dieselbe Äußerung nicht zweimal an.
    private func replay(onRadio radio: Bool) {
        generation += 1
        radioVoice?.stop()
        onRadio = radio
        signingOff = nil
        lastActivity = Date()
        let again = pending.map { old in
            let new = AVSpeechUtterance(string: old.speechString)
            new.voice = old.voice
            new.postUtteranceDelay = old.postUtteranceDelay
            return new
        }
        pending = again
        again.forEach(utter)
    }

    private func finishSpeaking() {
        isSpeaking = false
        sessionReady = false
        waiting = []
        target = 0
        signingOff = nil
        if onRadio { radioVoice?.stop() }
        let mine = generation
        Task {
            // Kurz warten: oft folgt gleich der nächste Satz
            try? await Task.sleep(for: .milliseconds(250))
            guard mine == generation, !isSpeaking else { return }
            await AudioSession.shared.release(.speaking)
        }
    }

    private func handle(_ event: SpeechEvents.Event) {
        switch event {
        case .word(let id, let length):
            guard pending.contains(where: { ObjectIdentifier($0) == id }) else { return }
            // Lange Wörter tragen mehr Betonung als kurze
            target = min(1, 0.42 + 0.055 * Float(length))
            lastActivity = Date()
        case .ended(let id):
            ended(id)
        }
    }

    private func ended(_ id: ObjectIdentifier) {
        guard let index = pending.firstIndex(where: { ObjectIdentifier($0) == id }) else { return }
        pending.remove(at: index)
        lastActivity = Date()
    }

    private func handle(_ event: RadioVoice.Event) {
        switch event {
        case .ended(let id, let run): if run == generation { ended(id) }
        case .signedOff(let run): if run == generation, signingOff != nil, pending.isEmpty { finishSpeaking() }
        case .failed(let run):
            guard run == generation, onRadio else { return }
            // Erst auf die Stimme von iOS ausweichen, dann ganz auf iOS
            if own { ownFailures += 1; own = false; replay(onRadio: true) } else { radioFailures += 1; replay(onRadio: false) }
        case .rerouted(let run):
            guard run == generation, onRadio else { return }
            reroutes += 1
            replay(onRadio: reroutes < 3)
        }
    }

    // MARK: Unterbrechungen

    private func observeSystem() {
        let center = NotificationCenter.default
        // Nach einem Anruf spricht Slimely nicht ungefragt weiter
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { self?.stop() }
        }
        // Kopfhörer abgezogen: still sein, statt laut im Raum weiterzureden
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            MainActor.assumeIsolated { self?.stop() }
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    // MARK: Pegel

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard let self, !Task.isCancelled else { return }
                if self.tick() { return }
            }
        }
    }

    /// Springt pro Wort hoch und klingt aus. Liefert `true`, wenn alles still ist.
    private func tick() -> Bool {
        if onRadio, isSpeaking { target = max(target, radioVoice?.level ?? 0) }
        level += (target - level) * (target > level ? 0.55 : 0.3)
        target *= 0.86
        if isSpeaking, pending.isEmpty { wrapUp() }
        if !isSpeaking, level < 0.01 {
            level = 0
            return true
        }
        return false
    }

    private func wrapUp() {
        if let signingOff {
            // Kommt die Rückmeldung nicht, nicht ewig warten
            if Date().timeIntervalSince(signingOff) > 1 { finishSpeaking() }
        } else if streamOpen {
            if Date().timeIntervalSince(lastActivity) > 1.5 { finishSpeaking() }
        } else if onRadio, sessionReady {
            signingOff = Date()
            radioVoice?.signOff(run: generation)
        } else {
            finishSpeaking()
        }
    }
}

/// Deutsche Stimmen und die gewählte. Speaker und Packs teilen sie sich.
@Observable @MainActor
final class VoiceShelf {
    static let shared = VoiceShelf()
    private static let key = "speaker.voice"
    struct Voice: Identifiable, Equatable { var id: String; var name: String; var premium: Bool }

    private var installed: [Voice] = []
    /// Beste zuerst. Slimelys eigene steht vorn, sobald sie geladen ist.
    var voices: [Voice] { (WattVoicePack.shared.isReady ? [Voice(id: WattVoicePack.id, name: "Slimely", premium: true)] : []) + installed }
    /// Die Stimmen von iOS
    var system: [Voice] { installed }
    /// `nil` nimmt automatisch die beste.
    var chosen: String? { didSet { UserDefaults.standard.set(chosen, forKey: Self.key) } }

    private init() {
        chosen = UserDefaults.standard.string(forKey: Self.key)
        refreshVoices()
        NotificationCenter.default.addObserver(forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { VoiceShelf.shared.refreshVoices() }
        }
    }

    /// Die Stimme, die wirklich spricht
    var activeID: String? { voices.contains { $0.id == chosen } ? chosen : voices.first?.id }

    var usesOwn: Bool { activeID == WattVoicePack.id }

    /// Die Stimme von iOS, auch als Ersatz, falls Slimelys eigene ausfällt
    var voice: AVSpeechSynthesisVoice? {
        let id = activeID == WattVoicePack.id ? installed.first?.id : activeID
        return id.flatMap { AVSpeechSynthesisVoice(identifier: $0) } ?? AVSpeechSynthesisVoice(language: "de-DE")
    }

    private func refreshVoices() {
        let german = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix("de") && !$0.voiceTraits.contains(.isNoveltyVoice)
        }
        func rank(_ voice: AVSpeechSynthesisVoice) -> Int {
            // Eloquence klingt blechern und steht deshalb hinten
            let base = voice.identifier.contains("eloquence") ? -10 : voice.quality.rawValue * 10
            // Slimely ist ein Mann. Lieber eine einfache Männerstimme als eine gute Frauenstimme.
            return base + (voice.language == "de-DE" ? 1 : 0) + (voice.gender == .male ? 100 : 0)
        }
        installed = german.sorted { (rank($0), $1.name) > (rank($1), $0.name) }.map { voice in
            let label = switch voice.quality {
            case .premium: " (Premium)"
            case .enhanced: " (Erweitert)"
            default: ""
            }
            return Voice(id: voice.identifier, name: voice.name.contains("(") ? voice.name : voice.name + label, premium: voice.quality == .premium)
        }
    }
}

/// Nimmt die Rückrufe der Sprachausgabe an, egal auf welchem Thread, und reicht sie an den MainActor.
private final class SpeechEvents: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    enum Event: Sendable { case word(ObjectIdentifier, length: Int), ended(ObjectIdentifier) }
    @MainActor var report: (@MainActor (Event) -> Void)?

    private func send(_ event: Event) { Task { @MainActor in self.report?(event) } }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        send(.word(ObjectIdentifier(utterance), length: characterRange.length))
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        send(.ended(ObjectIdentifier(utterance)))
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        send(.ended(ObjectIdentifier(utterance)))
    }
}
