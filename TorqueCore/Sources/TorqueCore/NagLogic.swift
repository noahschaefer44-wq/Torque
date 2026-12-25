import Foundation

public enum NagLevel: String, Codable, CaseIterable, Sendable {
    case gentle, thrice, hourly
    public var name: String { switch self { case .gentle: "Sanft"; case .thrice: "3-mal am Tag"; case .hourly: "Stündlich" } }
}

/// Eine Aufgabe, an die Slimely erinnert, bis sie erledigt ist.
public struct Nag: Codable, Equatable, Identifiable, Sendable {
    public var id: String              // Kennung der Erinnerung oder "todoist." plus Kennung
    public var title: String
    public var level: NagLevel
    public var from: Date              // ab dann, meist die Fälligkeit
    public var snoozed: Date?
    public var missing: Date?          // seit wann die Aufgabe in der Liste fehlt
    public init(id: String, title: String, level: NagLevel, from: Date) { self.id = id; self.title = title; self.level = level; self.from = from }
}

public enum NagLogic {
    /// Zwischen 22 und 8 Uhr ist Ruhe.
    static let hours: [NagLevel: [Int]] = [.gentle: [10], .thrice: [9, 14, 19], .hourly: Array(8...21)]

    /// Zeitpunkte der nächsten Tage. `count` zählt ab dem Beginn und macht den Text deutlicher, `turn` zählt je Tag.
    public static func plan(_ nag: Nag, now: Date, days: Int = 3, calendar: Calendar = .current) -> [(at: Date, count: Int, turn: Int)] {
        let start = max(nag.from, nag.snoozed ?? .distantPast)
        let today = calendar.startOfDay(for: now), first = max(today, calendar.startOfDay(for: start))
        var out: [(at: Date, count: Int, turn: Int)] = []
        for i in 0..<days {
            guard let day = calendar.date(byAdding: .day, value: i, to: first), calendar.dateComponents([.day], from: today, to: day).day ?? 99 < 14 else { break }
            var times = (hours[nag.level] ?? []).compactMap { calendar.date(bySettingHour: $0, minute: 0, second: 0, of: day) }.filter { $0 >= start }
            // Zur Fälligkeit selbst, dann im Takt. Dicht darauf folgende fallen weg.
            if calendar.isDate(start, inSameDayAs: day), start > now {
                times = [start] + times.filter { $0.timeIntervalSince(start) >= 1800 }
                if nag.level == .gentle { times = [start] }
            }
            let left = times.filter { $0 > now }
            let before = elapsed(nag, until: day, calendar: calendar) + times.count - left.count
            out += left.enumerated().map { (at: $0.element, count: before + $0.offset, turn: $0.offset) }
        }
        return out
    }
    private static func elapsed(_ nag: Nag, until day: Date, calendar: Calendar) -> Int {
        max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: nag.from), to: day).day ?? 0) * (hours[nag.level]?.count ?? 1)
    }

    /// „Später“: sanft morgen, sonst in drei Stunden, nie in der Nacht.
    public static func snooze(_ level: NagLevel, now: Date, calendar: Calendar = .current) -> Date {
        let later = level == .gentle ? nil : now.addingTimeInterval(3 * 3600)
        if let later, calendar.isDate(later, inSameDayAs: now), (8..<22).contains(calendar.component(.hour, from: later)) { return later }
        // Nach Mitternacht ist der nächste Morgen noch derselbe Tag
        let day = calendar.component(.hour, from: now) < 5 ? now : calendar.date(byAdding: .day, value: 1, to: now) ?? now
        return calendar.date(bySettingHour: level == .gentle ? 10 : 8, minute: 0, second: 0, of: day) ?? now.addingTimeInterval(12 * 3600)
    }

    /// Fehlt die Aufgabe länger als zehn Minuten in einer geladenen Liste, ist sie erledigt oder gelöscht.
    public static func isGone(_ nag: inout Nag, listed: Bool, now: Date) -> Bool {
        guard !listed else { nag.missing = nil; return false }
        guard let since = nag.missing else { nag.missing = now; return false }
        return now.timeIntervalSince(since) > 600
    }

    // MARK: Text

    /// Wird mit jeder Runde deutlicher, wie weit, bestimmt der Biss. Der Sperrbildschirm ist öffentlich, deshalb ohne Schimpfwörter.
    public static func text(_ title: String, count: Int, bite: Int) -> String {
        let t = "„\(title.count > 60 ? title.prefix(59) + "…" : Substring(title))“"
        let top = isDelicate(title) ? 0 : bite <= 2 ? 1 : bite <= 5 ? 2 : bite <= 7 ? 3 : 4
        let step = min(top, count <= 0 ? 0 : count <= 2 ? 1 : count <= 5 ? 2 : count <= 9 ? 3 : 4)
        let lines = steps[step]
        return lines[max(0, count) % lines.count].replacingOccurrences(of: "%", with: t)
    }
    private static let steps = [
        ["% ist dran.", "% ist noch offen.", "Denk an %."],
        ["% ist immer noch offen.", "% wartet. Ich auch.", "Kurze Erinnerung an %."],
        ["%, schon wieder ich.", "% erledigt sich nicht von allein. Ich habe es geprüft.", "% steht hier noch. Du bestimmt auch."],
        ["%. Inzwischen erinnere ich mich selbst nicht mehr, wie oft ich das gefunkt habe.", "% ist offen. Zehn Minuten Arbeit, drei Tage Anlauf.", "% wartet. Sag nicht, du hättest es nicht gelesen."],
        ["%. Mach es jetzt, dann bin ich still. Das wollen wir beide.", "% ist offen und ich habe den ganzen Tag Zeit. Du nicht.", "%. Ich funke weiter, bis einer aufgibt. Ich bin eine Maschine."],
    ]
    /// Bei Arzt, Trauer oder Gericht macht niemand Witze.
    static func isDelicate(_ title: String) -> Bool {
        title.range(of: #"arzt|ärzt|praxis|klinik|krankenhaus|\bop\b|operation|therap|tablette|medikament|dialyse|onkolog|psych|befund|blut|bestatt|beerdig|friedhof|\bgrab|trauer|gericht|anwalt|scheidung|jugendamt|insolvenz|schulden|polizei|selbsthilfe|entzug|krebs|suizid|notfall"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
