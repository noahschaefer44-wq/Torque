import AVFoundation
import NaturalLanguage
import Observation
import Speech
import SwiftUI
import Translation

enum PackError: LocalizedError, Equatable {
    case managedByIOS, missing(String), unsupported, language, noLoader

    var errorDescription: String? {
        switch self {
        case .managedByIOS: "Das verwaltet iOS. Löschen geht nur in den iPhone-Einstellungen."
        case .missing(let name): "Für \(name) fehlt noch die Übersetzung. Lade sie in den Einstellungen unter Downloads."
        case .unsupported: "Dieses Sprachpaar kann iOS nicht übersetzen."
        case .language: "Ich erkenne die Sprache des Textes nicht."
        case .noLoader: "Der Ladedialog von iOS lässt sich hier nicht öffnen."
        }
    }
}

/// Download-Bereiche: Sprachmodelle, Zuhören, Stimmen, Übersetzung.
/// `.loading(0)` heißt auch: läuft, aber iOS nennt keinen Fortschritt. `sizeGB == 0`: Größe unbekannt.
@Observable @MainActor
final class Packs: PacksProtocol {
    private static let dictation = "listen.dictation", transcriber = "listen.transcriber", moreVoices = "voice.more", apple = "apple"
    private static let ownVoice = "voice." + WattVoicePack.id
    private static let german = Locale.Language(identifier: "de")

    @ObservationIgnored private let brain: Brain
    private var states: [String: PackState] = [:]       // Zuhören und Übersetzung
    private var engine = ListeningEngine.chosen
    private var hasTranscriber = false
    private var languages: [Pack] = []

    // Laden der Übersetzung, siehe `translationPackLoader`
    fileprivate var translationRequest: TranslationSession.Configuration?
    @ObservationIgnored fileprivate var loaders = 0
    @ObservationIgnored private var translationDone: CheckedContinuation<Error?, Never>?

    init(brain: Brain) {
        self.brain = brain
        Task { await refresh() }
    }

    // MARK: Liste

    var packs: [Pack] { PackKind.allCases.flatMap { list($0) } }

    func list(_ kind: PackKind) -> [Pack] {
        switch kind {
        case .language:
            return [Pack(id: Self.apple, kind: .language, name: "Apple Intelligence", detail: appleDetail, sizeGB: 0, managedByIOS: true)]
                + brain.catalog.map { Pack(id: $0.id, kind: .language, name: $0.name, detail: $0.detail, sizeGB: $0.sizeGB) }
        case .listening:
            var list = [Pack(id: Self.dictation, kind: .listening, name: "Diktierfunktion", detail: "Teil von iOS. Fehlt sie, schalte in den Einstellungen unter Allgemein, Tastatur die Diktierfunktion für Deutsch ein.",
                             sizeGB: 0, managedByIOS: true)]
            if hasTranscriber {
                list.append(Pack(id: Self.transcriber, kind: .listening, name: "Neues Sprachmodell", detail: "Von Apple, seit iOS 26. Für lange Aufnahmen und Gespräche gebaut. Teilt sich den Platz mit anderen Apps.", sizeGB: 0))
            }
            return list
        case .voice:
            return [Pack(id: Self.ownVoice, kind: .voice, name: "Slimely", detail: "Seine eigene Stimme. Männlich, zügig, rechnet auf dem iPhone. Supertonic 3 von Supertone, Lizenz OpenRAIL-M.", sizeGB: WattVoicePack.sizeGB)]
                + VoiceShelf.shared.system.map { Pack(id: "voice." + $0.id, kind: .voice, name: $0.name, detail: "Von iOS, installiert", sizeGB: 0, managedByIOS: true) }
                + [Pack(id: Self.moreVoices, kind: .voice, name: "Weitere Stimmen", detail: "Premium-Stimmen lädt iOS: Einstellungen, Bedienungshilfen, Lesen & Sprechen, Stimmen, Deutsch.", sizeGB: 0, managedByIOS: true)]
        case .translation: return languages
        }
    }

    private var appleDetail: String {
        switch brain.appleState {
        case .ready: "Teil von iOS. Schnell bei kurzen Aufgaben."
        case .loading: "iOS lädt das Modell noch."
        case .off: "In den iPhone-Einstellungen unter Apple Intelligence & Siri einschalten."
        case .unsupported: "Auf diesem iPhone nicht verfügbar."
        }
    }

