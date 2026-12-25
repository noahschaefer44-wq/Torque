import AVFoundation
import Observation
import Speech
import UIKit

enum ListenerError: LocalizedError, Equatable {
    case microphoneDenied, speechDenied, noGerman, noMicrophone, failed

    var errorDescription: String? {
        switch self {
        case .microphoneDenied: "Timely darf das Mikrofon nicht benutzen. Erlaub es in den iPhone-Einstellungen unter Timely."
        case .speechDenied: "Die Spracherkennung ist aus. Erlaub sie in den iPhone-Einstellungen unter Timely."
        case .noGerman: "Die deutsche Offline-Erkennung fehlt noch. Schalte in den Einstellungen unter Allgemein, Tastatur die Diktierfunktion für Deutsch ein und warte kurz im WLAN."
        case .noMicrophone: "Das Mikrofon ist gerade nicht verfügbar. Vielleicht benutzt es eine andere App oder ein Anruf."
        case .failed: "Die Spracherkennung ist ausgefallen. Versuch es noch mal."
        }
    }
}

/// Womit Timely zuhört. Beides läuft auf dem Gerät.
enum ListeningEngine: String, Sendable {
    case dictation       // Diktierfunktion von iOS
    case transcriber     // neues Sprachmodell ab iOS 26, eigener Download

    private static let key = "listener.engine"
    static var chosen: ListeningEngine {
        get { UserDefaults.standard.string(forKey: key).flatMap(ListeningEngine.init) ?? .dictation }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// `nil`, wenn das Gerät oder Deutsch nicht unterstützt wird.
    static func germanTranscriber() async -> SpeechTranscriber? {
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "de-DE")) else { return nil }
        return SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
    }
}

/// Deutsche Spracherkennung, komplett auf dem Gerät.
@Observable @MainActor
final class Listener: ListenerProtocol {
    private(set) var level: Float = 0
    private(set) var transcript = ""
    private(set) var isRunning = false
    /// Fehler, der erst während der Aufnahme auftrat. Der Text bis dahin kommt trotzdem über onFinish.
    private(set) var lastError: String?
    /// Eigennamen, die besser erkannt werden sollen (Kalender, Kontakte)
    @ObservationIgnored var vocabulary: [String] = []

    private enum Phase { case idle, starting, running, finishing }

    @ObservationIgnored private var phase = Phase.idle
    @ObservationIgnored private let capture = MicrophoneCapture()
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var recognition: SFSpeechRecognitionTask?
    @ObservationIgnored private var analysis: Task<Void, Never>?
    @ObservationIgnored private var assembler = TranscriptAssembler()
    @ObservationIgnored private var onFinish: ((String) -> Void)?
    @ObservationIgnored private var autoStop = false
    @ObservationIgnored private var session = 0          // Aufnahme
    @ObservationIgnored private var run = 0              // Erkennungslauf darin
    @ObservationIgnored private var emptyRuns = 0
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var lastChange = Date()
    @ObservationIgnored private var lastLoud = Date()
    @ObservationIgnored private var noiseFloor: Float = 0.2

    init() { observeSystem() }

    // MARK: Steuerung

    func start(autoStop: Bool, onFinish: @escaping (String) -> Void) async throws {
        if phase == .finishing { deliver() }
        if phase != .idle { cancel() }
        session += 1
        let mine = session
        phase = .starting
        lastError = nil
        transcript = ""
        assembler = TranscriptAssembler()
        emptyRuns = 0
        self.autoStop = autoStop
        self.onFinish = onFinish
        do {
            guard await Self.microphoneAllowed() else { throw ListenerError.microphoneDenied }
            guard await Self.speechAllowed() else { throw ListenerError.speechDenied }
            var feed: TranscriberFeed?
            if ListeningEngine.chosen == .transcriber { feed = await TranscriberFeed.make() }
            // Die Diktierfunktion bleibt der Ersatz, falls das neue Modell ausfällt
            var recognizer = try? await germanRecognizer()
            if feed == nil, recognizer == nil { recognizer = try await germanRecognizer() }
            guard mine == session else { return }   // inzwischen abgebrochen
            self.recognizer = recognizer
            if let feed { beginAnalysis(feed) } else { beginRun() }
            try await AudioSession.shared.acquire(.listening)
            try await capture.start()
        } catch {
            guard mine == session else { return }
            await tearDown(session: mine)
            throw error is ListenerError ? error : ListenerError.noMicrophone
        }
        guard mine == session else {
            // Während des Starts abgebrochen
            if phase == .idle { await capture.stop(); await AudioSession.shared.release(.listening) }
            return
        }
        phase = .running
        isRunning = true
        startedAt = Date(); lastChange = Date(); lastLoud = Date(); noiseFloor = 0.2
        KeepAwake.set("listener", true)
        startTicker()
    }

