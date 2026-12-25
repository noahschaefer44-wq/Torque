import Foundation
import Observation
import SwiftUI
import TorqueCore

/// Alles, was über das reine Abhaken hinausgeht: Punkte, Joker, Level, Belohnung und Slimelys Kleiderschrank. Die Haken selbst liegen weiter in `Habits`.
@Observable @MainActor final class Streaks {
    static let shared = Streaks()
    struct Saved: Codable { var plus: [UUID: StreakPlus] = [:]; var reward = Reward(); var gear = SlimeGear.none; var tint = SlimeTint.blue; var bed: [String] = []; var level = 1 }
    private(set) var saved = Saved()
    private(set) var isLoaded = false
    /// Gerade neu erreicht, die Oberfläche feiert es einmal.
    var unlocked: String?
    @ObservationIgnored private let file = LocalFiles.folder("Streaks").appending(path: "streaks.json")
    private var c: Conductor { .shared }

    private init() { load(); LocalFiles.whenUnlocked { [weak self] in self?.load() } }
    private func load() {
        guard !isLoaded else { return }
        switch LocalFiles.read(Saved.self, at: file) { case .locked: return; case .missing: break; case .value(let v): saved = v }
        isLoaded = true
        SlimeWardrobe.shared.look = SlimeLook(color: saved.tint.color, gear: saved.gear)
    }
    private func keep() { if isLoaded { try? LocalFiles.write(saved, to: file) }; Feed.soon() }

    func plus(_ h: Habit) -> StreakPlus { saved.plus[h.id] ?? StreakPlus(title: h.title) }
    func set(_ p: StreakPlus, for id: UUID) { saved.plus[id] = p; keep(); Task { await Conductor.shared.replan() } }
    func forget(_ id: UUID) { saved.plus[id] = nil; keep() }
    var reward: Reward { get { saved.reward } set { saved.reward = newValue; keep() } }
    var gear: SlimeGear { get { saved.gear } set { saved.gear = newValue; keep() } }
    var tint: SlimeTint { get { saved.tint } set { saved.tint = newValue; keep() } }

    // MARK: Tage

    func isDone(_ h: Habit, _ day: Date) -> Bool { h.done.contains(HabitLogic.key(day)) }
    func hasJoker(_ h: Habit, _ day: Date) -> Bool { plus(h).jokers.contains(HabitLogic.key(day)) }
    func run(_ h: Habit) -> Int {
        let plans = c.habits.synced.first { $0.id == h.id }?.plans ?? [HabitPlan(from: HabitLogic.key(h.created), weekdays: h.weekdays)]
        return StreakLogic.run(done: h.done, jokers: Set(plus(h).jokers), plans: plans, now: Date())
    }
    func jokersLeft(_ day: Date = Date()) -> Int { StreakLogic.jokersLeft(saved.plus.values.map(\.jokers), month: HabitLogic.key(day)) }
    func toggleJoker(_ h: Habit, on day: Date) {
        var p = plus(h); let key = HabitLogic.key(day)
        if let i = p.jokers.firstIndex(of: key) { p.jokers.remove(at: i) } else {
            guard jokersLeft(day) > 0 else { c.say("Für diesen Monat sind alle drei Joker weg."); return }
            p.jokers.append(key)
        }
        set(p, for: h.id)
    }
    /// Hakt ab, feiert ein neues Level und zieht die Mitteilungen zurück.
    func tap(_ h: Habit, on day: Date = Date()) {
        let was = isDone(h, day)
        c.habits.toggle(h.id, on: day)
        if !was, Calendar.current.isDateInToday(day) { Task { await Signals.shared.withdraw("streak.\(h.id.uuidString.prefix(8)).\(HabitLogic.key(day))") } }
        settle()
    }
    /// Nach jeder Änderung: neues Level?
    func settle() {
        let now = level.level
        if now > saved.level {
            let gear = SlimeGear.allCases.filter { $0.level > saved.level && $0.level <= now }.map(\.name), tint = SlimeTint.allCases.filter { $0.level > saved.level && $0.level <= now }.map(\.name)
            unlocked = "Level \(now)." + ((gear + tint).isEmpty ? "" : " Neu für Slimely: " + (gear + tint).joined(separator: ", ") + ".")
        }
        if now != saved.level { saved.level = now; keep() }
        Feed.soon()
    }

    func day(_ date: Date) -> [StreakDay] {
        c.habits.habits.map { StreakDay(planned: c.habits.isPlanned($0, on: date) && HabitLogic.key($0.created) <= HabitLogic.key(date), done: isDone($0, date), joker: hasJoker($0, date)) }
    }
    /// Gute Tage in diesem Monat, heute eingeschlossen, sobald er gut ist.
    var goodDays: [Date] {
        let cal = Calendar.current, now = Date()
        guard let first = cal.date(from: cal.dateComponents([.year, .month], from: now)) else { return [] }
        return (0..<cal.component(.day, from: now)).compactMap { cal.date(byAdding: .day, value: $0, to: first) }.filter { StreakLogic.isGood(day($0)) }
    }
    var toReward: Int { max(0, reward.days - goodDays.count) }

