import SwiftUI
import TorqueCore

extension Conductor {
    /// Führt aus, was der App selbst gilt. nil: war kein Befehl. Leer: ausgeführt, es gibt nichts dazu zu sagen.
    func obey(_ text: String) -> String? {
        guard let command = AppCommand.parse(text, now: Date()) else { return nil }
        if case .check(let name) = command { return check(name) }
        return carryOut(command)
    }
    /// Zweite Meinung für krumme Sätze. Die KI sieht nur diesen Satz und kann nur aus einer festen Liste wählen.
    func guess(_ text: String) async -> AppCommand? {
        let ask = Task { try await brain.finish(BrainRequest(task: .quick, system: AppCommand.prompt, messages: [ChatTurn(role: .user, text: String(text.prefix(300)))], maxTokens: 12, personal: brain.mayUsePersonalData)) }
        let clock = Task { try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { ask.cancel() } }
        defer { clock.cancel() }
        return (try? await ask.value).flatMap(AppCommand.read)
    }

    func carryOut(_ command: AppCommand) -> String {
        switch command {
        case .look(let l):
            let new: Look = switch l { case .system: .system; case .light: .light; case .dark: .dark }
            let same = look == new
            withAnimation(.torque) { look = new }
            return switch new { case .dark: same ? "Ist schon dunkel." : "Dunkel ist an."; case .light: same ? "Ist schon hell." : "Hell ist an."; case .system: "Ich richte mich jetzt nach dem iPhone." }
        case .speak(let on): persona.speaks = on; return on ? "Ich rede wieder." : "Ich bin still und schreib nur noch."
        case .sounds(let on): sounds.enabled = on; return on ? "Töne sind an." : "Töne sind aus."
        case .wake(let at):
            Task { guard await Waker.shared.allow() else { say(Waker.shared.problem ?? "Der Wecker ist nicht erlaubt."); return }; Waker.shared.saved.once = at }
            return "Ich weck dich \(Calendar.current.isDateInToday(at) ? "heute" : Calendar.current.isDateInTomorrow(at) ? "morgen" : "am \(at.longDay)") um \(at.clock)."
        case .alarm(let on):
            if on { Task { if await Waker.shared.allow() { Waker.shared.saved.on = true } else { say(Waker.shared.problem ?? "") } }; return "Der Wecker ist an." }
            Waker.shared.saved.on = false; Waker.shared.saved.once = nil
            return "Der Wecker ist aus."
        case .bite(let step):
            persona.bite = min(10, max(0, persona.bite + step))
            return "Mein Ton ist jetzt \(ConsoleSheet.bite(persona.bite).lowercased())."
        case .length(let step):
            persona.length = min(2, max(0, persona.length + step))
            return ["Ich fass mich kurz.", "Ich antworte normal lang.", "Ich hol weiter aus."][persona.length]
        case .color(let tint):
            let s = Streaks.shared
            guard s.level.level >= tint.level else { return "\(tint.name) gibt es ab Level \(tint.level). Du bist auf \(s.level.level)." }
            s.tint = tint; dress(); return "Steht mir, oder?"
        case .gear(let gear):
            let s = Streaks.shared
            guard s.level.level >= gear.level else { return "\(gear.name) gibt es ab Level \(gear.level). Du bist auf \(s.level.level)." }
            s.gear = gear; dress(); return gear == .none ? "Wieder nackt." : "\(gear.name) sitzt."
        case .open(let place): go(place); return ""
        case .check(let name): return check(name) ?? "Das finde ich heute nicht."
        case .sleep: SleepGuard.shared.fall(); return "Gute Nacht. Bis zum Wecker kommt nichts mehr."
        case .newChat: newChat(); open(.chat); return ""
        case .brief: pop = .brief; Task { await BriefDesk.shared.write(again: true) }; return ""
        case .askEvenings(let on): Logbook.shared.asks = on; return on ? "Ich frag abends um \(clockText(Logbook.shared.minute)) nach." : "Ich frag abends nicht mehr."
        case .watchSleep(let on): SleepGuard.shared.enabled = on; return on ? "Ich merk mir, wann du schläfst." : "Schlaferkennung ist aus."
        }
    }
    private func dress() { withAnimation(.quick) { SlimeWardrobe.shared.look = SlimeLook(color: Streaks.shared.tint.color, gear: Streaks.shared.gear) }; sounds.play(.squish); Feed.soon() }
    private func go(_ p: AppCommand.Place) {
        if deep == .voice { talk.stop() }
        switch p {
        case .today: open(.home); case .calendar: open(.day); case .streaks: open(.habits); case .body: open(.body); case .slimely: open(.chat); case .settings: open(.system); case .log: open(.journal)
        case .orders: open(.orders); case .radio: open(.radio); case .offline: open(.offline); case .mail: open(.mail); case .documents: open(.documents); case .memory: open(.memory); case .cards: open(.cards); case .recorder: open(.recorder); case .research: open(.make)
        case .alarm: pop = .alarm; case .brief: pop = .brief; case .wardrobe: pop = .wardrobe; case .gym: pop = .gym; case .videos: pop = .videos
        }
    }
    /// Hakt ab, was heute so heißt. nil, wenn nichts passt, dann war der Satz etwas anderes.
    private func check(_ name: String) -> String? {
        let want = name.lowercased()
        func fits(_ t: String) -> Bool { let t = t.lowercased(); return t == want || t.contains(want) || want.count > 3 && want.contains(t) }
        let rows = DayRow.list(Date(), self).filter { r in switch r.what { case .streak, .task: fits(r.title); default: false } }
        guard let row = rows.first(where: { !$0.done }) ?? rows.first else { return nil }
        guard !row.done else { return "\(row.title) ist schon abgehakt." }
        switch row.what {
        case .streak(let h): Streaks.shared.tap(h)
        case .task(let r): Task { do { try await agenda.toggle(r); await Signals.shared.withdraw("plan."); await replan() } catch { fail(error) } }
        default: return nil
        }
        sounds.play(.done)
        return "\(row.title) ist abgehakt."
    }
}
