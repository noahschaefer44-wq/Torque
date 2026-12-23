import AVFoundation
import TorqueCore

/// Spielt Watts Stimme ab. Die Sprache kommt aus `VoiceEngine` oder, solange die nicht geladen ist, von iOS.
/// Vom Funk bleibt ein Knacken am Anfang und am Ende.
/// Steuerung vom Hauptthread, alles an der Engine läuft auf der Audio-Warteschlange.
final class RadioVoice: @unchecked Sendable {
    /// `run` ist die Nummer, die der Aufrufer bei `play` mitgibt. So erkennt er verspätete Meldungen.
    enum Event: Sendable { case ended(ObjectIdentifier, run: Int), signedOff(run: Int), failed(run: Int), rerouted(run: Int) }

    private final class Job: @unchecked Sendable {
        let utterance: AVSpeechUtterance, id: ObjectIdentifier, run: Int, own: Bool, clicks: Bool
        var open = 0             // Puffer, die noch nicht zu Ende gespielt sind
        var heard = false, rendered = false
        var lastSign = Date()
        init(_ utterance: AVSpeechUtterance, run: Int, own: Bool, clicks: Bool) { self.utterance = utterance; id = ObjectIdentifier(utterance); self.run = run; self.own = own; self.clicks = clicks }
    }

    private let report: @Sendable (Event) -> Void
    private let queue = AudioSession.shared.queue
    private let synthesizer = AVSpeechSynthesizer()

    private let lock = NSLock()
    private var measured: Float = 0      // geschützt durch lock
    private var liveRun: Int?            // geschützt durch lock

    // Ab hier nur auf `queue`
    private var engine: AVAudioEngine?
    private var voice = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private var waiting: [Job] = []
    private var rendering: Job?
    private var observer: NSObjectProtocol?

    init(report: @escaping @Sendable (Event) -> Void) { self.report = report }

    var level: Float { lock.withLock { measured } }
    private func isLive(_ run: Int) -> Bool { lock.withLock { liveRun == run } }

    // MARK: Steuerung

    /// `own`: Watts eigene Stimme statt der von iOS.
    func play(_ utterance: AVSpeechUtterance, run: Int, own: Bool, clicks: Bool) {
        lock.withLock { liveRun = run }
        let job = Job(utterance, run: run, own: own, clicks: clicks)
        queue.async {
            guard self.isLive(run) else { return }
            self.waiting.append(job)
            self.renderNext()
        }
    }

    /// Das Knacken am Ende, danach `signedOff`.
    func signOff(run: Int) {
        queue.async {
            guard self.isLive(run) else { return }
            guard let format = self.format, self.engine?.isRunning == true, let click = Self.click(format, opening: false) else { self.report(.signedOff(run: run)); return }
            self.voice.scheduleBuffer(click, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                guard let self, self.isLive(run) else { return }
                self.report(.signedOff(run: run))
            }
        }
    }

    func stop() {
        lock.withLock { liveRun = nil; measured = 0 }
        synthesizer.stopSpeaking(at: .immediate)
        queue.async {
            // Inzwischen kann schon die nächste Antwort laufen
            self.waiting.removeAll { !self.isLive($0.run) }
            if let job = self.rendering, !self.isLive(job.run) { self.rendering = nil }
            self.shutDown()
            self.renderNext()
        }
    }

    // MARK: Sprache rechnen

    private func renderNext() {
        guard rendering == nil, !waiting.isEmpty else { return }
        let job = waiting.removeFirst()
        rendering = job
        job.lastSign = Date()
        if job.own { renderOwn(job); return }
        // Ausdrücklich nicht an den Hauptthread gebunden, iOS ruft auf fremden Threads zurück
        let receive: @Sendable (AVAudioBuffer) -> Void = { [weak self] buffer in
            // Sofort umrechnen, der Puffer gehört dem System
            let pcm = buffer as? AVAudioPCMBuffer
            let isEnd = pcm?.frameLength == 0
            let copy = isEnd ? nil : pcm.flatMap(Self.floatCopy)
            self?.queue.async { self?.received(copy, isEnd: isEnd, job: job) }
        }
        DispatchQueue.main.async {
            guard self.isLive(job.run) else { self.queue.async { self.skip(job) }; return }
            self.synthesizer.write(job.utterance, toBufferCallback: receive)
        }
        watch(job)
    }

    private func renderOwn(_ job: Job) {
        let text = job.utterance.speechString
        VoiceEngine.shared.queue.async {
            do {
                for piece in SpokenGerman.pieces(text) {
                    guard self.isLive(job.run) else { throw VoiceEngine.Failure.cancelled }
                    let buffer = try VoiceEngine.shared.render(piece) { self.isLive(job.run) }
                    self.queue.async { self.received(buffer, isEnd: false, job: job) }
                }
                self.queue.async { self.received(nil, isEnd: true, job: job) }
            } catch VoiceEngine.Failure.cancelled {
                self.queue.async { self.skip(job) }
            } catch {
                self.queue.async { if self.isLive(job.run) { self.report(.failed(run: job.run)) }; self.skip(job) }
            }
        }
        watch(job)
    }

