import AVFoundation
import Observation

/// Liest Antworten mit der besten installierten deutschen Stimme vor.
@Observable @MainActor
final class Speaker: SpeakerProtocol {
    private static let voiceKey = "speaker.voice"

    private(set) var level: Float = 0
    private(set) var isSpeaking = false
    /// Installierte deutsche Stimmen, beste zuerst
    private(set) var voices: [(id: String, name: String)] = []
    private var storedVoiceID: String?

    /// `nil` nimmt automatisch die beste Stimme.
    var voiceID: String? {
        get { storedVoiceID }
        set {
            storedVoiceID = newValue
            UserDefaults.standard.set(newValue, forKey: Self.voiceKey)
        }
    }

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private let events = SpeechEvents()
    @ObservationIgnored private var pending: Set<ObjectIdentifier> = []
    @ObservationIgnored private var utterances: [ObjectIdentifier: AVSpeechUtterance] = [:]
    @ObservationIgnored private var waiting: [AVSpeechUtterance] = []   // bis die Audiositzung steht
    @ObservationIgnored private var sessionReady = false
    @ObservationIgnored private var generation = 0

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
        storedVoiceID = UserDefaults.standard.string(forKey: Self.voiceKey)
        events.report = { [weak self] event in self?.handle(event) }
        synthesizer.delegate = events
        refreshVoices()
        NotificationCenter.default.addObserver(forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshVoices() }
        }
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
        utterances = [:]
        synthesizer.stopSpeaking(at: .immediate)
        finishSpeaking()
    }

    private func say(_ sentences: [String]) {
        let voice = currentVoice
        for sentence in sentences {
            let text = TextTools.speakable(sentence)
            guard !text.isEmpty else { continue }
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = voice
            utterance.postUtteranceDelay = 0.05
            pending.insert(ObjectIdentifier(utterance))
            utterances[ObjectIdentifier(utterance)] = utterance
            if sessionReady { synthesizer.speak(utterance) } else { waiting.append(utterance) }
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
            for utterance in queued { synthesizer.speak(utterance) }
        }
    }

    private func finishSpeaking() {
        isSpeaking = false
        sessionReady = false
        waiting = []
        target = 0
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
            guard pending.contains(id) else { return }
            // Lange Wörter tragen mehr Betonung als kurze
            target = min(1, 0.42 + 0.055 * Float(length))
            lastActivity = Date()
        case .ended(let id):
            guard pending.remove(id) != nil else { return }
            utterances[id] = nil
            lastActivity = Date()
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
        level += (target - level) * (target > level ? 0.55 : 0.3)
        target *= 0.86
        if isSpeaking, pending.isEmpty, !streamOpen || Date().timeIntervalSince(lastActivity) > 1.5 { finishSpeaking() }
        if !isSpeaking, level < 0.01 {
            level = 0
            return true
        }
        return false
    }

    // MARK: Stimmen

    private var currentVoice: AVSpeechSynthesisVoice? {
        if let storedVoiceID, let voice = AVSpeechSynthesisVoice(identifier: storedVoiceID) { return voice }
        return voices.first.flatMap { AVSpeechSynthesisVoice(identifier: $0.id) } ?? AVSpeechSynthesisVoice(language: "de-DE")
    }

    private func refreshVoices() {
        let german = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix("de") && !$0.voiceTraits.contains(.isNoveltyVoice)
        }
        func rank(_ voice: AVSpeechSynthesisVoice) -> Int {
            // Eloquence klingt blechern und steht deshalb hinten
            let base = voice.identifier.contains("eloquence") ? -10 : voice.quality.rawValue * 10
            return base + (voice.language == "de-DE" ? 1 : 0)
        }
        voices = german.sorted { (rank($0), $1.name) > (rank($1), $0.name) }.map { voice in
            let label = switch voice.quality {
            case .premium: " (Premium)"
            case .enhanced: " (Erweitert)"
            default: ""
            }
            return (voice.identifier, voice.name.contains("(") ? voice.name : voice.name + label)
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
