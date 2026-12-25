import Foundation

public struct ParsedOrder: Equatable, Sendable {
    public var schedule: Schedule
    public var task: String
    /// Keine Uhrzeit genannt, der Vorschlag stammt von Timely.
    public var guessedTime: Bool
}

/// Liest aus einem deutschen Satz den Zeitplan heraus. Übrig bleibt der Auftrag.
public enum OrderParser {
    public enum Problem: Error, Equatable, Sendable { case noRepeat, badTime, tooOften, noTask }

    public static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Result<ParsedOrder, Problem> {
        var s = Scanner(text)
        let anchor = HabitLogic.key(now, zone: calendar.timeZone)
        if s.has(#"\b(jährlich|jedes jahr|(alle|jede) \w+ jahre?)\b|\bwerktag(es|s)? (im|des) monats?\b"#) { return .failure(.noRepeat) }
        if s.has(#"\b(alle|jede) (\w+ )?(minuten?|sekunden?)\b|\bminütlich\b"#) { return .failure(.tooOften) }

        // Stunden zuerst, dort ist „von 9 bis 17 Uhr“ ein Fenster
        if let m = s.take(#"\b(?:stündlich|jede (?:volle )?stunde|alle (\#(number)) stunden)\b"#) {
            guard let every = m[1].map(value) ?? 1, (1...12).contains(every) else { return .failure(.badTime) }
            var from = 8 * 60, to = 22 * 60, guessed = true
            if let w = s.take(#"\b(?:von|zwischen) (\d{1,2})(?:[:.](\d{2}))?(?: uhr)? (?:bis|und) (\d{1,2})(?:[:.](\d{2}))? uhr\b"#) ?? s.take(#"\b(?:von|zwischen) (\d{1,2})(?:[:.](\d{2}))? (?:bis|und) (\d{1,2})(?:[:.](\d{2}))?\b"#) {
                from = (Int(w[1] ?? "") ?? 0) * 60 + (Int(w[2] ?? "") ?? 0); to = (Int(w[3] ?? "") ?? 0) * 60 + (Int(w[4] ?? "") ?? 0)
                guard from < to, to <= 1440 else { return .failure(.badTime) }
                to = min(to, 1439); guessed = false
            }
            s.drop(#"\b(jeden tag|täglich)\b"#)
            return finish(s, Schedule(.hours(every: every, from: from, to: to), times: [from]), guessed)
        }

        var part = Part.none
        guard let rule = rule(&s, anchor, &part) else { return .failure(.noRepeat) }
        // Eine Tageszeit direkt dahinter gehört noch zum Plan: „jeden Freitag abends“
        if part == .none, let m = s.take(#"\b(morgens|frühmorgens|vormittags|mittags|nachmittags|abends|nachts|(?:am |in der |zu )(?:morgen|vormittag|mittag|nachmittag|abend|nacht|mitternacht))\b"#) { part = Part(m[1] ?? "") }

        switch times(&s, part) {
        case .failure(let p): return .failure(p)
        case .success(let found): return finish(s, Schedule(rule, times: found.isEmpty ? [part.standard] : found), found.isEmpty)
        }
    }

    /// Streng genug für das Eingabefeld: eine Aufforderung mit Wiederholung, keine Frage und keine Erzählung.
    public static func isCommand(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard t.count < 240, !t.hasSuffix("?") else { return false }
        let story = #"^(ich|wir|er|sie|es|man|mein\w*|der|die|das|warum|wieso|weshalb|wann|was|wer|wie|wo|wohin|welche\w*|ist|sind|war|hat|habe|gibt|kann|soll|muss|darf|warst|bist)\b"#
        let calendarWish = #"\b(eintrag\w*|trag\w*|termin\w*|kalender|merk\w* dir)\b"#
        guard t.range(of: story, options: .regularExpression) == nil, t.range(of: calendarWish, options: .regularExpression) == nil,
              case .success(let order) = parse(text, now: now, calendar: calendar) else { return false }
        // Ohne Uhrzeit nur, wenn der Satz mit der Wiederholung beginnt
        return !order.guessedTime || t.range(of: #"^(bitte )?(jede|täglich|werktags|alle|stündlich|\w+tags\b|morgens|abends|immer|am )"#, options: .regularExpression) != nil
    }

    private static func finish(_ s: Scanner, _ schedule: Schedule, _ guessed: Bool) -> Result<ParsedOrder, Problem> {
        let task = s.rest
        return task.isEmpty ? .failure(.noTask) : .success(ParsedOrder(schedule: schedule, task: task, guessedTime: guessed))
    }

    // MARK: Tage

    private static let number = #"\d{1,2}|ein|eine|einen|zwei|drei|vier|fünf|sechs|sieben|acht|neun|zehn|elf|zwölf|vierzehn"#
    private static let words = ["ein": 1, "eine": 1, "einen": 1, "eins": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9, "zehn": 10, "elf": 11, "zwölf": 12, "vierzehn": 14]
    private static func value(_ text: String) -> Int? { Int(text) ?? words[text.lowercased()] }

    private static let day = "montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonnabend|sonntag"
    private static let dayPart = "morgen|früh|vormittag|mittag|nachmittag|abend|nacht"
    private static let nth = "ersten?|zweiten?|dritten?|vierten?|fünften?|letzten?|[1-5]\\."
    private static func weekday(_ name: String) -> Int? {
        let n = name.lowercased()
        if n.hasPrefix("sonnabend") { return 6 }
        return Schedule.weekdayNames.firstIndex { n.hasPrefix($0.lowercased()) }.map { $0 + 1 }
    }
    private static func ordinal(_ text: String) -> Int {
        let t = text.lowercased()
        if let n = Int(t.filter(\.isNumber)) { return n }
        return [("erst", 1), ("zweit", 2), ("dritt", 3), ("viert", 4), ("fünft", 5)].first { t.hasPrefix($0.0) }?.1 ?? -1
    }

    private static func rule(_ s: inout Scanner, _ anchor: String, _ part: inout Part) -> Schedule.Rule? {
        // Monat
        if let m = s.take(#"\b(?:immer )?(?:am |an jedem |jeden )(\#(nth)) (\#(day))(\#(dayPart))?s? (?:im|des|eines|jedes|in jedem|jeden) monat(?:s|es)?\b"#), let n = m[1], let d = m[2].flatMap(weekday) {
            part = Part(m[3] ?? ""); return .monthWeekday(nth: ordinal(n), weekday: d)
        }
        if s.take(#"\b(?:immer )?(?:am |jeden )letzten(?: tag)? (?:im|des|eines|jedes|jeden) monat(?:s|es)?\b|\b(?:immer )?(?:am|zum|jedes) monatsende\b"#) != nil { return .monthDay(-1) }
        if let m = s.take(#"\b(?:immer )?(?:am |jeden )(\d{1,2})\.(?: tag)? (?:im|des|eines|jedes|jeden) monat(?:s|es)?\b"#) ?? s.take(#"\bmonatlich (?:immer )?am (\d{1,2})\.(?!\d)"#), let d = m[1].flatMap({ Int($0) }) {
            return (1...31).contains(d) ? .monthDay(d) : nil
        }
        if s.take(#"\b(?:immer )?(?:am|zum|jeden) (?:monatsanfang|monatsersten|ersten (?:im|des|jedes|eines) monat(?:s|es)?)\b|\bmonatlich\b|\bjeden monat\b"#) != nil { return .monthDay(1) }

        // Mehrere Wochen
        let weeks = #"\b(?:(?:alle|jede) (\#(number)|zweite|dritte|vierte)n? wochen?|(alle 14 tage|alle vierzehn tage|vierzehntägig|zweiwöchentlich))\b"#
        if let m = s.take(weeks) {
            let every = m[2] != nil ? 2 : m[1].flatMap { value($0) ?? ordinal($0) } ?? 2
            let days = weekdays(&s, &part)
            guard every >= 1, let today = Schedule.date(anchor, utc) else { return nil }
            return .weekly(days: days.isEmpty ? [HabitLogic.weekday(today, zone: utc.timeZone)] : days, every: every, anchor: anchor)
        }
        if let m = s.take(#"\b(?:immer )?(?:an )?jede[nm] (zweiten|dritten|vierten) (\#(day))(\#(dayPart))?\b"#), let d = m[2].flatMap(weekday) {
            part = Part(m[3] ?? ""); return .weekly(days: [d], every: ordinal(m[1] ?? ""), anchor: anchor)
        }
        // Tage
        if let m = s.take(#"\b(?:alle (\#(number)) tage|jeden (zweiten|dritten|vierten) tag)\b"#) {
            guard let every = m[1].flatMap(value) ?? m[2].map(ordinal), every >= 1 else { return nil }
            return .days(every: every, anchor: anchor)
        }
        if s.take(#"\b(?:immer )?(?:an )?(?:werktags|wochentags|unter der woche|jeden werktag|jedem werktag|allen werktagen|werktäglich)\b"#) != nil { return .weekly(days: [1, 2, 3, 4, 5], every: 1, anchor: anchor) }
        if let m = s.take(#"\b(?:immer )?(?:am wochenende|an jedem wochenende|jedes wochenende|an wochenenden)\b"#) { _ = m; return .weekly(days: [6, 7], every: 1, anchor: anchor) }
        let days = weekdays(&s, &part)
        if !days.isEmpty { return .weekly(days: days, every: 1, anchor: anchor) }
        if s.take(#"\b(?:wöchentlich|jede woche|einmal (?:pro|die|in der) woche)\b"#) != nil {
            guard let today = Schedule.date(anchor, utc) else { return nil }
            return .weekly(days: [HabitLogic.weekday(today, zone: utc.timeZone)], every: 1, anchor: anchor)
        }
        if let m = s.take(#"\bjede[nr]? (morgen|früh|vormittag|mittag|nachmittag|abend|nacht)\b"#) { part = Part(m[1] ?? ""); return .days(every: 1, anchor: anchor) }
        if s.take(#"\b(?:immer )?(?:täglich|jeden (?:einzelnen )?tag|tagtäglich|einmal am tag)\b"#) != nil { return .days(every: 1, anchor: anchor) }
        if let m = s.take(#"\b(?:immer )?(morgens|frühmorgens|vormittags|mittags|nachmittags|abends|nachts)\b"#) { part = Part(m[1] ?? ""); return .days(every: 1, anchor: anchor) }
        return nil
    }
    private static let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()

    /// „montags bis freitags“, „jeden Montag, Mittwoch und Freitag“, „freitagabends“
    private static func weekdays(_ s: inout Scanner, _ part: inout Part) -> [Int] {
        if let m = s.take(#"\b(?:immer )?(?:von )?(\#(day))s? bis (\#(day))s?\b"#), let a = m[1].flatMap(weekday), let b = m[2].flatMap(weekday) {
            return a <= b ? Array(a...b) : (Array(a...7) + Array(1...b)).sorted()
        }
        let one = "(?:\(day))(?:\(dayPart))?s?"
        let head = #"\b(?:(?:immer |jeweils )?(?:an )?jede[nmr]? (?:woche (?:am )?)?|immer (?:am )?|jeweils (?:am )?)"#
        let tail = #"(?:(?:, | und |, und | sowie )(?:jeden |am )?\#(one))*\b"#
        // „freitags“ allein genügt, „Freitag“ braucht ein „jeden“
        let match = s.take(head + one + tail) ?? s.take(#"\b(?:\#(day))(?:\#(dayPart))?s"# + tail)
        guard let found = match?[0]?.lowercased() else { return [] }
        if let p = found.firstMatch("(?:\(day))(\(dayPart))")?[1] { part = Part(p) }
        return Set(found.allMatches("(\(day))").compactMap { $0[1].flatMap(weekday) }).sorted()
    }

    // MARK: Uhrzeit

    enum Part: Equatable {
        case none, morning, forenoon, noon, afternoon, evening, night, midnight
        init(_ text: String) {
            let t = text.lowercased()
            self = t.contains("mitternacht") ? .midnight : t.contains("vormittag") ? .forenoon : t.contains("nachmittag") ? .afternoon : t.contains("mittag") ? .noon
                : t.contains("abend") ? .evening : t.contains("nacht") ? .night : t.contains("morgen") || t.contains("früh") ? .morning : .none
        }
        var standard: Int {
            switch self { case .none: 480; case .morning: 420; case .forenoon: 600; case .noon: 720; case .afternoon: 900; case .evening: 1140; case .night: 1320; case .midnight: 0 }
        }
        /// „abends um 8“ meint 20 Uhr
        func apply(_ minute: Int) -> Int {
            let hour = minute / 60
            switch self {
            case .evening: return (4...11).contains(hour) ? minute + 720 : hour == 12 ? minute - 720 : minute
            case .afternoon: return (1...7).contains(hour) ? minute + 720 : minute
            case .noon: return (1...3).contains(hour) ? minute + 720 : minute
            case .night: return (9...11).contains(hour) ? minute + 720 : hour == 12 ? minute - 720 : minute
            default: return minute
            }
        }
    }

    private static func times(_ s: inout Scanner, _ part: Part) -> Result<[Int], Problem> {
        let after = #"(?: (morgens|früh|vormittags|mittags|nachmittags|abends|nachts|am morgen|am abend|am nachmittag|in der früh|in der nacht))?"#
        // halb acht, viertel nach sieben, dreiviertel acht
        if let m = s.take(#"\b(?:um |gegen |ab )?(halb|viertel nach|viertel vor|dreiviertel|(?:fünf|zehn|zwanzig|5|10|20) (?:nach|vor)) (\#(number)|eins)(?: uhr)?\b"# + after), let word = m[1]?.lowercased(), let hour = m[2].flatMap(value) {
            guard (1...24).contains(hour) else { return .failure(.badTime) }
            let shift: Int
            switch word {
            case "halb": shift = -30
            case "viertel nach": shift = 15
            case "viertel vor", "dreiviertel": shift = -15
            default:
                let n = word.hasPrefix("fünf") || word.hasPrefix("5") ? 5 : word.hasPrefix("zehn") || word.hasPrefix("10") ? 10 : 20
                shift = word.hasSuffix("nach") ? n : -n
            }
            let p = m[3].map { Part($0) } ?? part
            return .success([(p.apply(hour * 60 + shift) + 1440) % 1440])
        }
        let clock = #"(?:\d{1,2}(?:[:.]\d{2})?(?: uhr(?: \d{2}\b)?)?|(?:\#(number)|eins)(?: uhr)?)"#
        let tail = #"(?:(?:, | und |, und | sowie )(?:um )?\#(clock)(?![\w%€]| ?(?:€|euro|mal|prozent)))*"#
        let found = s.take(#"\b(?:um|gegen|ab) (\#(clock)\#(tail))(?![\w])"# + after) ?? s.take(#"\b(\d{1,2}(?:[:.]\d{2})? uhr(?: \d{2}\b)?\#(tail))(?![\w])"# + after)
        guard let m = found, let list = m[1] else {
            if s.take(#"\b(?:um|zu) mitternacht\b"#) != nil { return .success([0]) }
            return .success([])
        }
        let p = m[2].map { Part($0) } ?? part
        var out: [Int] = []
        for t in list.allMatches(#"(\d{1,2})(?:[:.](\d{2}))?(?: uhr(?: (\d{2})\b)?)?|\b(\#(number)|eins)\b"#) {
            guard let hour = (t[1] ?? t[4]).flatMap(value) else { continue }
            let minute = Int(t[2] ?? t[3] ?? "0") ?? 0
            guard hour <= 24, minute < 60, hour < 24 || minute == 0 else { return .failure(.badTime) }
            out.append(p.apply(hour * 60 + minute) % 1440)
        }
        return .success(out)
    }

    // MARK: Text

    /// Nimmt gefundene Stücke heraus und merkt sich den Rest.
    struct Scanner {
        private(set) var text: String
        init(_ text: String) {
            self.text = text.precomposedStringWithCanonicalMapping.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }
        func has(_ pattern: String) -> Bool { text.firstMatch(pattern) != nil }
        mutating func drop(_ pattern: String) { _ = take(pattern) }
        mutating func take(_ pattern: String) -> [String?]? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(m.range, in: text) else { return nil }
            let groups = (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
            text.replaceSubrange(range, with: "\u{1}")
            return groups
        }
        /// Der Auftrag ohne Zeitangaben und ohne die Reste drumherum
        var rest: String {
            var t = text.replacingOccurrences(of: "\u{1}", with: " ")
            for (pattern, with) in [(#"\s+"#, " "), (#"\s+([,.;:!?])"#, "$1"), (#"([,;:])[,;:]+"#, "$1"), (#"^[\s,.;:!?–-]+|[\s,.;:–-]+$"#, ""),
                                    (#"^(?i:bitte|immer|dann|und|soll(?:st|test)? du|möchte ich,? dass du|will ich,? dass du)[ ,]+"#, ""), (#"[ ,]+(?i:immer|bitte|jeweils)$"#, ""), (#"^[\s,.;:–-]+|[\s,.;:–-]+$"#, "")] {
                t = t.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
            }
            guard t.contains(where: \.isLetter) else { return "" }
            return t.prefix(1).uppercased() + t.dropFirst()
        }
    }
}

extension String {
    func firstMatch(_ pattern: String) -> [String?]? { allMatches(pattern, limit: 1).first }
    func allMatches(_ pattern: String, limit: Int = .max) -> [[String?]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return regex.matches(in: self, range: NSRange(startIndex..., in: self)).prefix(limit).map { m in
            (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: self).map { String(self[$0]) } }
        }
    }
}