    func stop() {
        switch phase {
        case .running: break
        case .starting:
            // Noch nichts aufgenommen: trotzdem melden, sonst wartet die Oberfläche ewig
            let finish = onFinish
            cancel()
            finish?("")
            return
        case .idle, .finishing: return
        }
        phase = .finishing
        isRunning = false
        capture.finishAudio()
        // Die Erkennung liefert den Endtext nach. Kommt nichts, zählt der bisherige.
        let mine = session
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard let self, self.session == mine, self.phase == .finishing else { return }
            self.deliver()
        }
    }

    func cancel() {
        guard phase != .idle else { return }
        onFinish = nil
        let mine = session
        session += 1
        phase = .idle
        Task { await tearDown(session: mine) }
    }

    private func deliver() {
        let finish = onFinish
        let text = assembler.text
        let mine = session
        onFinish = nil
        transcript = text
        phase = .idle
        Task {
            // Erst den Ton freigeben, dann melden, sonst schneidet das Umschalten die Antwort ab
            await tearDown(session: mine)
            finish?(text)
        }
    }

    /// Räumt auf, außer eine neue Aufnahme läuft schon.
    private func tearDown(session mine: Int) async {
        guard session == mine || phase == .idle else { return }
        run += 1
        recognition?.cancel()
        recognition = nil
        analysis?.cancel()
        analysis = nil
        ticker?.cancel()
        ticker = nil
        phase = .idle
        isRunning = false
        level = 0
        onFinish = nil
        KeepAwake.set("listener", false)
        capture.finishAudio()
        await capture.stop()
        guard phase == .idle else { return }
        await AudioSession.shared.release(.listening)
    }

    // MARK: Erkennung

    private func germanRecognizer() async throws -> SFSpeechRecognizer {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "de-DE")) else { throw ListenerError.noGerman }
        // Direkt nach dem Anlegen meldet iOS manchmal kurz noch "nicht verfügbar"
        for _ in 0..<10 where !recognizer.supportsOnDeviceRecognition || !recognizer.isAvailable {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard recognizer.supportsOnDeviceRecognition else { throw ListenerError.noGerman }
        return recognizer
    }

    private func beginRun() {
        guard let recognizer else {
            lastError = ListenerError.failed.localizedDescription
            stop()
            return
        }
        run += 1
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = ["Timely"] + vocabulary.prefix(90)
        capture.setSink(.init(append: { request.append($0) }, end: { request.endAudio() }))
        recognition = Self.recognize(request, with: recognizer, run: run) { [weak self] update in
            self?.handle(update)
        }
    }

    private func beginAnalysis(_ feed: TranscriberFeed) {
        run += 1
        let mine = run
        capture.setSink(.init(append: { feed.append($0) }, end: { feed.end() }))
        analysis = feed.run(words: ["Timely", "Slimely"] + vocabulary.prefix(90)) { [weak self] text, ended in
            self?.handle(Update(run: mine, text: text, endsSegment: false, isFinal: ended, failed: false))
        }
    }

    private struct Update: Sendable { var run: Int; var text: String?; var endsSegment: Bool; var isFinal: Bool; var failed: Bool }

    /// `nonisolated`, damit der Rückruf nicht an den MainActor gebunden ist. iOS ruft ihn auf fremden Threads auf.
    private nonisolated static func recognize(_ request: SFSpeechRecognitionRequest, with recognizer: SFSpeechRecognizer, run: Int,
                                              report: @escaping @MainActor @Sendable (Update) -> Void) -> SFSpeechRecognitionTask {
        let handler: @Sendable (SFSpeechRecognitionResult?, Error?) -> Void = { result, error in
            let update = Update(run: run, text: result?.bestTranscription.formattedString,
                                endsSegment: result?.speechRecognitionMetadata != nil,
                                isFinal: result?.isFinal ?? false, failed: error != nil)
            Task { @MainActor in report(update) }
        }
        return recognizer.recognitionTask(with: request, resultHandler: handler)
    }

    private func handle(_ update: Update) {
        guard update.run == run, phase != .idle else { return }
        if let text = update.text, !text.isEmpty {
            assembler.update(text, endsSegment: update.endsSegment)
            emptyRuns = 0
            let new = assembler.text
            if new != transcript {
                transcript = new
                lastChange = Date()
            }
        }
        guard update.isFinal || update.failed else { return }
        if phase == .finishing { deliver(); return }

        // iOS beendet einen Lauf auch von sich aus. Bei langem Diktat nahtlos weitermachen.
        assembler.closeRun()
        emptyRuns += 1
        if emptyRuns > 5 {
            lastError = ListenerError.failed.localizedDescription
            stop()
            return
        }
        let mine = session
        if emptyRuns > 1 {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, self.session == mine, self.phase == .running else { return }
                self.beginRun()
            }
        } else {
            beginRun()
        }
    }

    // MARK: Pegel und Stille

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        let target = phase == .running ? capture.level : 0
        // Schnell rauf, langsam runter wirkt ruhiger
        level += (target - level) * (target > level ? 0.5 : 0.18)
        if level < 0.004 { level = 0 }
        guard phase == .running else { return }

        let now = Date()
        noiseFloor += (target - noiseFloor) * (target < noiseFloor ? 0.2 : 0.004)
        if target > noiseFloor + 0.14 { lastLoud = now }
        guard autoStop else { return }
        let sinceText = now.timeIntervalSince(lastChange)
        if transcript.isEmpty {
            if now.timeIntervalSince(startedAt) > 8 { stop() }
        } else if sinceText > 1.4, now.timeIntervalSince(lastLoud) > 1.4 || sinceText > 3 {
            stop()
        }
    }

    // MARK: Berechtigungen

    private nonisolated static func microphoneAllowed() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
        }
    }

    private nonisolated static func speechAllowed() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    // MARK: Unterbrechungen

    private func observeSystem() {
        let center = NotificationCenter.default
        // Anruf, Siri oder Hintergrund: den Text bis hierhin abliefern statt ihn zu verlieren
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { self?.stop() }
        }
        for name in [UIApplication.didEnterBackgroundNotification, AVAudioSession.mediaServicesWereResetNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            }
        }
        // Kopfhörer rein oder raus: die Engine hält an und braucht das neue Format
        center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartCapture() }
        }
    }

    private func restartCapture() {
        guard phase == .running else { return }
        let mine = session
        Task {
            do { try await capture.resume() } catch {
                guard session == mine, phase == .running else { return }
                lastError = ListenerError.noMicrophone.localizedDescription
                stop()
            }
        }
    }
}

