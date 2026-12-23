import Foundation

/// Kleine Verkleidungen für besondere Tage.
public enum Costume: String, Sendable { case santa, party, ears, crown, nose, witch, wreath, nightcap }

public enum Festive {
    /// Ostersonntag nach Gauß, gregorianisch.
    public static func easter(_ y: Int) -> (month: Int, day: Int) {
        let a = y % 19, b = y / 100, c = y % 100, d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30, i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7, m = (a + 11 * h + 22 * l) / 451
        let n = h + l - 7 * m + 114
        return (n / 31, n % 31 + 1)
    }
    /// Name des Tages und Verkleidung. Feiertage in Deutschland, dazu Nikolaus, Fasching und Halloween.
    public static func today(_ date: Date, calendar: Calendar = .current, birthday: Bool = false) -> (name: String, costume: Costume)? {
        if birthday { return ("Geburtstag", .party) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = calendar.timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        guard let y = c.year, let m = c.month, let d = c.day else { return nil }
        switch (m, d) {
        case (1, 1): return ("Neujahr", .party)
        case (1, 6): return ("Heilige Drei Könige", .crown)
        case (5, 1): return ("Tag der Arbeit", .wreath)
        case (10, 3): return ("Tag der Deutschen Einheit", .wreath)
        case (10, 31): return ("Halloween", .witch)
        case (12, 6): return ("Nikolaus", .santa)
        case (12, 24): return ("Heiligabend", .santa)
        case (12, 25), (12, 26): return ("Weihnachten", .santa)
        case (12, 31): return ("Silvester", .party)
        default: break
        }
        let e = easter(y)
        guard let sunday = cal.date(from: DateComponents(year: y, month: e.month, day: e.day)), let diff = cal.dateComponents([.day], from: sunday, to: cal.startOfDay(for: date)).day else { return nil }
        switch diff {
        case -48, -47: return ("Fasching", .nose)
        case -2: return ("Karfreitag", .ears)
        case 0, 1: return ("Ostern", .ears)
        case 39: return ("Christi Himmelfahrt", .wreath)
        case 49, 50: return ("Pfingsten", .wreath)
        case 60: return ("Fronleichnam", .wreath)
        default: return nil
        }
    }
    public static func greeting(hour: Int) -> String {
        switch hour { case 5..<11: "Guten Morgen"; case 11..<14: "Guten Mittag"; case 14..<18: "Guten Tag"; case 18..<23: "Guten Abend"; default: "Gute Nacht" }
    }
}
