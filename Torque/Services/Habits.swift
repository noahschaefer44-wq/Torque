import Foundation
import Observation
import TorqueCore

/// Serie, wie sie gespeichert und synchronisiert wird. Listen sind sortiert, damit gleiche Inhalte die gleiche Prüfsumme haben.
struct SyncedHabit: Codable, Equatable, Sendable {
    var id: UUID; var title: String; var symbol: String; var kind: Habit.Kind; var created: Date
    var weekdays: [Int]; var done: [String]; var healthLinked: Bool
    var plans: [HabitPlan]      // frühere Wochentage
    var counted: [String]       // Tage, an denen ein Training aus Health schon übernommen wurde

    init(_ h: Habit, plans: [HabitPlan], counted: [String]) {
        id = h.id; title = h.title; symbol = h.symbol; kind = h.kind; created = h.created
        weekdays = h.weekdays.sorted(); done = h.done.sorted(); healthLinked = h.healthLinked
        self.plans = plans; self.counted = counted
    }
    var habit: Habit { Habit(id: id, title: title, symbol: symbol, kind: kind, weekdays: Set(weekdays), created: created, done: Set(done), healthLinked: healthLinked) }
}

@Observable @MainActor final class Habits: HabitsProtocol {
    private(set) var synced: [SyncedHabit] = []
    private(set) var revision = 0
    private(set) var isLoaded = false
    private(set) var saveFailed = false
    @ObservationIgnored var onDelete: ((UUID) -> Void)?
    @ObservationIgnored private let file = LocalFiles.folder("Habits").appending(path: "habits.json")

    var habits: [Habit] { synced.map(\.habit) }

    init() {
        load()
        LocalFiles.whenUnlocked { [weak self] in self?.load() }
    }

    private func load() {
        guard !isLoaded else { return }
        switch LocalFiles.read([SyncedHabit].self, at: file) {
        case .locked: return
        case .missing: break
        case .value(let found):
            let early = Set(synced.map(\.id))
            synced = Self.sorted(synced + found.filter { !early.contains($0.id) })
        }
        isLoaded = true
        revision += 1
    }

    func save(_ habit: Habit) {
        let old = synced.first { $0.id == habit.id }
        let plans = old.map { HabitLogic.changing($0.plans, to: habit.weekdays, on: .now) } ?? [HabitPlan(from: HabitLogic.key(habit.created), weekdays: habit.weekdays)]
        put([SyncedHabit(habit, plans: plans, counted: old?.counted ?? [])])
    }

    func delete(_ id: UUID) {
        guard synced.contains(where: { $0.id == id }) else { return }
        put([], deleting: [id])
        onDelete?(id)
    }

    func toggle(_ id: UUID, on day: Date) {
        guard var habit = synced.first(where: { $0.id == id })?.habit else { return }
        let key = HabitLogic.key(day)
        if habit.done.remove(key) == nil { habit.done.insert(key) }
        save(habit)
    }

    func streak(_ habit: Habit, now: Date) -> Int { HabitLogic.streak(done: habit.done, plans: plans(of: habit), now: now) }
    func isPlanned(_ habit: Habit, on day: Date) -> Bool { HabitLogic.isPlanned(day, plans: plans(of: habit)) }

    /// Hakt Trainings aus Apple Health ab. Jeder Tag nur einmal, damit ein von Hand entferntes Häkchen weg bleibt.
    func count(_ workouts: [Workout]) {
        let days = Set(workouts.map { HabitLogic.key($0.start) })
        put(synced.compactMap { old in
            guard old.healthLinked, old.kind == .training else { return nil }
            let fresh = days.subtracting(old.counted)
            guard !fresh.isEmpty else { return nil }
            var next = old
            next.done = Set(old.done).union(fresh).sorted()
            next.counted = Set(old.counted).union(fresh).sorted()
            return next
        })
    }

    /// Übernimmt Stand vom Server, ohne Löschungen zurückzumelden.
    @discardableResult func apply(_ incoming: [SyncedHabit], deleting gone: Set<UUID>) -> Bool { put(incoming, deleting: gone); return !saveFailed }

    // MARK: Intern

    private func plans(of habit: Habit) -> [HabitPlan] {
        let known = synced.first { $0.id == habit.id }?.plans ?? [HabitPlan(from: HabitLogic.key(habit.created), weekdays: habit.weekdays)]
        return HabitLogic.changing(known, to: habit.weekdays, on: .now)
    }

    private func put(_ changed: [SyncedHabit], deleting gone: Set<UUID> = []) {
        let ids = gone.union(changed.map(\.id)), next = Self.sorted(synced.filter { !ids.contains($0.id) } + changed)
        guard next != synced || saveFailed else { return }
        synced = next
        revision += 1
        // Vor dem Laden nicht schreiben, sonst ginge der Bestand verloren.
        guard isLoaded else { saveFailed = true; return }
        do { try LocalFiles.write(synced, to: file); saveFailed = false } catch { saveFailed = true }
    }

    private static func sorted(_ list: [SyncedHabit]) -> [SyncedHabit] { list.sorted { ($0.created, $0.id.uuidString) < ($1.created, $1.id.uuidString) } }
}
