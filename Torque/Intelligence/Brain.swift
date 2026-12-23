import Foundation
import Observation
import UIKit

/// Die KI von Torque. Antwortet über Apple Intelligence, ein geladenes Modell oder einen Cloud-Anbieter mit eigenem Schlüssel.
@Observable @MainActor
final class Brain: BrainProtocol, BrainSourcesProtocol, BrainV2Protocol, ExtensionBrain {

    static let builtIn: [ModelOption] = {
        let options = [
            ModelOption(id: "mlx-community/Qwen3.5-4B-MLX-4bit", name: "Qwen 3.5 4B",
                        detail: "Versteht am meisten, braucht ein iPhone ab 8 GB Speicher.", sizeGB: 3.1),
            ModelOption(id: "mlx-community/Qwen3.5-2B-MLX-4bit", name: "Qwen 3.5 2B",
                        detail: "Kleiner und schneller, macht bei langen Texten mehr Fehler.", sizeGB: 1.7),
            ModelOption(id: "mlx-community/gemma-4-e2b-it-4bit", name: "Gemma 4 E2B",
                        detail: "Von Google, ab 8 GB Speicher.", sizeGB: 3.6),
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
        case 7...: "mlx-community/Qwen3.5-4B-MLX-4bit"
        case 5...: "mlx-community/Qwen3.5-2B-MLX-4bit"
        default: "mlx-community/LFM2.5-1.2B-Instruct-4bit"
        }
    }

    /// Bei Gemma stecken Bild- und Tonteil mit in der Datei, die Größe täuscht dort über das Können.
    private static let textWeight = ["mlx-community/gemma-4-e2b-it-4bit": 2.9, "mlx-community/gemma-4-e4b-it-4bit": 4.4]

    private enum Keys {
        static let source = "brain.source", custom = "brain.customModels", cloud = "brain.cloud"
        static let share = "brain.shareWithCloud", lastLocal = "brain.lastLocalModel", automatic = "brain.automatic"
        static let oldSelection = "brain.selectedModel"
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
    private var choosesItself: Bool
    private var downloaded: Set<String> = []
    private var cloud: [String: CloudSettings]
    private var sharing: Bool
    private var downloadProgress: (value: Double, detail: String)?
    private var isLoading = false
    private var failure: String?

    @ObservationIgnored private let store = ModelStore()
    @ObservationIgnored private let local = LocalModel()
    @ObservationIgnored private let gate = GPUGate()
    @ObservationIgnored private var runs: [ObjectIdentifier: (control: RunControl, task: Task<Void, Never>, isCloud: Bool)] = [:]
    @ObservationIgnored private var downloadTask: Task<Void, Never>?
    @ObservationIgnored private var unloadWhenIdle = false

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
        appleState = AppleModel.state
        settle()
        observeApp()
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
        stream(from: route(request), system: request.system, messages: prepared(request), maxTokens: request.maxTokens)
    }

    func finish(_ request: BrainRequest) async throws -> String {
        try await complete(from: route(request), system: request.system, messages: prepared(request), maxTokens: request.maxTokens, precise: request.task != .chat)
    }

    private func route(_ request: BrainRequest) -> Route {
        let images = !request.images.isEmpty || request.task == .vision
        var missing: Error = BrainError.missing
        if images, !NetGate.shared.allowed {
            missing = NetGate.shared.offlineMode ? NetError.offlineMode : NetError.noNetwork
        } else if images {
            missing = request.personal && !sharing && !candidates(for: .vision, images: true, personal: false).isEmpty ? BrainError.noPrivateVision : BrainError.noVision
        } else if request.personal, !candidates(for: request.task, images: false, personal: false).isEmpty {
            missing = BrainError.noPrivateModel
        }
        return Route(sources: candidates(for: request.task, images: images, personal: request.personal), missing: missing,
                     personal: request.personal, images: request.images)
    }

