import BackgroundTasks
import UserNotifications

/// Wenn iOS Zeit gibt, sieht Watt im Hintergrund nach dem Rechten: Post, Termine, Aufgaben.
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
        let c = Conductor.shared
        guard c.welcomed else { return }
        if c.agenda.access { await c.agenda.refresh() }
        await c.links.refresh()
        if c.mail.signedIn { try? await c.mail.refresh() }
        await tell(c)
        await c.replan()
    }
    /// Meldet jede wartende Person nur einmal.
    @MainActor static func tell(_ c: Conductor) async {
        guard c.nudges.eventSoon || c.nudges.postponed || c.nudges.evening else { return }
        var told = Set(UserDefaults.standard.stringArray(forKey: "rounds.told") ?? [])
        for w in c.mail.waiting where !told.contains(w.id) {
            told.insert(w.id)
            let n = UNMutableNotificationContent()
            n.title = "\(w.thread.fromName) wartet auf dich"
            n.body = Watt.nudge(kind: "reply", subject: w.thread.fromName, bite: c.persona.bite)
            n.sound = .default
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "nudge.reply.\(w.id)", content: n, trigger: nil))
        }
        UserDefaults.standard.set(Array(told.suffix(300)), forKey: "rounds.told")
    }
}
