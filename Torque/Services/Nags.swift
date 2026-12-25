import Foundation
import Observation
import TorqueCore

/// Hartnäckige Erinnerungen: Slimely bleibt an einer Aufgabe dran, bis sie erledigt ist.
@Observable @MainActor final class Nags {
    private(set) var list: [Nag] = []
    private(set) var isLoaded = false
    @ObservationIgnored private let file = LocalFiles.folder("Nags").appending(path: "dranbleiben.json")
    private static let todoist = "todoist."

    init() {
        load()
        LocalFiles.whenUnlocked { [weak self] in self?.load() }
    }
    private func load() {
        guard !isLoaded else { return }
        switch LocalFiles.read([Nag].self, at: file) { case .locked: return; case .missing: break; case .value(let v): list = v }
        isLoaded = true
    }
    private func keep() { if isLoaded { try? LocalFiles.write(list, to: file) } }

    /// Eine Aufgabe, wie sie in der Auswahl steht
    struct Choice: Identifiable, Hashable { var id: String; var title: String; var due: Date? }
    /// Offene Aufgaben aus Erinnerungen und Todoist
    var choices: [Choice] {
        let c = Conductor.shared
        return c.agenda.reminders.filter { !$0.done }.map { Choice(id: $0.id, title: $0.title, due: $0.due.map { d in start(d) }) }
            + c.links.todos.map { Choice(id: Self.todoist + $0.id, title: $0.title, due: $0.due.map { d in start(d) }) }
    }
    /// Ohne Uhrzeit liegt die Fälligkeit auf Mitternacht. Dann geht es um 9 Uhr los.
    private func start(_ due: Date) -> Date {
        let cal = Calendar.current
        return cal.startOfDay(for: due) == due ? cal.date(bySettingHour: 9, minute: 0, second: 0, of: due) ?? due : due
    }

    func level(of id: String) -> NagLevel? { list.first { $0.id == id }?.level }

    /// nil schaltet das Dranbleiben für diese Aufgabe aus.
    func set(_ level: NagLevel?, for choice: Choice) async {
        guard isLoaded else { return }
        let old = list.first { $0.id == choice.id }
        list.removeAll { $0.id == choice.id }
        if let level { list.append(Nag(id: choice.id, title: choice.title, level: level, from: old?.from ?? max(choice.due ?? .now, .now))) }
        keep()
        if level == nil { await Signals.shared.withdraw("nag.\(choice.id).") }
        await Autopilot.shared.replan()
    }

    /// Gleicht mit den geladenen Listen ab. Erledigtes fällt raus.
    func check(now: Date) {
        guard isLoaded, !list.isEmpty else { return }
        let c = Conductor.shared, before = list
        list = list.compactMap { old in
            var nag = old
            if nag.id.hasPrefix(Self.todoist) {
                guard c.links.todoistOn else { return nil }
                let id = nag.id.dropFirst(Self.todoist.count)
                if let t = c.links.todos.first(where: { $0.id == id }) { nag.title = t.title; nag.missing = nil; return nag }
                // Ohne Netz ist die Liste leer, das heißt nicht erledigt
                guard c.links.todoistProblem == nil, NetGate.shared.allowed else { return nag }
                return NagLogic.isGone(&nag, listed: false, now: now) ? nil : nag
            }
            guard c.agenda.remindersLoaded else { return nag }
            if let r = c.agenda.reminders.first(where: { $0.id == nag.id }) {
                if r.done { return nil }
                nag.title = r.title; nag.missing = nil
                // Eine Wiederholung ist auf den nächsten Termin gesprungen: von vorn, freundlich
                if let due = r.due.map(start), due > now, due > nag.from { nag.from = due; nag.snoozed = nil }
                return nag
            }
            return NagLogic.isGone(&nag, listed: false, now: now) ? nil : nag
        }
        if list != before { keep() }
    }

    func notices(now: Date, bite: Int) -> [Notice] {
        list.flatMap { nag in
            NagLogic.plan(nag, now: now).map { p in
                Notice(id: "nag.\(nag.id).\(Int(p.at.timeIntervalSince1970))", at: p.at, title: "Slimely", body: NagLogic.text(nag.title, count: p.count, bite: Watt.serious(nag.title) ? 0 : bite),
                       rank: .nag, turn: p.turn, category: Signals.taskCategory, info: ["kind": "nag", "id": nag.id, "title": nag.title])
            }
        }
    }

    /// „Erledigt“ aus der Mitteilung hakt die Aufgabe wirklich ab.
    func done(_ id: String, title: String) async throws {
        let c = Conductor.shared
        if id.hasPrefix(Self.todoist) {
            try await c.links.complete(TodoTask(id: String(id.dropFirst(Self.todoist.count)), title: title, due: nil, hasTime: false, recurring: false, priority: 1))
        } else {
            try await c.agenda.toggle(DayReminder(id: id, title: title, due: nil, hasTime: false, done: false))
        }
        // Wiederkehrende Erinnerungen bleiben offen und starten beim nächsten Termin neu
        if !c.agenda.reminders.contains(where: { $0.id == id && !$0.done }) { list.removeAll { $0.id == id }; keep() }
        await Signals.shared.withdraw("nag.\(id).")
    }
    func snooze(_ id: String) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].snoozed = NagLogic.snooze(list[i].level, now: .now)
        keep()
    }
}
