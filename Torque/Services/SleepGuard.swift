import AlarmKit
import Foundation
import Observation
import SwiftUI
import TorqueCore

/// Merkt am Live-Puls, dass du schläfst, und hält dann alles still. Fitbit selbst meldet Schlaf erst am Morgen.
/// iOS verrät einer App nicht, ob du das iPhone benutzt. Gezählt wird deshalb nur, wann Timely offen war.
@Observable @MainActor final class SleepGuard {
    static let shared = SleepGuard()
    var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "sleep.guard") } }
    private(set) var asleep = false
    /// Selbst gemeldet mit „Ich schlafe“, hält bis zur Weckzeit oder bis Timely aufgeht.
    private(set) var since: Date?
    @ObservationIgnored private var watch = SleepWatch()
    @ObservationIgnored private var touched: Date?

    private init() {
        enabled = UserDefaults.standard.object(forKey: "sleep.guard") as? Bool ?? true
        if let d = UserDefaults.standard.object(forKey: "sleep.since") as? Date, d.timeIntervalSinceNow > -12 * 3600 { since = d; asleep = true }
    }
    private static func night(_ now: Date) -> Bool { let h = Calendar.current.component(.hour, from: now); return h >= 20 || h < 10 }
    /// Abends und nachts bleibt das Band auch im Hintergrund verbunden.
    var wantsBand: Bool { enabled && Conductor.shared.band.name != nil && Self.night(Date()) }

    func take(_ bpm: Int?) {
        let now = Date()
        guard enabled, let bpm, Self.night(now) else { return }
        let days = Conductor.shared.body.saved.days.prefix(21).compactMap(\.resting)
        let was = watch.asleepSince
        watch.add(bpm, at: now, rest: Recovery.median(days) ?? 60, touched: touched)
        if was == nil, let s = watch.asleepSince { fall(s) } else if was != nil, watch.asleepSince == nil, now.timeIntervalSince(since ?? now) > 1800 { rise() }
        if asleep { Waker.shared.listen(light: watch.isLight(now), now: now) }
    }
    /// Knopf „Ich schlafe“
    func fall(_ at: Date = Date()) {
        guard !asleep else { return }
        asleep = true; since = at
        UserDefaults.standard.set(at, forKey: "sleep.since")
        Streaks.shared.inBed(at)
        Task { await Signals.shared.settle() }
        Feed.push()
    }
    /// Timely wurde geöffnet, also bist du wach.
    func touch() { touched = Date(); watch.wake(); if asleep { rise() } }
    func rise() {
        asleep = false; since = nil
        UserDefaults.standard.removeObject(forKey: "sleep.since")
        Task { await Signals.shared.settle() }
        Feed.soon()
    }
    /// Bis wann nichts kommen soll, solange du schläfst.
    var until: Date? {
        guard asleep, let since else { return nil }
        return Waker.shared.next(after: since) ?? since.addingTimeInterval(8 * 3600)
    }
}

/// Ruhezeiten. Was in eine fällt, kommt danach, Termine fallen weg.
@Observable @MainActor final class Quiet {
    static let shared = Quiet()
    var rules: [QuietRule] { didSet { Store.save("quiet.rules", rules); Task { await Signals.shared.settle() } } }
    /// Schule und Unterricht aus dem Plan halten ebenfalls still.
    var lessons: Bool { didSet { UserDefaults.standard.set(lessons, forKey: "quiet.lessons"); Task { await Signals.shared.settle() } } }
    private init() {
        rules = Store.load("quiet.rules", [QuietRule(name: "Nacht", weekdays: Array(1...7), from: 22 * 60 + 30, to: 6 * 60)])
        lessons = UserDefaults.standard.object(forKey: "quiet.lessons") as? Bool ?? true
    }
    /// Ende der Ruhe, in die `date` fällt
    func end(_ date: Date) -> Date? {
        if let s = SleepGuard.shared.until, date < s { return s }
        if let r = rules.first(where: { $0.covers(date) }) { return r.end(after: date) }
        guard lessons else { return nil }
        return Conductor.shared.agenda.events.first { !$0.isAllDay && $0.start <= date && date < $0.end && $0.title.range(of: "schule|unterricht|klausur|prüfung|vorlesung", options: [.regularExpression, .caseInsensitive]) != nil }?.end
    }
    /// Verschiebt oder streicht. Selbst gestellte Aufträge kommen immer.
    func sift(_ list: [Notice]) -> [Notice] {
        list.compactMap { n in
            guard n.rank != .order, let end = end(n.at) else { return n }
            // Was sich wiederholt oder an einer Uhrzeit hängt, ist danach überholt
            guard n.turn == 0, !n.absolute else { return nil }
            var n = n
            n.at = end.addingTimeInterval(60)
            return n
        }
    }
}

