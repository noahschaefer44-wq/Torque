import AVFoundation
import Observation
import OnnxRuntimeBindings
import TorqueCore
import UIKit

/// Slimelys eigene Stimme: Supertonic 3 von Supertone, Sprecher M3. Rechnet auf dem iPhone, ganz ohne Netz.
/// Alles an den Modellen läuft auf `queue`.
final class VoiceEngine: @unchecked Sendable {
    static let shared = VoiceEngine()
    static let rate = 44_100.0
    /// Zügig. 1,05 ist das Tempo ab Werk.
    private static let tempo: Float = 0.92
    /// Pause hinter jedem Satz, knapp eine Zehntelsekunde
    private static let breath = 4000
    /// Ungenutzt nach dieser Zeit wird der Speicher (rund 500 MB) wieder frei.
    private static let patience: TimeInterval = 90

    let queue = DispatchQueue(label: "torque.voice", qos: .userInitiated)
    private var parts: Parts?            // nur auf `queue`
    private var lastUse = Date()         // nur auf `queue`

    enum Failure: Error { case missing, model, cancelled }

    private init() {
        for name in [UIApplication.didReceiveMemoryWarningNotification, UIApplication.didEnterBackgroundNotification] {
            _ = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in self?.release() }
        }
    }

    /// Lädt die Modelle schon, während die KI noch nachdenkt.
    func warm() { queue.async { _ = try? self.load() } }

    /// Der Speicher wird frei, sobald der laufende Satz fertig ist. Der nächste Satz lädt neu.
    func release() { queue.async { self.parts = nil } }

    /// Nur auf `queue` aufrufen. `live` wird zwischen den Rechenschritten gefragt.
    func render(_ text: String, live: () -> Bool) throws -> AVAudioPCMBuffer {
        dispatchPrecondition(condition: .onQueue(queue))
        let parts = try load()
        // Bei Hitze weniger Schritte. Man hört es kaum, das iPhone merkt es deutlich.
        let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        let plain = try autoreleasepool { try parts.speak(text, steps: hot ? 5 : 8, tempo: Self.tempo, live: live) }
        // Das Modell kennt nur Menschen. Klein, weich und feucht wird die Stimme erst hier.
        let samples = SlimeVoice.shape(plain, rate: Self.rate)
        lastUse = Date()
        queue.asyncAfter(deadline: .now() + Self.patience + 1) { [weak self] in
            if let self, Date().timeIntervalSince(self.lastUse) >= Self.patience { self.parts = nil }
        }
        guard !samples.isEmpty, let format = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count + Self.breath)), let out = buffer.floatChannelData?[0] else { throw Failure.model }
        buffer.frameLength = AVAudioFrameCount(samples.count + Self.breath)
        // Das Modell spricht leise. Weich anheben, damit nichts übersteuert.
        for i in samples.indices { out[i] = tanh(samples[i] * 1.7) * 0.9 }
        for i in samples.count..<samples.count + Self.breath { out[i] = 0 }
        return buffer
    }

    private func load() throws -> Parts {
        if let parts { return parts }
        guard let folder = WattVoicePack.folderIfComplete() else { throw Failure.missing }
        let fresh = try Parts(folder: folder)
        parts = fresh
        lastUse = Date()
        return fresh
    }

    // MARK: Modell

    private final class Parts {
        private let env: ORTEnv
        private let duration, encoder, estimator, vocoder: ORTSession
        private let indexer: [Int64]
        private let styleText, styleDuration: ORTValue
        // Aus onnx/tts.json
        private let chunk = 512 * 6, channels = 24 * 6

        private struct Style: Decodable {
            struct Part: Decodable { var data: [[[Float]]]; var dims: [Int] }
            var style_ttl: Part, style_dp: Part
        }

        init(folder: URL) throws {
            let env = try ORTEnv(loggingLevel: .error)
            self.env = env
            let options = try ORTSessionOptions()
            // Zwei schnelle Kerne genügen, mehr heizt nur
            try options.setIntraOpNumThreads(2)
            func session(_ name: String) throws -> ORTSession { try ORTSession(env: env, modelPath: folder.appending(path: "onnx/\(name).onnx").path, sessionOptions: options) }
            duration = try session("duration_predictor"); encoder = try session("text_encoder"); estimator = try session("vector_estimator"); vocoder = try session("vocoder")
            indexer = try JSONDecoder().decode([Int64].self, from: Data(contentsOf: folder.appending(path: "onnx/unicode_indexer.json")))
            let style = try JSONDecoder().decode(Style.self, from: Data(contentsOf: folder.appending(path: "voice_styles/M3.json")))
            styleText = try Self.tensor(style.style_ttl.data.flatMap { $0.flatMap { $0 } }, [1, style.style_ttl.dims[1], style.style_ttl.dims[2]])
            styleDuration = try Self.tensor(style.style_dp.data.flatMap { $0.flatMap { $0 } }, [1, style.style_dp.dims[1], style.style_dp.dims[2]])
        }

        func speak(_ text: String, steps: Int, tempo: Float, live: () -> Bool) throws -> [Float] {
            // Das Modell kennt Buchstaben und Akzente nur getrennt
            let marked = "<de>\(text)</de>".decomposedStringWithCompatibilityMapping
            let ids = marked.unicodeScalars.map { $0.value < indexer.count ? indexer[Int($0.value)] : -1 }
            let idValue = try ORTValue(tensorData: Self.data(ids), elementType: .int64, shape: [1, NSNumber(value: ids.count)])
            let mask = try Self.tensor([Float](repeating: 1, count: ids.count), [1, 1, ids.count])

            let length = try Self.floats(run(duration, ["text_ids": idValue, "style_dp": styleDuration, "text_mask": mask], "duration"))
            guard let first = length.first, first.isFinite, first > 0 else { throw Failure.model }
            let seconds = min(first / tempo, 40), frames = Int(seconds * Float(VoiceEngine.rate))
            guard frames > 0 else { throw Failure.model }
            let embedding = try run(encoder, ["text_ids": idValue, "style_ttl": styleText, "text_mask": mask], "text_emb")

            let width = (frames + chunk - 1) / chunk
            var latent = (0..<channels * width).map { _ in Self.noise() }
            let latentMask = try Self.tensor([Float](repeating: 1, count: width), [1, 1, width])
            let total = try Self.tensor([Float(steps)], [1])
            for step in 0..<steps {
                guard live() else { throw Failure.cancelled }
                latent = try Self.floats(run(estimator, [
                    "noisy_latent": Self.tensor(latent, [1, channels, width]), "text_emb": embedding, "style_ttl": styleText, "latent_mask": latentMask,
                    "text_mask": mask, "current_step": Self.tensor([Float(step)], [1]), "total_step": total,
                ], "denoised_latent"))
                guard latent.count == channels * width else { throw Failure.model }
            }
            guard live() else { throw Failure.cancelled }
            return try Array(Self.floats(run(vocoder, ["latent": Self.tensor(latent, [1, channels, width])], "wav_tts")).prefix(frames))
        }

        private func run(_ session: ORTSession, _ inputs: [String: ORTValue], _ output: String) throws -> ORTValue {
            guard let value = try session.run(withInputs: inputs, outputNames: [output], runOptions: nil)[output] else { throw Failure.model }
            return value
        }

        private static func data<T>(_ values: [T]) -> NSMutableData {
            values.withUnsafeBytes { NSMutableData(bytes: $0.baseAddress, length: $0.count) }
        }
        private static func tensor(_ values: [Float], _ shape: [Int]) throws -> ORTValue {
            try ORTValue(tensorData: data(values), elementType: .float, shape: shape.map { NSNumber(value: $0) })
        }
        private static func floats(_ value: ORTValue) throws -> [Float] {
            let raw = try value.tensorData() as Data
            return raw.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        /// Normalverteiltes Rauschen nach Box und Muller
        private static func noise() -> Float {
            sqrt(-2 * log(Float.random(in: 0.0001...1))) * cos(2 * .pi * Float.random(in: 0...1))
        }
    }
}