    private func skip(_ job: Job) {
        guard rendering === job else { return }
        rendering = nil
        renderNext()
    }

    /// Manche Stimmen melden kein Ende, manche schweigen ganz.
    private func watch(_ job: Job) {
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.rendering === job, self.isLive(job.run) else { return }
            if Date().timeIntervalSince(job.lastSign) < (job.own ? 20 : 3) { self.watch(job); return }
            if job.heard { self.received(nil, isEnd: true, job: job) } else { self.report(.failed(run: job.run)) }
        }
    }

    private func received(_ buffer: AVAudioPCMBuffer?, isEnd: Bool, job: Job) {
        guard isLive(job.run), !job.rendered else { return }
        job.lastSign = Date()
        if isEnd {
            job.rendered = true
            finishIfDone(job)
            if rendering === job { rendering = nil }
            renderNext()
            return
        }
        guard let buffer else { report(.failed(run: job.run)); return }
        do { try prepare(buffer.format, run: job.run, clicks: job.clicks) } catch { report(.failed(run: job.run)); return }
        job.heard = true
        job.open += 1
        voice.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.queue.async {
                guard let self, self.isLive(job.run) else { return }
                job.open -= 1
                self.finishIfDone(job)
            }
        }
    }

    private func finishIfDone(_ job: Job) {
        if job.rendered, job.open == 0 { report(.ended(job.id, run: job.run)) }
    }

    /// Je nach Stimme kommen ganze Zahlen oder Fließkomma. Die Engine will Fließkomma.
    private static func floatCopy(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard source.format.sampleRate > 0, source.format.channelCount > 0, let format = AVAudioFormat(standardFormatWithSampleRate: source.format.sampleRate, channels: 1),
              let target = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: source.frameLength),
              let converter = AVAudioConverter(from: source.format, to: format) else { return nil }
        do { try converter.convert(to: target, from: source) } catch { return nil }
        return target.frameLength > 0 ? target : nil
    }

    // MARK: Engine

    private struct Failure: Error {}

    private func prepare(_ wanted: AVAudioFormat, run: Int, clicks: Bool) throws {
        if let engine, let format {
            guard format.sampleRate == wanted.sampleRate, engine.isRunning else { throw Failure() }
            return
        }
        let engine = AVAudioEngine()
        // Ohne gültigen Ausgang (Anruf, Sitzung nicht aktiv) wirft AVFoundation beim Verbinden eine NSException, die Swift nicht fangen kann
        let exit = engine.outputNode.outputFormat(forBus: 0)
        guard exit.sampleRate > 0, exit.channelCount > 0, wanted.sampleRate > 0 else { throw Failure() }
        voice = AVAudioPlayerNode()
        engine.attach(voice)
        engine.connect(voice, to: engine.mainMixerNode, format: wanted)
        voice.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            let value = Loudness.of(buffer)
            self?.lock.withLock { self?.measured = value }
        }
        engine.prepare()
        try engine.start()
        // Auch `play` wirft eine NSException, wenn die Engine inzwischen steht
        guard engine.isRunning else { throw Failure() }
        voice.play()
        self.engine = engine
        format = wanted
        if clicks, let click = Self.click(wanted, opening: true) { voice.scheduleBuffer(click, completionHandler: nil) }
        // Kopfhörer rein oder raus: Die Engine hält an und braucht ein neues Format
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.queue.async {
                guard let self, self.isLive(run), let engine = self.engine, !engine.isRunning else { return }
                self.report(.rerouted(run: run))
            }
        }
    }

    private func shutDown() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard let engine else { return }
        voice.removeTap(onBus: 0)
        voice.stop()
        engine.stop()
        self.engine = nil
        format = nil
    }

    // MARK: Töne

    private static func fill(_ format: AVAudioFormat, seconds: Double, _ sample: (Int, Int) -> Float) -> AVAudioPCMBuffer? {
        let count = Int(format.sampleRate * seconds)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)), let data = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        for index in 0..<count { data[index] = sample(index, count) }
        return buffer
    }

    /// Das Funkgerät schaltet: vorn ein Klacken mit kurzem Zischen dahinter, am Ende umgekehrt. Dazwischen bleibt die Stimme sauber.
    private static func click(_ format: AVAudioFormat, opening: Bool) -> AVAudioPCMBuffer? {
        let rate = format.sampleRate, start = opening ? 0 : 0.085
        var soft: Float = 0, low: Float = 0
        return fill(format, seconds: opening ? 0.16 : 0.13) { index, _ in
            let time = Double(index) / rate, local = time - start
            soft += 0.38 * (Float.random(in: -1...1) - soft); low += 0.06 * (soft - low)
            var hiss = 0.0
            if opening { let t = time - 0.012; if t >= 0, t < 0.075 { hiss = min(1, t / 0.004) * exp(-t / 0.03) } } else if time < 0.085 { hiss = min(1, time / 0.006) * 0.75 }
            var knock = 0.0
            if local >= 0 { knock = sin(2 * .pi * 1900 * local) * exp(-local / 0.0022) * 0.5 + sin(2 * .pi * 420 * local) * exp(-local / 0.006) * 0.35 }
            return Float(knock) + (soft - low) * Float(hiss) * 0.55
        }
    }
}
