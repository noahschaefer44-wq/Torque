import Foundation

public enum SleepStage: Int, Codable, Sendable, CaseIterable {
    case awake = 0, rem, light, deep
    public var name: String { ["Wach", "REM", "Leicht", "Tief"][rawValue] }
}
public struct SleepPart: Codable, Hashable, Sendable {
    public var start: Date, end: Date, stage: SleepStage
    /// Quelle ohne Schlafphasen: nur „schläft“
    public var vague: Bool
    public init(start: Date, end: Date, stage: SleepStage, vague: Bool = false) { self.start = start; self.end = end; self.stage = stage; self.vague = vague }
}
public struct Night: Codable, Hashable, Sendable {
    public var parts: [SleepPart]
    public init(parts: [SleepPart]) { self.parts = parts.sorted { $0.start < $1.start } }
    public var start: Date { parts.first?.start ?? .distantPast }
    public var end: Date { parts.map(\.end).max() ?? .distantPast }
    public var staged: Bool { parts.contains { !$0.vague && $0.stage != .awake } }
    public func hours(_ stage: SleepStage) -> Double { parts.filter { $0.stage == stage }.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } / 3600 }
    public var asleep: Double { SleepLogic.hours(parts.filter { $0.stage != .awake }.map { ($0.start, $0.end) }) ?? 0 }

    /// Macht aus Messungen verschiedener Geräte eine Nacht. Es gewinnt die Quelle mit Schlafphasen, sonst die mit dem längsten Schlaf.
    /// Mehrere Schlafblöcke einer Quelle gehören zusammen, wenn höchstens zwei Stunden dazwischen liegen. Ein Mittagsschlaf zählt nicht mit.
    public static func best(_ sources: [String: [SleepPart]]) -> Night? {
        sources.sorted { $0.key < $1.key }.compactMap { _, all -> Night? in
            var blocks: [[SleepPart]] = [], until = Date.distantPast
            for p in all.filter({ $0.end > $0.start }).sorted(by: { $0.start < $1.start }) {
                if blocks.isEmpty || p.start.timeIntervalSince(until) > 7200 { blocks.append([p]) } else { blocks[blocks.count - 1].append(p) }
                until = max(until, p.end)
            }
            return blocks.map(Night.init(parts:)).max { $0.asleep < $1.asleep }
        }.filter { $0.asleep > 0 }.max { ($0.staged ? 1 : 0, $0.asleep) < ($1.staged ? 1 : 0, $1.asleep) }
    }
}

/// Ein Tag in Körperwerten. `day` ist der Morgen nach der Nacht, yyyy-MM-dd.
public struct BodyDay: Codable, Hashable, Identifiable, Sendable {
    public var day: String, night: Night?
    public var resting: Double?, hrv: Double?, breath: Double?, oxygen: Double?, warmth: Double?     // warmth: Abweichung in Grad
    public var steps: Int?, energy: Int?, meters: Double?
    public var id: String { day }
    public init(day: String) { self.day = day }
    /// Füllt nur, was hier fehlt.
    public func filled(from other: BodyDay) -> BodyDay {
        var d = self
        if d.night == nil || (other.night?.staged == true && d.night?.staged == false) { d.night = other.night }
        d.resting = resting ?? other.resting; d.hrv = hrv ?? other.hrv; d.breath = breath ?? other.breath; d.oxygen = oxygen ?? other.oxygen; d.warmth = warmth ?? other.warmth
        d.steps = steps ?? other.steps; d.energy = energy ?? other.energy; d.meters = meters ?? other.meters
        return d
    }
}

/// Vergleicht die letzte Nacht mit deinem eigenen Normalwert. Keine Diagnose, nur ein Hinweis für die Planung.
public struct Recovery: Equatable, Sendable {
    public enum Level: Int, Sendable { case low, fair, good }
    public enum Reason: Equatable, Sendable { case shortSleep(Double), restingUp(Int), hrvDown(Int) }
    public var level: Level, reasons: [Reason]

    public static func judge(_ days: [BodyDay], today: String, target: Double) -> Recovery? {
        guard let now = days.first(where: { $0.day == today }) else { return nil }
        let before = days.filter { $0.day < today }.sorted { $0.day > $1.day }.prefix(21)
        var reasons: [Reason] = [], known = false
        if let n = now.night { known = true; if n.asleep < target - 1.5 { reasons.append(.shortSleep(n.asleep)) } }
        // Unter fünf Vergleichstagen gibt es noch kein „normal“
        if let r = now.resting, let usual = median(before.compactMap(\.resting)) { known = true; if r - usual >= 5 { reasons.append(.restingUp(Int((r - usual).rounded()))) } }
        if let h = now.hrv, let usual = median(before.compactMap(\.hrv)), usual > 0 { known = true; if h / usual <= 0.8 { reasons.append(.hrvDown(Int(((1 - h / usual) * 100).rounded()))) } }
        guard known else { return nil }
        let bad = reasons.count + (now.night.map { $0.asleep < target - 3 } == true ? 1 : 0)
        return Recovery(level: bad == 0 ? .good : bad == 1 ? .fair : .low, reasons: reasons)
    }
    public static func median(_ list: [Double], atLeast: Int = 5) -> Double? {
        guard list.count >= atLeast, !list.isEmpty else { return nil }
        let s = list.sorted(), m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }
}

