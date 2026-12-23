import Foundation
import Observation
import TorqueCore
import UserNotifications

/// Watt meldet sich: lokale Mitteilungen, höchstens 20 geplant. Fragt nie selbst nach der Erlaubnis, das macht `Notifier.allow()`.
@Observable @MainActor final class Nudges: NudgesProtocol {
    var eventSoon: Bool { didSet { UserDefaults.standard.set(eventSoon, forKey: "nudge.soon") } }
    var postponed: Bool { didSet { UserDefaults.standard.set(postponed, forKey: "nudge.postponed") } }
    var evening: Bool { didSet { UserDefaults.standard.set(evening, forKey: "nudge.evening") } }
    /// Abends warnen, wenn eine Serie zu reißen droht.
    var streaks: Bool { didSet { UserDefaults.standard.set(streaks, forKey: "nudge.streak") } }
    /// Minuten nach Mitternacht für die Abendfrage. Die Serienwarnung kommt eine Stunde früher.
    var eveningMinutes: Int { didSet { UserDefaults.standard.set(eveningMinutes, forKey: "nudge.minutes") } }

    /// (Art, Betreff, Biss) zu Text. Art ist "soon", "postponed", "evening" oder "streak". Leerer Text nimmt den einfachen Satz.
    @ObservationIgnored var text: (String, String, Int) -> String = { _, _, _ in "" }

    @ObservationIgnored private let logFile = LocalFiles.folder("Nudges").appending(path: "verschoben.json")
    @ObservationIgnored private var queue: Task<Void, Never>?

    init() {
        let d = UserDefaults.standard
        eventSoon = d.bool(forKey: "nudge.soon")
        postponed = d.bool(forKey: "nudge.postponed")
        evening = d.bool(forKey: "nudge.evening")
        streaks = d.bool(forKey: "nudge.streak")
        eveningMinutes = d.object(forKey: "nudge.minutes") as? Int ?? 1230
    }

    private static func plain(_ kind: NudgeKind, _ subject: String) -> String {
        switch kind {
        case .soon: "In 10 Minuten: \(subject)"
        case .postponed: "Dreimal verschoben: \(subject). Heute erledigen oder streichen?"
        case .streak: "Heute noch offen: \(subject)"
        case .evening: "Wie war dein Tag?"
        }
    }

    func replan(events: [DayEvent], reminders: [DayReminder], todos: [TodoTask], bite: Int) async {
        let now = Date.now, waiting = shifted(reminders: reminders, todos: todos, now: now)
        let plan = NudgePlanner.plan(events: eventSoon ? events.filter { !$0.isAllDay }.map { ($0.id, $0.title, $0.start) } : [],
                                     postponed: postponed ? waiting : [], eveningMinutes: evening ? eveningMinutes : nil, now: now)
        await schedule(plan, replacing: [.soon, .postponed, .evening], bite: bite)
    }

    /// Warnt heute und morgen Abend vor Serien, die sonst reißen.
    func watch(habits: [Habit], bite: Int) async {
        let list = habits.map { (title: $0.title, done: $0.done, plans: [HabitPlan(from: HabitLogic.key($0.created), weekdays: $0.weekdays)]) }
        await schedule(streaks ? NudgePlanner.streaks(list, minutes: max(0, eveningMinutes - 60), now: .now) : [], replacing: [.streak], bite: bite)
    }

    /// Führt Buch über verschobene Aufgaben, auch wenn die Mitteilung aus ist.
    private func shifted(reminders: [DayReminder], todos: [TodoTask], now: Date) -> [(id: String, title: String, at: Date)] {
        var log = PostponeLog()
        switch LocalFiles.read(PostponeLog.self, at: logFile) { case .value(let v): log = v; case .locked: return []; case .missing: break }
        let finished = Set(reminders.filter(\.done).map(\.title))
        var out: [(id: String, title: String, at: Date)] = []
        for r in reminders {
            guard !r.done, let due = r.due else { log.forget(id: r.id); continue }
            // Eine heute abgehakte Wiederholung springt weiter, das ist kein Verschieben.
            if finished.contains(r.title) { log.forget(id: r.id) }
            if let at = log.note(id: r.id, due: due, now: now) { out.append((r.id, r.title, at)) }
        }
        for t in todos where !t.recurring {
            if let due = t.due, let at = log.note(id: "todoist." + t.id, due: due, now: now) { out.append((t.id, t.title, at)) }
        }
        log.tidy(now: now)
        try? LocalFiles.write(log, to: logFile)
        return out
    }

    /// Nacheinander, damit sich zwei Neuplanungen nicht mischen.
    private func schedule(_ plan: [PlannedNudge], replacing kinds: [NudgeKind], bite: Int) async {
        let before = queue
        let task = Task { [weak self] in
            await before?.value
            await self?.apply(plan, replacing: kinds, bite: bite)
        }
        queue = task
        await task.value
    }

    private func apply(_ plan: [PlannedNudge], replacing kinds: [NudgeKind], bite: Int) async {
        let center = UNUserNotificationCenter.current()
        let own = await center.pendingNotificationRequests().map(\.identifier).filter { id in kinds.contains { id.hasPrefix("nudge.\($0.rawValue).") } }
        center.removePendingNotificationRequests(withIdentifiers: own)
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        for item in plan where item.at > .now {
            let body = text(item.kind.rawValue, item.subject, bite).trimmingCharacters(in: .whitespacesAndNewlines)
            let content = UNMutableNotificationContent()
            content.title = "Watt"
            content.body = body.isEmpty ? Self.plain(item.kind, item.subject) : body
            content.sound = .default
            // Termine sind feste Zeitpunkte, Abende richten sich nach der Ortszeit.
            let trigger: UNNotificationTrigger = item.kind == .soon
                ? UNTimeIntervalNotificationTrigger(timeInterval: max(1, item.at.timeIntervalSinceNow), repeats: false)
                : UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.at), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "nudge.\(item.kind.rawValue).\(item.key)", content: content, trigger: trigger))
        }
    }
}
