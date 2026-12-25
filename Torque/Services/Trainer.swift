import ActivityKit
import Foundation
import Observation
import TorqueCore

/// Ein laufendes Training: Zonen mitschreiben, Slimely reden lassen, Dynamic Island füllen.
@Observable @MainActor final class Trainer {
    static let sports = ["Laufen", "Rad", "Kraft", "Klettern", "Gehen", "Anderes"]
    private(set) var coach: Coach?
    private(set) var sport = ""
    private(set) var records: [Training] = []
    /// Gerade beendet, wird einmal groß gezeigt
    var fresh: Training?
    var talks: Bool { didSet { UserDefaults.standard.set(talks, forKey: "trainer.talks") } }
    var isRunning: Bool { coach != nil }
    /// Letzter Satz von Slimely, auch zum Lesen
    private(set) var line = ""

    @ObservationIgnored private var bpm: Int?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var island: Activity<PulseActivity>?
    @ObservationIgnored private var shown: (at: Date, state: PulseActivity.ContentState)?
    @ObservationIgnored private var turn = Int.random(in: 0..<50)
    @ObservationIgnored private let file = LocalFiles.folder("Body", backup: false).appending(path: "trainings.json")
    @ObservationIgnored private var loaded = false

    init() {
        talks = UserDefaults.standard.object(forKey: "trainer.talks") as? Bool ?? true
        load()
        LocalFiles.whenUnlocked { [weak self] in self?.load() }
        // Nach einem Absturz mitten im Training bliebe die Anzeige sonst stehen
        Task { for a in Activity<PulseActivity>.activities { await a.end(nil, dismissalPolicy: .immediate) } }
    }
    private func load() {
        guard !loaded else { return }
        switch LocalFiles.read([Training].self, at: file) {
        case .locked: return
        case .missing: break
        case .value(let v): records = v
        }
        loaded = true
    }

    func start(_ sport: String, target: PulseZone?, top: Int) {
        guard coach == nil else { return }
        let now = Date()
        self.sport = sport; line = ""; fresh = nil
        coach = Coach(start: now, max: top, target: target)
        KeepAwake.set("training", true)
        if ActivityAuthorizationInfo().areActivitiesEnabled {
            let state = PulseActivity.ContentState(bpm: bpm ?? 0, zone: 0, zoneName: PulseZone.rest.name, share: 0)
            island = try? Activity.request(attributes: PulseActivity(sport: sport, start: now), content: ActivityContent(state: state, staleDate: nil))
        }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.tick()
            }
        }
        say(WattCoach.start(sport, bite: bite, turn: next()))
    }

    func take(_ value: Int?) { bpm = value }

    private func tick() {
        guard var c = coach else { return }
        let cue: CoachCue?
        if let bpm { cue = c.add(bpm, at: Date()) } else { cue = c.silence(at: Date()) }
        coach = c
        if let cue { say(WattCoach.line(cue, bpm: bpm ?? 0, bite: bite, turn: next())) }
        show(c)
    }
    private func show(_ c: Coach) {
        guard let island else { return }
        let state = PulseActivity.ContentState(bpm: bpm ?? 0, zone: c.zone.rawValue, zoneName: c.zone.name, share: min(1, Double(bpm ?? 0) / Double(c.top)))
        // iOS bremst zu häufige Änderungen aus
        if let shown, shown.state == state || Date().timeIntervalSince(shown.at) < 3 { return }
        shown = (Date(), state)
        Task { await island.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(90))) }
    }

    func stop() {
        guard let c = coach else { return }
        let done = c.finish(sport: sport, at: Date())
        coach = nil; ticker?.cancel(); ticker = nil; shown = nil
        KeepAwake.set("training", false)
        if let island { Task { await island.end(nil, dismissalPolicy: .immediate) } }
        island = nil
        // Unter einer Minute war es ein Versehen
        guard done.end.timeIntervalSince(done.start) >= 60, done.top > 0 else { line = ""; return }
        load()
        records.insert(done, at: 0)
        if loaded { try? LocalFiles.write(records, to: file) }
        fresh = done
        say(WattCoach.verdict(done, bite: bite))
    }
    func delete(_ id: UUID) {
        records.removeAll { $0.id == id }
        if loaded { try? LocalFiles.write(records, to: file) }
    }

    private var bite: Int { Conductor.shared.persona.bite }
    private func next() -> Int { turn += 1; return turn }
    private func say(_ text: String) {
        line = text
        if talks { Conductor.shared.speaker.speak(text) }
    }

    func preview() {
        let begin = Date().addingTimeInterval(-1460)
        var c = Coach(start: begin, max: 194, target: .brisk)
        for t in 0..<1460 { _ = c.add(Int(96 + 62 * min(1, Double(t) / 400) + 9 * sin(Double(t) / 47)), at: begin.addingTimeInterval(Double(t))) }
        coach = c; sport = "Laufen"; bpm = 158
        line = WattCoach.line(.push(.brisk), bpm: 158, bite: 7, turn: 1)
    }
    func previewRecords(_ list: [Training]) { records = list; loaded = false }
}