#if DEBUG
extension VoiceEngine {
    /// Für den Simulator-Lauf auf GitHub: Stimme laden, sprechen, als Datei ablegen. Start mit `-voicetest YES`.
    @MainActor static func selfTest() async {
        let out = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var log = ""
        func note(_ s: String) { log += s + "\n"; try? log.write(to: out.appending(path: "stimme.txt"), atomically: true, encoding: .utf8) }
        note("Start")
        WattVoicePack.shared.load()
        while case .loading = WattVoicePack.shared.state { try? await Task.sleep(for: .seconds(1)) }
        note("Paket: \(WattVoicePack.shared.state), Auswahl: \(VoiceShelf.shared.activeID ?? "-")")
        let file = out.appending(path: "stimme.wav")
        let result: String = await withCheckedContinuation { done in
            shared.queue.async {
                do {
                    let begin = Date()
                    guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { throw Failure.model }
                    let target = try AVAudioFile(forWriting: file, settings: format.settings)
                    var length = 0.0
                    for piece in SpokenGerman.pieces("Um 15:30 Uhr hast du Zahnarzt. Das kostet 49,90 €.") {
                        let buffer = try shared.render(piece) { true }
                        length += Double(buffer.frameLength) / rate
                        try target.write(from: buffer)
                    }
                    done.resume(returning: "Fertig: \(length) s Ton in \(Date().timeIntervalSince(begin)) s")
                } catch { done.resume(returning: "Fehler: \(error)") }
            }
        }
        note(result)
        let speaker = Conductor.shared.speaker
        speaker.speak("Slimely hier. Die Leitung steht.")
        var peak: Float = 0
        let begin = Date()
        while speaker.isSpeaking, Date().timeIntervalSince(begin) < 40 { peak = max(peak, speaker.level); try? await Task.sleep(for: .milliseconds(50)) }
        note("Gesprochen in \(Date().timeIntervalSince(begin)) s, Pegel bis \(peak)")
        note("ENDE")
    }
}
#endif

