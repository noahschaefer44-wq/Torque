import Foundation

/// Wann ein Dauerauftrag dran ist. Zeiten sind Minuten nach Mitternacht in Ortszeit, Wochentage 1 = Montag … 7 = Sonntag.
public struct Schedule: Codable, Hashable, Sendable {
    public enum Rule: Codable, Hashable, Sendable {
        /// `every` = 2 heißt jede zweite Woche, gezählt ab der Woche von `anchor` (yyyy-MM-dd).
        case weekly(days: [Int], every: Int, anchor: String)
        case days(every: Int, anchor: String)
        /// 1…31, kürzere Monate nehmen ihren letzten Tag. -1 ist immer der letzte.
        case monthDay(Int)
        /// 1…5 oder -1 für den letzten. Fällt der fünfte aus, fällt der Monat aus.
        case monthWeekday(nth: Int, weekday: Int)
        /// Volle Schritte zwischen zwei Uhrzeiten desselben Tages
        case hours(every: Int, from: Int, to: Int)
    }
    public var rule: Rule
    /// Sortiert, nie leer. Bei `hours` ohne Bedeutung.
    public var times: [Int]

    public init(_ rule: Rule, times: [Int]) {
        self.rule = rule
        let valid = Set(times.filter { (0..<1440).contains($0) }).sorted()
        self.times = valid.isEmpty ? [480] : valid
    }

    // MARK: Nächster Termin

    /// Uhrzeiten des Tages, an dem `date` liegt.
    func minutes(on date: Date, calendar cal: Calendar) -> [Int] {
        let c = cal.dateComponents([.month, .day], from: date), weekday = HabitLogic.weekday(date, zone: cal.timeZone)
        guard let day = c.day, let length = cal.range(of: .day, in: .month, for: date)?.count else { return [] }
        func since(_ anchor: String) -> Int? {
            Self.date(anchor, cal).flatMap { cal.dateComponents([.day], from: $0, to: cal.startOfDay(for: date)).day }
        }
        switch rule {
        case .weekly(let days, let every, let anchor):
            guard days.contains(weekday) else { return [] }
            if every > 1, let start = Self.date(anchor, cal), let n = since(anchor) {
                let monday = n + HabitLogic.weekday(start, zone: cal.timeZone) - weekday       // Tage von Montag zu Montag
                guard (monday / 7) % every == 0 else { return [] }
            }
            return times
        case .days(let every, let anchor):
            guard every > 1, let n = since(anchor) else { return times }
            return n % every == 0 ? times : []
        case .monthDay(let wanted):
            return day == (wanted < 0 ? length : min(wanted, length)) ? times : []
        case .monthWeekday(let nth, let wanted):
            guard weekday == wanted else { return [] }
            return (nth < 0 ? day + 7 > length : (day - 1) / 7 + 1 == nth) ? times : []
        case .hours(let every, let from, let to):
            return Array(stride(from: from, through: max(from, to), by: max(1, every) * 60)).filter { $0 < 1440 }
        }
    }

    /// Fehlt eine Uhrzeit wegen der Sommerzeit, zählt die nächste gültige. Kommt sie doppelt, zählt die erste.
    static func date(day: Date, minute: Int, calendar cal: Calendar) -> Date? {
        cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day, matchingPolicy: .nextTime, repeatedTimePolicy: .first)
    }

    static func date(_ key: String, _ cal: Calendar) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        return p.count == 3 ? cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) : nil
    }

    private static func gregorian(_ cal: Calendar) -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = cal.timeZone; return c }

    public func next(after now: Date, calendar: Calendar = .current) -> Date? { upcoming(after: now, count: 1, calendar: calendar).first }

    public func upcoming(after now: Date, count: Int, calendar: Calendar = .current) -> [Date] {
        let cal = Self.gregorian(calendar)
        var out: [Date] = [], day = cal.startOfDay(for: now)
        for _ in 0..<800 where out.count < count {
            out += minutes(on: day, calendar: cal).compactMap { Self.date(day: day, minute: $0, calendar: cal) }.filter { $0 > now && !out.contains($0) }.sorted()
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = cal.startOfDay(for: next)
        }
        return Array(out.prefix(count))
    }

    /// Letzter Termin nach `since`, der schon vorbei ist. Ausgefallene davor werden nicht nachgeholt.
    public func due(since: Date, now: Date, calendar: Calendar = .current) -> Date? {
        guard now > since else { return nil }
        let cal = Self.gregorian(calendar)
        var day = cal.startOfDay(for: now)
        let first = cal.startOfDay(for: since)
        for _ in 0..<800 where day >= first {
            if let hit = minutes(on: day, calendar: cal).compactMap({ Self.date(day: day, minute: $0, calendar: cal) }).filter({ $0 <= now && $0 > since }).max() { return hit }
            guard let before = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = cal.startOfDay(for: before)
        }
        return nil
    }

    // MARK: Text

    public static let weekdayNames = ["Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag"]
    private static let ordinals = ["ersten", "zweiten", "dritten", "vierten", "fünften"]

    public static func clock(_ minute: Int) -> String { String(format: "%d:%02d", minute / 60, minute % 60) }

    public var text: String {
        let at = " um " + Self.list(times.map(Self.clock)) + " Uhr"
        switch rule {
        case .weekly(let days, let every, _):
            let set = Set(days)
            if every > 1 { return (every == 2 ? "Jede zweite Woche " : "Alle \(every) Wochen ") + Self.list(days.sorted().map { Self.weekdayNames[$0 - 1].lowercased() + "s" }) + at }
            if set.count == 7 { return "Jeden Tag" + at }
            if set == [1, 2, 3, 4, 5] { return "Werktags" + at }
            if set == [6, 7] { return "Am Wochenende" + at }
            return "Jeden " + Self.list(days.sorted().map { Self.weekdayNames[$0 - 1] }) + at
        case .days(let every, _): return (every <= 1 ? "Jeden Tag" : every == 2 ? "Jeden zweiten Tag" : "Alle \(every) Tage") + at
        case .monthDay(let day): return (day < 0 ? "Am letzten Tag im Monat" : "Am \(day). jedes Monats") + at
        case .monthWeekday(let nth, let weekday): return "Jeden \(nth < 0 ? "letzten" : Self.ordinals[min(4, max(0, nth - 1))]) \(Self.weekdayNames[weekday - 1]) im Monat" + at
        case .hours(let every, let from, let to): return (every <= 1 ? "Jede Stunde" : "Alle \(every) Stunden") + " von \(Self.clock(from)) bis \(Self.clock(to)) Uhr"
        }
    }

    static func list(_ parts: [String]) -> String {
        guard parts.count > 1, let last = parts.last else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " und " + last
    }
}