/// Mikrofon mit Pegelmessung. Alles hier läuft außerhalb des MainActors.
private final class MicrophoneCapture: @unchecked Sendable {
    private let lock = NSLock()
    /// Wohin der Ton geht
    struct Sink {
        var append: (AVAudioPCMBuffer) -> Void
        var end: () -> Void
    }

    private var sink: Sink?              // geschützt durch lock
    private var measured: Float = 0      // geschützt durch lock
    private var engine: AVAudioEngine?   // nur auf der Audio-Warteschlange

    var level: Float {
        lock.lock()
        defer { lock.unlock() }
        return measured
    }

    func setSink(_ new: Sink?) {
        lock.lock()
        let old = sink
        sink = new
        lock.unlock()
        old?.end()
    }

    func finishAudio() { setSink(nil) }

    func start() async throws {
        do { try await AudioSession.shared.onQueue { try self.startEngine() } } catch {
            try await Task.sleep(for: .milliseconds(250))
            try await AudioSession.shared.onQueue { try self.startEngine() }
        }
    }

    /// Nach einem Wechsel des Audiogeräts. Läuft die Engine noch, war die Meldung schon veraltet.
    func resume() async throws {
        try await AudioSession.shared.onQueue {
            guard let engine = self.engine, !engine.isRunning else { return }
            try self.startEngine()
        }
    }

