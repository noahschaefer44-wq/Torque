import Foundation

/// Legt Einträge in freie Lücken. Genannte Uhrzeiten bleiben unangetastet.
public enum Planner {
    static let buffer: TimeInterval = 15 * 60
    static let grid: TimeInterval = 5 * 60
    static let horizonDays = 14

    private struct Block {
        var title: String; var start: Date; var end: Date
        func overlaps(_ s: Date, _ e: Date, gap: TimeInterval = 0) -> Bool {
            start < e.addingTimeInterval(gap) && end.addingTimeInterval(gap) > s
        }
    }

    public static func place(_ drafts: [DraftItem], busy: [Busy], now: Date, calendar: Calendar,
                             dayStart: Int = 7, dayEnd: Int = 22) -> [PlacedItem] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.timeZone
        let opens = min(max(dayStart, 0), 23)
        let closes = min(max(dayEnd, opens + 1), 24)
        let today = cal.startOfDay(for: now)
        let foreign = busy.filter { $0.end > $0.start }
            .map { Block(title: $0.title, start: $0.start, end: $0.end) }
            .sorted { $0.start < $1.start }

        // 1. Feste Uhrzeiten
        var result: [PlacedItem] = []
        var flexible: [(index: Int, draft: DraftItem, day: Date?)] = []
        for (index, draft) in drafts.enumerated() {
            let day = draft.date.flatMap { parseDay($0, cal) }
            guard let (hour, minute) = draft.time.flatMap(parseTime) else {
                flexible.append((index, draft, day)); continue
            }
            var start = at(hour, minute, on: day ?? today, cal)
            if day == nil, start < now {
                start = at(hour, minute, on: addDays(1, to: today, cal), cal)
            }
            result.append(PlacedItem(title: draft.title, kind: draft.kind, start: start,
                                     end: start.addingTimeInterval(duration(draft)), fixed: true,
                                     location: draft.location))
        }
        let fixedBlocks = result.map { Block(title: $0.title, start: $0.start, end: $0.end) }
        for i in result.indices {
            let hit = foreign.first { $0.overlaps(result[i].start, result[i].end) }
                ?? fixedBlocks.enumerated().first { $0.offset != i && $0.element.overlaps(result[i].start, result[i].end) }?.element
            result[i].conflict = hit?.title
        }

        // 2. Flexible Einträge, die engsten Vorgaben zuerst
        var own = fixedBlocks
        func rank(_ d: DraftItem, _ day: Date?) -> Int { (day == nil ? 2 : 0) + (d.part == .any ? 1 : 0) }
        flexible.sort { (rank($0.draft, $0.day), $0.index) < (rank($1.draft, $1.day), $1.index) }
        let earliest = ceilToGrid(now)

