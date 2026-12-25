import AppIntents
import EventKit
import TorqueCore
import WidgetKit

/// Ersatz, falls iOS den Haken doch hier ausführt statt in der App: Stand ändern und der App einen Zettel hinlegen.
@MainActor enum HabitTap {
    static func toggle(_ id: UUID) {
        guard var s = Bridge.read(OutsideSnapshot.self, BridgeName.snapshot), let i = s.streaks.firstIndex(where: { $0.id == id }) else { return }
        let key = HabitLogic.key(.now)
        if let k = s.streaks[i].done.firstIndex(of: key) { s.streaks[i].done.remove(at: k) } else { s.streaks[i].done.append(key) }
        Bridge.write(s, BridgeName.snapshot)
        Bridge.write((Bridge.read([HabitNote].self, BridgeName.taps) ?? []) + [HabitNote(id: id, day: .now)], BridgeName.taps)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Dasselbe für Aufgaben aus dem eigenen Plan
@MainActor enum PlanTap {
    static func toggle(_ id: String) {
        guard var s = Bridge.read(OutsideSnapshot.self, BridgeName.snapshot), let i = s.plan?.firstIndex(where: { $0.id == id }) else { return }
        s.plan?[i].done.toggle()
        Bridge.write(s, BridgeName.snapshot)
        Bridge.write((Bridge.read([String].self, BridgeName.ticks) ?? []) + [id], BridgeName.ticks)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Hakt eine Erinnerung ab, ohne die App zu brauchen.
struct FinishReminderIntent: AppIntent {
    static let title: LocalizedStringResource = "Aufgabe abhaken"
    static let isDiscoverable = false
    @Parameter(title: "Aufgabe") var reminder: String
    init() {}
    init(reminder: String) { self.reminder = reminder }
    func perform() async throws -> some IntentResult {
        let store = EKEventStore()
        if let r = store.calendarItem(withIdentifier: reminder) as? EKReminder {
            r.isCompleted = true
            try store.save(r, commit: true)
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
