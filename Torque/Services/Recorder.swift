import AVFoundation
import Observation
import Speech
import TorqueCore
import UIKit

/// Beleg, dass gerade alle gefragt wurden. Entsteht nur beim Tippen auf „Ja, alle“ und gilt für genau eine Aufnahme.
struct EveryoneAgreed: Sendable { let at = Date() }

struct TapePart: Codable, Hashable, Sendable { var file: String; var seconds: Double }

/// Was mit dem Ton passiert. Bis zur Antwort des Nutzers bleibt er liegen.
enum TapeFate: Codable, Hashable, Sendable { case open, week(Date), keep, gone }

struct Recording: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var named = false                 // vom Nutzer benannt, die KI ändert dann nichts mehr
    var started: Date
    var agreed: Date
    var parts: [TapePart] = []
    var finished = false
    var rescued = false               // nach einem Absturz gerettet
    var lines: [SpokenLine] = []
    var covered = 0.0                 // bis hierhin steht die Mitschrift
    var pieces: [TapeNotes] = []      // fertige Abschnitte der Zusammenfassung
    var notes: TapeNotes?
    var sound = TapeFate.open
    var seconds: Double { parts.reduce(0) { $0 + $1.seconds } }
    /// Zwei Sätze muss niemand zusammenfassen.
    var isWorthReading: Bool { lines.reduce(0) { $0 + $1.text.count } > 240 }
    var isWritten: Bool { finished && (covered >= seconds - 1 || sound == .gone) }
}

enum TapeError: LocalizedError {
    case space, busy, noModel, unsupported, noSound, write
    var errorDescription: String? {
        switch self {
        case .space: "Auf dem iPhone ist zu wenig Platz für eine Aufnahme. Räum mindestens 300 MB frei."
        case .busy: "Es läuft schon eine Aufnahme."
        case .noModel: "Für die Mitschrift fehlt das deutsche Sprachmodell von Apple. Lade es einmal im WLAN, danach geht es ohne Netz."
        case .unsupported: "Dieses iPhone kann lange Aufnahmen nicht mitschreiben. Der Ton bleibt erhalten."
        case .noSound: "Zu dieser Aufnahme gibt es keinen Ton mehr."
        case .write: "Der Ton ließ sich nicht mehr speichern. Alles bis hierhin ist sicher."
        }
    }
}

/// Aufnahme mit Mitschrift. Der Ton liegt in Teilen von 30 Sekunden auf dem iPhone, ein Absturz kostet höchstens den letzten.
@Observable @MainActor final class Recorder {
    enum Phase: Equatable { case idle, starting, running, held(byUser: Bool), closing }
    enum Work: Equatable { case writing(Double), thinking(Int, Int) }

    private(set) var recordings: [Recording] = []     // neueste zuerst
    private(set) var phase = Phase.idle
    private(set) var current: UUID?
    /// Noch nicht endgültiger Satz
    private(set) var tail = ""
    private(set) var work: [UUID: Work] = [:]
    private(set) var problems: [UUID: String] = [:]
    /// Fortschritt beim Laden des Sprachmodells
    private(set) var installing: Double?
    private(set) var canWrite = true
    private(set) var isLoaded = false

    /// Kurze Meldung an die Oberfläche
    @ObservationIgnored var say: (String) -> Void = { _ in }
    /// Eigennamen aus dem Kalender, die besser erkannt werden sollen
    @ObservationIgnored var vocabulary: [String] = []

    @ObservationIgnored private let brain: Brain
    @ObservationIgnored private let folder = LocalFiles.folder("Recordings")
    /// Der Ton anderer Leute gehört nicht ins iCloud-Backup.
    @ObservationIgnored private let sounds = LocalFiles.folder("Recordings/Ton", backup: false)
    @ObservationIgnored private let writer = TapeWriter()
    @ObservationIgnored private var live: Task<Bool, Never>?
    @ObservationIgnored private var heldSince: Date?
    @ObservationIgnored private var jobs: [UUID: Task<Void, Never>] = [:]

    init(brain: Brain) {
        self.brain = brain
        writer.report = { [weak self] event in Task { @MainActor in self?.handle(event) } }
        load()
        LocalFiles.whenUnlocked { [weak self] in self?.load(); self?.wake() }
        observeSystem()
    }

    var isOn: Bool { phase != .idle }
    /// Für Kern und Zeiger, 0 bis 1
    var level: Float { phase == .running ? writer.level : 0 }
    var elapsed: Double { writer.seconds }
    var running: Recording? { current.flatMap(recording) }
    func recording(_ id: UUID) -> Recording? { recordings.first { $0.id == id } }

    // MARK: Aufnehmen

