import Foundation
import Observation
import TorqueCore
import UIKit

/// Die KI von Timely. Antwortet über Apple Intelligence, ein geladenes Modell oder einen Cloud-Anbieter mit eigenem Schlüssel.
@Observable @MainActor
final class Brain: BrainProtocol, BrainSourcesProtocol, BrainV2Protocol, ExtensionBrain {

    static let builtIn: [ModelOption] = {
        let options = [
            ModelOption(id: LiteModel.gemma, name: "Gemma 4 E2B (LiteRT)",
                        detail: "Standard. Von Google, mit Googles eigener Laufzeit, sieht auch Bilder an. Ab 8 GB Speicher.", sizeGB: 2.5),
            ModelOption(id: "mlx-community/Qwen3.5-4B-MLX-4bit", name: "Qwen 3.5 4B",
                        detail: "Stark bei langen und kniffligen Fragen, nur Text. Ab 8 GB Speicher.", sizeGB: 3.1),
            ModelOption(id: "mlx-community/Qwen3.5-2B-MLX-4bit", name: "Qwen 3.5 2B",
                        detail: "Kleiner und schneller, macht bei langen Texten mehr Fehler.", sizeGB: 1.7),
            ModelOption(id: "mlx-community/gemma-4-e2b-it-4bit", name: "Gemma 4 E2B (MLX)",
                        detail: "Dasselbe Modell über Apples MLX. Nur Text, ab 8 GB Speicher.", sizeGB: 3.6),
            ModelOption(id: "mlx-community/Ministral-3-3B-Instruct-2512-4bit", name: "Ministral 3 3B",
                        detail: "Von Mistral, auf Deutsch ausgelegt.", sizeGB: 2.8),
            ModelOption(id: "mlx-community/gemma-4-e4b-it-4bit", name: "Gemma 4 E4B",
                        detail: "Der größere Bruder von E2B. Nur für iPhones mit 12 GB Speicher.", sizeGB: 5.2),
            ModelOption(id: "mlx-community/LFM3-1.7B-OptiQ-4bit", name: "LFM 3 1.7B",
                        detail: "Von Liquid AI, Oktober 2026. Schnell, auch auf Deutsch trainiert.", sizeGB: 1.4),
            ModelOption(id: "mlx-community/LFM2.5-1.2B-Instruct-4bit", name: "LFM 2.5 1.2B",
                        detail: "Für ältere iPhones. Reicht für kurze Antworten, Fakten bitte prüfen.", sizeGB: 0.7),
            ModelOption(id: "mlx-community/Huihui-Qwen3.5-4B-Claude-4.6-Opus-abliterated-4bit", name: "Qwen 3.5 4B abliterated",
                        detail: "Verweigert seltener, antwortet dafür oft ungenauer. Ab 8 GB Speicher.", sizeGB: 3.1),
        ]
        let best = recommendedID()
        return options.map { option in
            guard option.id == best else { return option }
            var marked = option
            marked.detail = "Empfohlen für dieses iPhone. " + option.detail
            return marked
        }
    }()

