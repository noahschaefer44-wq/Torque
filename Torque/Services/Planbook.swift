import EventKit
import Foundation
import Observation
import TorqueCore

/// Der eigene Plan. Sobald er gilt, stehen Termine und Aufgaben nur noch hier. `Agenda` liest und schreibt dann über ihn, damit der Rest der App nichts merkt.
@Observable @MainActor final class Planbook {
    static let shared = Planbook()
    private(set) var items: [PlanItem] = []
    private(set) var isLoaded = false
    private(set) var owns: Bool { didSet { UserDefaults.standard.set(owns, forKey: "plan.owns") } }
    @ObservationIgnored private let file = LocalFiles.folder("Plan").appending(path: "plan.json")
    @ObservationIgnored private var staged = false

    private init() {
        owns = UserDefaults.standard.bool(forKey: "plan.owns")
        load()
        LocalFiles.whenUnlocked { [weak self] in self?.load() }
    }
    private func load() {
        guard !isLoaded else { return }
        switch LocalFiles.read([PlanItem].self, at: file) { case .locked: return; case .missing: break; case .value(let v): items = v }
        isLoaded = true
    }
    private func keep() {
        guard isLoaded, !staged else { return }
        try? LocalFiles.write(items, to: file)
        Task { await Conductor.shared.agenda.refresh(); await Conductor.shared.replan(); Feed.soon() }
    }

    // MARK: Lesen

    func hits(on day: Date) -> [PlanHit] { PlanLogic.hits(items, from: day, days: 1) }
    func hits(from day: Date, days: Int) -> [PlanHit] { PlanLogic.hits(items, from: day, days: days) }
    var events: [DayEvent] {
        PlanLogic.hits(items.filter { $0.kind != .task }, from: Date(), days: 15).map { h in
            DayEvent(id: h.id, title: h.item.title, start: h.start, end: max(h.end, h.start), isAllDay: h.item.allDay, location: h.item.place, calendar: h.item.color.name, colorHex: 0)
        }
    }
    var reminders: [DayReminder] {
        let now = Date(), open = PlanLogic.open(items, now: now)
        let today = PlanLogic.hits(items.filter { $0.kind == .task }, from: now, days: 1).filter(\.isDone)
        return (open + today).map { DayReminder(id: $0.id, title: $0.item.title, due: $0.start, hasTime: $0.item.hasTime, done: $0.isDone) }
    }
    func past(days: Int) -> [DayEvent] {
        guard let start = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { return [] }
        return PlanLogic.hits(items.filter { $0.kind == .event }, from: start, days: days + 1).filter { $0.end < Date() }.map { DayEvent(id: $0.id, title: $0.item.title, start: $0.start, end: $0.end, isAllDay: $0.item.allDay, location: $0.item.place, calendar: "", colorHex: 0) }
    }
    func finished(days: Int) -> [String] {
        let edge = HabitLogic.key(Date().addingTimeInterval(Double(-days) * 86_400))
        return items.filter { $0.kind == .task && $0.done.contains { $0 >= edge } }.map(\.title)
    }
    func item(_ hitID: String) -> PlanItem? { PlanHit.parse(hitID).flatMap { p in items.first { $0.id == p.item } } }
    func hit(_ hitID: String) -> PlanHit? {
        guard let p = PlanHit.parse(hitID), let i = items.first(where: { $0.id == p.item }), let d = StreakLogic.date(p.day) else { return nil }
        return PlanLogic.hit(i, on: d) ?? PlanHit(item: i, day: p.day, start: i.start, end: i.start)
    }

    // MARK: Schreiben