    func start(_ agreement: EveryoneAgreed, title: String? = nil) async throws {
        guard phase == .idle else { throw TapeError.busy }
        phase = .starting
        do {
            guard await Self.microphoneAllowed() else { throw ListenerError.microphoneDenied }
            guard Self.freeSpace() > 300_000_000 else { throw TapeError.space }
            let now = Date(), name = title?.trimmingCharacters(in: .whitespaces) ?? ""
            let rec = Recording(title: name.isEmpty ? "Aufnahme \(now.formatted(.dateTime.locale(.de).weekday(.wide).hour().minute()))" : name, started: now, agreed: agreement.at)
            let place = home(rec.id)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            try save(rec)
            current = rec.id
            let feed = await TapeFeed.make()
            canWrite = feed != nil
            writer.begin(in: place, feed: feed)
            if let feed { follow(feed, for: rec.id) }
            try await AudioSession.shared.acquire(.recording)
            try await writer.run()
            guard phase == .starting else { await writer.pause(); return }      // inzwischen beendet
            phase = .running
        } catch {
            let failed = current
            live?.cancel(); live = nil
            _ = await writer.finish()
            await AudioSession.shared.release(.recording)
            current = nil; phase = .idle
            if let failed, recording(failed)?.parts.isEmpty == true { erase(failed) }
            throw error is ListenerError || error is TapeError ? error : ListenerError.noMicrophone
        }
    }

    func pause() {
        guard phase == .running else { return }
        phase = .held(byUser: true)
        Task {
            await writer.pause()
            guard phase == .held(byUser: true) else { return }
            await AudioSession.shared.release(.recording)
        }
    }

    /// Nach einer Pause durch den Nutzer oder einer Unterbrechung.
    func resume() async throws {
        guard case .held = phase else { return }
        let before = phase
        phase = .starting
        do {
            // Ein Anruf hat die Sitzung abgeschaltet, sie muss neu angemeldet werden
            await AudioSession.shared.release(.recording)
            try await AudioSession.shared.acquire(.recording)
            try await writer.run()
            guard phase == .starting else { await writer.pause(); return }
            phase = .running; heldSince = nil
        } catch {
            if phase == .starting { phase = before }
            throw ListenerError.noMicrophone
        }
    }

    func stop() async {
        guard let id = current, phase != .idle, phase != .closing else { return }
        phase = .closing
        heldSince = nil
        let last = await writer.finish()
        await AudioSession.shared.release(.recording)
        if let last { add(last, to: id) }
        // Die letzten Sätze kommen kurz nach dem Ton
        let clean = await Self.wait(for: live, seconds: 8)
        live = nil; tail = ""
        change(id) { r in
            r.finished = true
            if clean == true { r.covered = r.seconds }
        }
        current = nil; phase = .idle
        guard let rec = recording(id) else { return }
        guard rec.seconds > 1 else { erase(id); say("Nichts aufgenommen, nichts gespeichert."); return }
        process(id)
    }

    private func follow(_ feed: TapeFeed, for id: UUID) {
        live = feed.run(words: ["Torque"] + vocabulary.prefix(90)) { [weak self] update in
            guard let self, self.current == id else { return }
            switch update {
            case .tail(let text): self.tail = text
            case .lines(let lines, let through):
                self.tail = ""
                // Gesichert wird mit dem nächsten Teil, nicht bei jedem Satz
                self.change(id, saving: false) { $0.lines += lines; $0.covered = max($0.covered, through) }
            }
        }
    }

    private func handle(_ event: TapeWriter.Event) {
        guard let id = current else { return }
        switch event {
        case .part(let part):
            add(part, to: id)
            guard phase == .running else { return }
            if writer.seconds >= TapeRules.limit { say("Zwei Stunden sind voll. Die Aufnahme ist gesichert."); Task { await stop() } }
            else if Self.freeSpace() < 100_000_000 { say("Der Speicher ist fast voll. Die Aufnahme ist gesichert."); Task { await stop() } }
        case .failed:
            say(TapeError.write.localizedDescription)
            Task { await stop() }
        }
    }

    /// Darf doppelt gerufen werden, jeder Teil zählt einmal.
    private func add(_ part: TapePart, to id: UUID) {
        change(id) { r in
            guard !r.parts.contains(where: { $0.file == part.file }) else { return }
            r.parts = (r.parts + [part]).sorted { $0.file < $1.file }
        }
    }

    // MARK: Unterbrechungen

