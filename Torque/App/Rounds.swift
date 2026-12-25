import BackgroundTasks
import Foundation

/// Wenn iOS Zeit gibt, sieht Slimely im Hintergrund nach dem Rechten: Post, Termine, Aufgaben, Wächter, Aufträge.
/// Wie oft das passiert, entscheidet iOS, meist einige Male am Tag.
enum Rounds {
    static let id = "app.torque.rounds"
    static func plan() {
        let r = BGAppRefreshTaskRequest(identifier: id)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }
    @MainActor static func run() async {
        plan()
        let c = Conductor.shared, a = Autopilot.shared
        guard c.welcomed else { return }
        if c.agenda.access { await c.agenda.refresh() }
        await c.links.refresh()
        if c.mail.signedIn { try? await c.mail.refresh() }
        await tell(c)
        // Zuerst die Mitteilungen sichern, der Rest darf abgebrochen werden
        await c.replan()
        await c.relay.collect(notify: true)
        Feed.push()
        await a.replan()
        await a.watchers.runDue(most: 3)
        if !Task.isCancelled { await a.orders.runDue() }
    }
    /// Meldet jede wartende Person nur einmal.
    @MainActor static func tell(_ c: Conductor) async {
        guard c.nudges.eventSoon || c.nudges.postponed || c.nudges.evening else { return }
        var told = UserDefaults.standard.stringArray(forKey: "rounds.told") ?? []
        for w in c.mail.waiting where !told.contains(w.id) {
            // Passt sie heute nicht mehr in die Tagesgrenze, kommt sie morgen
            guard await Signals.shared.post("reply.\(w.id)", title: "\(w.thread.fromName) wartet auf dich", body: Watt.nudge(kind: "reply", subject: w.thread.fromName, bite: c.persona.bite), rank: .chatter, info: ["kind": "reply"]) else { break }
            told.append(w.id)
        }
        UserDefaults.standard.set(Array(told.suffix(300)), forKey: "rounds.told")
    }
}
