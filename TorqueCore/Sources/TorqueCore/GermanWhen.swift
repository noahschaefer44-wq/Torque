import Foundation

/// Zeitangabe aus gesprochenem Deutsch, ohne KI.
public struct When: Equatable, Sendable {
    public var start: Date
    public var hasDay = false        // Tag genannt
    public var hasTime = false       // Uhrzeit oder Tageszeit genannt
    public var fuzzy = false         // nur „abends“, die Uhrzeit ist angenommen
    public var minutes: Int?         // Dauer, wenn genannt
    public var until: Date?          // letzter Tag bei „vom 2. bis 5. Januar“
    public var deadline = false      // „bis Freitag“
    public var past = false          // „gestern“, „letzten Montag“
    public var rest: String          // Text ohne die Zeitangabe
}

public enum GermanWhen {
    private static let weekdays = ["montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag", "sonntag"]
    private static let months = ["januar", "februar", "märz", "april", "mai", "juni", "juli", "august", "september", "oktober", "november", "dezember"]
    private static let words = ["null": 0, "ein": 1, "eins": 1, "eine": 1, "einer": 1, "einem": 1, "einen": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9,
                                "zehn": 10, "elf": 11, "zwölf": 12, "dreizehn": 13, "vierzehn": 14, "fünfzehn": 15, "sechzehn": 16, "siebzehn": 17, "achtzehn": 18, "neunzehn": 19, "zwanzig": 20,
                                "einundzwanzig": 21, "zweiundzwanzig": 22, "dreiundzwanzig": 23, "vierundzwanzig": 24, "dreißig": 30, "vierzig": 40, "fünfzig": 50, "sechzig": 60, "neunzig": 90]
    private static let num = "(\\d{1,3}|" + words.keys.sorted { ($0.count, $0) > ($1.count, $1) }.joined(separator: "|") + ")"
    private static let hour = "(\\d{1,2}|" + words.filter { $0.value <= 24 && !["ein", "eine", "einer", "einem", "einen"].contains($0.key) }.keys.sorted { ($0.count, $0) > ($1.count, $1) }.joined(separator: "|") + "|ein(?= uhr))"
    private static let day = "(montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonnabend|sonntag)"
    private static let part = "(früh|vormittag|morgen|mittag|nachmittag|abend|nacht)"

    /// Tageszeit zu angenommener Stunde
    private static func assumed(_ part: String) -> Int? {
        switch part {
        case "früh", "morgen", "morgens": 8
        case "vormittag", "vormittags": 10
        case "mittag", "mittags": 12
        case "nachmittag", "nachmittags": 15
        case "abend", "abends": 19
        case "nacht", "nachts": 22
        default: nil
        }
    }