    private func observeSystem() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let began = raw == AVAudioSession.InterruptionType.began.rawValue
            MainActor.assumeIsolated { if began { self?.interrupted() } else { self?.comeBack() } }
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.interrupted(); self?.comeBack() }
        }
        // Kopfhörer rein oder raus: neues Format, neuer Teil
        center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.phase == .running else { return }
                Task { do { try await self.writer.revive() } catch { self.interrupted(); self.comeBack() } }
            }
        }
    }

    private func interrupted() {
        guard phase == .running else { return }
        phase = .held(byUser: false)
        heldSince = Date()
        Task { await writer.pause() }
    }

    /// Nach einem Anruf von selbst weiter, aber nur kurz danach. Später sitzen vielleicht andere im Raum.
    private func comeBack() {
        guard phase == .held(byUser: false), let since = heldSince else { return }
        guard TapeRules.mayResume(heldSince: since, now: Date()) else { phase = .held(byUser: true); return }
        Task {
            // Der Ton gehört direkt nach dem Auflegen manchmal noch dem Telefon
            for wait in [0.3, 1.5, 4] {
                try? await Task.sleep(for: .seconds(wait))
                guard phase == .held(byUser: false) else { return }
                if (try? await resume()) != nil { return }
            }
            guard phase == .held(byUser: false), UIApplication.shared.applicationState != .active else { return }
            await Signals.shared.post("recorder.held", title: "Die Aufnahme steht", body: "Nach der Unterbrechung kam das Mikrofon nicht zurück. Öffne Torque, dann geht es weiter.", rank: .order)
        }
    }

    private func wake() {
        comeBack()
        sweep()
        Task { await refreshModel() }
        guard UIApplication.shared.applicationState == .active else { return }
        for r in recordings where r.finished && work[r.id] == nil && problems[r.id] == nil && (!r.isWritten || (r.notes == nil && r.isWorthReading)) { process(r.id) }
    }

    // MARK: Mitschrift

    /// Schreibt fehlende Stellen aus der Datei nach und fasst danach zusammen.
    func process(_ id: UUID) {
        guard jobs[id] == nil, let rec = recording(id), rec.finished else { return }
        problems[id] = nil
        jobs[id] = Task {
            defer { jobs[id] = nil; work[id] = nil }
            do {
                if !rec.isWritten { try await write(id) }
                try Task.checkCancellation()
                try await summarize(id)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                // Im Hintergrund hält iOS die Arbeit an, beim Öffnen geht es weiter
                if UIApplication.shared.applicationState == .active { problems[id] = error.localizedDescription }
            }
        }
    }
    func cancel(_ id: UUID) { jobs[id]?.cancel(); problems[id] = "Angehalten." }

    private func write(_ id: UUID) async throws {
        guard let rec = recording(id), !rec.parts.isEmpty else { throw TapeError.noSound }
        let total = rec.seconds, files = tape(rec)
        work[id] = .writing(rec.covered / max(1, total))
        func take(_ lines: [SpokenLine], _ from: Double, _ through: Double) {
            change(id) { r in r.lines = SpokenText.splice(lines, into: r.lines, from: from); r.covered = through }
            work[id] = .writing(through / max(1, total))
        }
        guard let make = await TapeScribe.ready() else {
            guard await TapeScribe.isSupported() == false else { canWrite = false; throw TapeError.noModel }
            // Ältere Erkennung, Teil für Teil. An den Nahtstellen kann ein Wort fehlen.
            try await TapeScribe.simple(files, from: rec.covered) { take($0, $1, $2) }
            return
        }
        var from = rec.covered
        // Der letzte live gehörte Satz kann abgeschnitten sein
        if let last = rec.lines.last, last.end >= from - 0.5, last.start < last.end, from < total - 1 { from = last.start }
        while from < total - 0.2 {
            try Task.checkCancellation()
            // Zehn Minuten am Stück halten den Speicher klein
            let cut = min(total, from + 600)
            let heard = try await TapeScribe.lines(files, from: from, to: cut, with: make())
            let (keep, next) = SpokenText.hold(heard, from: from, cut: cut, isLast: cut >= total)
            take(keep, from, next)
            from = next
        }
    }

    func refreshModel() async { let ready = await TapeScribe.ready() != nil; if ready { canWrite = true } else { canWrite = !(await TapeScribe.isSupported()) } }

    /// Lädt das Sprachmodell von Apple, nachdem der Nutzer darauf getippt hat.
    func install() async {
        guard installing == nil else { return }
        installing = 0
        defer { installing = nil }
        do {
            try NetGate.shared.check()
            try await TapeScribe.install { [weak self] f in self?.installing = f }
            canWrite = true
            for r in recordings where r.finished && !r.isWritten { process(r.id) }
        } catch { say(error.localizedDescription) }
    }

    // MARK: Zusammenfassung

    func summarizeAgain(_ id: UUID) {
        guard jobs[id] == nil else { return }
        change(id) { $0.pieces = [] ; $0.notes = nil }
        process(id)
    }

    private func summarize(_ id: UUID) async throws {
        guard let rec = recording(id), rec.notes == nil, rec.isWorthReading else { return }
        let sections = SpokenText.sections(rec.lines)
        var pieces = rec.pieces.count <= sections.count ? rec.pieces : []
        for i in pieces.count..<sections.count {
            work[id] = .thinking(i, sections.count)
            let text = Untrusted.fenced(sections[i].map(\.text).joined(separator: " "), tag: "mitschrift")
            let out = try await brain.finish(BrainRequest(task: .summary, system: TapePrompt.section, messages: [ChatTurn(role: .user, text: text)], maxTokens: 700, personal: true))
            try Task.checkCancellation()
            pieces.append(TapePrompt.parse(out, lines: sections[i], began: rec.started))
            // Abschnitt für Abschnitt gesichert, eine Unterbrechung kostet nur den laufenden
            let done = pieces
            change(id) { $0.pieces = done }
        }
        var notes = TapePrompt.merge(pieces)
        if pieces.count > 1 {
            work[id] = .thinking(sections.count, sections.count)
            let digest = Untrusted.fenced(String(TapePrompt.digest(pieces).prefix(Reading.sectionSize * 2)), tag: "notizen")
            if let out = try? await brain.finish(BrainRequest(task: .summary, system: TapePrompt.whole, messages: [ChatTurn(role: .user, text: digest)], maxTokens: 400, personal: true)) {
                notes = TapePrompt.finish(notes, with: out)
            }
            try Task.checkCancellation()
        }
        guard !notes.isEmpty else { throw Problem("Die Zusammenfassung kam leer zurück. Versuch es noch mal oder nimm eine stärkere KI.") }
        let result = notes
        change(id) { r in
            r.notes = result; r.pieces = []
            if !r.named, !result.title.isEmpty { r.title = result.title }
        }
        if recording(id)?.sound == .open { say("„\(recording(id)?.title ?? "")“ ist fertig. Sag mir noch, was mit dem Ton passiert.") }
    }

    /// Merkt sich, dass eine Aufgabe oder ein Termin übernommen wurde.
    func take(_ find: TapeFind, in id: UUID) {
        change(id) { r in
            if let i = r.notes?.tasks.firstIndex(where: { $0.id == find.id }) { r.notes?.tasks[i].taken = true }
            if let i = r.notes?.dates.firstIndex(where: { $0.id == find.id }) { r.notes?.dates[i].taken = true }
        }
    }

    // MARK: Verwalten

    func rename(_ id: UUID, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, recording(id)?.title != t else { return }
        change(id) { $0.title = String(t.prefix(120)); $0.named = true }
    }

    func decide(_ fate: TapeFate, for id: UUID) {
        guard let rec = recording(id), rec.finished, rec.sound != .gone else { return }
        if fate == .gone {
            jobs[id]?.cancel()
            do { try removeSound(id) } catch { say("Der Ton ließ sich nicht löschen. Versuch es noch mal."); return }
        }
        change(id) { $0.sound = fate }
    }

    func delete(_ id: UUID) {
        guard id != current else { return }
        jobs[id]?.cancel()
        erase(id)
    }

    /// Sucht in Titel, Mitschrift und Zusammenfassung.
    func search(_ query: String) -> [(recording: Recording, snippet: String, at: Double?)] {
        recordings.compactMap { r in
            if let i = SpokenText.hits(query, in: r.lines).first { return (r, TextSearch.snippet(for: query, in: r.lines[i].text) ?? r.lines[i].text, r.lines[i].start) }
            if TextSearch.snippet(for: query, in: r.title) != nil { return (r, r.notes?.short ?? "", nil) }
            let text = ([r.notes?.short ?? ""] + (r.notes?.points.map(\.text) ?? [])).joined(separator: " ")
            return TextSearch.snippet(for: query, in: text).map { (r, $0, nil) }
        }
    }

    func text(of rec: Recording) -> String {
        var out = "\(rec.title)\n\(rec.started.formatted(.dateTime.locale(.de).weekday(.wide).day().month(.wide).year().hour().minute()))\n"
        if let n = rec.notes {
            if !n.short.isEmpty { out += "\n\(n.short)\n" }
            if !n.points.isEmpty { out += "\n" + n.points.map { "- \($0.text)" }.joined(separator: "\n") + "\n" }
            if !n.tasks.isEmpty { out += "\nAufgaben\n" + n.tasks.map { "- \($0.title)" }.joined(separator: "\n") + "\n" }
        }
        return out + "\nMitschrift\n" + SpokenText.plain(rec.lines)
    }

    /// Alle Teile hintereinander. Fehlt einer, bleibt dort Stille, damit die Zeitmarken stimmen.
    func composition(_ id: UUID) async throws -> AVComposition {
        guard let rec = recording(id), rec.sound != .gone, !rec.parts.isEmpty else { throw TapeError.noSound }
        let all = AVMutableComposition()
        guard let track = all.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw TapeError.noSound }
        var at = 0.0
        for part in tape(rec) {
            let asset = AVURLAsset(url: part.url)
            if let source = try? await asset.loadTracks(withMediaType: .audio).first, let range = try? await source.load(.timeRange) {
                let length = min(range.duration, CMTime(seconds: part.seconds, preferredTimescale: 48_000))
                try? track.insertTimeRange(CMTimeRange(start: range.start, duration: length), of: source, at: CMTime(seconds: at, preferredTimescale: 48_000))
            }
            at += part.seconds
        }
        guard all.duration.seconds > 0 else { throw TapeError.noSound }
        return all
    }

    /// Eine einzelne Tondatei zum Teilen.
    func export(_ id: UUID) async throws -> URL {
        let whole = try await composition(id)
        let name = (recording(id)?.title ?? "Aufnahme").components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n")).joined(separator: " ").prefix(60)
        let url = URL.temporaryDirectory.appending(path: "\(name).m4a")
        try? FileManager.default.removeItem(at: url)
        guard let session = AVAssetExportSession(asset: whole, presetName: AVAssetExportPresetAppleM4A) else { throw TapeError.noSound }
        try await session.export(to: url, as: .m4a)
        return url
    }

    // MARK: Dateien

    private func home(_ id: UUID) -> URL { sounds.appending(path: id.uuidString, directoryHint: .isDirectory) }
    private func note(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".json") }
    private func tape(_ rec: Recording) -> [(url: URL, seconds: Double)] { let place = home(rec.id); return rec.parts.map { (place.appending(path: $0.file), $0.seconds) } }

    private func load() {
        guard !isLoaded, let found = LocalFiles.readAll(Recording.self, in: folder) else { return }
        isLoaded = true
        recordings = (recordings + found.filter { f in !recordings.contains { $0.id == f.id } }).sorted { $0.started > $1.started }
        for r in recordings where !r.finished && r.id != current { rescue(r) }
        sweep()
    }

    /// Torque wurde während der Aufnahme beendet. Alle geschlossenen Teile sind noch da.
    private func rescue(_ rec: Recording) {
        let files = (try? FileManager.default.contentsOfDirectory(at: home(rec.id), includingPropertiesForKeys: nil)) ?? []
        var parts = rec.parts
        for url in files where url.pathExtension == "m4a" && !parts.contains(where: { $0.file == url.lastPathComponent }) {
            guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { continue }
            parts.append(TapePart(file: url.lastPathComponent, seconds: Double(file.length) / file.processingFormat.sampleRate))
        }
        parts.sort { $0.file < $1.file }
        guard !parts.isEmpty else { erase(rec.id); return }
        change(rec.id) { $0.parts = parts; $0.finished = true; $0.rescued = true }
    }

    /// Löscht Ton, dessen sieben Tage um sind.
    private func sweep() {
        let now = Date()
        for r in recordings { if case .week(let end) = r.sound, end <= now, (try? removeSound(r.id)) != nil { change(r.id) { $0.sound = .gone } } }
    }

    private func removeSound(_ id: UUID) throws { do { try FileManager.default.removeItem(at: home(id)) } catch CocoaError.fileNoSuchFile {} }

    private func erase(_ id: UUID) {
        do {
            try removeSound(id)
            do { try FileManager.default.removeItem(at: note(id)) } catch CocoaError.fileNoSuchFile {}
            recordings.removeAll { $0.id == id }
            problems[id] = nil
        } catch { say("Die Aufnahme ließ sich nicht löschen. Versuch es noch mal.") }
    }

    private func save(_ rec: Recording) throws {
        try LocalFiles.write(rec, to: note(rec.id))
        recordings = (recordings.filter { $0.id != rec.id } + [rec]).sorted { $0.started > $1.started }
    }

    private func change(_ id: UUID, saving: Bool = true, _ edit: (inout Recording) -> Void) {
        guard let i = recordings.firstIndex(where: { $0.id == id }) else { return }
        edit(&recordings[i])
        guard saving else { return }
        do { try LocalFiles.write(recordings[i], to: note(id)) } catch { say("Der Speicher nimmt gerade nichts an. Schaffe Platz und lass Torque offen.") }
    }

    private nonisolated static func freeSpace() -> Int64 {
        (try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
    }
    private nonisolated static func microphoneAllowed() async -> Bool {
        await withCheckedContinuation { k in AVAudioApplication.requestRecordPermission { k.resume(returning: $0) } }
    }
    /// nil, wenn es zu lange dauert. Der Rest wird dann aus der Datei gelesen.
    private nonisolated static func wait(for task: Task<Bool, Never>?, seconds: Double) async -> Bool? {
        guard let task else { return nil }
        let alarm = Task { try? await Task.sleep(for: .seconds(seconds)); if !Task.isCancelled { task.cancel() } }
        let result = await task.value
        alarm.cancel()
        return task.isCancelled ? nil : result
    }
}