    func state(_ pack: Pack) -> PackState {
        switch pack.kind {
        case .language:
            if pack.id == Self.apple { return brain.appleState == .ready ? (brain.source == .apple ? .active : .ready) : .absent }
            if brain.downloadingID == pack.id {
                if case .downloading(let progress, _) = brain.status { return .loading(progress) }
                return .loading(0)
            }
            if brain.isDownloaded(pack.id) { return brain.source == .local(pack.id) ? .active : .ready }
            if let problem = brain.downloadProblem, problem.id == pack.id { return .failed(problem.text) }
            return .absent
        case .listening:
            let state = states[pack.id] ?? .absent
            guard state == .ready else { return state }
            // Ohne das neue Modell hört die Diktierfunktion zu
            let useNew = engine == .transcriber && states[Self.transcriber] == .ready
            return useNew == (pack.id == Self.transcriber) ? .active : .ready
        case .voice:
            if pack.id == Self.ownVoice, !WattVoicePack.shared.isReady { return WattVoicePack.shared.state }
            if pack.id == Self.moreVoices { return VoiceShelf.shared.voices.contains(where: \.premium) ? .ready : .absent }
            return pack.id == "voice." + (VoiceShelf.shared.activeID ?? "") ? .active : .ready
        case .translation:
            return states[pack.id] ?? .absent
        }
    }

