import Foundation
import Observation

/// Gemini hat ein kleines Modell mit viel und ein großes mit wenig kostenlosem Kontingent. Kleines geht an das kleine, Briefing und Logbuch an das große.
enum CloudTier {
    @TaskLocal static var heavy = false
    static var split: Bool {
        get { UserDefaults.standard.object(forKey: "cloud.split") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "cloud.split") }
    }
    /// Reihenfolge der Modelle. Ist das Kontingent des ersten leer, kommt das nächste.
    static func line(_ kind: CloudKind, all: [String], usual: String, heavy: Bool) -> [String] {
        guard kind == .gemini, split else { return [usual] }
        let stable = all.filter { id in !["preview", "exp", "tts", "image", "live", "audio", "thinking"].contains { id.lowercased().contains($0) } }
        let lite = best(stable.filter { $0.contains("flash-lite") }), big = best(stable.filter { $0.contains("flash") && !$0.contains("lite") })
        return (heavy ? [big, lite] : [lite, big]).compactMap { $0 } + (lite == nil && big == nil ? [usual] : [])
    }
    private static func best(_ ids: [String]) -> String? {
        if let l = ids.first(where: { $0.hasSuffix("latest") }) { return l }
        func number(_ s: String) -> Double { s.range(of: #"\d+(\.\d+)?"#, options: .regularExpression).flatMap { Double(s[$0]) } ?? 0 }
        return ids.max { number($0) != number($1) ? number($0) < number($1) : $0.count > $1.count }
    }
}

/// Zählt mit, was heute schon gefragt wurde. Google setzt um Mitternacht in Kalifornien zurück, hier also am Morgen.
@Observable @MainActor final class CloudMeter {
    static let shared = CloudMeter()
    private struct Saved: Codable { var day = ""; var count: [String: Int] = [:]; var empty: [String] = [] }
    private var saved: Saved
    private init() { saved = Store.load("cloud.meter", Saved()) }
    private static var today: String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .gmt
        let c = cal.dateComponents([.year, .month, .day], from: Date())
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
    func count(_ model: String, limit: Bool = false) {
        if saved.day != Self.today { saved = Saved(day: Self.today) }
        if limit { if !saved.empty.contains(model) { saved.empty.append(model) } } else { saved.count[model, default: 0] += 1 }
        Store.save("cloud.meter", saved)
    }
    var rows: [(model: String, count: Int, empty: Bool)] {
        guard saved.day == Self.today else { return [] }
        return Set(saved.count.keys).union(saved.empty).sorted().map { ($0, saved.count[$0] ?? 0, saved.empty.contains($0)) }
    }
}