    private func prepared(_ request: BrainRequest) -> [ChatTurn] {
        guard !request.images.isEmpty, request.messages.last.map({ $0.role == .assistant || $0.text.allSatisfy(\.isWhitespace) }) ?? true else { return request.messages }
        return request.messages + [ChatTurn(role: .user, text: "Was ist auf dem Bild zu sehen?")]
    }

    /// Alle erlaubten Quellen, beste zuerst. Scheitert eine, kommt die nächste dran.
    private func candidates(for task: BrainTask, images: Bool, personal: Bool) -> [BrainSource] {
        let clouds = allowedClouds(personal: personal)
        // Auf dem Gerät kann hier noch kein Modell Bilder ansehen
        if images { return clouds.filter { seesImages($0) } }

        let locals = catalog.filter { isUsable(.local($0.id)) }.sorted { strength($0) > strength($1) }.map { BrainSource.local($0.id) }
        let apple: [BrainSource] = isUsable(.apple) ? [.apple] : []
        var order: [BrainSource]
        switch task {
        case .quick, .summary: order = apple + locals.reversed() + clouds
        case .chat, .plan, .code, .vision: order = clouds + locals + apple
        }
        if !choosesItself {
            // Feste Wahl des Nutzers zuerst. Ersatz kommt nur vom Gerät, nie von selbst aus der Cloud.
            order.removeAll { if case .cloud = $0 { true } else { false } }
            if isUsable(source), !isCloud(source) || clouds.contains(source) {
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
        guard case .cloud(let kind) = source, let model = cloudModel(kind) else { return false }
        return cloud[kind.rawValue]?.vision?.contains(model) ?? CloudReader.seesImages(kind, model)
    }

    private func strength(_ option: ModelOption) -> Double { Self.textWeight[option.id] ?? option.sizeGB }

    // MARK: Antworten

    func stream(system: String, messages: [ChatTurn], maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        stream(from: Route(activeSource, missing: BrainError.missing), system: system, messages: messages, maxTokens: maxTokens)
    }

    func complete(system: String, prompt: String, maxTokens: Int) async throws -> String {
        try await complete(from: Route(activeSource, missing: BrainError.missing), system: system, messages: [ChatTurn(role: .user, text: prompt)], maxTokens: maxTokens, precise: true)
    }

    func streamPersonal(system: String, messages: [ChatTurn], maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        stream(from: Route(personalSource, missing: personalProblem, personal: true), system: system, messages: messages, maxTokens: maxTokens)
    }

    func completePersonal(system: String, prompt: String, maxTokens: Int) async throws -> String {
        try await complete(from: Route(personalSource, missing: personalProblem, personal: true), system: system, messages: [ChatTurn(role: .user, text: prompt)],
                           maxTokens: maxTokens, precise: true)
    }

    /// Wer Persönliches sehen darf: die aktive Quelle, sonst ein geladenes Modell, sonst Apple. Nie eine nicht freigegebene Cloud.
    private var personalSource: BrainSource? { mayUsePersonalData ? activeSource : deviceSource }

    private var personalProblem: BrainError { mayUsePersonalData ? .missing : .noPrivateModel }

    /// Wer eine Anfrage beantworten darf, in dieser Reihenfolge. Steht vor dem Start fest, ein späterer Wechsel leitet nichts um.
    private struct Route {
        var sources: [BrainSource]
        var missing: Error
        var personal = false
        var images: [URL] = []

        init(sources: [BrainSource], missing: Error, personal: Bool, images: [URL]) {
            self.sources = sources; self.missing = missing; self.personal = personal; self.images = images
        }
        init(_ source: BrainSource?, missing: Error, personal: Bool = false) {
            self.init(sources: source.map { [$0] } ?? [], missing: missing, personal: personal, images: [])
        }
    }

    private func stream(from route: Route, system: String, messages: [ChatTurn], maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        // Jeder Wert ist der ganze Text, also reicht der neueste
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: String.self, throwing: Error.self, bufferingPolicy: .bufferingNewest(1))
        let control = start(route, system: system, turns: messages, maxTokens: maxTokens, precise: false,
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
        try? await loadLocal(id, control: nil)
    }

    private func start(_ route: Route, system: String, turns: [ChatTurn], maxTokens: Int, precise: Bool,
                       onText: @escaping @Sendable (String) -> Void,
                       onEnd: @escaping @Sendable (Result<String, Error>) -> Void) -> RunControl {
        let control = RunControl(gate: gate)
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
        for source in route.sources {
            // Freigabe und Netz können sich geändert haben, während das vorige Modell scheiterte
            if isCloud(source), route.personal && !sharing || !NetGate.shared.allowed {
                first = first ?? (NetGate.shared.allowed ? BrainError.noPrivateModel : NetError.noNetwork)
                continue
            }
            runs[ObjectIdentifier(control)]?.isCloud = isCloud(source)
            let started = Flag()
            do {
                let text = try await answer(from: source, system: system, turns: turns, images: route.images, maxTokens: maxTokens, precise: precise, control: control) {
                    started.raise()
                    onText($0)
                }
                failure = nil
                lastModelName = name(source)
                return text
            } catch {
                // Halb gesprochene Antworten fängt kein zweites Modell neu an
                if control.reason != nil || error is CancellationError || Task.isCancelled || started.isUp { throw error }
                first = first ?? error
            }
        }
        throw first ?? route.missing
    }

    private func answer(from chosen: BrainSource, system: String, turns: [ChatTurn], images: [URL], maxTokens: Int, precise: Bool, control: RunControl,
                        onText: @escaping @Sendable (String) -> Void) async throws -> String {
        switch chosen {
        case .local(let id):
            try await loadLocal(id, control: control)
            return try await local.generate(id: id, system: system, turns: turns, maxTokens: maxTokens,
                                            sampling: precise ? .precise : .chat, control: control, onText: onText)
        case .apple:
            return try await AppleModel.generate(system: system, turns: turns, maxTokens: maxTokens, precise: precise, control: control, onText: onText)
        case .cloud(let kind):
            guard let model = cloudModel(kind) else { throw CloudError.noModels }
            let access = try access(kind)
            let pictures = try await ImageInput.jpegs(images)
            if let reason = control.reason { throw reason }
            try NetGate.shared.check()
            return try await CloudModel.generate(access: access, model: model, system: system, turns: turns, images: pictures, maxTokens: maxTokens, precise: precise,
                                                 isCancelled: { control.reason != nil }, onText: onText)
        }
    }

    private func loadLocal(_ id: String, control: RunControl?) async throws {
        isLoading = true
        defer { isLoading = false }
        do {
            try await local.load(id: id, store: store, control: control)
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

    private func unload() {
        unloadWhenIdle = false
        Task { await local.unload() }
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
        case .local(let id): LocalModel.isSupported && downloaded.contains(id)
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
        return catalog.first { isUsable(.local($0.id)) }?.id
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

    /// Lädt ein Modell aus dem Katalog oder jedes andere MLX-Repo und wählt es danach aus.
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
                guard await LocalModel.supports(manifest) else { throw ModelError.unsupported(manifest.modelType) }
                remember(option, id: id, bytes: manifest.totalBytes)
                let total = manifest.totalBytes
                let throttle = Throttle(interval: 0.2)
                try await downloader.download(manifest) { [weak self] bytes in
                    guard bytes >= total || throttle.passes() else { return }
                    Task { @MainActor in self?.showProgress(bytes, of: total) }
                }
                try Task.checkCancellation()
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
            $0.unload()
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

/// Merkt sich über Threads hinweg, ob schon Text ankam.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var up = false
    var isUp: Bool { lock.withLock { up } }
    func raise() { lock.withLock { up = true } }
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