/// Der Download zu Slimelys Stimme: rund 400 MB, einmalig.
@Observable @MainActor
final class WattVoicePack {
    static let shared = WattVoicePack()
    /// So heißt die Stimme in der Auswahl.
    static let id = "watt.m3"
    static let sizeGB = 0.4
    nonisolated private static let store = ModelStore(root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Voices", isDirectory: true))
    /// Feste Fassung mit Prüfsummen, damit nie etwas anderes geladen wird.
    nonisolated private static let manifest = ModelManifest(id: "Supertone/supertonic-3", revision: "3cadd1ee6394adea1bd021217a0e650ede09a323", files: [
        .init(path: "onnx/tts.json", size: 8253, sha256: "42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09"),
        .init(path: "onnx/unicode_indexer.json", size: 277_676, sha256: "9bf7346e43883a81f8645c81224f786d43c5b57f3641f6e7671a7d6c493cb24f"),
        .init(path: "voice_styles/M3.json", size: 290_198, sha256: "ea1ac35ccb91b0d7ecad533a2fbd0eec10c91513d8951e3b25fbba99954e159b"),
        .init(path: "onnx/duration_predictor.onnx", size: 3_700_147, sha256: "c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db"),
        .init(path: "onnx/text_encoder.onnx", size: 36_416_150, sha256: "c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff"),
        .init(path: "onnx/vocoder.onnx", size: 101_424_195, sha256: "085de76dd8e8d5836d6ca66826601f615939218f90e519f70ee8a36ed2a4c4ba"),
        .init(path: "onnx/vector_estimator.onnx", size: 256_534_781, sha256: "883ac868ea0275ef0e991524dc64f16b3c0376efd7c320af6b53f5b780d7c61c"),
    ], modelType: "supertonic", config: Data())

    private(set) var state: PackState
    @ObservationIgnored private var job: Task<Void, Never>?
    var isReady: Bool { state == .ready }

    /// Einmal beim Start angeboten, danach steht sie unter Downloads.
    var offered: Bool { didSet { UserDefaults.standard.set(offered, forKey: "voice.offered") } }

    private init() {
        state = Self.folderIfComplete() == nil ? .absent : .ready
        offered = UserDefaults.standard.bool(forKey: "voice.offered")
        NetGate.shared.onOffline { [weak self] in self?.cancel() }
    }

    nonisolated static func folderIfComplete() -> URL? { store.isComplete(manifest.id) ? store.directory(for: manifest.id) : nil }

    func load() {
        guard job == nil, !isReady else { return }
        state = .loading(0)
        KeepAwake.set("voice", true)
        job = Task {
            defer { job = nil; KeepAwake.set("voice", false) }
            do {
                try NetGate.shared.check()
                let total = Double(Self.manifest.totalBytes)
                try await ModelDownloader(store: Self.store).download(Self.manifest) { bytes in
                    let share = min(1, Double(bytes) / total)
                    Task { @MainActor in
                        let pack = WattVoicePack.shared
                        // Höchstens ganze Prozente melden, sonst zeichnet der Bildschirm bei jedem Paket neu
                        if case .loading(let old) = pack.state, share - old >= 0.01 { pack.state = .loading(share) }
                    }
                }
                state = .ready
                VoiceShelf.shared.chosen = nil
            } catch is CancellationError { state = .absent } catch { state = .failed(error.localizedDescription) }
        }
    }
    func cancel() { job?.cancel() }
    func remove() throws {
        VoiceEngine.shared.release()
        try Self.store.delete(Self.manifest.id)
        state = .absent
    }
}
