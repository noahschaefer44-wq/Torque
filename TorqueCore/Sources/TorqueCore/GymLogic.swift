import Foundation

public struct GymSet: Codable, Hashable, Sendable { public var kilo: Double, reps: Int, done: Bool; public init(kilo: Double, reps: Int, done: Bool = false) { self.kilo = kilo; self.reps = reps; self.done = done } }
public struct GymEntry: Codable, Hashable, Identifiable, Sendable { public var id: UUID, name: String, sets: [GymSet]; public init(name: String, sets: [GymSet]) { id = UUID(); self.name = name; self.sets = sets } }
public struct GymDay: Codable, Hashable, Identifiable, Sendable { public var id: UUID, plan: String, start: Date, end: Date?, entries: [GymEntry]
    public init(plan: String, start: Date, entries: [GymEntry]) { id = UUID(); self.plan = plan; self.start = start; self.entries = entries } }
/// Vorlage für einen Trainingstag
public struct GymPlan: Codable, Hashable, Identifiable, Sendable { public var id: UUID, name: String, weekdays: [Int], exercises: [String]
    public init(name: String, weekdays: [Int], exercises: [String]) { id = UUID(); self.name = name; self.weekdays = weekdays; self.exercises = exercises } }

public enum GymLogic {
    /// Erledigte Sätze vom letzten Mal
    public static func last(_ exercise: String, in days: [GymDay], before: Date) -> [GymSet] {
        for d in days.sorted(by: { $0.start > $1.start }) where d.start < before {
            if let e = d.entries.first(where: { $0.name == exercise }) { let s = e.sets.filter(\.done); if !s.isEmpty { return s } }
        }
        return []
    }
    /// Vergleichbare Stärke eines Satzes (Epley). Damit zählt auch „gleiches Gewicht, mehr Wiederholungen“.
    public static func strength(_ s: GymSet) -> Double { s.kilo > 0 ? s.kilo * (1 + Double(min(s.reps, 15)) / 30) : Double(s.reps) }
    public static func isRecord(_ s: GymSet, exercise: String, in days: [GymDay], before: Date) -> Bool {
        let old = days.filter { $0.start < before }.flatMap(\.entries).filter { $0.name == exercise }.flatMap(\.sets).filter(\.done)
        guard let best = old.map(strength).max(), s.reps > 0 else { return false }
        return strength(s) > best + 0.01
    }
    /// Vorschlag: Hat letztes Mal jeder Satz mindestens zehn Wiederholungen, geht es eine Stufe hoch.
    public static func suggest(_ last: [GymSet]) -> [GymSet] {
        guard !last.isEmpty else { return [GymSet(kilo: 0, reps: 10), GymSet(kilo: 0, reps: 10), GymSet(kilo: 0, reps: 10)] }
        let up = last.allSatisfy { $0.reps >= 10 }
        return last.map { s in GymSet(kilo: up && s.kilo > 0 ? s.kilo + (s.kilo >= 20 ? 2.5 : 1) : s.kilo, reps: up && s.kilo > 0 ? 8 : s.reps) }
    }
    public static func records(_ days: [GymDay]) -> Int {
        var best: [String: Double] = [:], n = 0
        for d in days.sorted(by: { $0.start < $1.start }) { for e in d.entries {
            guard let top = e.sets.filter(\.done).map(strength).max() else { continue }
            if let old = best[e.name] { if top > old + 0.01 { n += 1; best[e.name] = top } } else { best[e.name] = top }
        } }
        return n
    }
    public static func text(_ kilo: Double) -> String { kilo == kilo.rounded() ? String(Int(kilo)) : String(format: "%.1f", kilo).replacingOccurrences(of: ".", with: ",") }
}
