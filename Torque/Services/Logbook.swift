import Foundation
import Observation
import SwiftUI
import TorqueCore

/// Logbuch: Du redest, Slimely schreibt den Tag, fragt nach Lücken und findet Aufgaben darin. Der fertige Text steht zugleich im Tagebuch, also auch im Abgleich und in der Sicherung.
@Observable @MainActor final class Logbook {
    static let shared = Logbook()
    struct Page: Codable { var log: LogDay; var raw: String; var entry: UUID }
    private(set) var pages: [String: Page] = [:]
    private(set) var writing = false
    private(set) var hearing = false
    /// Lücke, die gerade gesprochen beantwortet wird
    private(set) var gap: Int?
    /// Abends kurz fragen
    var asks: Bool { didSet { UserDefaults.standard.set(asks, forKey: "log.asks"); Task { await c.replan() } } }
    var minute: Int { didSet { UserDefaults.standard.set(minute, forKey: "log.minute"); Task { await c.replan() } } }
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private let file = LocalFiles.folder("Logbuch").appending(path: "tage.json")
    private var c: Conductor { .shared }

    private init() {
        asks = UserDefaults.standard.object(forKey: "log.asks") as? Bool ?? true
        minute = UserDefaults.standard.object(forKey: "log.minute") as? Int ?? 1215
        load(); LocalFiles.whenUnlocked { [weak self] in self?.load() }
    }
    private func load() {
        guard !isLoaded else { return }
        switch LocalFiles.read([String: Page].self, at: file) { case .locked: return; case .missing: break; case .value(let v): pages = v }
        isLoaded = true
    }
    private func keep() { if isLoaded { try? LocalFiles.write(pages, to: file) } }
    /// Nach Mitternacht gehört Erzähltes noch zum Vortag.
    nonisolated static func today(_ now: Date = Date()) -> Date { Calendar.current.component(.hour, from: now) < 4 ? now.addingTimeInterval(-5 * 3600) : now }
    func page(_ day: Date) -> Page? { pages[HabitLogic.key(day)] }

    // MARK: Reden

    func talk(gap n: Int? = nil, day: Date = Logbook.today()) {
        if hearing { c.listener.stop(); return }
        guard !c.recorder.isOn else { c.say("Es läuft gerade eine Aufnahme."); return }
        c.stopAll(); gap = n
        Task {
            do {
                hearing = true; c.state = .listening; c.sounds.play(.open)
                // Eine Lücke ist ein kurzer Satz, ein Tag darf Pausen haben
                try await c.listener.start(autoStop: n != nil) { [weak self] text in
                    guard let self else { return }
                    self.hearing = false; self.gap = nil; self.c.state = .idle
                    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !t.isEmpty else { self.c.say("Ich habe nichts gehört."); return }
                    if let n { self.answer(n, t, day: day) }
                    // Eine Frage oder ein Befehl gehört nicht ins Tagebuch
                    else if Speech.isQuestion(t) || AppCommand.parse(t, now: Date()) != nil { self.c.pop = nil; self.c.open(.chat); self.c.submit(t) }
                    else { self.hear(t, day: day) }
                }
            } catch { hearing = false; gap = nil; c.fail(error) }
        }
    }
    func quiet() { if hearing { c.listener.cancel(); hearing = false; gap = nil; c.state = .idle } }
    /// App geht in den Hintergrund: Gesagtes behalten statt verwerfen
    func keepSpoken() { if hearing { c.listener.stop() } }
    func erase(_ day: Date) {
        guard let p = pages.removeValue(forKey: HabitLogic.key(day)) else { return }
        keep()
        if let e = c.journal.entries.first(where: { $0.id == p.entry }) { do { try c.journal.delete(e) } catch { c.fail(error) } }
    }