    /// iOS meldet etwas weniger als aufgedruckt, daher die krummen Grenzen.
    static func recommendedID(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> String {
        switch Double(memory) / 1e9 {
        case 7...: LiteModel.gemma
        case 5...: "mlx-community/Qwen3.5-2B-MLX-4bit"
        default: "mlx-community/LFM2.5-1.2B-Instruct-4bit"
        }
    }

    /// Grobe Rangfolge des Könnens, sonst zählt die Größe. Bei Gemma stecken Bild- und Tonteil mit in der Datei,
    /// die abliterated-Fassung ist trotz gleicher Größe ungenauer.
    private static let textWeight = [LiteModel.gemma: 2.9, "mlx-community/gemma-4-e2b-it-4bit": 2.9, "mlx-community/gemma-4-e4b-it-4bit": 4.4,
                                     "mlx-community/Huihui-Qwen3.5-4B-Claude-4.6-Opus-abliterated-4bit": 2.4]

    private enum Keys {
        static let source = "brain.source", custom = "brain.customModels", cloud = "brain.cloud"
        static let share = "brain.shareWithCloud", lastLocal = "brain.lastLocalModel", automatic = "brain.automatic"
        static let oldSelection = "brain.selectedModel", preferred = "brain.preferredLocal"
    }

    /// Einstellungen eines Anbieters. Der Schlüssel liegt nur im Schlüsselbund.
    private struct CloudSettings: Codable {
        var models: [String]
        var model: String?
        var baseURL: String?
        var vision: [String]?     // Modelle, die Bilder annehmen
    }

    // MARK: Zustand für die Oberfläche

    /// Einzige Wahrheit darüber, wer antwortet.
    private(set) var source: BrainSource
    private(set) var catalog: [ModelOption]
    /// Zustand der eingebauten Apple-KI, z. B. für einen Hinweis in den Einstellungen
    private(set) var appleState: AppleModel.State = .unsupported
    /// Modell, das zuletzt geantwortet hat
    private(set) var lastModelName = ""
    /// Welches Modell gerade lädt und woran der letzte Versuch gescheitert ist
    private(set) var downloadingID: String?
    private(set) var downloadProblem: (id: String, text: String)?
    /// Laufender Messlauf im Store
    struct Bench: Equatable { var index: Int; var total: Int; var name: String }
    private(set) var bench: Bench?
    private(set) var benchNote: String?
    /// Umschalter, Akku, Hitze und Restzeit
    let room = EngineRoom()
    private var preferredLocal: String?
    private var choosesItself: Bool
    private var downloaded: Set<String> = []
    private var cloud: [String: CloudSettings]
    private var sharing: Bool
    private var downloadProgress: (value: Double, detail: String)?
    private var isLoading = false
    private var failure: String?

    @ObservationIgnored private let store = ModelStore()
    @ObservationIgnored private let local = LocalModel()
    @ObservationIgnored private let lite = LiteModel()
    @ObservationIgnored private var liteIDs: Set<String> = [LiteModel.gemma]
    @ObservationIgnored private var lastStats: RunStats?
    @ObservationIgnored private let gate = GPUGate()
    @ObservationIgnored private var runs: [ObjectIdentifier: (control: RunControl, task: Task<Void, Never>, isCloud: Bool)] = [:]
    @ObservationIgnored private var downloadTask: Task<Void, Never>?
    @ObservationIgnored private var unloadWhenIdle = false
    @ObservationIgnored private var loadedLocal: String?

    init() {
        let defaults = UserDefaults.standard
        func stored<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        catalog = Self.builtIn + (stored([ModelOption].self, Keys.custom) ?? []).filter { option in !Self.builtIn.contains { $0.id == option.id } }
        cloud = stored([String: CloudSettings].self, Keys.cloud) ?? [:]
        sharing = defaults.bool(forKey: Keys.share)
        choosesItself = defaults.object(forKey: Keys.automatic) as? Bool ?? true
        source = stored(BrainSource.self, Keys.source) ?? defaults.string(forKey: Keys.oldSelection).map(BrainSource.local) ?? .apple
        downloaded = Set(catalog.map(\.id).filter(store.isComplete))
        liteIDs.formUnion(downloaded.filter { store.liteFile($0) != nil })
        preferredLocal = defaults.string(forKey: Keys.preferred)
        appleState = AppleModel.state
        settle()
        observeApp()
        room.onStop = { [weak self] in self?.cancel() }
        room.onSmaller = { [weak self] in self?.cancelDevice(reason: Reroute()) }
        room.onHalt = { [weak self] in
            self?.cancelDevice(reason: BrainError.tooHot)
            self?.unload()
        }
        NetGate.shared.deviceModelReady = { [weak self] in self?.hasDeviceModel ?? false }
        NetGate.shared.onOffline { [weak self] in
            guard let self else { return }
            for run in self.runs.values where run.isCloud { self.cancel(run.control, reason: NetError.offlineMode) }
            self.cancelDownload()
        }
    }

    var status: BrainStatus {
        if let downloadProgress { return .downloading(progress: downloadProgress.value, detail: downloadProgress.detail) }
        if isLoading { return .loading }
        if let failure { return .failed(failure) }
        return canAnswer ? .ready : .missing
    }

    /// Auch während eines Downloads oder nach einem Fehler kann die aktive Quelle noch antworten.
    var canAnswer: Bool { activeSource != nil }

    /// Wer gerade wirklich antwortet. Ohne Netz springt für die Cloud ein Modell auf dem Gerät ein.
    var activeSource: BrainSource? {
        guard isUsable(source) else { return nil }
        guard case .cloud = source, !NetGate.shared.allowed else { return source }
        return deviceSource
    }

    /// Die Cloud ist gewählt, aber gerade antwortet das Gerät.
    var isUsingFallback: Bool {
        if case .cloud = source { return !NetGate.shared.allowed && deviceSource != nil }
        return false
    }

    /// Irgendein Modell auf dem Gerät ist einsatzbereit.
    var hasDeviceModel: Bool { deviceSource != nil }

    private var deviceSource: BrainSource? {
        if let id = fallbackLocalID { return .local(id) }
        return isUsable(.apple) ? .apple : nil
    }

    /// Kann auch Persönliches beantworten, notfalls über ein Modell auf dem Gerät.
    var canAnswerPersonal: Bool { personalSource != nil }

    var selectedModelID: String? {
        if case .local(let id) = source { return id }
        return nil
    }

    var activeModelName: String {
        activeSource.map { name($0) } ?? "Keine KI"
    }

    private func name(_ source: BrainSource) -> String {
        switch source {
        case .apple: "Apple Intelligence"
        case .local(let id): catalog.first { $0.id == id }?.name ?? id
        case .cloud(let kind): cloudModel(kind) ?? kind.providerName
        }
    }

    // MARK: Wahl je Aufgabe

    var automatic: Bool {
        get { choosesItself }
        set {
            choosesItself = newValue
            UserDefaults.standard.set(newValue, forKey: Keys.automatic)
        }
    }

    var canSeeImages: Bool { !candidates(for: .vision, images: true, personal: false).isEmpty }

    /// Wer voraussichtlich antwortet, etwa um die Länge des Prompts darauf abzustimmen.
    func expected(for task: BrainTask, personal: Bool) -> BrainSource? {
        candidates(for: task, images: false, personal: personal).first
    }

    func run(_ request: BrainRequest) -> AsyncThrowingStream<String, Error> {
        stream(from: route(request), system: request.system, messages: prepared(request), maxTokens: request.maxTokens, precise: request.task == .code)
    }

    func finish(_ request: BrainRequest) async throws -> String {
        try await complete(from: route(request), system: request.system, messages: prepared(request), maxTokens: request.maxTokens, precise: request.task != .chat)
    }

    private func route(_ request: BrainRequest) -> Route {
        let images = !request.images.isEmpty || request.task == .vision
        var missing: Error = BrainError.missing
        if room.isHalted, hasDeviceModel {
            missing = BrainError.tooHot
        } else if images {
            missing = request.personal && !sharing && !candidates(for: .vision, images: true, personal: false).isEmpty ? BrainError.noPrivateVision : BrainError.noVision
        } else if request.personal, !candidates(for: request.task, images: false, personal: false).isEmpty {
            missing = BrainError.noPrivateModel
        }
        return Route(sources: candidates(for: request.task, images: images, personal: request.personal), missing: missing,
                     personal: request.personal, images: request.images, keeps: true)
    }

    private func prepared(_ request: BrainRequest) -> [ChatTurn] {
        guard !request.images.isEmpty, request.messages.last.map({ $0.role == .assistant || $0.text.allSatisfy(\.isWhitespace) }) ?? true else { return request.messages }
        return request.messages + [ChatTurn(role: .user, text: "Was ist auf dem Bild zu sehen?")]
    }

    /// Alle erlaubten Quellen, beste zuerst. Scheitert eine, kommt die nächste dran.
    private func candidates(for task: BrainTask, images: Bool, personal: Bool) -> [BrainSource] {
        let clouds = allowedClouds(personal: personal)
        // Bei „kritisch“ rechnet auf dem iPhone nichts mehr
        let usable = room.isHalted ? [] : catalog.filter { isUsable(.local($0.id)) }
        if images { return clouds.filter { seesImages($0) } + usable.map { BrainSource.local($0.id) }.filter { seesImages($0) } }

        let apple: [BrainSource] = isUsable(.apple) && !room.isHalted ? [.apple] : []
        let small = usable.sorted { $0.sizeGB < $1.sizeGB }.map { BrainSource.local($0.id) }
        if room.wantsSmallest {
            // Gilt auch gegen eine feste Wahl auf dem Gerät. Eine gewählte Cloud kostet kaum Akku und bleibt.
            let least = Array(small.prefix(1)), device = task == .quick ? apple + least : least + apple
            return task == .quick && !isCloud(source) ? device + clouds : clouds + device
        }
        let strong = usable.sorted { strength($0) > strength($1) }.map { BrainSource.local($0.id) }
        let everyday = usable.sorted { everydayRank($0) < everydayRank($1) }.map { BrainSource.local($0.id) }
        var order: [BrainSource]
        switch (task, room.gear) {
        case (.quick, _): order = apple + small + clouds
        case (.summary, .thorough): order = strong + apple + clouds
        case (.summary, _): order = apple + small + clouds
        case (_, .thorough): order = clouds + strong + apple
        default: order = clouds + (preferredLocal == Self.appleKey ? apple + everyday : everyday + apple)
        }
        if !choosesItself {
            // Feste Wahl des Nutzers zuerst. Ersatz kommt nur vom Gerät, nie von selbst aus der Cloud.
            order.removeAll { if case .cloud = $0 { true } else { false } }
            if isUsable(source), isCloud(source) ? clouds.contains(source) : !room.isHalted {
                order.removeAll { $0 == source }
                order.insert(source, at: 0)
            }
        }
        return order
    }

    /// Freigegeben heißt: Der Nutzer hat diese Cloud gewählt oder das Teilen erlaubt. Persönliches geht nur mit Teilen raus.
    private func allowedClouds(personal: Bool) -> [BrainSource] {
        guard NetGate.shared.allowed, sharing || !personal else { return [] }
        let all = CloudKind.allCases.map(BrainSource.cloud).filter { isUsable($0) }
        let chosen = all.filter { $0 == source }
        return sharing && choosesItself ? chosen + all.filter { $0 != source } : chosen
    }

    private func isCloud(_ source: BrainSource) -> Bool { if case .cloud = source { true } else { false } }

    private func seesImages(_ source: BrainSource) -> Bool {
        if case .local(let id) = source { return isLite(id) && id.lowercased().contains("gemma-4") }
        guard case .cloud(let kind) = source, let model = cloudModel(kind) else { return false }
        return cloud[kind.rawValue]?.vision?.contains(model) ?? CloudReader.seesImages(kind, model)
    }

    private func strength(_ option: ModelOption) -> Double { Self.textWeight[option.id] ?? option.sizeGB }

    private func isLite(_ id: String) -> Bool { liteIDs.contains(id) }

    /// Im Alltag zuerst die Empfehlung aus dem Messlauf, dann der Standard, dann nach Können.
    private func everydayRank(_ option: ModelOption) -> Double {
        if option.id == preferredLocal { return -2000 }
        return option.id == LiteModel.gemma ? -1000 : -strength(option)
    }

    /// Unter diese Größe geht der Wechsel bei Hitze.
    private func smaller(than source: BrainSource) -> BrainSource? {
        guard case .local(let id) = source, let size = catalog.first(where: { $0.id == id })?.sizeGB else { return nil }
        if let option = catalog.filter({ isUsable(.local($0.id)) && $0.sizeGB < size }).min(by: { $0.sizeGB < $1.sizeGB }) { return .local(option.id) }
        return isUsable(.apple) ? .apple : nil
    }

    /// Für Aufrufe ohne eigene Wahl: dieselben Regeln für Akku und Hitze.
    private func tempered(_ source: BrainSource?) -> BrainSource? {
        guard let source, !isCloud(source) else { return source }
        if room.isHalted { return nil }
        guard room.wantsSmallest, case .local = source else { return source }
        return catalog.filter { isUsable(.local($0.id)) }.min { $0.sizeGB < $1.sizeGB }.map { .local($0.id) } ?? source
    }

    /// Wer auf dem Gerät einspringt, wenn die gewählte KI scheitert oder schweigt. Nie eine Cloud.
    private var spares: [BrainSource] {
        guard !room.isHalted else { return [] }
        let small = catalog.filter { isUsable(.local($0.id)) }.min { $0.sizeGB < $1.sizeGB }.map { [BrainSource.local($0.id)] } ?? []
        return (isUsable(.apple) ? [.apple] : []) + small
    }

    /// Wie viele Zeichen aus Dateien neben Gespräch und Daten noch in den Prompt passen.
    func materialRoom(personal: Bool) -> Int {
        switch expected(for: .chat, personal: personal) {
        case .cloud: 60_000
        case .local(let id): isLite(id) ? max(5000, (LiteModel.context - 2200) * 3) : 14_000
        case .apple, nil: 4500
        }
    }

    // MARK: Antworten

    func stream(system: String, messages: [ChatTurn], maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        stream(from: Route(tempered(activeSource), spare: spares, missing: deviceProblem(.missing)), system: system, messages: messages, maxTokens: maxTokens)
    }

    func complete(system: String, prompt: String, maxTokens: Int) async throws -> String {
        try await complete(from: Route(tempered(activeSource), spare: spares, missing: deviceProblem(.missing)), system: system, messages: [ChatTurn(role: .user, text: prompt)], maxTokens: maxTokens, precise: true)
    }

    func streamPersonal(system: String, messages: [ChatTurn], maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        stream(from: Route(tempered(personalSource), spare: spares, missing: deviceProblem(personalProblem), personal: true), system: system, messages: messages, maxTokens: maxTokens)
    }

    func completePersonal(system: String, prompt: String, maxTokens: Int) async throws -> String {
        try await complete(from: Route(tempered(personalSource), spare: spares, missing: deviceProblem(personalProblem), personal: true), system: system, messages: [ChatTurn(role: .user, text: prompt)],
                           maxTokens: maxTokens, precise: true)
    }

    /// Wer Persönliches sehen darf: die aktive Quelle, sonst ein geladenes Modell, sonst Apple. Nie eine nicht freigegebene Cloud.
    private var personalSource: BrainSource? { mayUsePersonalData ? activeSource : deviceSource }

    private func deviceProblem(_ usual: BrainError) -> BrainError { room.isHalted && hasDeviceModel ? .tooHot : usual }

    private var personalProblem: BrainError { mayUsePersonalData ? .missing : .noPrivateModel }

    /// Wer eine Anfrage beantworten darf, in dieser Reihenfolge. Steht vor dem Start fest, ein späterer Wechsel leitet nichts um.
    private struct Route {
        var sources: [BrainSource]
        var missing: Error
        var personal = false
        var images: [URL] = []
        var keeps = false        // Folgefragen dürfen auf dem Gelesenen aufbauen

        init(sources: [BrainSource], missing: Error, personal: Bool, images: [URL], keeps: Bool = false) {
            self.sources = sources; self.missing = missing; self.personal = personal; self.images = images; self.keeps = keeps
        }
        init(_ source: BrainSource?, spare: [BrainSource] = [], missing: Error, personal: Bool = false) {
            self.init(sources: source.map { first in [first] + spare.filter { $0 != first } } ?? [], missing: missing, personal: personal, images: [])
        }
    }

    private func stream(from route: Route, system: String, messages: [ChatTurn], maxTokens: Int, precise: Bool = false) -> AsyncThrowingStream<String, Error> {
        // Jeder Wert ist der ganze Text, also reicht der neueste
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: String.self, throwing: Error.self, bufferingPolicy: .bufferingNewest(1))
        let control = start(route, system: system, turns: messages, maxTokens: maxTokens, precise: precise,
                            onText: { continuation.yield($0) },
                            onEnd: { result in
                                switch result {
                                case .success: continuation.finish()
                                case .failure(let error): continuation.finish(throwing: error)
                                }
                            })
        continuation.onTermination = { [weak self] reason in
            guard case .cancelled = reason else { return }
            Task { @MainActor in self?.cancel(control, reason: CancellationError()) }
        }
        return stream
    }

