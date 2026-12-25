import Foundation

/// Schritt einer geführten Routine. `every`: alle n Tage ab `anchor`, danach täglich ab `daily`.
public struct RoutineStep: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID, title: String, wait: Int            // Wartezeit danach in Minuten
    public var every: Int, anchor: String?, daily: String?
    public init(_ title: String, wait: Int = 0, every: Int = 1, anchor: String? = nil, daily: String? = nil) { id = UUID(); self.title = title; self.wait = wait; self.every = max(1, every); self.anchor = anchor; self.daily = daily }
    public func due(on day: Date, calendar cal: Calendar = .current) -> Bool {
        guard every > 1 else { return true }
        let key = HabitLogic.key(day, zone: cal.timeZone)
        if let daily, key >= daily { return true }
        guard let anchor, let a = StreakLogic.date(anchor, calendar: cal) else { return true }
        let n = cal.dateComponents([.day], from: a, to: cal.startOfDay(for: day)).day ?? 0
        return ((n % every) + every) % every == 0
    }
}

/// Was eine Serie im neuen Design zusätzlich weiß.
public struct StreakPlus: Codable, Hashable, Sendable {
    public enum Push: String, Codable, CaseIterable, Sendable { case off, once, until
        public var name: String { switch self { case .off: "gar nicht"; case .once: "einmal"; case .until: "alle 20 Minuten, bis du tippst" } } }
    public var picture: String?, area: PlanArea, minute: Int?, push: Push, points: Int
    public var steps: [RoutineStep], jokers: [String]
    public init(title: String, picture: String? = nil, minute: Int? = nil, push: Push = .once) {
        let p = picture ?? PictureBook.match(title)
        self.picture = p; area = PlanArea.of(picture: p); self.minute = minute; self.push = push; steps = []; jokers = []
        points = PlanArea.of(picture: p) == .gym ? 20 : 10
    }
}

/// Für die Rechnung: ein Tag, ein Streak.
public struct StreakDay: Sendable { public var planned: Bool, done: Bool, joker: Bool
    public init(planned: Bool, done: Bool, joker: Bool) { self.planned = planned; self.done = done; self.joker = joker }
    public var kept: Bool { done || joker } }

public struct Reward: Codable, Hashable, Sendable {
    public var name: String, days: Int, picture: String
    public init(name: String = "Döner", days: Int = 20, picture: String = "doener") { self.name = name; self.days = days; self.picture = picture }
}

public enum StreakLogic {
    public static let jokersPerMonth = 3

    public static func date(_ key: String, calendar cal: Calendar = .current) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }; guard p.count == 3 else { return nil }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
    public static func jokersLeft(_ used: [[String]], month key: String) -> Int { max(0, jokersPerMonth - used.flatMap { $0 }.filter { $0.hasPrefix(String(key.prefix(7))) }.count) }

    /// Ein guter Tag: mindestens zwei Drittel des Geplanten geschafft. Ein Joker zählt wie geschafft.
    public static func isGood(_ day: [StreakDay]) -> Bool {
        let planned = day.filter(\.planned); guard !planned.isEmpty else { return false }
        return planned.filter(\.kept).count * 3 >= planned.count * 2
    }

    /// Level n beginnt bei 50·n·(n−1) Punkten: 0, 100, 300, 600, 1000 …
    public static func level(_ points: Int) -> (level: Int, into: Int, size: Int) {
        var n = 1
        while 50 * (n + 1) * n <= points { n += 1 }
        let floor = 50 * n * (n - 1)
        return (n, points - floor, 100 * n)
    }

    /// Serie mit Jokern: ein Joker hält sie, zählt aber nicht mit.
    public static func run(done: Set<String>, jokers: Set<String>, plans: [HabitPlan], now: Date, zone: TimeZone = .current) -> Int {
        HabitLogic.streak(done: done.union(jokers), plans: plans, now: now, zone: zone)
    }

    // MARK: Einsprechen

    public struct Spoken: Equatable, Sendable { public var title: String, weekdays: Set<Int>, minute: Int?, push: StreakPlus.Push, marks: [String] }
    /// „Ich will Dienstag, Mittwoch und Freitag ins Gym, erinner mich um halb fünf und lass nicht locker“
    public static func parse(_ raw: String, now: Date, calendar cal: Calendar = .current) -> Spoken? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines); guard t.count > 2 else { return nil }
        var marks: [String] = [], days = Set<Int>()
        func take(_ pattern: String) -> [String] {
            var got: [String] = []
            while let r = t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) { got.append(String(t[r])); t.replaceSubrange(r, with: " ") }
            return got
        }
        let edge = "(?<![\\p{L}])", stop = "(?![\\p{L}])"
        for hit in take(edge + "(jeden tag|täglich|jeden morgen|jeden abend|jeden mittag)" + stop) { days = Set(1...7); marks.append(hit) }
        for hit in take(edge + "(unter der woche|werktags|wochentags|montag bis freitag|mo bis fr)" + stop) { days.formUnion(1...5); marks.append(hit) }
        for hit in take(edge + "(am |jedes )?wochenende" + stop) { days.formUnion([6, 7]); marks.append(hit) }
        let names = ["montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag", "sonntag"]
        for (i, n) in names.enumerated() { for hit in take(edge + "(immer |jeden |am )?" + (i == 5 ? "(samstag|sonnabend)" : n) + "s?" + stop) { days.insert(i + 1); marks.append(hit.trimmingCharacters(in: .whitespaces)) } }
        let nag = !take(edge + "(und )?(lass|gib) (mir )?(nicht locker|keine ruhe|nicht nach)" + stop).isEmpty || !take(edge + "(und )?nerv(e)? mich( richtig)?( so lange)?( bis [^,.]*)?" + stop).isEmpty
        var minute: Int?
        if let w = GermanWhen.find(in: t, now: now, calendar: cal), w.hasTime {
            let c = cal.dateComponents([.hour, .minute], from: w.start); var h = c.hour ?? 0
            // „halb fünf“ beim Gym ist nachmittags, wenn nichts anderes dabeisteht
            if h < 6, raw.range(of: "früh|morgens|nachts", options: [.regularExpression, .caseInsensitive]) == nil { h += 12 }
            minute = h * 60 + (c.minute ?? 0); t = w.rest
        }
        _ = take(edge + "(und )?(erinner(e)?|sag|weck) (mich|mir|bescheid)( daran| dran)?( bitte)?( bescheid)?" + stop)
        _ = take(edge + "(ich (will|möchte|muss|würde gern(e)?|hätte gern(e)?)|bitte|neue(r|n)? streak|streak|serie|routine|immer|regelmäßig|jede woche|mal|und dann|gehen|machen)" + stop)
        t = t.replacingOccurrences(of: "[,.;:!]", with: " ", options: .regularExpression)
        var words = t.split(separator: " ").map(String.init)
        let weak: Set<String> = ["und", "ins", "in", "zum", "zur", "im", "am", "um", "uhr", "den", "die", "das", "der", "dem", "auch", "so", "für", "an", "mich", "mir", "da", "dann"]
        while let f = words.first, weak.contains(f.lowercased()) { words.removeFirst() }
        while let l = words.last, weak.contains(l.lowercased()) { words.removeLast() }
        guard !words.isEmpty else { return nil }
        var title = words.prefix(6).joined(separator: " "); title = title.prefix(1).uppercased() + title.dropFirst()
        return Spoken(title: title, weekdays: days.isEmpty ? Set(1...7) : days, minute: minute, push: nag ? .until : .once, marks: marks)
    }
}