// MARK: - Band

/// Schreibt das Mikrofon in Teile zu 30 Sekunden und reicht es an die Mitschrift weiter. Läuft außerhalb des MainActors.
private final class TapeWriter: @unchecked Sendable {
    enum Event: Sendable { case part(TapePart), failed }
    var report: @Sendable (Event) -> Void = { _ in }

    private static let length = 30.0
    private let lock = NSLock()
    private var engine: AVAudioEngine?          // nur auf der Audio-Warteschlange
    // Ab hier geschützt durch lock
    private var folder: URL?
    private var feed: TapeFeed?
    private var file: AVAudioFile?
    private var name = "", number = 0, rate = 0.0, channels: AVAudioChannelCount = 0
    private var inPart = 0.0, total = 0.0, loud: Float = 0, broken = false

    var level: Float { lock.withLock { loud } }
    var seconds: Double { lock.withLock { total } }

    func begin(in folder: URL, feed: TapeFeed?) {
        lock.withLock { self.folder = folder; self.feed = feed; file = nil; number = 0; inPart = 0; total = 0; loud = 0; broken = false }
    }

    func run() async throws { try await AudioSession.shared.onQueue { try self.startEngine() } }
    /// Nach einem Wechsel des Audiogeräts. Läuft die Engine noch, war die Meldung schon veraltet.
    func revive() async throws { try await AudioSession.shared.onQueue { guard let engine = self.engine, !engine.isRunning else { return }; try self.startEngine() } }
    func pause() async {
        try? await AudioSession.shared.onQueue { self.stopEngine() }
        if let part = lock.withLock({ close() }) { report(.part(part)) }
    }
    /// Liefert den letzten Teil direkt, damit er vor dem Abschluss sicher ankommt.
    func finish() async -> TapePart? {
        try? await AudioSession.shared.onQueue { self.stopEngine() }
        return lock.withLock { feed?.end(); feed = nil; folder = nil; return close() }
    }