    private func complete(from route: Route, system: String, messages: [ChatTurn], maxTokens: Int, precise: Bool) async throws -> String {
        let box = ControlBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                box.control = start(route, system: system, turns: messages, maxTokens: maxTokens, precise: precise,
                                    onText: { _ in },
                                    onEnd: { continuation.resume(with: $0) })
                if Task.isCancelled, let control = box.control { cancel(control, reason: CancellationError()) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                if let control = box.control { self?.cancel(control, reason: CancellationError()) }
            }
        }
    }

    func cancel() { cancelRuns(reason: CancellationError()) }

    /// Lädt das Modell schon vor der ersten Frage, etwa sobald das Mikrofon aufgeht.
    func warmUp() async {
        guard case .local(let id) = expected(for: .chat, personal: true), UIApplication.shared.applicationState == .active else { return }
        guard !room.isHalted else { return }
        try? await loadLocal(id, vision: false, control: nil)
        if isLite(id) { await lite.warm() }
    }

    private func start(_ route: Route, system: String, turns: [ChatTurn], maxTokens: Int, precise: Bool,
                       onText: @escaping @Sendable (String) -> Void,
                       onEnd: @escaping @Sendable (Result<String, Error>) -> Void) -> RunControl {
        let control = RunControl(gate: gate, pace: room.pace)
        let key = ObjectIdentifier(control)
        let task = Task { [weak self] in
            let result: Result<String, Error>
            do {
                guard let self else { throw CancellationError() }
                result = .success(try await self.answer(route, system: system, turns: turns, maxTokens: maxTokens, precise: precise, control: control, onText: onText))
            } catch {
                result = .failure(control.reason ?? error)
            }
            self?.finished(key)
            onEnd(result)
        }
        runs[key] = (control, task, route.sources.first.map { isCloud($0) } ?? false)
        return control
    }

    /// Probiert die Quellen der Reihe nach. Gemeldet wird der erste Fehler, er betrifft die beste Quelle.
    private func answer(_ route: Route, system: String, turns: [ChatTurn], maxTokens: Int, precise: Bool, control: RunControl,
                        onText: @escaping @Sendable (String) -> Void) async throws -> String {
        guard !turns.isEmpty else { throw BrainError.empty }
        var first: Error?
        var queue = route.sources
        while !queue.isEmpty {
            let source = queue.removeFirst()
            // Freigabe und Netz können sich geändert haben, während das vorige Modell scheiterte
            if isCloud(source), route.personal && !sharing || !NetGate.shared.allowed {
                first = first ?? (NetGate.shared.allowed ? BrainError.noPrivateModel : NetError.noNetwork)
                continue
            }
            runs[ObjectIdentifier(control)]?.isCloud = isCloud(source)
            let started = Flag(), latest = Latest()
            // Ein eigener Abschnitt je Versuch: Bleibt eine KI stumm, endet nur er, und die nächste kommt dran
            let leg = control.leg()
            let link = control.onCancel { leg.cancel(control.reason ?? CancellationError()) }
            leg.expect(within: Patience.seconds(kind(source), isCloud(source) ? .first : .load, hot: room.thermal >= 2))
            let watch = Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    if !Task.isCancelled, leg.isOverdue { leg.cancel(BrainError.silent); return }
                }
            }
            defer { watch.cancel(); control.clearOnCancel(link) }
            do {
                let device = !isCloud(source)
                if device, room.isHalted { throw BrainError.tooHot }
                if device { room.began() }
                defer { if device { room.ended() } }
                let show: @Sendable (String) -> Void = { [weak self] text in
                    // Nach dem Abbruch redet niemand mehr dazwischen
                    guard leg.reason == nil else { return }
                    leg.touch()
                    let clean = precise ? text : AnswerCleaner.clean(text, finished: false)
                    guard precise || AnswerCleaner.hasContent(clean) else { return }
                    if started.raise(), device { Task { @MainActor in self?.room.writes() } }
                    latest.text = clean
                    onText(clean)
                }
                let images = route.images, keeps = route.keeps && !precise
                var result = try await raced(leg) {
                    try await self.answer(from: source, system: system, turns: turns, images: images, maxTokens: maxTokens, precise: precise, keeps: keeps, control: leg, onText: show)
                }
                if !precise {
                    result.text = AnswerCleaner.clean(result.text)
                    // Nur Steuerzeichen oder ein leeres Diagramm sind keine Antwort
                    guard AnswerCleaner.hasContent(result.text) else { throw BrainError.empty }
                    onText(result.text)
                }
                failure = nil
                lastModelName = name(source)
                lastStats = result.stats
                if let stats = result.stats, let key = speedKey(source) { room.record(stats, for: key) }
                return result.text
            } catch {
                // Wegen Hitze gewechselt: dieselbe Frage noch einmal, kleiner
                if control.reason is Reroute, control.acceptReroute() {
                    queue = [smaller(than: source) ?? source]
                    continue
                }
                // Mitten im Satz verstummt: Was da ist, bleibt stehen, mit einem ehrlichen Schluss
                if control.reason == nil, !Task.isCancelled, !precise, started.isUp, let stuck = error as? BrainError, [.silent, .memory, .stumbled].contains(stuck) {
                    lastModelName = name(source)
                    lastStats = nil
                    let text = latest.text + "\n\n" + (stuck == .memory ? "Hier ist mir der Speicher ausgegangen." : "Hier ist die KI stehen geblieben.") + " Schreib „weiter“, dann mache ich weiter."
                    onText(text)
                    return text
                }
                // Halb gesprochene Antworten fängt kein zweites Modell neu an
                if control.reason != nil || error is CancellationError || Task.isCancelled || started.isUp { throw error }
                first = first ?? error
            }
        }
        throw first ?? route.missing
    }

    private func kind(_ source: BrainSource) -> Patience.Engine {
        switch source { case .apple: .apple; case .local(let id): isLite(id) ? .lite : .mlx; case .cloud: .cloud }
    }

    /// Kleine Modelle verlieren in der langen Anleitung den Faden und plappern sie nach.
    private func isSmall(_ source: BrainSource) -> Bool {
        switch source { case .apple: true; case .local(let id): catalog.first { $0.id == id }.map { strength($0) < 3 } ?? true; case .cloud: false }
    }

    private func answer(from chosen: BrainSource, system full: String, turns: [ChatTurn], images: [URL], maxTokens: Int, precise: Bool, keeps: Bool, control: RunControl,
                        onText: @escaping @Sendable (String) -> Void) async throws -> Generated {
        let system = isSmall(chosen) ? PromptDiet.slim(full, question: turns.last?.text ?? "") : full
        let characters = turns.reduce(system.count) { $0 + $1.text.count }
        switch chosen {
        case .local(let id):
            let lite = isLite(id), vision = !images.isEmpty
            // Bilder rechnen anders als Text, dafür gibt es keine ehrliche Restzeit
            room.start(vision ? "" : id, characters: characters, limit: maxTokens, loading: loadedLocal != id, canSlow: !lite, hasSmaller: !vision && smaller(than: chosen) != nil)
            try await loadLocal(id, vision: vision, control: control)
            let onRead: @Sendable (Int) -> Void = { [weak self] tokens in Task { @MainActor in self?.room.reads(tokens) } }
            let sampling: Sampling = precise ? .precise : .chat
            guard lite else {
                return try await local.generate(id: id, system: system, turns: turns, maxTokens: maxTokens, sampling: sampling, keeps: keeps, control: control, onRead: onRead, onText: onText)
            }
            let pictures = try await ImageInput.jpegs(Array(images.suffix(LiteModel.maxImages)))
            return try await self.lite.generate(id: id, system: system, turns: turns, images: pictures, maxTokens: maxTokens, sampling: sampling, keeps: keeps, control: control,
                                                onRead: onRead, onText: onText)
        case .apple:
            room.start(Self.appleKey, characters: characters, limit: maxTokens, loading: false, canSlow: false, hasSmaller: false)
            return try await AppleModel.generate(system: system, turns: turns, maxTokens: maxTokens, precise: precise, control: control, onText: onText)
        case .cloud(let kind):
            guard let usual = cloudModel(kind) else { throw CloudError.noModels }
            let line = CloudTier.line(kind, all: cloudModels(kind), usual: usual, heavy: CloudTier.heavy)
            let access = try access(kind)
            let pictures = try await ImageInput.jpegs(images)
            if let reason = control.reason { throw reason }
            try NetGate.shared.check()
            for (i, model) in line.enumerated() {
                do {
                    let text = try await CloudModel.generate(access: access, model: model, system: system, turns: turns, images: pictures, maxTokens: maxTokens, precise: precise,
                                                             isCancelled: { control.reason != nil }, onText: onText)
                    CloudMeter.shared.count(model)
                    return Generated(text: text, stats: nil)
                } catch let error as CloudError where error == .limit && i + 1 < line.count {
                    CloudMeter.shared.count(model, limit: true)
                }
            }
            throw CloudError.limit
        }
    }

    private static let appleKey = "apple"
    private func speedKey(_ source: BrainSource) -> String? {
        switch source { case .apple: Self.appleKey; case .local(let id): id; case .cloud: nil }
    }

    private func loadLocal(_ id: String, vision: Bool, control: RunControl?) async throws {
        isLoading = true
        defer { isLoading = false }
        let fresh = loadedLocal != id, start = Date()
        loadedLocal = nil
        do {
            // Nie zwei große Modelle zugleich im Speicher
            if isLite(id) {
                await local.unload()
                try await lite.load(id: id, store: store, vision: vision, control: control)
            } else {
                await lite.unload()
                try await local.load(id: id, store: store, control: control)
            }
            loadedLocal = id
            let seconds = Date().timeIntervalSince(start)
            if fresh, !vision, seconds > 0.2, control?.wasHeldUp != true { room.loaded(id, seconds: seconds) }
            failure = nil
        } catch let error as ModelError {
            failure = error.localizedDescription
            throw error
        }
    }

    private func finished(_ key: ObjectIdentifier) {
        runs[key] = nil
        if runs.isEmpty, unloadWhenIdle { unload() }
    }

    private func cancel(_ control: RunControl, reason: Error) {
        guard let run = runs[ObjectIdentifier(control)] else { return }
        // Zuerst der Task, sonst läuft der Prompt-Aufbau nach dem Aufwecken weiter
        run.task.cancel()
        control.cancel(reason)
    }

    private func cancelRuns(reason: Error) {
        for run in runs.values { cancel(run.control, reason: reason) }
    }

    /// Nur Antworten vom iPhone, eine Cloud-Antwort macht es nicht heiß.
    private func cancelDevice(reason: Error) {
        for run in runs.values where !run.isCloud {
            // Beim Wechsel des Modells lebt der Task weiter
            if reason is Reroute { run.control.cancel(reason) } else { cancel(run.control, reason: reason) }
        }
    }

    private func unload() {
        unloadWhenIdle = false
        loadedLocal = nil
        Task {
            await local.unload()
            await lite.unload()
        }
    }

    /// Ein paar Sekunden Aufschub, damit die Laufzeit ihren letzten Schritt noch sauber beendet.
    private func unloadForBackground() {
        unloadWhenIdle = false
        loadedLocal = nil
        let app = UIApplication.shared, ticket = app.beginBackgroundTask(expirationHandler: nil)
        Task {
            await local.unload()
            await lite.unload()
            await lite.settle()
            app.endBackgroundTask(ticket)
        }
    }

    // MARK: Quellen

    /// Wechselt nur zu einer Quelle, die auch antworten kann.
    func use(_ new: BrainSource) {
        guard isUsable(new) else { return }
        failure = nil
        guard new != source else { return }
        cancel()
        activate(new)
    }

    func isUsable(_ source: BrainSource) -> Bool {
        switch source {
        case .apple: appleState == .ready
        case .local(let id): (isLite(id) ? LiteModel.isSupported : LocalModel.isSupported) && downloaded.contains(id)
        case .cloud(let kind): isConnected(kind)
        }
    }

    private func activate(_ new: BrainSource) {
        source = new
        save(new, Keys.source)
        if case .local(let id) = new { UserDefaults.standard.set(id, forKey: Keys.lastLocal) }
        unload()
    }

    /// Fällt die aktive Quelle weg: erst Apple, dann irgendein geladenes Modell. Nie von selbst in die Cloud.
    private func settle() {
        guard !isUsable(source) else { return }
        if isUsable(.apple) {
            activate(.apple)
        } else if let id = fallbackLocalID {
            activate(.local(id))
        } else if source != .apple {
            activate(.apple)
        }
    }

    /// Das zuletzt benutzte geladene Modell, sonst das erste aus dem Katalog.
    private var fallbackLocalID: String? {
        if case .local(let id) = source, isUsable(source) { return id }
        if let last = UserDefaults.standard.string(forKey: Keys.lastLocal), isUsable(.local(last)) { return last }
        return catalog.filter { isUsable(.local($0.id)) }.min { everydayRank($0) < everydayRank($1) }?.id
    }

    // MARK: Cloud

    var shareWithCloud: Bool {
        get { sharing }
        set {
            guard newValue != sharing else { return }
            sharing = newValue
            UserDefaults.standard.set(newValue, forKey: Keys.share)
            // Widerrufen gilt sofort, auch für laufende Anfragen
            if !newValue { for run in runs.values where run.isCloud { cancel(run.control, reason: CancellationError()) } }
        }
    }

    // Bewusst nach der gewählten Quelle, nicht nach dem Ersatz: was offline in den Verlauf kommt, ginge sonst später zur Cloud.
    var mayUsePersonalData: Bool {
        if case .cloud = source { return sharing }
        return true
    }

    func isConnected(_ kind: CloudKind) -> Bool { cloud[kind.rawValue] != nil }
    func cloudModels(_ kind: CloudKind) -> [String] { cloud[kind.rawValue]?.models ?? [] }
    func cloudModel(_ kind: CloudKind) -> String? { cloud[kind.rawValue]?.model }
    /// Gespeicherte Adresse des eigenen Servers, zum Anzeigen
    func cloudBaseURL(_ kind: CloudKind) -> String? { cloud[kind.rawValue]?.baseURL }

    func connect(_ kind: CloudKind, key: String, baseURL: String?) async throws -> [String] {
        try NetGate.shared.check()
        let access = try CloudAccess(kind: kind, key: key, baseURL: baseURL)
        let models = try await CloudModel.models(access)
        // Erst nach der Prüfung speichern, ein Tippfehler überschreibt so keinen gültigen Zugang
        try Keychain.set(Data(access.key.utf8), for: Self.keychainName(kind))
        remember(models, kind, baseURL: kind == .custom ? access.base.absoluteString : nil)
        return models.all
    }

    /// Lädt die Modellliste mit dem gespeicherten Schlüssel neu.
    func refreshCloudModels(_ kind: CloudKind) async throws -> [String] {
        try NetGate.shared.check()
        let models = try await CloudModel.models(try access(kind))
        guard isConnected(kind) else { return [] }
        remember(models, kind, baseURL: cloudBaseURL(kind))
        return models.all
    }

    func disconnect(_ kind: CloudKind) {
        for run in runs.values where run.isCloud { cancel(run.control, reason: CancellationError()) }
        Keychain.delete(Self.keychainName(kind))
        cloud[kind.rawValue] = nil
        save(cloud, Keys.cloud)
        settle()
    }

    func setCloudModel(_ kind: CloudKind, _ id: String) {
        guard cloudModels(kind).contains(id) else { return }
        cloud[kind.rawValue]?.model = id
        // Selbst ausgesucht gilt für alles
        if kind == .gemini { CloudTier.split = false }
        save(cloud, Keys.cloud)
    }

    private func remember(_ models: (all: [String], vision: [String]), _ kind: CloudKind, baseURL: String?) {
        let kept = cloudModel(kind).flatMap { models.all.contains($0) ? $0 : nil }
        cloud[kind.rawValue] = CloudSettings(models: models.all, model: kept ?? CloudReader.preferred(kind, from: models.all), baseURL: baseURL, vision: models.vision)
        save(cloud, Keys.cloud)
    }

    private func access(_ kind: CloudKind) throws -> CloudAccess {
        guard isConnected(kind), let data = Keychain.get(Self.keychainName(kind)) else { throw CloudError.badKey }
        return try CloudAccess(kind: kind, key: String(decoding: data, as: UTF8.self), baseURL: cloudBaseURL(kind))
    }

    private static func keychainName(_ kind: CloudKind) -> String { "cloud.\(kind.rawValue).key" }

    // MARK: Modelle

    func isDownloaded(_ id: String) -> Bool { downloaded.contains(id) }

    /// Lädt ein Modell aus dem Katalog oder jedes andere passende Repo und wählt es danach aus.
    func download(_ option: ModelOption) async {
        guard downloadTask == nil else { return }
        let task = Task { await runDownload(option) }
        downloadTask = task
        await task.value
        downloadTask = nil
    }

    func cancelDownload() { downloadTask?.cancel() }

    private func runDownload(_ option: ModelOption) async {
        failure = nil
        downloadProblem = nil
        downloadingID = option.id
        downloadProgress = (0, "Prüfe Modell")
        KeepAwake.set("download", true)
        defer {
            downloadProgress = nil
            downloadingID = nil
            KeepAwake.set("download", false)
        }
        do {
            let id = try ModelDownloader.normalizedID(option.id)
            if !isDownloaded(id) {
                try NetGate.shared.check()
                let downloader = ModelDownloader(store: store)
                let manifest = try await downloader.manifest(for: id)
                if !manifest.isLite { guard await LocalModel.supports(manifest) else { throw ModelError.unsupported(manifest.modelType) } }
                remember(option, id: id, bytes: manifest.totalBytes)
                let total = manifest.totalBytes
                let throttle = Throttle(interval: 0.2)
                try await downloader.download(manifest) { [weak self] bytes in
                    guard bytes >= total || throttle.passes() else { return }
                    Task { @MainActor in self?.showProgress(bytes, of: total) }
                }
                try Task.checkCancellation()
                if manifest.isLite { liteIDs.insert(id) }
                downloaded.insert(id)
            }
            use(.local(id))
        } catch is CancellationError {
            // Teildateien bleiben, der nächste Versuch macht dort weiter
        } catch {
            failure = error.localizedDescription
            downloadProblem = (option.id, error.localizedDescription)
        }
    }

    private func showProgress(_ bytes: Int64, of total: Int64) {
        guard downloadProgress != nil, total > 0 else { return }
        let value = min(1, Double(bytes) / Double(total))
        let done = String(format: "%.2f", Double(bytes) / 1e9).replacingOccurrences(of: ".", with: ",")
        let all = String(format: "%.2f", Double(total) / 1e9).replacingOccurrences(of: ".", with: ",")
        downloadProgress = (value, "\(done) von \(all) GB, \(Int(value * 100)) %")
    }

    private func remember(_ option: ModelOption, id: String, bytes: Int64) {
        guard !catalog.contains(where: { $0.id == id }) else { return }
        let name = option.name.isEmpty || option.name == option.id ? String(id.split(separator: "/").last ?? "") : option.name
        catalog.append(ModelOption(id: id, name: name, detail: option.detail.isEmpty ? "Eigenes Modell" : option.detail,
                                   sizeGB: (Double(bytes) / 1e8).rounded() / 10))
        saveCustom()
    }

    func deleteModel(id: String) throws {
        // Mit der automatischen Wahl kann jedes geladene Modell gerade arbeiten
        cancel()
        unload()
        try store.delete(id)
        downloaded.remove(id)
        room.forget(id)
        if isLite(id) { try? FileManager.default.removeItem(at: LiteModel.cacheFolder) }
        if preferredLocal == id { preferredLocal = nil; UserDefaults.standard.removeObject(forKey: Keys.preferred) }
        if !Self.builtIn.contains(where: { $0.id == id }) {
            catalog.removeAll { $0.id == id }
            saveCustom()
        }
        settle()
    }

    private func saveCustom() {
        save(catalog.filter { option in !Self.builtIn.contains { $0.id == option.id } }, Keys.custom)
    }

    private func save(_ value: some Encodable, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }

    // MARK: Messlauf

    /// Misst jedes geladene Modell mit demselben Text. Der erste, kurze Lauf wärmt nur auf.
    func measureAll() async {
        guard bench == nil else { return }
        guard runs.isEmpty else { benchNote = "Warte, bis die laufende Antwort fertig ist."; return }
        guard room.thermal < 2 else { benchNote = "Das iPhone ist zu warm, da misst man nur die Hitze. Versuch es später."; return }
        guard room.allowsLongWork else { benchNote = BrainError.saving.localizedDescription; return }
        let list = catalog.filter { isUsable(.local($0.id)) }.map { BrainSource.local($0.id) } + (isUsable(.apple) ? [.apple] : [])
        guard !list.isEmpty else { benchNote = "Es ist noch kein Modell geladen."; return }
        benchNote = nil
        room.isMeasuring = true
        KeepAwake.set("bench", true)
        defer {
            bench = nil
            room.isMeasuring = false
            KeepAwake.set("bench", false)
        }
        var failed: [String] = []
        for (index, source) in list.enumerated() {
            bench = Bench(index: index + 1, total: list.count, name: name(source))
            do {
                _ = try await complete(from: Route(source, missing: BrainError.missing), system: "", messages: [ChatTurn(role: .user, text: "Sag Hallo.")], maxTokens: 8, precise: true)
                lastStats = nil
                _ = try await complete(from: Route(source, missing: BrainError.missing), system: "Antworte auf Deutsch, ohne Markdown.",
                                       messages: [ChatTurn(role: .user, text: Self.benchText)], maxTokens: 96, precise: true)
                if let stats = lastStats, let key = speedKey(source) { room.measured(stats, for: key) } else { failed.append(name(source)) }
            } catch {
                if error is CancellationError || Task.isCancelled { benchNote = "Messlauf abgebrochen."; return }
                if error as? BrainError == .tooHot || error as? BrainError == .background { benchNote = error.localizedDescription; return }
                failed.append(name(source))
            }
            guard room.thermal < 2 else { benchNote = "Das iPhone ist warm geworden, der Rest wäre nicht mehr vergleichbar."; return }
        }
        if !failed.isEmpty { benchNote = "Nicht gemessen: \(failed.joined(separator: ", "))." }
    }

    func cancelMeasuring() { if bench != nil { cancel() } }

    /// Vorschlag aus den Messwerten. nil, solange kein Messlauf da ist.
    var advice: BrainSource? {
        var list: [ModelAdvice.Candidate] = []
        for option in catalog where isUsable(.local(option.id)) {
            if let speed = room.speeds[option.id], speed.measured != nil { list.append(.init(id: option.id, quality: strength(option), speed: speed)) }
        }
        if isUsable(.apple), let speed = room.speeds[Self.appleKey], speed.measured != nil { list.append(.init(id: Self.appleKey, quality: 2, speed: speed)) }
        return ModelAdvice.best(list).map { $0 == Self.appleKey ? .apple : .local($0) }
    }

    func speed(of source: BrainSource) -> Speed? { speedKey(source).flatMap { room.speeds[$0] } }
    func title(of source: BrainSource) -> String { name(source) }

    /// Übernimmt den Vorschlag, auch für die automatische Wahl.
    func accept(_ source: BrainSource) {
        preferredLocal = speedKey(source)
        UserDefaults.standard.set(preferredLocal, forKey: Keys.preferred)
        use(source)
    }

    private static let benchText = """
    Fasse den Text in fünf Sätzen zusammen.

    Der Leuchtturm auf der kleinen Insel wurde im Jahr 1887 gebaut, nachdem in einem einzigen Winter drei Schiffe an den Klippen zerbrochen waren. Die Steine kamen mit flachen Booten vom Festland, und weil der Anleger bei Sturm unter Wasser stand, dauerte der Bau fast vier Jahre. Der erste Wärter zog mit seiner Frau, zwei Kindern und einer Ziege ein. Jeden Abend trug er zwölf Liter Öl die 148 Stufen nach oben, putzte die Linse und zog das Uhrwerk auf, das den Schirm drehte. Schlief er ein, blieb das Licht stehen, und dann musste er am nächsten Morgen einen Bericht schreiben.
    Im Jahr 1931 kam der Strom. Ein Kabel wurde durch die Bucht gelegt, riss im zweiten Jahr und wurde danach tiefer vergraben. Der Wärter blieb trotzdem, denn das Nebelhorn arbeitete mit Druckluft und verlangte Pflege. Nach dem Krieg diente der Turm einige Zeit als Wetterstation. Aus den Aufzeichnungen weiß man heute, dass die Stürme im Februar am längsten dauerten und dass es im August 1959 sechs Wochen lang nicht regnete.
    Seit 1994 läuft alles von allein. Zweimal im Jahr kommt ein Techniker, prüft die Lampe, tauscht den Akku und fettet die Türangeln. Der Verein auf dem Festland möchte aus dem Wohnhaus ein kleines Museum machen. Bisher fehlt das Geld für ein neues Dach, und die Fähre darf nur bei ruhiger See anlegen. Im letzten Sommer kamen trotzdem 2.400 Besucher, die meisten wegen der Aussicht.
    """

    // MARK: Nachts

    /// Nur Apples Modell: Im Hintergrund erlaubt iOS keiner App die GPU.
    var canWorkAtNight: Bool { isUsable(.apple) && !room.isHalted }

    func finishInBackground(system: String, prompt: String, maxTokens: Int) async throws -> String {
        guard canWorkAtNight else { throw BrainError.appleNotReady }
        try Task.checkCancellation()
        // Eigene Steuerung, sonst bricht der Wechsel in den Hintergrund auch diese Arbeit ab
        return try await AppleModel.generate(system: system, turns: [ChatTurn(role: .user, text: prompt)], maxTokens: maxTokens, precise: true,
                                             control: RunControl(gate: GPUGate()), onText: { _ in }).text
    }

    // MARK: App-Zustand

    private func observeApp() {
        on(UIApplication.willResignActiveNotification) { $0.gate.set(open: false) }
        on(UIApplication.didBecomeActiveNotification) {
            $0.gate.set(open: true)
            $0.appleState = AppleModel.state
            $0.settle()
        }
        on(UIApplication.didEnterBackgroundNotification) {
            $0.gate.set(open: false)
            $0.cancelRuns(reason: BrainError.background)
            $0.unloadForBackground()
        }
        on(UIApplication.didReceiveMemoryWarningNotification) {
            // Eine laufende Antwort noch zu Ende bringen, dann den Speicher freigeben
            if $0.runs.isEmpty { $0.unload() } else { $0.unloadWhenIdle = true }
        }
    }

    private func on(_ name: Notification.Name, _ action: @escaping @MainActor @Sendable (Brain) -> Void) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
    }
}

/// Lässt höchstens alle `interval` Sekunden einen Aufruf durch.
private final class Throttle: @unchecked Sendable {
    private let lock = NSLock()
    private let interval: TimeInterval
    private var last = Date.distantPast
    init(interval: TimeInterval) { self.interval = interval }

    func passes() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard Date().timeIntervalSince(last) >= interval else { return false }
        last = Date()
        return true
    }
}

/// Der letzte sichtbare Stand einer Antwort
private final class Latest: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = ""
    var text: String {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// Merkt sich über Threads hinweg, ob schon Text ankam.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var up = false
    var isUp: Bool { lock.withLock { up } }
    /// true beim ersten Mal
    @discardableResult func raise() -> Bool { lock.withLock { defer { up = true }; return !up } }
}

@MainActor private final class ControlBox {
    var control: RunControl?
    nonisolated init() {}
}

private extension CloudKind {
    var providerName: String {
        switch self {
        case .gemini: "Gemini"
        case .claude: "Claude"
        case .custom: "Eigener Server"
        }
    }
}
