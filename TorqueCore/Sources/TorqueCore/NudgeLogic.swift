import Foundation

public enum NudgeKind: String, Codable, Sendable { case soon, postponed, evening, streak }

public struct PlannedNudge: Equatable, Sendable {
    public var kind: NudgeKind; public var key: String; public var subject: String; public var at: Date
}

/// Zählt, wie oft eine Aufgabe nach hinten geschoben wurde.
public struct PostponeLog: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable { var due: Date; var count = 0; var fire: Date?; var seen: Date }
    var entries: [String: Entry] = [:]
    public init() {}

    /// Merkt sich die aktuelle Fälligkeit. Gibt den Zeitpunkt der Mitteilung zurück, sobald dreimal verschoben wurde.
    public mutating func note(id: String, due: Date, now: Date, calendar: Calendar = .current) -> Date? {
        var e = entries[id] ?? Entry(due: due, seen: now)
        // Schon gemeldet: wieder von vorn zählen.
        if let fire = e.fire, fire <= now { e.fire = nil; e.count = 0 }
        if due > e.due { e.count += 1 }
        e.due = due; e.seen = now
        if e.count >= 3, e.fire == nil { e.fire = calendar.nextDate(after: now, matching: DateComponents(hour: 17, minute: 0), matchingPolicy: .nextTime) }
        entries[id] = e
        return e.fire
    }

    public mutating func forget(id: String) { entries[id] = nil }
    /// Drei Monate nicht gesehen heißt erledigt oder gelöscht. Früher nicht, denn Listen fehlen auch ohne Netz.
    public mutating func tidy(now: Date) { entries = entries.filter { now.timeIntervalSince($0.value.seen) < 90 * 86_400 } }
}

public enum NudgePlanner {
    /// Höchstens 20 zusammen, davon sind zwei für Serien frei gehalten.
    public static let limit = 20, streakLimit = 2

    public static func plan(events: [(id: String, title: String, start: Date)], postponed: [(id: String, title: String, at: Date)],
                            eveningMinutes: Int?, now: Date, calendar: Calendar = .current) -> [PlannedNudge] {
        var fixed = postponed.filter { $0.at > now }.sorted { ($0.at, $0.id) < ($1.at, $1.id) }.prefix(3)
            .map { PlannedNudge(kind: .postponed, key: $0.id, subject: $0.title, at: $0.at) }
        if let eveningMinutes {
            fixed += evenings(eveningMinutes, days: 4, now: now, calendar: calendar).prefix(3).map { PlannedNudge(kind: .evening, key: HabitLogic.key($0, zone: calendar.timeZone), subject: "", at: $0) }
        }
        let soon = events.map { PlannedNudge(kind: .soon, key: $0.id, subject: $0.title, at: $0.start.addingTimeInterval(-600)) }
            .filter { $0.at > now }.sorted { ($0.at, $0.key) < ($1.at, $1.key) }
        return (fixed + soon.prefix(limit - streakLimit - fixed.count)).sorted { ($0.at, $0.key) < ($1.at, $1.key) }
    }

    /// Serien, die heute oder morgen reißen würden. Eine Mitteilung je Abend für alle zusammen.
    public static func streaks(_ habits: [(title: String, done: Set<String>, plans: [HabitPlan])], minutes: Int, now: Date, calendar: Calendar = .current) -> [PlannedNudge] {
        let zone = calendar.timeZone
        return evenings(minutes, days: 2, now: now, calendar: calendar).compactMap { at in
            let day = HabitLogic.key(at, zone: zone)
            // Am Abend selbst gerechnet: Ein bis dahin verpasster Tag hat die Serie schon beendet.
            let open = habits.filter { HabitLogic.isPlanned(at, plans: $0.plans, zone: zone) && !$0.done.contains(day) && HabitLogic.streak(done: $0.done, plans: $0.plans, now: at, zone: zone) > 0 }
            return open.isEmpty ? nil : PlannedNudge(kind: .streak, key: day, subject: open.map(\.title).joined(separator: ", "), at: at)
        }
    }

    private static func evenings(_ minutes: Int, days: Int, now: Date, calendar: Calendar) -> [Date] {
        guard (0..<1440).contains(minutes) else { return [] }
        return (0..<days).compactMap { calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: now)) }
            .compactMap { calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: $0) }.filter { $0 > now }
    }
}