    private func startEngine() throws {
        stopEngine()
        let engine = AVAudioEngine(), input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw ListenerError.noMicrophone }
        let tap: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { [weak self] buffer, _ in self?.receive(buffer) }
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: tap)
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw ListenerError.noMicrophone }
        self.engine = engine
    }
    private func stopEngine() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        lock.withLock { loud = 0 }
    }

    /// Audio-Thread
    private func receive(_ buffer: AVAudioPCMBuffer) {
        let value = Loudness.of(buffer)
        var events: [Event] = []
        lock.lock()
        loud += (value - loud) * (value > loud ? 0.6 : 0.25)
        if folder != nil, !broken, buffer.frameLength > 0 {
            do {
                // Anderes Mikrofon, anderes Format: dafür braucht es eine neue Datei
                if file != nil, rate != buffer.format.sampleRate || channels != buffer.format.channelCount, let part = close() { events.append(.part(part)) }
                if file == nil { try open(buffer.format) }
                try file?.write(from: buffer)
                let length = Double(buffer.frameLength) / buffer.format.sampleRate
                inPart += length; total += length
                feed?.append(buffer)
                if inPart >= Self.length, let part = close() { events.append(.part(part)) }
            } catch {
                broken = true
                if let part = close() { events.append(.part(part)) }
                events.append(.failed)
            }
        }
        lock.unlock()
        events.forEach(report)
    }

    private func open(_ format: AVAudioFormat) throws {
        guard let folder else { return }
        number += 1
        name = String(format: "%04d.m4a", number); rate = format.sampleRate; channels = format.channelCount; inPart = 0
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: Int(format.channelCount), AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue]
        file = try AVAudioFile(forWriting: folder.appending(path: name), settings: settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
    }
    private func close() -> TapePart? {
        guard let file else { return nil }
        file.close()
        self.file = nil
        return inPart > 0 ? TapePart(file: name, seconds: inPart) : nil
    }
}

