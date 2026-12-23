import AVFoundation

/// Funkstimme: iOS rechnet die Sprache in Puffer, die Engine macht daraus Funk.
/// Steuerung vom Hauptthread, alles an der Engine läuft auf der Audio-Warteschlange.
final class RadioVoice: @unchecked Sendable {
    /// `run` ist die Nummer, die der Aufrufer bei `play` mitgibt. So erkennt er verspätete Meldungen.
    enum Event: Sendable { case ended(ObjectIdentifier, run: Int), signedOff(run: Int), failed(run: Int), rerouted(run: Int) }

    private final class Job: @unchecked Sendable {
        let utterance: AVSpeechUtterance, id: ObjectIdentifier, run: Int
        var open = 0             // Puffer, die noch nicht zu Ende gespielt sind
        var heard = false, rendered = false
        var lastSign = Date()
        init(_ utterance: AVSpeechUtterance, run: Int) { self.utterance = utterance; id = ObjectIdentifier(utterance); self.run = run }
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
    private var hiss = AVAudioPlayerNode()
    private var blend = AVAudioMixerNode()
    private var format: AVAudioFormat?
    private var waiting: [Job] = []
    private var rendering: Job?
    private var observer: NSObjectProtocol?

    init(report: @escaping @Sendable (Event) -> Void) { self.report = report }

    var level: Float { lock.withLock { measured } }
    private func isLive(_ run: Int) -> Bool { lock.withLock { liveRun == run } }

    // MARK: Steuerung

    func play(_ utterance: AVSpeechUtterance, run: Int) {
        lock.withLock { liveRun = run }
        let job = Job(utterance, run: run)
        queue.async {
            guard self.isLive(run) else { return }
            self.waiting.append(job)
            self.renderNext()
        }
    }

    /// Kurzes Rogerzeichen, danach `signedOff`.
    func signOff(run: Int) {
        queue.async {
            guard self.isLive(run) else { return }
            guard let format = self.format, self.engine?.isRunning == true, let beep = Self.roger(format) else { self.report(.signedOff(run: run)); return }
            self.voice.scheduleBuffer(beep, completionCallbackType: .dataPlayedBack) { [weak self] _ in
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

    private func skip(_ job: Job) {
        guard rendering === job else { return }
        rendering = nil
        renderNext()
    }

    /// Manche Stimmen melden kein Ende, manche schweigen ganz.
    private func watch(_ job: Job) {
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.rendering === job, self.isLive(job.run) else { return }
            if Date().timeIntervalSince(job.lastSign) < 3 { self.watch(job); return }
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
        do { try prepare(buffer.format, run: job.run) } catch { report(.failed(run: job.run)); return }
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

    private func prepare(_ wanted: AVAudioFormat, run: Int) throws {
        if let engine, let format {
            guard format.sampleRate == wanted.sampleRate, engine.isRunning else { throw Failure() }
            return
        }
        let engine = AVAudioEngine()
        // Ohne gültigen Ausgang (Anruf, Sitzung nicht aktiv) wirft AVFoundation beim Verbinden eine NSException, die Swift nicht fangen kann
        let exit = engine.outputNode.outputFormat(forBus: 0)
        guard exit.sampleRate > 0, exit.channelCount > 0, wanted.sampleRate > 0 else { throw Failure() }
        voice = AVAudioPlayerNode(); hiss = AVAudioPlayerNode(); blend = AVAudioMixerNode()
        let band = AVAudioUnitEQ(numberOfBands: 3), grit = AVAudioUnitDistortion()
        // Sprechfunk überträgt etwa 300 bis 3400 Hz
        let settings: [(AVAudioUnitEQFilterType, Float, Float)] = [(.highPass, 300, 0), (.lowPass, 3400, 0), (.parametric, 1700, 4)]
        for (index, setting) in settings.enumerated() {
            let filter = band.bands[index]
            filter.filterType = setting.0
            filter.frequency = setting.1
            filter.gain = setting.2
            filter.bandwidth = 1.2
            filter.bypass = false
        }
        band.globalGain = 3
        grit.loadFactoryPreset(.speechRadioTower)
        grit.preGain = -8
        grit.wetDryMix = 12
        for node in [voice, hiss, blend, band, grit] as [AVAudioNode] { engine.attach(node) }
        engine.connect(voice, to: blend, format: wanted)
        engine.connect(hiss, to: blend, format: wanted)
        engine.connect(blend, to: band, format: wanted)
        engine.connect(band, to: grit, format: wanted)
        engine.connect(grit, to: engine.mainMixerNode, format: wanted)
        hiss.volume = 0.012
        voice.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            let value = Loudness.of(buffer)
            self?.lock.withLock { self?.measured = value }
        }
        engine.prepare()
        try engine.start()
        guard let noise = Self.noise(wanted) else { engine.stop(); throw Failure() }
        hiss.scheduleBuffer(noise, at: nil, options: .loops)
        // Auch `play` wirft eine NSException, wenn die Engine inzwischen steht
        guard engine.isRunning else { throw Failure() }
        hiss.play()
        guard engine.isRunning else { throw Failure() }
        voice.play()
        self.engine = engine
        format = wanted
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
        hiss.stop()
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

    private static func noise(_ format: AVAudioFormat) -> AVAudioPCMBuffer? {
        fill(format, seconds: 2) { _, _ in Float.random(in: -1...1) }
    }

    /// Zwei kurze Töne mit weichen Flanken, davor ein Atemzug Pause.
    private static func roger(_ format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let rate = format.sampleRate
        return fill(format, seconds: 0.26) { index, _ in
            let time = Double(index) / rate - 0.08
            guard time >= 0 else { return 0 }
            let second = time >= 0.09, local = second ? time - 0.09 : time
            guard local < 0.08 else { return 0 }
            let edge = min(1, min(local, 0.08 - local) / 0.008)
            return Float(sin(2 * .pi * (second ? 1050 : 1400) * local) * edge * 0.12)
        }
    }
}
