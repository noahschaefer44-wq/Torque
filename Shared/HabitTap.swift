import AppIntents
import Foundation

/// Haken an einer Serie, direkt im Widget. `LiveActivityIntent`, weil iOS solche Aktionen im Prozess der App ausführt:
/// Dann schreibt nur die App in ihre Dateien, und es geht auch ohne gemeinsamen Ordner.
/// `HabitTap` gibt es je Ziel einmal: in der App das Original, im Widget der Ersatz.
struct TogglePlanIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Aufgabe abhaken"
    static let isDiscoverable = false
    @Parameter(title: "Aufgabe") var item: String
    init() {}
    init(item: String) { self.item = item }
    func perform() async throws -> some IntentResult {
        await PlanTap.toggle(item)
        return .result()
    }
}
struct ToggleHabitIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Streak abhaken"
    static let isDiscoverable = false
    @Parameter(title: "Streak") var habit: String
    init() {}
    init(habit: UUID) { self.habit = habit.uuidString }
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: habit) { await HabitTap.toggle(id) }
        return .result()
    }
}
