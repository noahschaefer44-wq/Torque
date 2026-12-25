import Foundation

/// Schätzt am Live-Puls, ob er eingeschlafen ist. Fitbit meldet den Schlaf selbst erst am Morgen.
public struct SleepWatch: Codable, Equatable, Sendable {
    public struct Beat: Codable, Equatable, Sendable { public var at: Date, bpm: Int }
    public private(set) var beats: [Beat] = []
    public private(set) var asleepSince: Date?
    public init() {}

    /// Ein Wert je halbe Minute reicht. `rest`: Ruhepuls, `touched`: wann er das iPhone zuletzt benutzt hat.
    public mutating func add(_ bpm: Int, at now: Date, rest: Double, touched: Date?) {
        guard (30...220).contains(bpm) else { return }
        if let l = beats.last, now.timeIntervalSince(l.at) < 28 { return }
        // Lücke im Signal: von vorn, sonst zählt alte Ruhe mit
        if let l = beats.last, now.timeIntervalSince(l.at) > 360 { beats = []; asleepSince = nil }
        beats.append(Beat(at: now, bpm: bpm)); beats.removeAll { now.timeIntervalSince($0.at) > 1500 }
        if asleepSince != nil {
            // Drei Minuten deutlich höher heißt wach
            let l = beats.filter { now.timeIntervalSince($0.at) <= 180 }
            if l.count >= 5, l.allSatisfy({ Double($0.bpm) > rest * 1.25 }) { asleepSince = nil; beats = l }
        } else if quiet(now, rest: rest), touched.map({ now.timeIntervalSince($0) > 720 }) ?? true { asleepSince = now }
    }
    public mutating func wake() { asleepSince = nil; beats = [] }

    /// Zwölf Minuten nah am Ruhepuls und gleichmäßig
    private func quiet(_ now: Date, rest: Double) -> Bool {
        let l = beats.filter { now.timeIntervalSince($0.at) <= 720 }.map { Double($0.bpm) }
        guard l.count >= 18, let f = beats.first, now.timeIntervalSince(f.at) >= 660 else { return false }
        let s = l.sorted(), mid = s[s.count / 2], mean = l.reduce(0, +) / Double(l.count)
        let spread = (l.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(l.count)).squareRoot()
        return mid <= rest * 1.08 && spread <= 4.5
    }

    /// Sanftes Wecken: im Fenster vor der Weckzeit, sobald der Puls anzieht. Tiefer Schlaf ist ruhig, leichter und Traumschlaf nicht.
    public func isLight(_ now: Date) -> Bool {
        let near = beats.filter { now.timeIntervalSince($0.at) <= 240 }.map { Double($0.bpm) }, far = beats.filter { now.timeIntervalSince($0.at) > 240 }.map { Double($0.bpm) }
        guard near.count >= 6, far.count >= 12 else { return false }
        let a = near.reduce(0, +) / Double(near.count), b = far.reduce(0, +) / Double(far.count)
        let jump = zip(near.dropFirst(), near).map { abs($0 - $1) }.reduce(0, +) / Double(near.count - 1)
        return a >= b * 1.06 || jump >= 3.2
    }
}

/// Zeiten, in denen nichts kommen soll. Minuten ab Mitternacht, `to` kleiner als `from` geht über Nacht.
public struct QuietRule: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID, name: String, weekdays: [Int], from: Int, to: Int
    public init(name: String, weekdays: [Int], from: Int, to: Int) { id = UUID(); self.name = name; self.weekdays = weekdays; self.from = from; self.to = to }
    public func covers(_ date: Date, calendar cal: Calendar = .current) -> Bool {
        let c = cal.dateComponents([.hour, .minute], from: date), m = (c.hour ?? 0) * 60 + (c.minute ?? 0), day = HabitLogic.weekday(date, zone: cal.timeZone)
        if from <= to { return weekdays.contains(day) && m >= from && m < to }
        return weekdays.contains(day) && m >= from || weekdays.contains(day == 1 ? 7 : day - 1) && m < to
    }
    /// Verschiebt auf das Ende der Ruhe, statt zu schweigen.
    public func end(after date: Date, calendar cal: Calendar = .current) -> Date {
        let c = cal.dateComponents([.hour, .minute], from: date), m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        let day = from > to && m >= from ? cal.date(byAdding: .day, value: 1, to: date) ?? date : date
        return cal.date(bySettingHour: min(23, to / 60), minute: to % 60, second: 0, of: day) ?? date
    }
}