    /// Sammelt Fundstellen und streicht sie aus dem Text.
    private final class Reader {
        var text: String
        init(_ t: String) { text = t }
        /// Erste Fundstelle als Gruppen, kleingeschrieben. Sie wird durch ein Leerzeichen ersetzt.
        func take(_ pattern: String) -> [String]? {
            guard let r = rx("(?<![\\p{L}\\d])(?:" + pattern + ")(?![\\p{L}\\d])"),
                  let m = r.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let whole = Range(m.range, in: text) else { return nil }
            let groups = (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: text).map { text[$0].lowercased() } ?? "" }
            text.replaceSubrange(whole, with: " ")
            return groups
        }
    }
    nonisolated(unsafe) private static let cache = NSCache<NSString, NSRegularExpression>()
    static func rx(_ p: String) -> NSRegularExpression? {
        if let hit = cache.object(forKey: p as NSString) { return hit }
        guard let r = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { return nil }
        cache.setObject(r, forKey: p as NSString)
        return r
    }
    private static let monthly = months.joined(separator: "|") + "|\\d{1,2}\\."
    private static func monthIndex(_ s: String) -> Int? { months.firstIndex(of: s).map { $0 + 1 } ?? Int(s.dropLast()).flatMap { (1...12).contains($0) ? $0 : nil } }
    private static func value(_ s: String) -> Int? { Int(s) ?? words[s] }

    /// nil, wenn keine Zeit im Text steht.
    public static func find(in raw: String, now: Date, calendar: Calendar = .current) -> When? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.timeZone
        let today = cal.startOfDay(for: now), r = Reader(raw)
        func plus(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today) ?? today }
        var out = When(start: now, rest: raw), daypart: String?, date: Date?

        // Wiederkehrendes und Redewendungen sind keine Zeitangabe
        let habit = rx("(?<!\\p{L})(jeden|jede|jedes|immer|guten|gute|schönen)\\s+(\\p{L}+)")
        var guarded: [(String, String)] = []
        if let habit {
            for m in habit.matches(in: r.text, range: NSRange(r.text.startIndex..., in: r.text)).reversed() {
                guard let range = Range(m.range, in: r.text) else { continue }
                let mark = "\u{E000}\(guarded.count)\u{E001}"
                guarded.append((mark, String(r.text[range]))); r.text.replaceSubrange(range, with: mark)
            }
        }

        // MARK: Abstand ab jetzt
        if let g = r.take("in (?:etwa |ungefähr |circa )?(?:(einer halben|einer dreiviertel|\(num)) (minuten?|stunden?)|einer viertelstunde)") {
            let amount = g[1] == "einer halben" ? 30.0 : g[1] == "einer dreiviertel" ? 45 : g[1].isEmpty ? 15 : Double(value(g[1]) ?? 1) * (g[3].hasPrefix("stunde") ? 60 : 1)
            out.start = now.addingTimeInterval(amount * 60); out.hasTime = true; out.hasDay = true
            out.rest = restore(r.text, guarded)
            return out
        }

        // MARK: Dauer
        if let g = r.take("(?:für|dauert) (?:etwa |ungefähr )?(?:(eine halbe|eineinhalb|anderthalb|\(num)) (minuten?|stunden?))|(eine halbe|eineinhalb|anderthalb|\(num)) (minuten?|stunden?) lang") {
            let a = g[1].isEmpty ? g[4] : g[1], unit = g[3].isEmpty ? g[6] : g[3]
            out.minutes = a == "eine halbe" ? 30 : a == "eineinhalb" || a == "anderthalb" ? 90 : (value(a) ?? 1) * (unit.hasPrefix("stunde") ? 60 : 1)
        }

        // MARK: Tag
        let lead = "(bis(?: zum| spätestens)?|spätestens(?: am)?|am|zum|vom|ab|den|für)?\\s*"
        func limit(_ s: String) { if s.hasPrefix("bis") || s.hasPrefix("spätestens") { out.deadline = true } }
        if r.take("(?:vor)?gestern(?: \(part))?|(?:letzten|letzte|vergangenen|vorigen|letztes|letzter) (?:\(day)|woche|monat|wochenende|jahr|nacht)|vor \(num) (?:tag(?:en)?|wochen?|monat(?:en)?|jahr(?:en)?|stunden?)") != nil {
            out.past = true
        }
        if let g = r.take("\(lead)übermorgen(?: \(part))?") { date = plus(2); daypart = g[2]; limit(g[1]) }
        else if let g = r.take("\(lead)heute(?: \(part))?") { date = today; daypart = g[2]; limit(g[1]) }
        else if let g = r.take("(bis )?(nächste|kommende|diese) woche (?:am )?\(day)|(bis )?\(day) (?:der )?(nächste|kommende|nächster|kommender) woche") {
            let name = g[3].isEmpty ? g[5] : g[3], here = g[2] == "diese"
            date = weekday(name, week: here ? 0 : 1, today, cal); if g[1] + g[4] != "" { out.deadline = true }
        } else if let g = r.take("\(lead)(?:(?:nächsten|nächster|kommenden|kommender|diesen|dieser) )?\(day)\(part)?(?: \(part))?") {
            date = weekday(g[2], week: nil, today, cal); daypart = g[3].isEmpty ? g[4] : g[3]; limit(g[1])
        } else if let g = r.take("(bis )?(?:in )?(?:der )?(nächste|nächsten|kommende|kommenden) woche") { date = weekday("montag", week: 1, today, cal); limit(g[1]) }
        else if let g = r.take("(bis )?(?:zum )?ende (?:der|dieser|nächster|kommender) woche") { date = weekday("freitag", week: g[0].contains("nächster") || g[0].contains("kommender") ? 1 : nil, today, cal); limit(g[1]) }
        else if let g = r.take("(bis )?(?:zum |am |dieses |nächstes |kommendes )*wochenende") { date = weekday("samstag", week: g[0].contains("nächstes") ? 1 : nil, today, cal); limit(g[1]) }
        else if let g = r.take("(bis )?(?:zum |am )?(?:monatsende|ende des monats)") {
            date = cal.dateInterval(of: .month, for: today).flatMap { cal.date(byAdding: .day, value: -1, to: $0.end) }; limit(g[1])
        } else if let g = r.take("(?:vom|von) (\\d{1,2})\\.(?: ?(" + monthly + "))? ?(?:bis|-|–) ?(?:zum )?(\\d{1,2})\\. ?(" + monthly + ")"), let a = Int(g[1]), let b = Int(g[3]), let m = monthIndex(g[4]),
                  let last = named(day: b, month: m, year: nil, today, cal) {
            let first = exact(cal.component(.year, from: last), monthIndex(g[2]) ?? m, a, cal)
            date = first.flatMap { $0 <= last ? $0 : cal.date(byAdding: .year, value: -1, to: $0) }
            if date != nil { out.until = last }
        } else if let g = r.take("in \(num) (tag(?:en)?|wochen?|monat(?:en)?|jahr(?:en)?)"), let n = value(g[1]) {
            let unit: Calendar.Component = g[2].hasPrefix("tag") ? .day : g[2].hasPrefix("woche") ? .weekOfYear : g[2].hasPrefix("monat") ? .month : .year
            date = cal.date(byAdding: unit, value: n, to: today)
        } else if let g = r.take("\(lead)(\\d{1,2})\\.? ?(" + months.joined(separator: "|") + ")(?: (\\d{4}))?"), let d = Int(g[2]), let m = months.firstIndex(of: g[3]) {
            date = named(day: d, month: m + 1, year: Int(g[4]), today, cal); limit(g[1])
        } else if let g = r.take("\(lead)(\\d{1,2})\\.(\\d{1,2})\\.(\\d{4}|\\d{2})?(?! ?uhr)"), let d = Int(g[2]), let m = Int(g[3]), (1...12).contains(m) {
            date = named(day: d, month: m, year: Int(g[4]).map { $0 < 100 ? $0 + 2000 : $0 }, today, cal); limit(g[1])
        } else if let g = r.take("(bis zum|spätestens am|am|zum|vom|den) (\\d{1,2})\\.(?! ?\\d)"), let d = Int(g[2]), (1...31).contains(d) {
            date = (0..<12).lazy.compactMap { k -> Date? in
                guard let base = cal.date(byAdding: .month, value: k, to: cal.dateInterval(of: .month, for: today)?.start ?? today) else { return nil }
                let p = cal.dateComponents([.year, .month], from: base)
                return exact(p.year ?? 0, p.month ?? 0, d, cal)
            }.first { $0 >= today }
            limit(g[1])
        } else if let g = r.take("(?<!am )(bis |ab |für )?morgen(?: \(part))?") { date = plus(1); daypart = g[2]; limit(g[1]) }
        out.hasDay = date != nil

        // MARK: Uhrzeit
        var clock: (h: Int, m: Int, loose: Bool)?
        if let g = r.take("(?:von |zwischen )?\(hour)(?:[:.](\\d{2}))?(?: uhr)?(?: ?- ?| ?– ?| bis | und )\(hour)(?:[:.](\\d{2}))? uhr|(?:von|zwischen) \(hour)(?:[:.](\\d{2}))?(?: uhr)? (?:bis|und) \(hour)(?:[:.](\\d{2}))?(?: uhr)?|(\\d{1,2}):(\\d{2}) ?(?:-|–|bis) ?(\\d{1,2}):(\\d{2})") {
            let o = !g[1].isEmpty ? 1 : !g[5].isEmpty ? 5 : 9
            if let a = value(g[o]), let b = value(g[o + 2]), a <= 24, b <= 24 {
                let am = Int(g[o + 1]) ?? 0, bm = Int(g[o + 3]) ?? 0
                clock = (a, am, g[o + 1].isEmpty)
                var length = (b * 60 + bm) - (a * 60 + am)
                if length <= 0 { length += a < 12 ? 720 : 1440 }
                if length > 0, length <= 1440 { out.minutes = length }
            }
        } else if let g = r.take("(?:um |gegen |ab |so um )?(fünf|zehn|zwanzig|\\d{1,2}) (?:minuten )?(vor|nach) (halb )?\(hour)(?: uhr)?"), let n = value(g[1]), let h = value(g[4]), h <= 24 {
            let base = h * 60 - (g[3].isEmpty ? 0 : 30) + (g[2] == "vor" ? -n : n)
            clock = (base / 60, base % 60, true)
        } else if let g = r.take("(?:um |gegen |ab )?(halb|viertel nach|viertel vor|dreiviertel|viertel) \(hour)(?: uhr)?"), let h = value(g[2]), h <= 24, h > 0 {
            // „viertel acht“ heißt in Schwaben und Bayern 7:15
            let base = h * 60 + (g[1] == "halb" ? -30 : g[1] == "viertel nach" ? 15 : g[1] == "viertel" ? -45 : -15)
            clock = (base / 60, base % 60, true)
        } else if let g = r.take("(?:um |gegen |ab |bis )?(?:(\\d{1,2}):(\\d{2})(?: uhr)?|(\\d{1,2})\\.(\\d{2}) uhr)"), let h = Int(g[1] + g[3]), let m = Int(g[2] + g[4]), h <= 24, m < 60 {
            clock = (h, m, false)
        } else if let g = r.take("(?:um |gegen |ab |bis )?\(hour) uhr(?: (\\d{2}|dreißig|fünfzehn|zwanzig|zehn|fünf|vierzig|fünfzig)(?! (?:minuten|stunden|euro|leute|personen|uhr)))?"), let h = value(g[1]), h <= 24 {
            clock = (h, g[2].isEmpty ? 0 : min(59, value(g[2]) ?? 0), true)
        } else if let g = r.take("(?:um|gegen|ab) \(hour)(?! (?:euro|prozent|leute|personen|minuten|stunden|tage|jahre))"), let h = value(g[1]), h <= 24 {
            clock = (h, 0, true)
        } else if r.take("(?:um |gegen )?mitternacht") != nil { clock = (24, 0, false) }

        if daypart == nil || daypart == "", let g = r.take("(?:am |in der |zu )?\(part)(?=\\W|$)|(morgens|vormittags|mittags|nachmittags|abends|nachts)") {
            // „morgen“ allein ist oben schon verbraucht, hier zählt nur „am Morgen“
            daypart = g[1].isEmpty ? g[2] : g[1]
        }
        let slot = daypart.flatMap { $0.isEmpty ? nil : assumed($0) }

        if var c = clock {
            if c.loose || c.h < 12, c.h > 0, c.h < 12 {
                if let slot { if slot >= 15 || (slot == 12 && c.h < 6) { if !(slot == 22 && c.h < 6) { c.h += 12 } } }
                else if c.loose, c.h < 7 { c.h += 12 }        // „um drei“ meint fast immer den Nachmittag
                else if c.loose, date == nil || date == today, let t = at(c.h, c.m, today, cal), t < now, let l = at(c.h + 12, c.m, today, cal), l > now { c.h += 12 }
            }
            var base = date ?? today
            // „heute Nacht um zwei“ ist schon der nächste Kalendertag
            if slot == 22, c.h < 6, date == today { base = plus(1) }
            var start = at(c.h, c.m, base, cal) ?? base
            if date == nil, start <= now { start = at(c.h, c.m, plus(1), cal) ?? start }
            out.start = start; out.hasTime = true
        } else if let slot, date != nil || !out.past {
            let base = date ?? today
            var start = at(slot, 0, base, cal) ?? base
            if date == nil, start <= now { start = at(slot, 0, plus(1), cal) ?? start }
            // „heute früh“ am Abend gesagt: der Zeitpunkt ist vorbei
            if date == today, start < now, slot <= 12 { out.past = true }
            out.start = start; out.hasTime = true; out.fuzzy = true
        } else if let date { out.start = date }

        guard out.hasDay || out.hasTime || out.past || out.minutes != nil else { return nil }
        out.rest = restore(r.text, guarded)
        return out
    }

    private static func restore(_ text: String, _ marks: [(String, String)]) -> String {
        marks.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: " ([,.;:!?])", with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func at(_ h: Int, _ m: Int, _ day: Date, _ cal: Calendar) -> Date? {
        if h >= 24 { return cal.date(byAdding: .day, value: 1, to: day).flatMap { at(h - 24, m, $0, cal) } }
        return cal.date(bySettingHour: max(0, h), minute: m, second: 0, of: day)
    }
    /// `week` nil: nächstes Vorkommen, heute zählt nicht. Sonst Kalenderwoche ab dieser.
    private static func weekday(_ name: String, week: Int?, _ today: Date, _ cal: Calendar) -> Date? {
        guard let goal = weekdays.firstIndex(of: name == "sonnabend" ? "samstag" : name) else { return nil }
        let here = (cal.component(.weekday, from: today) + 5) % 7
        if let week { return cal.date(byAdding: .day, value: goal - here + 7 * week, to: today) }
        let gap = (goal - here + 7) % 7
        return cal.date(byAdding: .day, value: gap == 0 ? 7 : gap, to: today)
    }
    private static func exact(_ y: Int, _ m: Int, _ d: Int, _ cal: Calendar) -> Date? {
        guard let date = cal.date(from: DateComponents(year: y, month: m, day: d)), cal.component(.day, from: date) == d, cal.component(.month, from: date) == m else { return nil }
        return date
    }
    private static func named(day: Int, month: Int, year: Int?, _ today: Date, _ cal: Calendar) -> Date? {
        if let year { return exact(year, month, day, cal) }
        let y = cal.component(.year, from: today)
        return (0...4).lazy.compactMap { exact(y + $0, month, day, cal) }.first { $0 >= today }
    }
}
