import Foundation

/// Was der Lernplan über eine Karte weiß.
public struct CardMemory: Codable, Hashable, Sendable {
    /// Tage, nach denen die Karte noch mit 90 % Wahrscheinlichkeit sitzt
    public var stability: Double?
    /// 1 leicht bis 10 schwer
    public var difficulty: Double?
    public var last: Date?
    public var due: Date?
    public var reviews = 0
    /// Wie oft vergessen
    public var lapses = 0
    public init() {}
    public var isNew: Bool { stability == nil }
}

/// FSRS 6 mit den Standardwerten von Open Spaced Repetition, geprüft gegen die Zahlen aus py-fsrs.
/// Ohne Minutenschritte: Was nicht saß, kommt in derselben Runde wieder.
public enum FSRS {
    public enum Rating: Int, Sendable { case again = 1, hard, good, easy }
    static let w = [0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796, 1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542]
    private static let decay = -w[20], factor = pow(0.9, 1 / decay) - 1

    /// Wahrscheinlichkeit, dass die Karte nach so vielen Tagen noch sitzt
    public static func retention(stability: Double, days: Double) -> Double { pow(1 + factor * max(0, days) / stability, decay) }
    public static func interval(stability: Double, retention: Double = 0.9) -> Int { Int(min(36_500, max(1, (stability / factor * (pow(retention, 1 / decay) - 1)).rounded(.toNearestOrEven)))) }

    static func update(stability: Double?, difficulty: Double?, days: Int, rating: Rating) -> (stability: Double, difficulty: Double) {
        let g = Double(rating.rawValue)
        guard let s = stability, let d = difficulty else { return (max(0.001, w[rating.rawValue - 1]), min(10, max(1, first(g)))) }
        let next: Double
        if days < 1 {
            let grow = exp(w[17] * (g - 3 + w[18])) * pow(s, -w[19])
            next = s * (rating == .again ? grow : max(1, grow))
        } else {
            let r = retention(stability: s, days: Double(days))
            next = rating == .again
                ? min(w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp((1 - r) * w[14]), s / exp(w[17] * w[18]))
                : s * (1 + exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp((1 - r) * w[10]) - 1) * (rating == .hard ? w[15] : 1) * (rating == .easy ? w[16] : 1))
        }
        let step = -w[6] * (g - 3), moved = d + (10 - d) * step / 9
        return (max(0.001, next), min(10, max(1, w[7] * first(4) + (1 - w[7]) * moved)))
    }
    private static func first(_ g: Double) -> Double { w[4] - exp(w[5] * (g - 1)) + 1 }

    /// `before`: Prüfungstag. Bis dahin soll alles noch einmal drankommen.
    public static func review(_ memory: CardMemory, known: Bool, now: Date, before exam: Date? = nil, calendar: Calendar = .current) -> CardMemory {
        var m = memory
        let today = calendar.startOfDay(for: now)
        let days = m.last.map { max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: $0), to: today).day ?? 0) } ?? 0
        let new = update(stability: m.stability, difficulty: m.difficulty, days: days, rating: known ? .good : .again)
        if !known, !m.isNew { m.lapses += 1 }
        m.stability = new.stability; m.difficulty = new.difficulty; m.last = now; m.reviews += 1
        guard known else { m.due = now; return m }
        var due = calendar.date(byAdding: .day, value: interval(stability: new.stability), to: today) ?? today
        if let exam, exam > now, let eve = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: exam)), eve > today, due > eve { due = eve }
        m.due = due
        return m
    }
    public static func isDue(_ memory: CardMemory, now: Date) -> Bool { memory.due.map { $0 <= now } ?? true }
}