// MARK: - Mitschrift

/// Schreibt während der Aufnahme mit. Kommt das Modell nicht hinterher, endet der Strom und der Rest wird später aus der Datei gelesen.
private final class TapeFeed: @unchecked Sendable {
    enum Update: Sendable { case tail(String), lines([SpokenLine], through: Double) }
    private let transcriber: SpeechTranscriber
    private let changer: FormatChanger
    private let input: AsyncStream<AnalyzerInput>
    private let output: AsyncStream<AnalyzerInput>.Continuation
    private var behind = false          // nur auf dem Audio-Thread, gelesen erst nach dem Ende

    private init(transcriber: SpeechTranscriber, target: AVAudioFormat) {
        self.transcriber = transcriber
        changer = FormatChanger(target: target)
        // Etwa zwei Minuten Vorrat
        (input, output) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingOldest(1400))
    }
    static func make() async -> TapeFeed? {
        guard let new = await TapeScribe.ready(live: true) else { return nil }
        let transcriber = new()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return nil }
        return TapeFeed(transcriber: transcriber, target: format)
    }

    /// `true`, wenn alles bis zum Schluss gehört wurde.
    func run(words: [String], report: @escaping @MainActor @Sendable (Update) -> Void) -> Task<Bool, Never> {
        Task.detached(priority: .userInitiated) { [self] in
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let context = AnalysisContext()
            context.contextualStrings[.general] = words
            try? await analyzer.setContext(context)
            return await withTaskCancellationHandler {
                do {
                    try await analyzer.start(inputSequence: input)
                    async let closing: Void = analyzer.finalizeAndFinishThroughEndOfInput()
                    for try await result in transcriber.results {
                        let text = String(result.text.characters)
                        if result.isFinal { await report(.lines(SpokenText.lines(text, start: result.range.start.seconds, end: result.range.end.seconds), through: result.range.end.seconds)) }
                        else { await report(.tail(text)) }
                    }
                    try await closing
                    return !behind && !Task.isCancelled
                } catch {
                    await analyzer.cancelAndFinishNow()
                    return false
                }
            } onCancel: { Task { await analyzer.cancelAndFinishNow() } }
        }
    }

    /// Audio-Thread
    func append(_ buffer: AVAudioPCMBuffer) {
        guard !behind, let new = changer.change(buffer) else { return }
        switch output.yield(AnalyzerInput(buffer: new)) {
        case .enqueued: break
        default: behind = true; output.finish()      // eine Lücke würde alle Zeitmarken verschieben
        }
    }
    func end() { output.finish() }
}

