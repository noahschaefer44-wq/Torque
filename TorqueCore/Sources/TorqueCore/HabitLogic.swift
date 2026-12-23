import Foundation

/// Wochentage, die ab einem Tag gelten. 1 = Montag … 7 = Sonntag.
public struct HabitPlan: Codable, Hashable, Sendable {
    public var from: String; public var weekdays: [Int]
    public init(from: String, weekdays: Set<Int>) { self.from = from; self.weekdays = weekdays.sorted() }
}

/// Serien zählen nach Kalendertagen (yyyy-MM-dd in Ortszeit), nie nach Stunden.
public enum HabitLogic {
    private static func gregorian(_ zone: TimeZone) -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = zone; return c }

    public static func key(_ date: Date, zone: TimeZone = .current) -> String {
        let c = gregorian(zone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func weekday(_ date: Date, zone: TimeZone = .current) -> Int { (gregorian(zone).component(.weekday, from: date) + 5) % 7 + 1 }

    /// Neue Wochentage gelten ab heute. Die Zeit davor behält ihren alten Plan, sonst risse jede Umstellung die Serie.
    public static func changing(_ plans: [HabitPlan], to weekdays: Set<Int>, on date: Date, zone: TimeZone = .current) -> [HabitPlan] {
        let today = HabitPlan(from: key(date, zone: zone), weekdays: weekdays)
        return plans.last?.weekdays == today.weekdays ? plans : plans.filter { $0.from < today.from } + [today]
    }

    public static func isPlanned(_ date: Date, plans: [HabitPlan], zone: TimeZone = .current) -> Bool {
        let day = key(date, zone: zone)
        return (plans.last { $0.from <= day } ?? plans.first)?.weekdays.contains(weekday(date, zone: zone)) ?? false
    }

    /// Erledigte geplante Tage in Folge. Ist heute noch offen, zählt die Serie bis zum letzten geplanten Tag.
    public static func streak(done: Set<String>, plans: [HabitPlan], now: Date, zone: TimeZone = .current) -> Int {
        // Von Mittag zu Mittag, dann stört keine Zeitumstellung.
        let cal = gregorian(zone), today = key(now, zone: zone)
        guard let first = done.min(), var day = cal.date(bySettingHour: 12, minute: 0, second: 0, of: now) else { return 0 }
        var count = 0
        for _ in 0..<20_000 {
            let k = key(day, zone: zone)
            if k < first { break }
            if isPlanned(day, plans: plans, zone: zone) {
                if done.contains(k) { count += 1 } else if k != today { break }
            }
            guard let before = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = before
        }
        return count
    }
}