    /// Speichert und sucht im Hintergrund ein Bild, wenn der Katalog keins hatte.
    @discardableResult func save(_ item: PlanItem) -> PlanItem {
        items.removeAll { $0.id == item.id }; items.append(item); keep()
        if item.picture == nil, item.drawing == nil { Task { await Pictures.shared.find(for: item) } }
        return item
    }
    func add(_ all: [PlanItem]) { for i in all { items.removeAll { $0.id == i.id }; items.append(i) }; keep(); Task { for i in all where i.picture == nil { await Pictures.shared.find(for: i) } } }
    func delete(_ id: UUID) { items.removeAll { $0.id == id }; keep() }
    /// Nur dieses eine Mal ausfallen lassen
    func skip(_ hitID: String) { change(hitID) { i, day in i.rule == nil ? nil : { i.skipped.append(day) }() } }
    private func change(_ hitID: String, _ edit: (inout PlanItem, String) -> Void?) {
        guard let p = PlanHit.parse(hitID), let n = items.firstIndex(where: { $0.id == p.item }) else { return }
        if edit(&items[n], p.day) == nil { items.remove(at: n) }
        keep()
    }
    func toggle(_ hitID: String) throws {
        guard item(hitID) != nil else { throw AgendaError.notFound }
        change(hitID) { i, day in if let k = i.done.firstIndex(of: day) { i.done.remove(at: k) } else { i.done.append(day) }; return () }
    }
    /// Verschiebt den Eintrag, bei Wiederholungen nur dieses eine Mal.
    func move(_ hitID: String, to start: Date) throws {
        guard var i = item(hitID), let p = PlanHit.parse(hitID) else { throw AgendaError.eventGone }
        if i.rule != nil {
            skip(hitID)
            i.id = UUID(); i.rule = nil; i.skipped = []; i.done = []; i.origin = nil
        } else { i.done.removeAll { $0 == p.day } }
        i.start = start; i.hasTime = true
        save(i)
    }
    func setPacked(_ id: UUID, _ thing: String) {
        guard let n = items.firstIndex(where: { $0.id == id }) else { return }
        if let k = items[n].packed.firstIndex(of: thing) { items[n].packed.remove(at: k) } else { items[n].packed.append(thing) }
        keep()
    }
    func setDrawing(_ id: UUID, picture: String?, drawing: String?) {
        guard let n = items.firstIndex(where: { $0.id == id }) else { return }
        items[n].picture = picture; items[n].drawing = drawing; keep()
    }

    // MARK: Umzug

    struct Found { var items: [PlanItem]; var streaks: [(habit: Habit, plus: StreakPlus)]; var problems: [String] }

    /// Liest einmal alles aus Kalender, Erinnerungen und Todoist. Dort wird nichts geändert.
    func scan() async -> Found {
        let c = Conductor.shared, store = EKEventStore(), now = Date(), cal = Calendar.current
        var events: [PlanLogic.Seen] = [], tasks: [PlanLogic.Seen] = [], problems: [String] = []
        if (try? await store.requestFullAccessToEvents()) == true, let end = cal.date(byAdding: .day, value: 180, to: now) {
            for e in store.events(matching: store.predicateForEvents(withStart: cal.startOfDay(for: now), end: end, calendars: nil)) where e.status != .canceled && e.calendar?.type != .birthday && e.calendar?.type != .subscription {
                events.append(.init(id: e.eventIdentifier ?? "", title: e.title ?? "Ohne Titel", start: e.startDate, end: e.endDate, allDay: e.isAllDay, place: e.location ?? ""))
            }
        } else { problems.append("Der Kalender ist gesperrt. Erlaube ihn in den iOS-Einstellungen unter Timely.") }
        if (try? await store.requestFullAccessToReminders()) == true {
            tasks += await Self.reminders(store)
        }
        await c.links.refresh()
        if c.links.todoistOn, let p = c.links.todoistProblem { problems.append("Todoist: " + p) }
        // Wiederkehrendes aus Todoist wird ein Streak, der Rest eine Aufgabe
        var streaks: [(habit: Habit, plus: StreakPlus)] = [], groups: [String: [TodoTask]] = [:]
        for t in c.links.todos {
            if t.recurring, let days = PlanLogic.weekdays(t.every), !days.isEmpty {
                let pic = PictureBook.match(t.title), time = t.hasTime ? cal.dateComponents([.hour, .minute], from: t.due ?? now) : nil
                let minute = time.map { ($0.hour ?? 0) * 60 + ($0.minute ?? 0) }
                // Pflege zur selben Zeit ist eine Routine mit Schritten, sonst steht jede Aufgabe für sich
                let key = PlanArea.of(picture: pic) == .haut ? "pflege|\(minute ?? -1)" : "\(t.title)|\(minute ?? -1)"
                groups[key, default: []].append(t)
            } else { tasks.append(.init(id: t.id, title: t.title, start: t.due ?? cal.startOfDay(for: now), end: t.due ?? now, allDay: !t.hasTime, place: "")) }
        }
        for (key, group) in groups.sorted(by: { $0.key < $1.key }) {
            guard let first = group.first else { continue }
            let days = group.compactMap { PlanLogic.weekdays($0.every) }.reduce(Set<Int>()) { $0.union($1) }
            let minute = Int(key.components(separatedBy: "|").last ?? "").flatMap { $0 < 0 ? nil : $0 }
            let title = group.count == 1 ? first.title : "Pflege " + (minute.map { $0 < 720 ? "morgens" : "abends" } ?? "")
            guard !c.habits.habits.contains(where: { $0.title.lowercased() == title.lowercased() }) else { continue }
            var plus = StreakPlus(title: first.title, picture: group.count > 1 ? "tube" : nil, minute: minute)
            if group.count > 1 {
                plus.steps = group.map { t in
                    let second = PlanLogic.isEverySecondDay(t.every)
                    return RoutineStep(t.title, wait: 0, every: second ? 2 : 1, anchor: second ? HabitLogic.key(t.due ?? now) : nil)
                }
            }
            streaks.append((Habit(title: title, symbol: "circle", kind: plus.area == .gym ? .training : .routine, weekdays: days), plus))
        }
        let names = c.habits.habits.map(\.title) + streaks.map(\.habit.title) + groups.values.flatMap { $0 }.map(\.title)
        return Found(items: PlanLogic.adopt(events, tasks: tasks, known: items, streaks: names), streaks: streaks, problems: problems)
    }
    func adopt(_ found: Found) {
        let c = Conductor.shared
        for s in found.streaks { c.habits.save(s.habit); Streaks.shared.set(s.plus, for: s.habit.id) }
        items.append(contentsOf: found.items)
        own()
        // Todoist hat seinen Dienst getan, sonst stünde alles doppelt da. Die Aufgaben dort bleiben unberührt.
        if c.links.todoistOn { c.links.disconnect(todoist: true, github: false) }
        c.nudges.eventSoon = true
        keep()
        Task { _ = await Notifier.allow(); for i in found.items.prefix(40) where i.picture == nil { await Pictures.shared.find(for: i) } }
    }
    /// Ohne Umzug mit leerem Plan anfangen
    func own() { owns = true; Task { await Conductor.shared.agenda.refresh() } }
    /// Zurück zum Kalender von iOS. Der eigene Plan bleibt liegen.
    func release() { owns = false; Task { await Conductor.shared.agenda.refresh() } }

