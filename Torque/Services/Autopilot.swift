import Foundation
import Observation
import TorqueCore
import UserNotifications

/// Alles, was Slimely von selbst tut: Aufträge, Wächter, Dranbleiben, Orte und Radio.
@Observable @MainActor final class Autopilot {
    static let shared = Autopilot()
    enum Tab: String, CaseIterable, Identifiable {
        case orders, watchers, nags, places
        var id: String { rawValue }
        var name: String { switch self { case .orders: "Aufträge"; case .watchers: "Wächter"; case .nags: "Dranbleiben"; case .places: "Orte" } }
    }
    /// Aus dem Eingabefeld erkannt, wartet auf Bestätigung im Bildschirm.
    enum Draft: Identifiable {
        case order(ParsedOrder), place(PlaceWish)
        var id: String { switch self { case .order(let o): "order" + o.task; case .place(let p): "place" + p.task } }
    }

    let orders = Orders()
    let watchers = Watchers()
    let nags = Nags()
    let places = Places()
    let radio = RadioShow()
    var tab = Tab.orders
    var draft: Draft?
    /// Auftrag, den eine Mitteilung öffnen wollte
    var focus: UUID?
    /// Setzt die Oberfläche: öffnet den Bildschirm „Von selbst“.
    @ObservationIgnored var show: () -> Void = {}

    /// Erkennt Daueraufträge und Orte im Eingabefeld. Angelegt wird erst nach einem Blick darauf.
    func take(_ text: String) -> Bool {
        if let wish = PlacePhrase.parse(text) { tab = .places; draft = .place(wish) }
        else if OrderParser.isCommand(text), case .success(let order) = OrderParser.parse(text) { tab = .orders; draft = .order(order) }
        else { return false }
        show()
        return true
    }

    /// Alle Mitteilungen neu planen. Aufrufen, wenn Termine, Aufgaben oder Einstellungen sich geändert haben.
    func replan() async {
        let now = Date.now
        nags.check(now: now)
        await places.settle()
        await Signals.shared.plan(["orders": orders.notices(now: now), "nags": nags.notices(now: now, bite: Conductor.shared.persona.bite)])
    }
    /// Beim Öffnen der App, nachdem Kalender und Aufgaben geladen sind.
    func opened() async {
        await replan()
        await orders.runDue()
        await watchers.runDue()
    }

    /// Übernimmt die Uhrzeit des alten Morgenüberblicks, ohne einen zweiten Auftrag anzulegen.
    func adoptMorning(_ minutes: Int) async {
        guard orders.isLoaded else { return }
        if var old = orders.list.first(where: { $0.kind == .morning }) {
            old.schedule.times = [minutes]; old.paused = false
            await orders.save(old)
        } else { await orders.save(.morning(at: minutes)) }
        Conductor.shared.morning = nil
    }

    // MARK: Antworten auf Mitteilungen

    func answer(_ action: String, info: [String: String]) async {
        guard let kind = info["kind"], let id = info["id"], action != UNNotificationDismissActionIdentifier else { return }
        let title = info["title"] ?? "", opened = action == UNNotificationDefaultActionIdentifier
        switch kind {
        case "streak":
            let c = Conductor.shared
            guard let uuid = UUID(uuidString: id), let h = c.habits.habits.first(where: { $0.id == uuid }) else { return }
            if action == Signals.done { if !Streaks.shared.isDone(h, Date()) { Streaks.shared.tap(h) } }
            else if action == Signals.later {
                await Signals.shared.withdraw("streak.\(uuid.uuidString.prefix(8)).\(HabitLogic.key(Date()))")
                await Signals.shared.plan(["later.\(id)": [Notice(id: "later.\(id)", at: Date.now.addingTimeInterval(1200), title: title, body: SlimeTalk.nag(title, count: 1, area: Streaks.shared.plus(h).area, bite: c.persona.bite), rank: .nag, category: Signals.taskCategory, info: ["kind": "streak", "id": id, "title": title])]])
                return
            } else if opened { c.start(h) }
            await c.replan()
        case "log": if opened { Conductor.shared.tab = .slimely }
        case "order":
            focus = UUID(uuidString: id); tab = .orders; show()
            await orders.runDue()
        case "watch": focus = UUID(uuidString: id); tab = .watchers; show()
        case "nag":
            if action == Signals.done {
                do { try await nags.done(id, title: title) } catch {
                    // Der Knopf darf nicht so tun, als wäre es erledigt
                    await Signals.shared.post("oops.\(id)", title: "Nicht abgehakt", body: "„\(title)“: \(error.localizedDescription)", rank: .soon)
                    return
                }
            } else if action == Signals.later { nags.snooze(id); await Signals.shared.withdraw("nag.\(id).") } else if opened { tab = .nags; show() }
            await replan()
        case "place":
            guard let uuid = UUID(uuidString: id) else { return }
            if action == Signals.done { places.finish(uuid) } else if action == Signals.later {
                let at = Date.now.addingTimeInterval(3600)
                await Signals.shared.plan(["later.\(id)": [Notice(id: "later.\(id)", at: at, title: "Slimely", body: title, rank: .nag, category: Signals.taskCategory, info: info.filter { $0.key != "mark" })]])
                places.finish(uuid)
            } else if opened { focus = uuid; tab = .places; show() }
        default: break
        }
    }
}
