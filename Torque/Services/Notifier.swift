import Foundation
import UserNotifications

/// Lokale Mitteilungen: Morgenüberblick und Fokusende. Es läuft kein Server mit.
enum Notifier {
    static func allow() async -> Bool { (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false }

    static func focusEnds(at date: Date) async {
        let c = UNMutableNotificationContent()
        c.title = "Fokus vorbei"; c.body = "Zeit für eine Pause."; c.sound = .default
        let left = max(1, date.timeIntervalSinceNow)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "focus", content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: left, repeats: false)))
    }
    static func cancelFocus() { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["focus"]) }

    /// Plant die nächsten sieben Morgen mit den Terminen, die beim letzten Öffnen bekannt waren.
    static func planMornings(minutes: Int?, days: [(day: Date, text: String)]) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: (0..<8).map { "morning-\($0)" })
        guard let minutes else { return }
        for (i, d) in days.prefix(8).enumerated() {
            guard let at = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: d.day), at > Date() else { continue }
            let c = UNMutableNotificationContent()
            c.title = "Dein Tag"; c.body = d.text; c.sound = .default
            let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
            try? await center.add(UNNotificationRequest(identifier: "morning-\(i)", content: c, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
        }
    }
}