    private nonisolated static func reminders(_ store: EKEventStore) async -> [PlanLogic.Seen] {
        await withCheckedContinuation { (k: CheckedContinuation<[PlanLogic.Seen], Never>) in
            _ = store.fetchReminders(matching: store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)) { @Sendable found in
                k.resume(returning: (found ?? []).map { r in
                    let parts = r.dueDateComponents, due = parts.flatMap { ($0.calendar ?? Calendar.current).date(from: $0) } ?? Calendar.current.startOfDay(for: Date())
                    return .init(id: r.calendarItemIdentifier, title: r.title ?? "Ohne Titel", start: due, end: due, allDay: parts?.hour == nil, place: "")
                })
            }
        }
    }

    // MARK: Mitteilungen

    /// Aufgaben mit Uhrzeit und der Abend vor einem Tag woanders.
    func notices(now: Date) -> [Notice] {
        guard owns else { return [] }
        // Wer schon dort ist, packt beim nächsten Mal von vorn
        for i in items.indices where items[i].kind == .away && !items[i].packed.isEmpty && PlanLogic.hit(items[i], on: now) != nil { items[i].packed = [] }
        let cal = Calendar.current, watched = Set(Autopilot.shared.nags.list.map(\.id))
        var out = PlanLogic.hits(items.filter { $0.kind == .task && $0.hasTime }, from: now, days: 3).filter { !$0.isDone && $0.start > now && !watched.contains($0.id) }.map { h in
            Notice(id: "plan.\(h.item.id.uuidString.prefix(8)).\(h.day)", at: h.start, title: h.item.title, body: SlimeTalk.task(h.item.title, at: h.start), rank: .nag, category: Signals.taskCategory, info: ["kind": "nag", "id": h.id, "title": h.item.title])
        }
        for ahead in 0..<3 {
            guard let day = cal.date(byAdding: .day, value: ahead, to: now), let trip = PlanLogic.packing(items, now: day), let at = cal.date(bySettingHour: 18, minute: 30, second: 0, of: day), at > now else { continue }
            let list = trip.item.pack.prefix(6).joined(separator: ", ")
            out.append(Notice(id: "pack.\(trip.day)", at: at, title: "Morgen: \(trip.item.title)", body: list.isEmpty ? "Pack heute Abend, morgen früh bist du zu nichts zu gebrauchen." : "Einpacken: \(list).", rank: .soon, info: ["kind": "pack"]))
        }
        return out
    }
    #if targetEnvironment(simulator)
    func preview(_ list: [PlanItem]) { staged = true; items = list; owns = true }
    #endif
}
