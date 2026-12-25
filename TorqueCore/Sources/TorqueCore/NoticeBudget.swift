import Foundation

/// Eine Mitteilung, die Slimely gern schicken würde. Ob sie rausgeht, entscheidet `NoticeBudget`.
public struct Notice: Codable, Equatable, Sendable {
    /// Niedriger ist wichtiger.
    public enum Rank: Int, Codable, Sendable { case order = 0, soon, nag, chatter }
    public var id: String, at: Date, title: String, body: String
    public var rank: Rank
    /// Wievielte ihrer Art an diesem Tag. Bei Platzmangel fallen erst die Wiederholungen weg.
    public var turn: Int
    public var category: String?
    public var info: [String: String]
    /// Feste Zeitpunkte wie ein Termin folgen nicht der Ortszeit.
    public var absolute: Bool
    public init(id: String, at: Date, title: String, body: String, rank: Rank, turn: Int = 0, category: String? = nil, info: [String: String] = [:], absolute: Bool = false) {
        self.id = id; self.at = at; self.title = title; self.body = body; self.rank = rank; self.turn = turn
        self.category = category; self.info = info; self.absolute = absolute
    }
}

public enum NoticeBudget {
    /// iOS merkt sich je App höchstens 64 geplante Mitteilungen.
    public static let system = 64
    public static let ceiling = 20

    /// Wählt aus, was geplant wird: höchstens `perDay` je Kalendertag, insgesamt höchstens `slots`.
    /// `sent`: heute schon verschickt. Jeder Dauerauftrag behält seinen nächsten Termin, auch wenn der erst in Wochen ist.
    public static func pick(_ wishes: [Notice], perDay: Int, sent: Int, slots: Int, now: Date, calendar: Calendar = .current) -> [Notice] {
        let limit = min(ceiling, max(0, perDay)), today = HabitLogic.key(now, zone: calendar.timeZone)
        var used = [today: max(0, sent)], chosen: [Notice] = [], ids = Set<String>()
        func take(_ n: Notice) {
            let day = HabitLogic.key(n.at, zone: calendar.timeZone)
            guard chosen.count < slots, used[day, default: 0] < limit, ids.insert(n.id).inserted else { return }
            used[day, default: 0] += 1; chosen.append(n)
        }
        let future = wishes.filter { $0.at > now }
        future.filter { $0.rank == .order && $0.turn == 0 }.sorted { ($0.at, $0.id) < ($1.at, $1.id) }.forEach(take)
        // Danach Tag für Tag, damit ferne Tage nahen nichts wegnehmen
        let days = Dictionary(grouping: future) { HabitLogic.key($0.at, zone: calendar.timeZone) }
        for day in days.keys.sorted() {
            days[day]!.sorted { ($0.rank.rawValue, $0.turn, $0.at, $0.id) < ($1.rank.rawValue, $1.turn, $1.at, $1.id) }.forEach(take)
        }
        return chosen.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }
}

/// Führt Buch, wie viele Mitteilungen an einem Tag rausgingen. iOS meldet das nicht, deshalb zählt jede geplante ab ihrer Uhrzeit.
public struct NoticeLedger: Codable, Equatable, Sendable {
    var planned: [String: Date] = [:]
    var sent: [String: Set<String>] = [:]
    public init() {}

    public mutating func settle(now: Date, zone: TimeZone = .current) {
        for (id, at) in planned where at <= now { sent[HabitLogic.key(at, zone: zone), default: []].insert(id); planned[id] = nil }
        let old = HabitLogic.key(now.addingTimeInterval(-3 * 86_400), zone: zone)
        sent = sent.filter { $0.key >= old }
    }
    /// Erst `settle`, dann den neuen Plan übernehmen.
    public mutating func replace(planned new: [Notice]) { planned = Dictionary(new.map { ($0.id, $0.at) }, uniquingKeysWith: { a, _ in a }) }
    public mutating func mark(_ id: String, at: Date, zone: TimeZone = .current) { sent[HabitLogic.key(at, zone: zone), default: []].insert(id) }
    public func count(on day: Date, zone: TimeZone = .current) -> Int { sent[HabitLogic.key(day, zone: zone)]?.count ?? 0 }
    public func knows(_ id: String) -> Bool { sent.values.contains { $0.contains(id) } }
}
