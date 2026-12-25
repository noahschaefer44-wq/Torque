import Foundation
import Observation
import TorqueCore

/// Trainingstage, Übungen, Gewichte. Bleibt auf dem iPhone.
@Observable @MainActor final class GymBook {
    static let shared = GymBook()
    struct Saved: Codable { var plans: [GymPlan] = []; var days: [GymDay] = []; var open: GymDay? }
    private(set) var saved = Saved()
    private(set) var recordCount = 0
    private(set) var restEnd: Date?
    var rest: Int { didSet { UserDefaults.standard.set(rest, forKey: "gym.rest") } }
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private let file = LocalFiles.folder("Gym").appending(path: "gym.json")

    private init() {
        rest = UserDefaults.standard.object(forKey: "gym.rest") as? Int ?? 90
        load(); LocalFiles.whenUnlocked { [weak self] in self?.load() }
    }
    private func load() {
        guard !isLoaded else { return }
        switch LocalFiles.read(Saved.self, at: file) { case .locked: return; case .missing: break; case .value(let v): saved = v }
        isLoaded = true; recordCount = GymLogic.records(saved.days)
    }
    private func keep() { if isLoaded { try? LocalFiles.write(saved, to: file) } }

    var plans: [GymPlan] { saved.plans }
    var open: GymDay? { saved.open }
    /// Was heute dran wäre, sonst das, was am längsten her ist
    var today: GymPlan? {
        let d = HabitLogic.weekday(Date())
        if let p = saved.plans.first(where: { $0.weekdays.contains(d) }) { return p }
        return saved.plans.min { last($0) < last($1) }
    }
    private func last(_ p: GymPlan) -> Date { saved.days.filter { $0.plan == p.name }.map(\.start).max() ?? .distantPast }
    func save(_ p: GymPlan) { if let i = saved.plans.firstIndex(where: { $0.id == p.id }) { saved.plans[i] = p } else { saved.plans.append(p) }; keep() }
    func delete(_ p: GymPlan) { saved.plans.removeAll { $0.id == p.id }; keep() }

    func before(_ exercise: String) -> [GymSet] { GymLogic.last(exercise, in: saved.days, before: saved.open?.start ?? Date()) }
    func start(_ p: GymPlan) {
        guard saved.open == nil else { return }
        let now = Date()
        saved.open = GymDay(plan: p.name, start: now, entries: p.exercises.map { GymEntry(name: $0, sets: GymLogic.suggest(GymLogic.last($0, in: saved.days, before: now))) })
        keep()
    }
    func edit(_ change: (inout GymDay) -> Void) { guard var d = saved.open else { return }; change(&d); saved.open = d; keep() }
    /// Satz geschafft: Pause läuft, neuer Rekord wird gemeldet.
    func tick(_ entry: UUID, _ set: Int) -> Bool {
        var record = false
        edit { d in
            guard let e = d.entries.firstIndex(where: { $0.id == entry }), d.entries[e].sets.indices.contains(set) else { return }
            d.entries[e].sets[set].done.toggle()
            let s = d.entries[e].sets[set]
            guard s.done else { restEnd = nil; return }
            restEnd = Date().addingTimeInterval(Double(rest))
            // Auch die Sätze von heute zählen, sonst wäre jeder ein Rekord
            let others = d.entries[e].sets.enumerated().filter { $0.offset != set && $0.element.done }.map { GymLogic.strength($0.element) }.max() ?? 0
            record = GymLogic.isRecord(s, exercise: d.entries[e].name, in: saved.days, before: d.start) && GymLogic.strength(s) > others
        }
        Task { await Notifier.timer("gym", at: restEnd, title: "Pause vorbei", body: "Nächster Satz.") }
        return record
    }
    func skipRest() { restEnd = nil; Task { await Notifier.timer("gym", at: nil, title: "", body: "") } }
    func finish() {
        guard var d = saved.open else { return }
        d.end = Date(); d.entries = d.entries.compactMap { e in var e = e; e.sets = e.sets.filter(\.done); return e.sets.isEmpty ? nil : e }
        saved.open = nil; restEnd = nil
        if !d.entries.isEmpty { saved.days.append(d) }
        keep(); recordCount = GymLogic.records(saved.days)
        Task { await Notifier.timer("gym", at: nil, title: "", body: "") }
        guard !d.entries.isEmpty else { return }
        // Das Training hakt den passenden Streak gleich mit ab
        let c = Conductor.shared, s = Streaks.shared
        if let h = c.habits.habits.first(where: { s.plus($0).area == .gym && c.habits.isPlanned($0, on: Date()) && !s.isDone($0, Date()) }) { s.tap(h) } else { s.settle() }
    }
    func discard() { saved.open = nil; restEnd = nil; keep(); Task { await Notifier.timer("gym", at: nil, title: "", body: "") } }
    #if targetEnvironment(simulator)
    func preview() {
        let t = GymPlan(name: "Torso", weekdays: [3, 6], exercises: ["Latzug", "Rudern", "Butterfly", "Schulterpresse"]), now = Date()
        saved.plans = [t]; isLoaded = false
        var old = GymDay(plan: "Torso", start: now.addingTimeInterval(-259_200), entries: t.exercises.map { GymEntry(name: $0, sets: [GymSet(kilo: 57.5, reps: 10, done: true), GymSet(kilo: 57.5, reps: 10, done: true), GymSet(kilo: 57.5, reps: 10, done: true)]) }); old.end = old.start
        saved.days = [old]; start(t)
        edit { $0.entries[0].sets[0].done = true; $0.entries[0].sets[1].done = true }
        restEnd = now.addingTimeInterval(80)
    }
    #endif
}
