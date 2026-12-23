import Foundation

/// Messwerte einer einzelnen Antwort.
public struct RunStats: Equatable, Sendable {
    public var read: Int, readSeconds: Double
    public var written: Int, writeSeconds: Double
    /// true, wenn die Token nur aus der Zeichenzahl geschätzt sind
    public var guessed: Bool
    public init(read: Int, readSeconds: Double, written: Int, writeSeconds: Double, guessed: Bool) {
        self.read = read; self.readSeconds = readSeconds; self.written = written; self.writeSeconds = writeSeconds; self.guessed = guessed
    }
}

/// Tempo eines Modells auf diesem iPhone.
public struct Speed: Codable, Equatable, Sendable {
    public var read = 0.0, write = 0.0          // Token je Sekunde
    public var reads = 0, writes = 0            // wie viele Antworten im Mittelwert stecken
    public var answer = 0.0                     // übliche Länge einer Antwort in Token
    public var load = 0.0                       // Sekunden bis das Modell im Speicher liegt
    public var guessed = false
    public var measured: Date?                  // letzter Messlauf
    public init() {}

    public var isReliable: Bool { read > 0 && write > 0 && (measured != nil || (reads >= 2 && writes >= 2)) }

    /// Sekunden für eine typische Chatfrage mit eigenen Daten.
    public var typical: Double? { read > 0 && write > 0 ? 1500 / read + 150 / write : nil }
}

public struct SpeedBook: Codable, Equatable, Sendable {
    public private(set) var speeds: [String: Speed] = [:]
    public init() {}

    public subscript(_ id: String) -> Speed? { speeds[id] }
    public mutating func forget(_ id: String) { speeds[id] = nil }

    /// Deutscher Text braucht grob ein Token je 3,2 Zeichen.
    public static func tokens(characters: Int) -> Int { Int((Double(characters) / 3.2).rounded(.up)) }

    /// Ist nur die Gesamtzahl bekannt, teilen sich Lesen und Schreiben sie nach Zeichen.
    public static func split(total: Int, readCharacters: Int, writtenCharacters: Int) -> (read: Int, written: Int) {
        let all = readCharacters + writtenCharacters
        guard total > 0, all > 0 else { return (0, 0) }
        let written = Int((Double(total) * Double(writtenCharacters) / Double(all)).rounded())
        return (total - written, written)
    }

    /// Kurze Läufe messen vor allem Anlaufzeit und bleiben draußen.
    public mutating func add(_ stats: RunStats, for id: String) {
        var s = speeds[id] ?? Speed()
        if stats.read >= 120, stats.readSeconds > 0.02 {
            s.read = Self.blend(s.read, Double(stats.read) / stats.readSeconds, count: s.reads); s.reads += 1
        }
        if stats.written >= 12, stats.writeSeconds > 0.1 {
            s.write = Self.blend(s.write, Double(stats.written) / stats.writeSeconds, count: s.writes); s.writes += 1
        }
        if stats.written > 0 { s.answer = Self.blend(s.answer, Double(stats.written), count: s.answer == 0 ? 0 : max(1, s.writes)) }
        s.guessed = stats.guessed
        speeds[id] = s
    }

    /// Der Messlauf ersetzt den Mittelwert, die übliche Antwortlänge bleibt.
    public mutating func measured(_ stats: RunStats, for id: String, at date: Date) {
        guard stats.read > 0, stats.readSeconds > 0, stats.written > 0, stats.writeSeconds > 0 else { return }
        var s = speeds[id] ?? Speed()
        s.read = Double(stats.read) / stats.readSeconds; s.write = Double(stats.written) / stats.writeSeconds
        s.reads = 3; s.writes = 3; s.guessed = stats.guessed; s.measured = date
        speeds[id] = s
    }

    public mutating func loaded(_ id: String, seconds: Double) {
        var s = speeds[id] ?? Speed()
        s.load = s.load == 0 ? seconds : s.load * 0.7 + seconds * 0.3
        speeds[id] = s
    }

    /// Anfangs ein echter Mittelwert, später zählt Neues zu einem Fünftel.
    private static func blend(_ old: Double, _ new: Double, count: Int) -> Double {
        guard count > 0, old > 0 else { return new }
        let share = max(0.2, 1 / Double(count + 1))
        return old * (1 - share) + new * share
    }

    /// Sekunden bis zur fertigen Antwort. nil, solange das Tempo nicht verlässlich ist.
    public func estimate(_ id: String, reading: Int, limit: Int, loading: Bool) -> Double? {
        guard let s = speeds[id], s.isReliable, !loading || s.load > 0 else { return nil }
        let answer = min(Double(limit), s.answer > 0 ? s.answer : 150)
        return (loading ? s.load : 0) + Double(reading) / s.read + answer / s.write
    }
}

public enum Remaining {
    /// „noch etwa 12 s“. nil, wenn die Zeit um ist oder die Angabe nichts bringt.
    public static func text(_ seconds: Double) -> String? {
        switch seconds {
        case ..<1: nil
        case ..<20: "noch etwa \(Int(seconds.rounded(.up))) s"
        case ..<100: "noch etwa \(Int((seconds / 5).rounded(.up)) * 5) s"
        case ..<5400: "noch etwa \(Int((seconds / 60).rounded(.up))) Minuten"
        default: "noch etwa \(Int((seconds / 3600).rounded(.up))) Stunden"
        }
    }
}

public enum ModelAdvice {
    public struct Candidate: Equatable, Sendable {
        public var id: String, quality: Double, speed: Speed
        public init(id: String, quality: Double, speed: Speed) { self.id = id; self.quality = quality; self.speed = speed }
    }
    /// Das klügste Modell, das eine typische Frage in höchstens zehn Sekunden schafft. Schafft es keins, das schnellste.
    public static func best(_ list: [Candidate]) -> String? {
        let timed = list.compactMap { c in c.speed.typical.map { (c, $0) } }
        let quick = timed.filter { $0.1 <= 10 }
        if let hit = quick.max(by: { $0.0.quality != $1.0.quality ? $0.0.quality < $1.0.quality : $0.1 > $1.1 }) { return hit.0.id }
        return timed.min { $0.1 < $1.1 }?.0.id
    }
}