/// Alarm von iOS. Klingelt auch bei „Nicht stören“ und lautlos. Die Fitbit selbst lässt sich von außen nicht stellen.
@Observable @MainActor final class Waker {
    static let shared = Waker()
    struct Saved: Codable, Equatable {
        var on = false, smart = true, window = 30
        /// Minuten ab Mitternacht je Wochentag (1 = Montag), fehlt einer, klingelt nichts
        var times: [Int: Int] = [1: 390, 2: 390, 3: 390, 4: 390, 5: 390]
        /// Andere Zeit an Tagen, an denen du woanders schläfst
        var away: Int?
        /// Einmal zu dieser Zeit, etwa „Weck mich morgen um sieben“. Ersetzt an dem Tag den normalen Wecker.
        var once: Date?
    }
    var saved: Saved { didSet { Store.save("waker", saved); if saved != oldValue { Task { await settle() } } } }
    private(set) var problem: String?
    @ObservationIgnored private var busy = false

    private init() { saved = Store.load("waker", Saved()) }

    /// Nächstes Klingeln
    func next(after now: Date = Date()) -> Date? {
        let cal = Calendar.current, once = saved.once.flatMap { $0 > now ? $0 : nil }
        guard saved.on else { return once }
        for n in 0..<8 {
            guard let day = cal.date(byAdding: .day, value: n, to: cal.startOfDay(for: now)) else { continue }
            let there = Planbook.shared.hits(on: day).contains { $0.item.kind == .away }
            guard let m = (there ? saved.away : nil) ?? saved.times[HabitLogic.weekday(day)], let at = cal.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day), at > now else { continue }
            if UserDefaults.standard.string(forKey: "waker.fired") == HabitLogic.key(day) { continue }
            if let once { if cal.isDate(once, inSameDayAs: at) { return once }; return min(once, at) }
            return at
        }
        return once
    }
    func allow() async -> Bool {
        let ok = (try? await AlarmManager.shared.requestAuthorization()) == .authorized
        problem = ok ? nil : "iOS lässt Timely keinen Wecker stellen. Erlaube Wecker in den iOS-Einstellungen unter Timely."
        return ok
    }
    /// Stellt den nächsten Wecker, wenn er noch nicht so steht.
    func settle() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        let d = UserDefaults.standard, old = d.string(forKey: "waker.id").flatMap(UUID.init(uuidString:)), want = next()
        let set = d.object(forKey: "waker.at") as? Date
        guard want != set else { return }
        // Was gerade klingelt, stellt nur er selbst ab
        let pending = set.map { $0 > Date() } ?? false
        if let want {
            guard AlarmManager.shared.authorizationState == .authorized, let id = await ring(at: want) else { return }
            if let old, pending { try? AlarmManager.shared.cancel(id: old) }
            d.set(id.uuidString, forKey: "waker.id"); d.set(want, forKey: "waker.at")
        } else if let old {
            if pending { try? AlarmManager.shared.cancel(id: old) }
            d.removeObject(forKey: "waker.id"); d.removeObject(forKey: "waker.at")
        }
    }
    private func ring(at date: Date) async -> UUID? {
        let alert = AlarmPresentation.Alert(title: "Aufstehen", stopButton: AlarmButton(text: "Ich bin wach", textColor: .white, systemImageName: "sun.max"))
        let look = AlarmAttributes<WakeNote>(presentation: AlarmPresentation(alert: alert), metadata: WakeNote(), tintColor: Color(ink: 0x2B5FD0))
        let id = UUID()
        do {
            _ = try await AlarmManager.shared.schedule(id: id, configuration: AlarmManager.AlarmConfiguration<WakeNote>.alarm(schedule: .fixed(date), attributes: look))
            problem = nil
            return id
        } catch { problem = "Der Wecker ließ sich nicht stellen: \(error.localizedDescription)"; return nil }
    }
    /// Sanftes Wecken: Im Fenster davor klingelt es, sobald der Schlaf leicht wird. Der feste Wecker bleibt stehen, bis der frühe sicher ist.
    func listen(light: Bool, now: Date) {
        guard light, saved.on || saved.once != nil, saved.smart, !busy, let at = next(after: now), at.timeIntervalSince(now) < Double(saved.window) * 60, at.timeIntervalSince(now) > 90 else { return }
        busy = true
        Task {
            defer { busy = false }
            guard let id = await ring(at: Date().addingTimeInterval(5)) else { return }
            let d = UserDefaults.standard
            if let old = d.string(forKey: "waker.id").flatMap(UUID.init(uuidString:)) { try? AlarmManager.shared.cancel(id: old) }
            d.set(id.uuidString, forKey: "waker.id"); d.set(HabitLogic.key(at), forKey: "waker.fired"); d.removeObject(forKey: "waker.at")
            if saved.once == at { saved.once = nil }
            SleepGuard.shared.rise()
        }
    }
}
nonisolated struct WakeNote: AlarmMetadata { init() {} }
