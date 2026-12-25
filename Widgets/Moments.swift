import EventKit
import TorqueCore
import SwiftUI
import WidgetKit

/// Offene Aufgabe. `reminder` ist die Kennung aus den Erinnerungen, Todoist hat hier keine und lässt sich nur ansehen.
struct Todo: Identifiable, Equatable {
    var id: String; var title: String; var due: Date?; var hasTime: Bool; var reminder: String?
    var plan: OutsideSnapshot.Item?
    var done: Bool { plan?.done ?? false }
    func late(_ now: Date) -> Bool { !done && (due.map { $0 < (hasTime ? now : Calendar.current.startOfDay(for: now)) } ?? false) }
}

/// Stand der Dinge zu einem Zeitpunkt.
struct Moment: TimelineEntry {
    var date: Date
    var events: [DayEvent] = []          // heute und morgen, ohne Ganztägiges
    var todos: [Todo] = []
    var snapshot: OutsideSnapshot?       // nil: App nie geöffnet oder von der Signatur getrennt
    var calendar = true                  // Termine sind bekannt

    private var cal: Calendar { .current }
    var accent: Color {
        if snapshot?.calm ?? true { return Tone.pair(0x2B5FD0, 0x8AAEFF) }
        guard let a = snapshot?.accent, a.count == 3 else { return Tone.amber }
        return Color(red: a[0], green: a[1], blue: a[2])
    }
    var today: [DayEvent] { events.filter { cal.isDate($0.start, inSameDayAs: date) || $0.start < date && $0.end > cal.startOfDay(for: date) } }
    /// Läuft gerade oder kommt heute noch.
    var next: DayEvent? { today.first { $0.end > date } }
    var after: DayEvent? { next.flatMap { n in events.first { $0.start >= n.end && $0.id != n.id } } }
    var tomorrow: DayEvent? {
        guard let d = cal.date(byAdding: .day, value: 1, to: date) else { return nil }
        return events.first { cal.isDate($0.start, inSameDayAs: d) }
    }
    var streaks: [OutsideSnapshot.Streak] { snapshot?.streaks ?? [] }
    /// Heute geplante zuerst, offene davor.
    var planned: [OutsideSnapshot.Streak] { streaks.filter { $0.planned(date) }.sorted { !$0.isDone(date) && $1.isDone(date) } }
    /// Fällig bis heute, danach ohne Datum.
    var due: [Todo] {
        let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: date)) ?? date
        return todos.filter { !$0.done && ($0.due ?? .distantPast) < end }.sorted { ($0.due ?? .distantFuture, $0.title) < ($1.due ?? .distantFuture, $1.title) }
    }
    var line: WattLine {
        var f = WattFacts(now: date)
        f.next = next.map { ($0.title, $0.start, $0.end) }
        f.left = today.filter { $0.start > date }.count
        f.tomorrow = tomorrow.map { ($0.title, $0.start) }
        f.tasks = due.count; f.overdue = due.filter { $0.late(date) }.count; f.topTask = due.first?.title
        f.streak = planned.first { !$0.isDone(date) }.map { ($0.title, $0.count(date)) }
        f.allHabitsDone = !planned.isEmpty && planned.allSatisfy { $0.isDone(date) }
        f.bite = snapshot?.bite ?? 4; f.knowsCalendar = calendar
        return WattLines.line(f)
    }

    /// Für die Galerie, solange es nichts Echtes gibt.
    static var sample: Moment {
        let now = Calendar.current.date(bySettingHour: 13, minute: 10, second: 0, of: .now) ?? .now
        func e(_ t: String, _ h: Double, _ l: Double, _ p: String = "") -> DayEvent {
            let s = Calendar.current.startOfDay(for: now).addingTimeInterval(h * 3600)
            return DayEvent(id: t, title: t, start: s, end: s.addingTimeInterval(l * 3600), isAllDay: false, location: p, calendar: "", colorHex: 0)
        }
        func s(_ t: String, _ icon: String, _ days: [Int]) -> OutsideSnapshot.Streak {
            OutsideSnapshot.Streak(id: UUID(), title: t, symbol: icon, plans: [HabitPlan(from: "2020-01-01", weekdays: Set(1...7))], done: days.map { HabitLogic.key(now.addingTimeInterval(Double(-$0) * 86_400)) }.sorted())
        }
        var m = Moment(date: now)
        m.events = [e("Berufsschule", 7.75, 4), e("Klettern", 15.5, 2, "Halle"), e("Abendessen", 19, 1.5)]
        m.todos = [Todo(id: "a", title: "Berichtsheft", due: now, hasTime: false, reminder: nil), Todo(id: "b", title: "Reifen wechseln", due: nil, hasTime: false, reminder: nil)]
        m.snapshot = OutsideSnapshot(streaks: [s("Klettern", "figure.climbing", [1, 2, 3, 5]), s("Lesen", "book", [0, 1, 2, 3, 4, 5]), s("Wasser", "drop", [1, 3, 4])])
        return m
    }
}

