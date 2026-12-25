import Foundation
import UserNotifications

/// Erlaubnis und Fokusende. Alles, was von Slimely kommt, läuft über `Signals`.
enum Notifier {
    static func allow() async -> Bool { (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false }

    static func focusEnds(at date: Date) async {
        let c = UNMutableNotificationContent()
        c.title = "Fokus vorbei"; c.body = "Zeit für eine Pause."; c.sound = .default
        let left = max(1, date.timeIntervalSinceNow)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "focus", content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: left, repeats: false)))
    }
    /// Kurzer Wecker aus der laufenden App: Trockenzeit, Satzpause. nil nimmt ihn zurück.
    static func timer(_ id: String, at date: Date?, title: String, body: String) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard let date, date.timeIntervalSinceNow > 1 else { return }
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default; c.interruptionLevel = .timeSensitive
        try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: date.timeIntervalSinceNow, repeats: false)))
    }
    static func cancelFocus() { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["focus"]) }

    /// Der alte Morgenüberblick ist jetzt der Dauerauftrag „Morgenlage“. Eine noch gesetzte Uhrzeit zieht einmal dorthin um.
    static func planMornings(minutes: Int?, days: [(day: Date, text: String)]) async {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: (0..<8).map { "morning-\($0)" })
        if let minutes { await Autopilot.shared.adoptMorning(minutes) }
    }
}
