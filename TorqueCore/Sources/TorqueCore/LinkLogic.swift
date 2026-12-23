import Foundation

/// Fälligkeit einer Todoist-Aufgabe: ganzer Tag, Ortszeit oder feste Zeitzone (mit Z am Ende).
public enum TodoistDue {
    public static func parse(_ text: String, zone: TimeZone = .current) -> (date: Date, hasTime: Bool)? {
        let n = text.split { !$0.isNumber }.compactMap { Int($0) }, timed = text.contains("T")
        guard n.count >= (timed ? 5 : 3) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timed && text.hasSuffix("Z") ? TimeZone(secondsFromGMT: 0) ?? zone : zone
        let parts = DateComponents(year: n[0], month: n[1], day: n[2], hour: timed ? n[3] : 0, minute: timed ? n[4] : 0, second: timed && n.count > 5 ? n[5] : 0)
        guard let date = cal.date(from: parts), cal.component(.day, from: date) == n[2], cal.component(.month, from: date) == n[1] else { return nil }
        return (date, timed)
    }
}

public enum BirthdayLogic {
    /// Nächster Geburtstag ab heute. Der 29. Februar rutscht in normalen Jahren auf den 1. März.
    public static func next(day: Int, month: Int, year: Int?, now: Date, zone: TimeZone = .current) -> (date: Date, turns: Int?)? {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let today = cal.startOfDay(for: now), this = cal.component(.year, from: now)
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        for y in this...(this + 1) {
            // 31.4. und Ähnliches gibt es nicht.
            guard let date = cal.date(from: DateComponents(year: y, month: month, day: day)),
                  cal.component(.day, from: date) == day || (day == 29 && month == 2) else { return nil }
            if date >= today { return (date, year.flatMap { $0 > 1800 && $0 <= y ? y - $0 : nil }) }
        }
        return nil
    }
}

public enum SleepLogic {
    /// Stunden Schlaf. Überlappende Messungen von Uhr und iPhone zählen nur einmal.
    public static func hours(_ parts: [(start: Date, end: Date)]) -> Double? {
        var total = 0.0, until = Date.distantPast
        for p in parts.sorted(by: { $0.start < $1.start }) where p.end > until {
            total += p.end.timeIntervalSince(max(p.start, until))
            until = p.end
        }
        return total > 0 ? total / 3600 : nil
    }
}
