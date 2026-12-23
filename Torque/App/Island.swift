import ActivityKit
import Foundation

/// Hält die Anzeige des nächsten Termins aktuell. Fehlt die Erweiterung in der Installation, passiert einfach nichts.
@MainActor enum Island {
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "island") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "island") }
    }
    static func update(events: [DayEvent]) async {
        let now = Date()
        // iOS zeigt eine Aktivität höchstens acht Stunden, deshalb nur Termine der nächsten sechs
        let next = enabled ? events.first { !$0.isAllDay && $0.end > now && $0.start.timeIntervalSince(now) < 6 * 3600 } : nil
        guard let e = next else {
            for a in Activity<NextEvent>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let content = ActivityContent(state: NextEvent.ContentState(title: e.title, place: e.location, start: e.start, end: e.end), staleDate: e.end)
        if let a = Activity<NextEvent>.activities.first { if a.content.state != content.state { await a.update(content) }; return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        _ = try? Activity.request(attributes: NextEvent(), content: content)
    }
}