        for (_, draft, namedDay) in flexible {
            let length = duration(draft)
            let blocks = foreign + own
            var spot: (start: Date, conflict: String?)?

            let days = namedDay.map { [$0] } ?? (0..<horizonDays).map { addDays($0, to: today, cal) }
            for day in days where spot == nil {
                let dayClose = at(closes, 0, on: day, cal)
                var windows = [window(draft.part, opens, closes, day, cal)]
                // "heute früh", aber der Morgen ist schon vorbei: Rest des Tages nehmen.
                if namedDay != nil, windows[0].end <= earliest { windows.append(window(.any, opens, closes, day, cal)) }
                for w in windows where spot == nil {
                    let from = max(w.start, earliest)
                    let free = firstFree(from: from, length: length, lastEnd: w.end, blocks: blocks, gap: buffer)
                        // Lange Einträge dürfen über den Tagesteil hinausreichen, müssen aber darin beginnen.
                        ?? (length > w.end.timeIntervalSince(w.start)
                            ? firstFree(from: from, length: length, lastEnd: max(dayClose, w.end), lastStart: w.end, blocks: blocks, gap: buffer)
                            : nil)
                    if let free { spot = (free, nil) }
                }
            }

            let final = spot ?? squeeze(length: length, day: namedDay ?? today, part: draft.part, opens: opens, closes: closes,
                                        earliest: earliest, today: today, foreign: foreign, own: own, cal: cal)
            let end = final.start.addingTimeInterval(length)
            own.append(Block(title: draft.title, start: final.start, end: end))
            result.append(PlacedItem(title: draft.title, kind: draft.kind, start: final.start, end: end, fixed: false,
                                     conflict: final.conflict, location: draft.location))
        }
        return result.enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map(\.element)
    }

    /// Kein sauberer Platz am gewünschten Tag: am wenigsten störende Stelle suchen und markieren.
    private static func squeeze(length: TimeInterval, day: Date, part: DraftItem.PartOfDay, opens: Int, closes: Int,
                                earliest: Date, today: Date, foreign: [Block], own: [Block], cal: Calendar) -> (start: Date, conflict: String?) {
        var w = window(part, opens, closes, day, cal)
        if w.end <= earliest { w = window(.any, opens, closes, day, cal) }
        let from = max(w.start, earliest)
        let all = (foreign + own).sorted { $0.start < $1.start }
        // Erst ohne Puffer, dann nur ohne Überschneidung mit den eigenen neuen Einträgen.
        let start = firstFree(from: from, length: length, lastEnd: w.end, blocks: all, gap: 0)
            ?? firstFree(from: from, length: length, lastEnd: w.end, blocks: own, gap: 0)
            ?? firstFree(from: from, length: length, lastEnd: .distantFuture, blocks: own, gap: 0)
            ?? from
        let end = start.addingTimeInterval(length)
        let hit = all.first { $0.overlaps(start, end) } ?? all.first { $0.overlaps(start, end, gap: buffer) }
        return (start, hit?.title ?? (day < today ? "Vergangenes Datum" : "Tagesende"))
    }

    private static func firstFree(from: Date, length: TimeInterval, lastEnd: Date, lastStart: Date = .distantFuture,
                                  blocks: [Block], gap: TimeInterval) -> Date? {
        var start = ceilToGrid(from)
        while true {
            let end = start.addingTimeInterval(length)
            guard end <= lastEnd, start < lastStart else { return nil }
            let hits = blocks.filter { $0.overlaps(start, end, gap: gap) }
            guard let next = hits.map(\.end).max() else { return start }
            start = ceilToGrid(next.addingTimeInterval(gap))
        }
    }

    private static func window(_ part: DraftItem.PartOfDay, _ opens: Int, _ closes: Int, _ day: Date, _ cal: Calendar) -> (start: Date, end: Date) {
        let raw: (Int, Int)
        switch part {
        case .morning: raw = (7, 12)
        case .noon: raw = (11, 14)
        case .afternoon: raw = (13, 18)
        case .evening: raw = (18, 22)
        case .any: raw = (opens, closes)
        }
        var a = max(raw.0, opens), b = min(raw.1, closes)
        if a >= b { (a, b) = raw }
        return (at(a, 0, on: day, cal), at(b, 0, on: day, cal))
    }

    private static func duration(_ d: DraftItem) -> TimeInterval {
        let fallback = d.kind == .event ? 60 : 15
        let minutes = d.minutes.flatMap { $0 > 0 ? min($0, 24 * 60) : nil } ?? fallback
        return TimeInterval(minutes * 60)
    }

    private static func ceilToGrid(_ d: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: (d.timeIntervalSinceReferenceDate / grid).rounded(.up) * grid)
    }

    private static func addDays(_ n: Int, to day: Date, _ cal: Calendar) -> Date {
        cal.date(byAdding: .day, value: n, to: day) ?? day.addingTimeInterval(TimeInterval(n) * 86_400)
    }

    /// Wanduhrzeit an einem Tag. In der Lücke der Zeitumstellung gilt der nächste gültige Moment.
    private static func at(_ hour: Int, _ minute: Int, on day: Date, _ cal: Calendar) -> Date {
        if hour == 24 { return addDays(1, to: day, cal) }
        if hour == 0 && minute == 0 { return cal.startOfDay(for: day) }
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: day, matchingPolicy: .nextTime)
            ?? cal.startOfDay(for: day).addingTimeInterval(TimeInterval(hour * 3600 + minute * 60))
    }

    static func parseDay(_ s: String, _ cal: Calendar) -> Date? {
        guard let iso = PlanPrompt.isoDay(s) else { return nil }
        let p = iso.split(separator: "-").compactMap { Int($0) }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2])).map { cal.startOfDay(for: $0) }
    }

    static func parseTime(_ s: String) -> (Int, Int)? {
        let p = s.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard p.count >= 2, let h = p[0], let m = p[1], (0...59).contains(m), (0...23).contains(h) || (h == 24 && m == 0) else { return nil }
        return (h, m)
    }
}
