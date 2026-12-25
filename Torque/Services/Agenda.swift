import EventKit
import Foundation
import Observation
import TorqueCore
import UIKit

enum AgendaError: LocalizedError {
    case noCalendarAccess, noReminderAccess, noCalendar, noReminderList, notFound, eventGone, readOnly(String), badTime
    var errorDescription: String? {
        switch self {
        case .noCalendarAccess: "Timely darf nicht auf den Kalender zugreifen. Erlaube den vollen Zugriff in den iOS-Einstellungen."
        case .noReminderAccess: "Timely darf nicht auf Erinnerungen zugreifen. Erlaube es in den iOS-Einstellungen."
        case .noCalendar: "Es gibt keinen Standardkalender, in den geschrieben werden kann."
        case .noReminderList: "Es gibt keine Standardliste für Erinnerungen."
        case .notFound: "Diese Erinnerung gibt es nicht mehr."
        case .eventGone: "Diesen Termin gibt es nicht mehr."
        case .readOnly(let name): "Der Kalender „\(name)“ ist schreibgeschützt. Ändere den Termin dort, wo er herkommt."
        case .badTime: "Das Ende muss nach dem Beginn liegen."
        }
    }
}

/// Kalender und Erinnerungen über EventKit. Geschrieben wird nur nach Bestätigung durch den Nutzer: `commit`, `move`, `addEvent`, `addReminder`, `toggle`.
@Observable @MainActor final class Agenda: AgendaProtocol {
    private(set) var events: [DayEvent] = []
    private(set) var reminders: [DayReminder] = []
    private(set) var access = false
    private(set) var remindersAccess = false
    /// Erst nach einem gelungenen Abruf heißt „nicht in der Liste“ auch wirklich weg.
    private(set) var remindersLoaded = false

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    /// Belegte Zeiten für den Planer. Ganztägiges wie Geburtstage blockiert nicht.
    var busy: [Busy] {
        events.filter { !$0.isAllDay }.map { Busy(title: $0.title, start: $0.start, end: $0.end) }
    }

    /// Der eigene Plan hat Kalender und Erinnerungen abgelöst.
    private var own: Bool { Planbook.shared.owns }

