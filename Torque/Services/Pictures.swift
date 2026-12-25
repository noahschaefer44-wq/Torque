import Foundation
import Observation
import TorqueCore

/// Sucht zu Einträgen ein Bild. Erst der Katalog, dann zeichnet die KI eines im selben Strich. Jeder Titel wird nur einmal gefragt.
@Observable @MainActor final class Pictures {
    static let shared = Pictures()
    private struct Drawn: Codable { var name: String?; var code: String? }
    @ObservationIgnored private var known: [String: Drawn] = [:]
    @ObservationIgnored private var asking: Set<String> = []
    @ObservationIgnored private let file = LocalFiles.folder("Bilder").appending(path: "gezeichnet.json")
    @ObservationIgnored private var isLoaded = false
    private init() { load(); LocalFiles.whenUnlocked { [weak self] in self?.load() } }
    private func load() {
        guard !isLoaded else { return }
        switch LocalFiles.read([String: Drawn].self, at: file) { case .locked: return; case .missing: break; case .value(let v): known.merge(v) { a, _ in a } }
        isLoaded = true
    }

    /// Bild für einen Titel, ohne zu warten
    func code(_ title: String) -> (picture: String?, drawing: String?) {
        if let n = PictureBook.match(title) { return (n, nil) }
        let d = known[title.lowercased()]
        return (d?.name, d?.code)
    }
    func art(_ item: PlanItem?, _ title: String) -> (picture: String?, drawing: String?) {
        if let item { return (item.picture, item.drawing) }
        return code(title)
    }
    func find(for item: PlanItem) async {
        guard let d = await draw(item.title) else { return }
        Planbook.shared.setDrawing(item.id, picture: d.name, drawing: d.code)
    }
    func find(for habit: Habit) async {
        guard let d = await draw(habit.title), let name = d.name else { return }
        var p = Streaks.shared.plus(habit); p.picture = name; p.area = PlanArea.of(picture: name); Streaks.shared.set(p, for: habit.id)
    }
    private func draw(_ title: String) async -> Drawn? {
        let key = title.lowercased(), c = Conductor.shared
        if let d = known[key] { return d.name == nil && d.code == nil ? nil : d }
        // Nur mit einer KI, die Persönliches sehen darf. Kleine Modelle auf dem iPhone zeichnen Unsinn, dort bleibt der Punkt.
        guard !asking.contains(key), c.brain.shareWithCloud, c.brain.canAnswerPersonal, NetGate.shared.allowed else { return nil }
        asking.insert(key); defer { asking.remove(key) }
        let ask = PictureBook.prompt(for: title)
        guard let answer = try? await c.brain.completePersonal(system: ask.system, prompt: ask.user, maxTokens: 900) else { return nil }
        let r = PictureBook.read(answer), d = Drawn(name: r.name, code: r.code)
        known[key] = d; if isLoaded { try? LocalFiles.write(known, to: file) }
        return r.name == nil && r.code == nil ? nil : d
    }
}
