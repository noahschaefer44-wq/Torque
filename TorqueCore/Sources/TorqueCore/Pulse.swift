import Foundation

/// Ein Messwert nach dem Bluetooth-Standard „Heart Rate Measurement“ (0x2A37).
public struct PulsePacket: Equatable, Sendable {
    public var bpm: Int
    /// nil: Das Band meldet nicht, ob es Hautkontakt hat.
    public var worn: Bool?
    public init?(_ data: Data) {
        let b = [UInt8](data)
        guard let flags = b.first else { return nil }
        if flags & 1 == 0 { guard b.count >= 2 else { return nil }; bpm = Int(b[1]) } else { guard b.count >= 3 else { return nil }; bpm = Int(b[1]) | Int(b[2]) << 8 }
        worn = flags & 4 == 0 ? nil : flags & 2 != 0
        guard bpm < 260 else { return nil }
        // 0 heißt: Es ist an, misst aber nichts
        if bpm < 25 { bpm = 0 }
    }
}

public enum PulseZone: Int, CaseIterable, Codable, Sendable, Comparable {
    case rest = 0, easy, steady, brisk, hard, peak
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    /// Untergrenze als Anteil am Höchstpuls
    public var floor: Double { [0, 0.5, 0.6, 0.7, 0.8, 0.9][rawValue] }
    public var name: String { ["Ruhe", "Sehr locker", "Locker", "Zügig", "Hart", "Maximum"][rawValue] }
    public static func of(_ bpm: Int, max top: Int) -> PulseZone {
        let share = Double(bpm) / Double(Swift.max(1, top))
        return allCases.last { share >= $0.floor } ?? .rest
    }
    public func range(max top: Int) -> ClosedRange<Int> {
        let low = Int((floor * Double(top)).rounded(.up))
        let high = self == .peak ? Swift.max(low, top) : Int((PulseZone(rawValue: rawValue + 1)!.floor * Double(top)).rounded(.up)) - 1
        return low...Swift.max(low, high)
    }
    /// Schätzung nach Tanaka: 208 minus 0,7 mal Alter
    public static func estimatedMax(age: Int) -> Int { Int((208 - 0.7 * Double(min(100, Swift.max(10, age)))).rounded()) }
}

public struct Training: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID(), sport: String, start: Date, end: Date
    /// Sekunden je Zone, Ruhe zuerst
    public var seconds: [Int]
    public var average: Int, top: Int, target: PulseZone?
    /// Puls im Verlauf, auf höchstens 120 Punkte verdichtet
    public var curve: [Int]
    public init(sport: String, start: Date, end: Date, seconds: [Int], average: Int, top: Int, target: PulseZone?, curve: [Int]) {
        self.sport = sport; self.start = start; self.end = end; self.seconds = seconds; self.average = average; self.top = top; self.target = target; self.curve = curve
    }
    public var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }
    /// Anteil der gemessenen Zeit in der Zielzone oder darüber
    public var hit: Double? {
        guard let target else { return nil }
        let all = seconds.reduce(0, +)
        return all == 0 ? nil : Double(seconds[target.rawValue...].reduce(0, +)) / Double(all)
    }
}

/// Was Slimely im Training sagen will. Den Satz dazu sucht die App aus.
public enum CoachCue: Equatable, Sendable {
    case zone(PulseZone), push(PulseZone), ease(PulseZone), tooHigh, lost
}

/// Schreibt ein Training mit und entscheidet, wann sich Slimely meldet.
public struct Coach: Sendable {
    public let start: Date, top: Int, target: PulseZone?
    public private(set) var zone = PulseZone.rest
    private var candidate = PulseZone.rest, announced = PulseZone.rest, since: Date
    private var lastSpoken = Date.distantPast, lastWarning = Date.distantPast, offSince: Date?, lastSample: Date?, saidLost = false
    private var weighted = 0.0, measured = 0.0
    public private(set) var peak = 0
    public private(set) var seconds = [Double](repeating: 0, count: 6)
    private var samples: [(at: Date, bpm: Int)] = []

    public init(start: Date, max top: Int, target: PulseZone?) { self.start = start; self.top = top; self.target = target; since = start }

    public mutating func add(_ bpm: Int, at now: Date) -> CoachCue? {
        guard bpm > 0 else { return silence(at: now) }
        saidLost = false
        let current = PulseZone.of(bpm, max: top)
        if let last = lastSample {
            // Lücken zählen nicht als Training
            let gap = now.timeIntervalSince(last)
            if gap > 0, gap <= 10 { seconds[current.rawValue] += gap; weighted += Double(bpm) * gap; measured += gap }
        }
        lastSample = now; peak = Swift.max(peak, bpm); samples.append((now, bpm))

        if current != candidate { candidate = current; since = now }
        // Erst nach zehn Sekunden gilt eine Zone, sonst ruft Slimely bei jedem Zucken
        if candidate != zone, now.timeIntervalSince(since) >= 10 { zone = candidate }

        if bpm > top, now.timeIntervalSince(lastWarning) >= 60 { lastWarning = now; lastSpoken = now; return .tooHigh }
        guard now.timeIntervalSince(start) >= 20, now.timeIntervalSince(lastSpoken) >= 25 else { return nil }
        if zone != announced { announced = zone; lastSpoken = now; offSince = nil; return .zone(zone) }
        guard let target, now.timeIntervalSince(start) >= 180 else { return nil }
        guard zone != target else { offSince = nil; return nil }
        if offSince == nil { offSince = now }
        // Wer länger danebenliegt, hört es alle anderthalb Minuten
        guard now.timeIntervalSince(offSince!) >= 45, now.timeIntervalSince(lastSpoken) >= 90 else { return nil }
        lastSpoken = now
        return zone < target ? .push(target) : .ease(target)
    }
    /// Kein Signal mehr. Meldet sich je Aussetzer einmal.
    public mutating func silence(at now: Date) -> CoachCue? {
        guard !saidLost, let last = lastSample, now.timeIntervalSince(last) >= 20 else { return nil }
        saidLost = true
        return .lost
    }
    public var average: Int { measured > 0 ? Int((weighted / measured).rounded()) : 0 }

    public func finish(sport: String, at end: Date) -> Training {
        let count = 120
        var curve: [Int] = []
        if samples.count <= count { curve = samples.map(\.bpm) } else {
            for i in 0..<count {
                let part = samples[(i * samples.count / count)..<((i + 1) * samples.count / count)]
                curve.append(part.reduce(0) { $0 + $1.bpm } / Swift.max(1, part.count))
            }
        }
        return Training(sport: sport, start: start, end: end, seconds: seconds.map { Int($0.rounded()) }, average: average, top: peak, target: target, curve: curve)
    }
}