    func stop() async {
        try? await AudioSession.shared.onQueue { self.stopEngine() }
    }

    private func startEngine() throws {
        stopEngine()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let hardware = input.inputFormat(forBus: 0)
        // Direkt nach dem Umschalten von Vorlesen auf Zuhören passen die Formate kurz nicht, ein Tap wäre dann ein Absturz
        guard format.sampleRate > 0, format.channelCount > 0, hardware.sampleRate == format.sampleRate else { throw ListenerError.noMicrophone }
        let tap: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { [weak self] buffer, _ in self?.receive(buffer) }
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: tap)
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw ListenerError.noMicrophone
        }
        self.engine = engine
    }

    private func stopEngine() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        lock.lock()
        measured = 0
        lock.unlock()
    }

    /// Audio-Thread
    private func receive(_ buffer: AVAudioPCMBuffer) {
        let value = Loudness.of(buffer)
        lock.lock()
        measured = value
        let sink = sink
        lock.unlock()
        sink?.append(buffer)
    }
}

/// Speist SpeechTranscriber mit Mikrofonton und liefert den ganzen bisherigen Text.
private final class TranscriberFeed: @unchecked Sendable {
    private let transcriber: SpeechTranscriber
    private let target: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>
    private let output: AsyncStream<AnalyzerInput>.Continuation
    private var converter: AVAudioConverter?     // nur auf dem Audio-Thread

    private init(transcriber: SpeechTranscriber, target: AVAudioFormat) {
        self.transcriber = transcriber
        self.target = target
        (input, output) = AsyncStream.makeStream(of: AnalyzerInput.self)
    }

    /// `nil`, wenn das Sprachmodell nicht geladen ist.
    static func make() async -> TranscriberFeed? {
        guard let transcriber = await ListeningEngine.germanTranscriber(),
              await AssetInventory.status(forModules: [transcriber]) == .installed,
              let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return nil }
        return TranscriberFeed(transcriber: transcriber, target: format)
    }

    func run(words: [String], report: @escaping @MainActor @Sendable (_ text: String?, _ ended: Bool) -> Void) -> Task<Void, Never> {
        let transcriber = transcriber, input = input
        return Task.detached(priority: .userInitiated) {
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let context = AnalysisContext()
            context.contextualStrings[.general] = words
            try? await analyzer.setContext(context)
            await withTaskCancellationHandler {
                do {
                    try await analyzer.start(inputSequence: input)
                    // Wartet, bis der Ton endet, und schließt dann ab
                    async let closing: Void = analyzer.finalizeAndFinishThroughEndOfInput()
                    var fixed = ""
                    for try await result in transcriber.results {
                        let part = String(result.text.characters)
                        if result.isFinal { fixed += part }
                        await report(result.isFinal ? fixed : fixed + part, false)
                    }
                    try await closing
                } catch { await analyzer.cancelAndFinishNow() }
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
            if !Task.isCancelled { await report(nil, true) }
        }
    }

    /// Audio-Thread
    func append(_ buffer: AVAudioPCMBuffer) {
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converter?.primeMethod = .none
        }
        let room = AVAudioFrameCount((Double(buffer.frameLength) * target.sampleRate / buffer.format.sampleRate).rounded(.up)) + 32
        guard let converter, let result = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: room) else { return }
        var given = false
        let status = converter.convert(to: result, error: nil) { _, state in
            state.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : buffer
        }
        if status != .error, result.frameLength > 0 { output.yield(AnalyzerInput(buffer: result)) }
    }

    func end() { output.finish() }
}