/// Vorschläge für einen müden Tag. Geändert wird erst, wenn der Nutzer zustimmt.
public enum DayEase {
    public struct Slot: Equatable, Sendable {
        public var id: String, title: String, start: Date, end: Date
        public init(id: String, title: String, start: Date, end: Date) { self.id = id; self.title = title; self.start = start; self.end = end }
    }
    public enum Idea: Equatable, Sendable, Identifiable {
        case shift(id: String, title: String, to: Date), pause(Date, minutes: Int)
        public var id: String { switch self { case .shift(let id, _, _): "shift" + id; case .pause: "pause" } }
    }
    private static let sport = ["training", "gym", "fitness", "laufen", "joggen", "klettern", "bouldern", "krafttraining", "schwimmen", "radfahren", "fußball", "workout", "sport", "crossfit", "hiit", "tennis", "badminton"]
    public static func isSport(_ title: String) -> Bool {
        let words = title.lowercased().components(separatedBy: CharacterSet.letters.inverted)
        return words.contains { w in sport.contains(w) || (w.hasSuffix("training") && w != "gedächtnistraining") }
    }

    public static func ideas(_ level: Recovery.Level, events: [Slot], now: Date, calendar cal: Calendar) -> [Idea] {
        guard level != .good else { return [] }
        let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
        let today = events.filter { $0.end > now && $0.start < end }.sorted { $0.start < $1.start }
        var out: [Idea] = []
        if level == .low, let s = today.first(where: { $0.start > now && isSport($0.title) }) {
            // Gleiche Uhrzeit an einem der nächsten drei Tage, an dem nichts liegt
            for d in 1...3 {
                guard let to = cal.date(byAdding: .day, value: d, to: s.start) else { continue }
                let until = to.addingTimeInterval(s.end.timeIntervalSince(s.start))
                if !events.contains(where: { $0.start < until && $0.end > to }) { out.append(.shift(id: s.id, title: s.title, to: to)); break }
            }
        }
        // Pause hinter dem längsten Block am Stück, ab zwei Stunden
        var blocks: [(start: Date, end: Date)] = []
        for e in today {
            if let l = blocks.last, e.start.timeIntervalSince(l.end) < 900 { blocks[blocks.count - 1].end = max(l.end, e.end) } else { blocks.append((e.start, e.end)) }
        }
        if let b = blocks.filter({ $0.end.timeIntervalSince($0.start) >= 7200 && cal.component(.hour, from: $0.end) < 20 && $0.end < end }).max(by: { $0.end.timeIntervalSince($0.start) < $1.end.timeIntervalSince($1.start) }),
           !today.contains(where: { $0.start < b.end.addingTimeInterval(1200) && $0.end > b.end }) { out.append(.pause(b.end, minutes: 20)) }
        return out
    }
}

/// Wann es ins Bett geht: vom ersten Termin morgen zurückgerechnet, sonst nach der üblichen Aufwachzeit.
public enum BedPlan {
    public static func bedtime(tonight now: Date, firstEvent: Date?, wakes: [Date], target: Double, lead: TimeInterval = 4500, calendar cal: Calendar) -> Date? {
        // Nach Mitternacht gehört die Nacht noch zum Vortag
        let day = cal.component(.hour, from: now) < 4 ? cal.date(byAdding: .day, value: -1, to: now)! : now
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: day))!
        func minute(_ d: Date) -> Double { Double(cal.component(.hour, from: d) * 60 + cal.component(.minute, from: d)) }
        let usual = Recovery.median(wakes.map(minute), atLeast: 3).flatMap { cal.date(bySettingHour: Int($0) / 60, minute: Int($0) % 60, second: 0, of: tomorrow) }
        let needed = firstEvent.map { $0.addingTimeInterval(-lead) }
        guard let wake = [usual, needed].compactMap({ $0 }).min() else { return nil }
        let bed = wake.addingTimeInterval(-target * 3600 - 900)
        let early = cal.date(bySettingHour: 20, minute: 30, second: 0, of: day)!, late = cal.date(byAdding: .minute, value: 60, to: tomorrow)!
        return min(late, max(early, bed))
    }
}
