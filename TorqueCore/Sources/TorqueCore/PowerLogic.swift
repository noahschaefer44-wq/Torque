import Foundation

/// Umschalter im Pult.
public enum Gear: String, CaseIterable, Codable, Sendable {
    case fast, cool, thorough
    public var title: String { switch self { case .fast: "Schnell"; case .cool: "Kühl"; case .thorough: "Gründlich" } }
}

public enum PowerRules {
    /// Unter 40 % ohne Ladekabel. Ein unbekannter Akkustand zählt nicht als leer.
    public static func saves(battery: Double?, onPower: Bool) -> Bool {
        guard let battery, battery >= 0, !onPower else { return false }
        return battery < 0.4
    }

    /// Pause nach einem Rechenschritt, gemessen an seiner Dauer. 1 heißt: halbes Tempo.
    public static func rest(gear: Gear, slowed: Bool) -> Double {
        slowed ? 1.2 : gear == .cool ? 0.6 : 0
    }

    /// Sekunden zwischen zwei Abschnitten eines langen Textes. nil: warten, bis das iPhone abkühlt.
    public static func gap(thermal: Int, gear: Gear, slowed: Bool) -> Double? {
        switch thermal {
        case ...0: gear == .cool || slowed ? 3 : 0
        case 1: gear == .fast && !slowed ? 2 : 6
        default: nil
        }
    }
}

public enum HeatChoice: String, CaseIterable, Sendable { case goOn, slower, smaller, stop }

/// Entscheidet, wann Slimely wegen Hitze fragt. Stufen wie bei iOS: 0 normal, 1 warm, 2 heiß, 3 kritisch.
public struct HeatLogic: Equatable, Sendable {
    public enum Step: Equatable, Sendable { case nothing, ask([HeatChoice]), halt, close }

    public private(set) var level = 0
    public private(set) var isOpen = false
    public private(set) var slowed = false
    public private(set) var downshifted = false
    private var answered = false
    public var isAnswered: Bool { answered }

    public init() {}

    /// Beim Wechsel der Stufe und beim Start jeder Antwort aufrufen.
    public mutating func check(level new: Int, running: Bool, canSlow: Bool, hasSmaller: Bool) -> Step {
        level = new
        if new >= 3 { isOpen = false; return .halt }
        if new <= 1 { answered = false; downshifted = false }
        if new == 0 { slowed = false }
        guard new == 2, running, !answered else {
            guard isOpen else { return .nothing }
            isOpen = false
            return .close
        }
        guard !isOpen else { return .nothing }
        isOpen = true
        return .ask([.goOn] + (canSlow && !slowed ? [.slower] : []) + (hasSmaller && !downshifted ? [.smaller] : []) + [.stop])
    }

    /// Fragt danach erst wieder, wenn das iPhone zwischendurch abgekühlt ist.
    public mutating func answer(_ choice: HeatChoice) {
        isOpen = false
        answered = true
        switch choice {
        case .slower: slowed = true
        case .smaller: downshifted = true
        case .goOn: break
        case .stop: answered = false
        }
    }
}