    // MARK: Punkte

    var points: Int {
        var n = 0
        for h in c.habits.habits { n += h.done.count * plus(h).points }
        n += GymBook.shared.recordCount * 30
        n += Set(c.journal.entries.map { HabitLogic.key($0.date) }).count * 10
        n += saved.bed.count * 15
        return n
    }
    var level: (level: Int, into: Int, size: Int) { StreakLogic.level(points) }
    /// Pünktlich im Bett: erkannt am Puls oder selbst gemeldet.
    func inBed(_ at: Date) {
        let cal = Calendar.current, night = cal.component(.hour, from: at) < 5 ? cal.date(byAdding: .day, value: -1, to: at) ?? at : at, key = HabitLogic.key(night)
        guard !saved.bed.contains(key), let bed = c.body.bedtime(tonight: night, events: c.agenda.events)?.at ?? cal.date(bySettingHour: 23, minute: 0, second: 0, of: night), at <= bed.addingTimeInterval(1800) else { return }
        saved.bed.append(key); keep()
        for h in c.habits.habits where plus(h).area == .bett && c.habits.isPlanned(h, on: night) && !isDone(h, night) { c.habits.toggle(h.id, on: night) }
    }

    // MARK: Launen

    /// Slimely geht es wie dem Tag.
    var mood: SlimeMood {
        let hour = Calendar.current.component(.hour, from: Date())
        if SleepGuard.shared.asleep || hour < 5 { return .asleep }
        let today = day(Date()).filter(\.planned), late = c.agenda.reminders.filter { r in !r.done && (r.due.map { $0 < Calendar.current.startOfDay(for: Date()) } ?? false) }.count
        if late >= 3 { return .sulky }
        if !today.isEmpty, today.allSatisfy(\.kept) { return .happy }
        return .calm
    }

    // MARK: Mitteilungen

    func notices(now: Date) -> [Notice] {
        let cal = Calendar.current
        var out: [Notice] = []
        for h in c.habits.habits {
            let p = plus(h); guard p.push != .off, let minute = p.minute else { continue }
            for ahead in 0..<3 {
                guard let day = cal.date(byAdding: .day, value: ahead, to: now), c.habits.isPlanned(h, on: day), !isDone(h, day), !hasJoker(h, day),
                      let start = cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) else { continue }
                // iOS merkt sich nur 64 Mitteilungen, deshalb nervt er nur heute im Takt und morgen erst mal einmal
                let times = p.push == .until && ahead == 0 ? 0..<8 : 0..<1
                for n in times {
                    let at = start.addingTimeInterval(Double(n) * 1200); guard at > now else { continue }
                    out.append(Notice(id: "streak.\(h.id.uuidString.prefix(8)).\(HabitLogic.key(day)).\(n)", at: at, title: h.title, body: SlimeTalk.nag(h.title, count: n, area: p.area, bite: c.persona.bite), rank: n == 0 ? .soon : .nag, turn: n, category: Signals.taskCategory,
                                      info: ["kind": "streak", "id": h.id.uuidString, "title": h.title]))
                }
            }
        }
        return out
    }
}

/// Feste Sätze für den Sperrbildschirm. Ohne KI, damit sie sofort da sind.
enum SlimeTalk {
    static func task(_ title: String, at: Date) -> String { Watt.serious(title) ? "Um \(at.clock) dran." : ["Jetzt. Danach kannst du wieder zerlaufen.", "Das wolltest du um \(at.clock) machen.", "Ist dran. Ich hab dir den Platz warm gehalten."][abs(title.count + Calendar.current.component(.day, from: at)) % 3] }
    static func nag(_ title: String, count n: Int, area: PlanArea, bite: Int) -> String {
        if bite <= 2 || Watt.serious(title) { return n == 0 ? "Es ist so weit." : "Ist noch offen." }
        let first: [PlanArea: [String]] = [.gym: ["Tasche, Schuhe, raus. Ich halt so lange die Couch.", "Die Hantel hebt sich nicht von allein, ich hab's versucht."], .haut: ["Ab ins Bad. Das Trocknen stopp ich für dich.", "Früh anfangen, dann nervt das Warten nicht."],
                                           .bett: ["Handy weg, Licht aus. Ich zerfließ auch gleich.", "Bettzeit. Morgen bist du mir dankbar."], .log: ["Wie war's heute? Red einfach drauflos."]]
        let base = first[area] ?? ["Dauert nicht lang. Behaupte ich jetzt mal.", "Einmal machen, einmal ankreuzen."]
        if n == 0 { return base[abs(title.count) % base.count] }
        let more = ["Ich bin noch da.", "Zweiter Versuch. Dritter, wenn man ehrlich zählt.", "Ich zerlaufe hier langsam.", "Schau mich an. Das warst du.", "Du liest das, also hast du Zeit.", "Letzte Chance, bevor ich beleidigt bin.", "Gut. Ich bin beleidigt."]
        return more[min(more.count - 1, n - 1)]
    }
}