    /// Der Rohtext liegt sicher im Tagebuch, bevor die KI ihn anfasst.
    func hear(_ text: String, day: Date = Logbook.today()) {
        let key = HabitLogic.key(day), old = pages[key]
        let raw = [old?.raw ?? "", text].filter { !$0.isEmpty }.joined(separator: "\n")
        var page = Page(log: LogDay.plainDay(raw, day: key), raw: raw, entry: old?.entry ?? UUID())
        page.log.finds = old?.log.finds ?? []
        put(page, day)
        Streaks.shared.settle(); checkOff(day)
        guard c.brain.canAnswerPersonal else { return }
        writing = true
        Task {
            defer { writing = false }
            let said = (old?.log.gaps ?? []).compactMap { g in g.answer.map { "\(g.ask) \($0)" } }.joined(separator: "\n")
            let when = "Tag: \(day.formatted(.dateTime.locale(.de).weekday(.wide).day().month(.wide)))\n"
            let prompt = when + raw + (said.isEmpty ? "" : "\nNachgetragen:\n" + said)
            do {
                let out = try await CloudTier.$heavy.withValue(true) { try await c.brain.completePersonal(system: LogDay.system, prompt: String(prompt.prefix(8000)), maxTokens: 1400) }
                guard let log = LogDay.parse(out, day: key), pages[key]?.raw == raw else { return }
                page.log = log
                withAnimation(.torque) { put(page, day) }
                c.sounds.play(.done)
                if c.learns, let facts = try? await c.brain.completePersonal(system: MemoryPrompt.system(), prompt: String(text.prefix(5000)), maxTokens: 900) { _ = c.memory.merge(MemoryPrompt.parse(facts), source: "Logbuch, \(day.longDay)") }
            } catch { c.say("Gespeichert, wie du es gesagt hast. Schön schreiben ging gerade nicht: \(error.localizedDescription)") }
        }
    }
    func answer(_ n: Int, _ text: String, day: Date) {
        let key = HabitLogic.key(day)
        guard var p = pages[key], let i = p.log.gaps.firstIndex(where: { $0.id == n }) else { return }
        // Mitten im Satz ohne Punkt am Ende
        p.log.gaps[i].answer = text.trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
        withAnimation(.quick) { put(p, day) }
    }
    func edit(_ text: String, day: Date) {
        guard var p = pages[HabitLogic.key(day)] else { return }
        p.log.text = text; p.log.gaps = []; p.raw = text
        put(p, day)
    }
    func close(_ day: Date) { guard var p = pages[HabitLogic.key(day)] else { return }; p.log.closed = true; withAnimation(.torque) { put(p, day) } }
    func accept(_ f: LogDay.Find, day: Date) {
        Task {
            do {
                let v = QuickSort.sort(f.title, now: .now)
                let filed = try await QuickNote.shared.file(f.title, as: v.kind == .event ? .event : .task)
                drop(f, day: day); c.say(filed.spoken)
            } catch { c.fail(error) }
        }
    }
    func drop(_ f: LogDay.Find, day: Date) { guard var p = pages[HabitLogic.key(day)] else { return }; p.log.finds.removeAll { $0.id == f.id }; withAnimation(.quick) { put(p, day) } }

    private func put(_ p: Page, _ day: Date) {
        pages[p.log.day] = p; keep()
        let title = day.formatted(.dateTime.locale(.de).weekday(.wide).day().month(.wide)), old = c.journal.entries.first { $0.id == p.entry }
        var e = old ?? JournalEntry(id: p.entry, date: Calendar.current.isDateInToday(day) ? Date() : day, raw: p.raw, title: title, text: "", mood: 0)
        e.raw = p.raw; e.text = p.log.plain
        do { try c.journal.save(e) } catch { c.fail(error) }
    }
    private func checkOff(_ day: Date) {
        let s = Streaks.shared
        for h in c.habits.habits where s.plus(h).area == .log && c.habits.isPlanned(h, on: day) && !s.isDone(h, day) { s.tap(h, on: day) }
    }

    func notices(now: Date) -> [Notice] {
        guard asks, !c.nudges.evening else { return [] }
        let cal = Calendar.current
        return (0..<3).compactMap { n in
            guard let day = cal.date(byAdding: .day, value: n, to: now), page(day) == nil, let at = cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day), at > now else { return nil }
            let lines = ["Wie war's? Ein Satz reicht, den Rest frag ich.", "Erzähl. Ich schreib, du redest.", "Kurz zum Tag, bevor du ihn vergisst."]
            return Notice(id: "log.\(HabitLogic.key(day))", at: at, title: "Und, wie war's?", body: lines[cal.component(.day, from: day) % lines.count], rank: .nag, info: ["kind": "log"])
        }
    }
    #if targetEnvironment(simulator)
    func preview() {
        let key = HabitLogic.key(Self.today())
        var d = LogDay(day: key, text: "Lange gefrühstückt. Mittags mit der Familie gegessen, es gab {1}. Danach an der App gebaut und die Zeit vergessen, Schluss war erst um {2}.", gaps: [.init(id: 1, ask: "was denn?"), .init(id: 2, ask: "wann?")])
        d.finds = [.init(title: "Zur Post Montag 12:30", said: "Montag muss ich noch zur Post")]
        pages[key] = Page(log: d, raw: "", entry: UUID()); isLoaded = false
    }
    #endif
}