/// Eine Quelle für alle Widgets. Sie braucht die App nicht, nur einmal deren Kalendererlaubnis.
struct Moments: TimelineProvider {
    /// Slimely zeichnet je Stand ein Bild, dort zählt der Speicher.
    var limit = 20
    func placeholder(in context: Context) -> Moment { .sample }
    func getSnapshot(in context: Context, completion: @escaping (Moment) -> Void) {
        Task {
            let real = await Self.load(.now)
            completion(context.isPreview && real.events.isEmpty && real.todos.isEmpty && real.streaks.isEmpty ? .sample : real)
        }
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Moment>) -> Void) {
        Task {
            let now = Date.now, base = await Self.load(now)
            // Eigene Bilder für alles, was sich ohne neue Daten ändert
            let day = Calendar.current.startOfDay(for: now)
            var marks: [Date] = base.events.flatMap { [$0.start.addingTimeInterval(-90 * 60), $0.start.addingTimeInterval(-30 * 60), $0.start, $0.end] }
            for hour in [5, 17, 22, 24] { marks.append(day.addingTimeInterval(Double(hour) * 3600)) }
            for half in 1...6 { marks.append(now.addingTimeInterval(Double(half) * 1800)) }
            let dates = [now] + Set(marks.filter { $0 > now && $0 < now.addingTimeInterval(12 * 3600) }).sorted().prefix(limit)
            completion(Timeline(entries: dates.map { var m = base; m.date = $0; return m }, policy: .after(now.addingTimeInterval(3600))))
        }
    }

    static func load(_ now: Date) async -> Moment {
        var m = Moment(date: now)
        m.snapshot = Bridge.read(OutsideSnapshot.self, BridgeName.snapshot)
        let store = EKEventStore(), cal = Calendar.current, day = cal.startOfDay(for: now), end = cal.date(byAdding: .day, value: 2, to: day) ?? now
        let blind = Bridge.read(Bool.self, BridgeName.blind) ?? false
        // Der eigene Plan steht ganz im Stand, dann zählt nichts anderes
        if let plan = m.snapshot?.plan {
            m.events = (m.snapshot?.events ?? []).filter { !$0.isAllDay && $0.end > day && $0.start < end }.map { DayEvent(id: $0.id, title: $0.title, start: $0.start, end: $0.end, isAllDay: false, location: $0.location, calendar: "", colorHex: 0) }
            m.todos = plan.map { Todo(id: $0.id, title: $0.title, due: $0.due, hasTime: $0.hasTime, reminder: nil, plan: $0) }
            return m
        }
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            m.events = store.events(matching: store.predicateForEvents(withStart: day, end: end, calendars: nil))
                .filter { !$0.isAllDay && $0.status != .canceled }
                .map { DayEvent(id: "\($0.eventIdentifier ?? "")\($0.startDate.timeIntervalSince1970)", title: $0.title ?? "Ohne Titel", start: $0.startDate, end: $0.endDate, isAllDay: false, location: $0.location ?? "", calendar: "", colorHex: 0) }
            if blind { Bridge.remove(BridgeName.blind) }
        } else {
            // Erst jetzt schreibt die App die Termine mit, vorher bleiben sie im Kalender
            if !blind { Bridge.write(true, BridgeName.blind) }
            if let shared = m.snapshot?.events {
                m.events = shared.filter { !$0.isAllDay && $0.end > day && $0.start < end }.map { DayEvent(id: $0.id, title: $0.title, start: $0.start, end: $0.end, isAllDay: false, location: $0.location, calendar: "", colorHex: 0) }
            } else { m.calendar = false }
        }
        m.events.sort { ($0.start, $0.title) < ($1.start, $1.title) }
        if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess { m.todos = await reminders(store) }
        m.todos += (m.snapshot?.tasks ?? []).enumerated().map { Todo(id: "t\($0.offset)", title: $0.element.title, due: $0.element.due, hasTime: $0.element.hasTime, reminder: nil) }
        return m
    }
    private static func reminders(_ store: EKEventStore) async -> [Todo] {
        await withCheckedContinuation { (k: CheckedContinuation<[Todo], Never>) in
            _ = store.fetchReminders(matching: store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)) { @Sendable found in
                k.resume(returning: (found ?? []).map { r in
                    let p = r.dueDateComponents
                    return Todo(id: r.calendarItemIdentifier, title: r.title ?? "Ohne Titel", due: p.flatMap { ($0.calendar ?? .current).date(from: $0) }, hasTime: p?.hour != nil, reminder: r.calendarItemIdentifier)
                })
            }
        }
    }
}