    init() {
        updateAccess()
        for name in [Notification.Name.EKEventStoreChanged, .NSCalendarDayChanged, UIApplication.significantTimeChangeNotification] {
            _ = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.scheduleReload() }
            }
        }
        if access || remindersAccess { scheduleReload() }
    }

    func requestAccess() async -> Bool {
        if own { await refresh(); return true }
        _ = try? await store.requestFullAccessToEvents()
        _ = try? await store.requestFullAccessToReminders()
        // Ein vor der Freigabe erzeugter Store liefert sonst leere Ergebnisse.
        store.reset()
        await refresh()
        return access
    }

    func refresh() async {
        #if targetEnvironment(simulator)
        if staged { return }
        #endif
        if own {
            access = true; remindersAccess = true; remindersLoaded = Planbook.shared.isLoaded
            events = Planbook.shared.events; reminders = Planbook.shared.reminders
            return
        }
        updateAccess()
        generation += 1
        let current = generation
        let cal = Calendar.current
        let start = cal.startOfDay(for: .now)
        let end = cal.date(byAdding: .day, value: 15, to: start) ?? start.addingTimeInterval(15 * 86_400)

        if access {
            events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
                .filter { $0.status != .canceled }
                .map(Self.map)
                .sorted { ($0.start, $0.title) < ($1.start, $1.title) }
        } else { events = [] }

        guard remindersAccess else { reminders = []; return }
        let open = await Self.fetch(store, store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil))
        let done = await Self.fetch(store, store.predicateForCompletedReminders(withCompletionDateStarting: start, ending: end, calendars: nil))
        // Eine neuere Abfrage hat Vorrang.
        guard current == generation else { return }
        guard let open, let done else { return }
        remindersLoaded = true
        var seen = Set<String>()
        reminders = (open + done).filter { seen.insert($0.id).inserted }
            .sorted { ($0.due ?? .distantFuture, $0.title) < ($1.due ?? .distantFuture, $1.title) }
    }

    func events(on day: Date) -> [DayEvent] {
        let start = Calendar.current.startOfDay(for: day)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return events.filter { $0.start < end && ($0.end > start || $0.start >= start) }
    }

    /// Vergangene Termine für den Rückblick, neueste zuletzt. Nur lesen.
    func past(days: Int) -> [DayEvent] {
        if own { return Planbook.shared.past(days: days) }
        guard access, let start = Calendar.current.date(byAdding: .day, value: -days, to: .now) else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: .now, calendars: nil)).filter { $0.status != .canceled }.map(Self.map).sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }
    /// Titel der in den letzten Tagen erledigten Erinnerungen
    func finished(days: Int) async -> [String] {
        if own { return Planbook.shared.finished(days: days) }
        guard remindersAccess, let start = Calendar.current.date(byAdding: .day, value: -days, to: .now) else { return [] }
        return (await Self.fetch(store, store.predicateForCompletedReminders(withCompletionDateStarting: start, ending: .now, calendars: nil)) ?? []).map(\.title)
    }

    func commit(_ plan: [PlacedItem]) async throws -> Int {
        let chosen = plan.filter(\.include)
        guard !chosen.isEmpty else { return 0 }
        if own {
            Planbook.shared.add(chosen.map { p in
                PlanItem(title: p.title, kind: p.kind == .event ? .event : .task, start: p.start, minutes: max(0, Int(p.end.timeIntervalSince(p.start) / 60)), place: p.location ?? "")
            })
            await refresh()
            return chosen.count
        }
        updateAccess()
        // Alles vorab prüfen, damit nie nur ein Teil gespeichert wird.
        var calendar: EKCalendar?, list: EKCalendar?
        if chosen.contains(where: { $0.kind == .event }) {
            guard access else { throw AgendaError.noCalendarAccess }
            calendar = store.defaultCalendarForNewEvents
            guard calendar != nil else { throw AgendaError.noCalendar }
        }
        if chosen.contains(where: { $0.kind == .reminder }) {
            guard remindersAccess else { throw AgendaError.noReminderAccess }
            list = store.defaultCalendarForNewReminders()
            guard list != nil else { throw AgendaError.noReminderList }
        }
        do {
            for item in chosen {
                switch item.kind {
                case .event:
                    let event = EKEvent(eventStore: store)
                    event.calendar = calendar
                    event.title = item.title
                    event.startDate = item.start
                    event.endDate = item.end
                    event.location = item.location
                    try store.save(event, span: .thisEvent, commit: false)
                case .reminder:
                    let reminder = EKReminder(eventStore: store)
                    reminder.calendar = list
                    reminder.title = item.title
                    if let place = item.location { reminder.notes = "Ort: " + place }
                    var due = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.start)
                    due.calendar = .current
                    due.timeZone = .current
                    reminder.dueDateComponents = due
                    reminder.addAlarm(EKAlarm(absoluteDate: item.start))
                    try store.save(reminder, commit: false)
                }
            }
            try store.commit()
        } catch {
            store.reset()
            throw error
        }
        await refresh()
        return chosen.count
    }

    func toggle(_ reminder: DayReminder) async throws {
        if own { try Planbook.shared.toggle(reminder.id); await refresh(); return }
        updateAccess()
        guard remindersAccess else { throw AgendaError.noReminderAccess }
        guard let item = store.calendarItem(withIdentifier: reminder.id) as? EKReminder else { throw AgendaError.notFound }
        item.isCompleted = !reminder.done
        do { try store.save(item, commit: true) } catch { store.reset(); throw error }
        await refresh()
    }

    /// Verschiebt genau diesen Termin, die Dauer bleibt. Bei Serien ändert sich nur das eine Vorkommen.
    func move(_ event: DayEvent, to start: Date) async throws {
        if own { try Planbook.shared.move(event.id, to: start); await refresh(); return }
        updateAccess()
        guard access else { throw AgendaError.noCalendarAccess }
        // Über den Zeitraum suchen: Die Kennung allein liefert bei Serien immer das erste Vorkommen.
        let range = store.predicateForEvents(withStart: event.start.addingTimeInterval(-1), end: max(event.end, event.start).addingTimeInterval(1), calendars: nil)
        guard let item = store.events(matching: range).first(where: { Self.map($0).id == event.id }) else { throw AgendaError.eventGone }
        guard item.calendar?.allowsContentModifications == true else { throw AgendaError.readOnly(item.calendar?.title ?? "") }
        let length = event.end.timeIntervalSince(event.start)
        item.startDate = start
        item.endDate = start.addingTimeInterval(length)
        do { try store.save(item, span: .thisEvent, commit: true) } catch { store.reset(); throw error }
        await refresh()
    }

    /// Gibt die id zurück, unter der der Termin in `events` steht.
    func addEvent(title: String, start: Date, end: Date) async throws -> String {
        if own {
            guard end > start else { throw AgendaError.badTime }
            let i = Planbook.shared.save(PlanItem(title: title, kind: .event, start: start, minutes: Int(end.timeIntervalSince(start) / 60)))
            await refresh()
            return "plan.\(i.id.uuidString).\(HabitLogic.key(start))"
        }
        updateAccess()
        guard access else { throw AgendaError.noCalendarAccess }
        guard end > start else { throw AgendaError.badTime }
        guard let calendar = store.defaultCalendarForNewEvents else { throw AgendaError.noCalendar }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = title
        event.startDate = start
        event.endDate = end
        do { try store.save(event, span: .thisEvent, commit: true) } catch { store.reset(); throw error }
        let id = Self.map(event).id
        await refresh()
        return id
    }

    /// Gibt die id zurück, unter der die Erinnerung in `reminders` steht.
    func addReminder(title: String, due: Date?, hasTime: Bool) async throws -> String {
        if own {
            let at = due ?? .now, i = Planbook.shared.save(PlanItem(title: title, kind: .task, start: at, minutes: 0, hasTime: due != nil && hasTime))
            await refresh()
            return "plan.\(i.id.uuidString).\(HabitLogic.key(at))"
        }
        updateAccess()
        guard remindersAccess else { throw AgendaError.noReminderAccess }
        guard let list = store.defaultCalendarForNewReminders() else { throw AgendaError.noReminderList }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = title
        if let due {
            var parts = Calendar.current.dateComponents(hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: due)
            parts.calendar = .current
            if hasTime {
                parts.timeZone = .current
                reminder.addAlarm(EKAlarm(absoluteDate: due))
            }
            reminder.dueDateComponents = parts
        }
        do { try store.save(reminder, commit: true) } catch { store.reset(); throw error }
        let id = reminder.calendarItemIdentifier
        await refresh()
        return id
    }

    #if targetEnvironment(simulator)
    func preview(_ list: [DayEvent]) { events = list; access = true; staged = true }
    private(set) var staged = false
    #endif

    // MARK: Intern

    private func updateAccess() {
        if own { access = true; remindersAccess = true; return }
        access = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        remindersAccess = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    /// Fasst die vielen Meldungen während eines Abgleichs zusammen.
    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    private static func map(_ e: EKEvent) -> DayEvent {
        let start: Date = e.startDate, end: Date = e.endDate
        // Serientermine teilen sich eine Kennung, erst mit dem Beginn wird sie eindeutig.
        return DayEvent(id: "\(e.eventIdentifier ?? e.calendarItemIdentifier)@\(start.timeIntervalSinceReferenceDate)",
                        title: e.title ?? "Ohne Titel", start: start, end: end, isAllDay: e.isAllDay,
                        location: e.location ?? "", calendar: e.calendar?.title ?? "", colorHex: hex(e.calendar?.cgColor))
    }

    private static func hex(_ color: CGColor?) -> UInt32 {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = color?.converted(to: space, intent: .defaultIntent, options: nil)?.components, c.count >= 3 else { return 0x8E8E93 }
        let v = c.prefix(3).map { UInt32((min(max($0, 0), 1) * 255).rounded()) }
        return v[0] << 16 | v[1] << 8 | v[2]
    }

    /// EKReminder bleibt im Callback, nach außen gehen nur eigene Werte.
    private nonisolated static func fetch(_ store: EKEventStore, _ predicate: NSPredicate) async -> [DayReminder]? {
        await withCheckedContinuation { (continuation: CheckedContinuation<[DayReminder]?, Never>) in
            _ = store.fetchReminders(matching: predicate) { @Sendable found in
                continuation.resume(returning: found?.map { r in
                    let parts = r.dueDateComponents
                    let due = parts.flatMap { ($0.calendar ?? Calendar.current).date(from: $0) }
                    return DayReminder(id: r.calendarItemIdentifier, title: r.title ?? "Ohne Titel", due: due,
                                       hasTime: parts?.hour != nil, done: r.isCompleted)
                })
            }
        }
    }
}