/// Wandelt Ton in das Format der Erkennung um. Nicht von mehreren Threads zugleich benutzen.
private final class FormatChanger {
    private let target: AVAudioFormat
    private var converter: AVAudioConverter?
    init(target: AVAudioFormat) { self.target = target }
    func change(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converter?.primeMethod = .none
        }
        let room = AVAudioFrameCount((Double(buffer.frameLength) * target.sampleRate / buffer.format.sampleRate).rounded(.up)) + 32
        guard let converter, let result = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: room) else { return nil }
        var given = false
        let status = converter.convert(to: result, error: nil) { _, state in
            state.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : buffer
        }
        return status != .error && result.frameLength > 0 ? result : nil
    }
    func silence(_ seconds: Double) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(seconds * target.sampleRate)
        guard frames > 0, let b = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: frames) else { return nil }
        b.frameLength = frames
        for part in UnsafeMutableAudioBufferListPointer(b.mutableAudioBufferList) { if let data = part.mData { memset(data, 0, Int(part.mDataByteSize)) } }
        return b
    }
}

/// Liest einen Zeitbereich quer über die Teile, in Stücken von einer Sekunde.
private final class TapeReader: @unchecked Sendable {
    private let parts: [(url: URL, start: Double, seconds: Double)]
    private let changer: FormatChanger
    private let end: Double
    private var at: Double, index = 0
    private var file: AVAudioFile?

    init(_ files: [(url: URL, seconds: Double)], from: Double, to: Double, target: AVAudioFormat) {
        var start = 0.0
        parts = files.map { f in defer { start += f.seconds }; return (f.url, start, f.seconds) }
        changer = FormatChanger(target: target); at = from; end = to
        index = parts.firstIndex { $0.start + $0.seconds > from + 0.001 } ?? parts.count
    }
    func next() -> AnalyzerInput? {
        while at < end - 0.001, index < parts.count, !Task.isCancelled {
            let part = parts[index], stop = min(end, part.start + part.seconds)
            guard at < stop - 0.001 else { index += 1; file = nil; continue }
            let length = min(1, stop - at)
            if file == nil, let opened = try? AVAudioFile(forReading: part.url) {
                opened.framePosition = min(opened.length, AVAudioFramePosition((at - part.start) * opened.processingFormat.sampleRate))
                file = opened
            }
            at += length
            if let file, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount((length * file.processingFormat.sampleRate).rounded())),
               buffer.frameCapacity > 0, (try? file.read(into: buffer, frameCount: buffer.frameCapacity)) != nil, buffer.frameLength > 0, let out = changer.change(buffer) {
                return AnalyzerInput(buffer: out)
            }
            // Fehlt ein Stück, hält Stille die Zeitmarken
            if let quiet = changer.silence(length) { return AnalyzerInput(buffer: quiet) }
        }
        return nil
    }
}