    /// Fragt iOS nach dem Stand. Beim Öffnen des Stores und nach der Rückkehr aus den Einstellungen aufrufen.
    func refresh() async {
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "de-DE"))
        for _ in 0..<5 where recognizer?.supportsOnDeviceRecognition == false { try? await Task.sleep(for: .milliseconds(100)) }
        settle(Self.dictation, recognizer?.supportsOnDeviceRecognition == true)
        if let module = await ListeningEngine.germanTranscriber() {
            hasTranscriber = true
            settle(Self.transcriber, await AssetInventory.status(forModules: [module]) == .installed)
        }

        let availability = LanguageAvailability()
        let names = Locale(identifier: "de_DE")
        var found: [Pack] = []
        for language in await availability.supportedLanguages where language.languageCode != Self.german.languageCode {
            let code = language.minimalIdentifier
            guard !found.contains(where: { $0.id == Self.packID(language) }) else { continue }
            let status = await availability.status(from: Self.german, to: language)
            guard status != .unsupported else { continue }
            found.append(Pack(id: Self.packID(language), kind: .translation, name: names.localizedString(forIdentifier: code) ?? code, detail: "Deutsch in beide Richtungen, übersetzt auf dem iPhone", sizeGB: 0, managedByIOS: true))
            settle(Self.packID(language), status == .installed)
        }
        languages = found.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    /// Ein laufender Download oder dessen Fehler bleibt stehen, bis er erledigt ist.
    private func settle(_ id: String, _ installed: Bool) {
        if installed { states[id] = .ready; return }
        switch states[id] { case .loading, .failed: break; default: states[id] = .absent }
    }

    private static func packID(_ language: Locale.Language) -> String { "translate." + language.minimalIdentifier }

    // MARK: Laden, Benutzen, Entfernen

    func load(_ pack: Pack) async {
        switch pack.kind {
        case .language where pack.id != Self.apple:
            if let option = brain.catalog.first(where: { $0.id == pack.id }) { await brain.download(option) }
        case .listening where pack.id == Self.transcriber: await loadTranscriber()
        case .voice where pack.id == Self.ownVoice: WattVoicePack.shared.load()
        case .translation: await loadTranslation(pack)
        case .language, .listening, .voice:
            // iOS erlaubt keinen Sprung auf die genaue Seite, der Weg steht in `detail`
            if let url = URL(string: UIApplication.openSettingsURLString) { _ = await UIApplication.shared.open(url) }
        }
    }

    func cancelLoad(_ pack: Pack) {
        if pack.kind == .language, brain.downloadingID == pack.id { brain.cancelDownload() }
        if pack.id == Self.ownVoice { WattVoicePack.shared.cancel() }
    }

    func use(_ pack: Pack) {
        switch pack.kind {
        case .language: brain.use(pack.id == Self.apple ? .apple : .local(pack.id))
        case .listening:
            engine = pack.id == Self.transcriber ? .transcriber : .dictation
            ListeningEngine.chosen = engine
        case .voice: if pack.id != Self.moreVoices { VoiceShelf.shared.chosen = String(pack.id.dropFirst("voice.".count)) }
        case .translation: break     // geladene Sprachen gelten immer
        }
    }

    func remove(_ pack: Pack) throws {
        if pack.kind == .language, pack.id != Self.apple { try brain.deleteModel(id: pack.id); return }
        if pack.id == Self.ownVoice { try WattVoicePack.shared.remove(); return }
        guard pack.id == Self.transcriber else { throw PackError.managedByIOS }
        engine = .dictation
        ListeningEngine.chosen = .dictation
        states[pack.id] = .absent
        // iOS räumt das Modell später selbst weg, sofern keine andere App es benutzt
        Task {
            for locale in await AssetInventory.reservedLocales where locale.language.languageCode == Self.german.languageCode { _ = await AssetInventory.release(reservedLocale: locale) }
        }
    }

    private func loadTranscriber() async {
        let id = Self.transcriber
        if case .loading = states[id] { return }
        states[id] = .loading(0)
        do {
            try NetGate.shared.check()
            guard let module = await ListeningEngine.germanTranscriber() else { throw ListenerError.noGerman }
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                let progress = request.progress
                let watcher = Task {
                    while !Task.isCancelled {
                        states[id] = .loading(progress.fractionCompleted)
                        try? await Task.sleep(for: .milliseconds(300))
                    }
                }
                defer { watcher.cancel() }
                try await request.downloadAndInstall()
            }
            states[id] = .ready
            engine = .transcriber
            ListeningEngine.chosen = .transcriber
        } catch { states[id] = .failed(error.localizedDescription) }
    }

    // MARK: Übersetzung

    private func loadTranslation(_ pack: Pack) async {
        // iOS zeigt immer nur einen Ladedialog
        guard translationDone == nil else { return }
        states[pack.id] = .loading(0)
        do {
            try NetGate.shared.check()
            guard loaders > 0 else { throw PackError.noLoader }
            let target = Locale.Language(identifier: String(pack.id.dropFirst("translate.".count)))
            let problem: Error? = await withCheckedContinuation { continuation in
                translationDone = continuation
                translationRequest = .init(source: Self.german, target: target)
            }
            if let problem { throw problem }
            // Schließt jemand den Dialog, meldet iOS nicht immer einen Fehler
            states[pack.id] = await LanguageAvailability().status(from: Self.german, to: target) == .installed ? .ready : .absent
        } catch {
            states[pack.id] = error is CancellationError ? .absent : .failed(error.localizedDescription)
        }
    }

    fileprivate func translationFinished(_ error: Error?) {
        translationRequest = nil
        let done = translationDone
        translationDone = nil
        done?.resume(returning: error)
    }

    /// Übersetzt auf dem Gerät. `source == nil` erkennt die Sprache selbst.
    func translate(_ text: String, from source: Locale.Language? = nil, to target: Locale.Language) async throws -> String {
        guard !text.allSatisfy(\.isWhitespace) else { return text }
        guard let source = source ?? NLLanguageRecognizer.dominantLanguage(for: text).map({ Locale.Language(identifier: $0.rawValue) }) else { throw PackError.language }
        if source.languageCode == target.languageCode { return text }
        switch await LanguageAvailability().status(from: source, to: target) {
        case .installed: break
        case .supported:
            let foreign = source.languageCode == Self.german.languageCode ? target : source
            throw PackError.missing(Locale(identifier: "de_DE").localizedString(forIdentifier: foreign.minimalIdentifier) ?? foreign.minimalIdentifier)
        default: throw PackError.unsupported
        }
        return try await TranslationSession(installedSource: source, target: target).translate(text).targetText
    }
}

/// Zeigt den Ladedialog von iOS. Ohne diese Ansicht lassen sich keine Sprachen laden.
private struct TranslationPackLoader: ViewModifier {
    let packs: Packs

    func body(content: Content) -> some View {
        content
            .translationTask(packs.translationRequest) { session in
                var problem: Error?
                do { try await session.prepareTranslation() } catch { problem = error }
                packs.translationFinished(problem)
            }
            .onAppear { packs.loaders += 1 }
            .onDisappear {
                packs.loaders -= 1
                if packs.loaders == 0 { packs.translationFinished(CancellationError()) }
            }
    }
}

extension View {
    /// Einmal an die Ansicht hängen, in der Sprachen geladen werden.
    func translationPackLoader(_ packs: Packs) -> some View { modifier(TranslationPackLoader(packs: packs)) }
}