private enum TapeScribe {
    private static func locale() async -> Locale? {
        guard SpeechTranscriber.isAvailable else { return nil }
        return await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "de-DE"))
    }
    private static func make(_ locale: Locale, live: Bool) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: live ? [.volatileResults] : [], attributeOptions: [.audioTimeRange])
    }
    static func isSupported() async -> Bool { await locale() != nil }
    /// `nil`, solange das Sprachmodell nicht geladen ist. Jeder Abschnitt braucht eine frische Erkennung.
    static func ready(live: Bool = false) async -> (@Sendable () -> SpeechTranscriber)? {
        guard let locale = await locale(), await AssetInventory.status(forModules: [make(locale, live: live)]) == .installed else { return nil }
        return { make(locale, live: live) }
    }

    static func install(_ progress: @escaping @MainActor (Double) -> Void) async throws {
        guard let locale = await locale() else { throw TapeError.unsupported }
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [make(locale, live: false)]) else { return }
        let state = request.progress
        let watcher = Task { while !Task.isCancelled { await progress(state.fractionCompleted); try? await Task.sleep(for: .milliseconds(300)) } }
        defer { watcher.cancel() }
        try await request.downloadAndInstall()
    }

    static func lines(_ files: [(url: URL, seconds: Double)], from: Double, to: Double, with transcriber: SpeechTranscriber) async throws -> [SpokenLine] {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw TapeError.noModel }
        let reader = TapeReader(files, from: from, to: to, target: format), analyzer = SpeechAnalyzer(modules: [transcriber])
        return try await withTaskCancellationHandler {
            async let heard = collect(transcriber, from: from)
            do {
                if let last = try await analyzer.analyzeSequence(AsyncStream(unfolding: { reader.next() })) { try await analyzer.finalizeAndFinish(through: last) }
                else { await analyzer.cancelAndFinishNow() }
            } catch { await analyzer.cancelAndFinishNow(); throw error }
            try Task.checkCancellation()
            return try await heard
        } onCancel: { Task { await analyzer.cancelAndFinishNow() } }
    }
    private static func collect(_ transcriber: SpeechTranscriber, from: Double) async throws -> [SpokenLine] {
        var out: [SpokenLine] = []
        for try await result in transcriber.results where result.isFinal {
            out += SpokenText.lines(String(result.text.characters), start: from + result.range.start.seconds, end: from + result.range.end.seconds)
        }
        return out
    }

    /// Ersatz für iPhones ohne das neue Modell: die Diktierfunktion, auf dem Gerät.
    static func simple(_ files: [(url: URL, seconds: Double)], from: Double, take: @MainActor (_ lines: [SpokenLine], _ from: Double, _ through: Double) -> Void) async throws {
        let allowed = await withCheckedContinuation { k in SFSpeechRecognizer.requestAuthorization { k.resume(returning: $0 == .authorized) } }
        guard allowed else { throw ListenerError.speechDenied }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "de-DE")), recognizer.supportsOnDeviceRecognition else { throw ListenerError.noGerman }
        var start = 0.0
        for f in files {
            defer { start += f.seconds }
            guard start >= from - 0.5 else { continue }
            try Task.checkCancellation()
            let request = SFSpeechURLRecognitionRequest(url: f.url)
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = false
            request.addsPunctuation = true
            let text = await recognize(request, with: recognizer)
            await take(SpokenText.lines(text, start: start, end: start + f.seconds), start, start + f.seconds)
        }
    }
    /// Stille meldet iOS als Fehler, das ist hier einfach leerer Text.
    private static func recognize(_ request: SFSpeechURLRecognitionRequest, with recognizer: SFSpeechRecognizer) async -> String {
        let once = Once()
        return await withCheckedContinuation { k in
            _ = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal { once.run { k.resume(returning: result.bestTranscription.formattedString) } }
                else if error != nil { once.run { k.resume(returning: "") } }
            }
        }
    }
    private final class Once: @unchecked Sendable {
        private let lock = NSLock(); private var done = false
        func run(_ work: () -> Void) { let first = lock.withLock { defer { done = true }; return !done }; if first { work() } }
    }
}

// MARK: - Abspielen

/// Spielt eine Aufnahme ab und springt zu Zeitmarken.
@Observable @MainActor final class TapePlayer {
    private(set) var id: UUID?
    private(set) var isPlaying = false
    private(set) var time = 0.0
    private(set) var isLoading = false
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var watcher: Any?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        observers = [
            NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
                let item = note.object as? AVPlayerItem
                MainActor.assumeIsolated { guard let self, item === self.player?.currentItem else { return }; self.pause(); self.seek(0) }
            },
            // Anruf oder Kopfhörer raus: still sein
            NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.pause() } },
            NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                guard raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
                MainActor.assumeIsolated { self?.pause() }
            },
        ]
    }

    func toggle(_ rec: UUID, in recorder: Recorder) async throws { if isPlaying, id == rec { pause() } else { try await play(rec, at: nil, in: recorder) } }

    func play(_ rec: UUID, at start: Double?, in recorder: Recorder) async throws {
        guard !recorder.isOn else { throw Problem("Während einer Aufnahme spiele ich nichts ab, sonst landet es mit drauf.") }
        let start = start ?? (player == nil && time > 0 ? time : nil)
        if id != rec || player == nil {
            close()
            isLoading = true
            defer { isLoading = false }
            let item = AVPlayerItem(asset: try await recorder.composition(rec))
            let new = AVPlayer(playerItem: item)
            player = new; id = rec; time = 0
            watcher = new.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { [weak self] t in MainActor.assumeIsolated { if self?.isPlaying == true { self?.time = t.seconds } } }
        }
        if let start { seek(start) }
        try await AudioSession.shared.acquire(.playing)
        player?.play(); isPlaying = true
    }
    func seek(_ seconds: Double) {
        time = max(0, seconds)
        player?.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    /// Stelle merken, auch bevor etwas geladen ist
    func cue(_ seconds: Double) { if player == nil { time = max(0, seconds) } else { seek(seconds) } }
    func pause() {
        guard isPlaying else { return }
        player?.pause(); isPlaying = false
        Task { if !isPlaying { await AudioSession.shared.release(.playing) } }
    }
    func close() {
        pause()
        if let watcher { player?.removeTimeObserver(watcher) }
        watcher = nil; player = nil; id = nil; time = 0
    }
}
