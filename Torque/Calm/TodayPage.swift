import SwiftUI
import TorqueCore

/// Ein Eintrag der Tagesliste, egal ob Streak, Aufgabe oder Termin
struct DayRow: Identifiable {
    enum What { case streak(Habit), task(DayReminder), event(DayEvent), away(PlanItem) }
    var id: String, title: String, note: String, minute: Int?, area: PlanArea, done: Bool, late = false, what: What
    var picture: String?, drawing: String?

    @MainActor static func list(_ day: Date, _ c: Conductor) -> [DayRow] {
        let cal = Calendar.current, today = cal.isDateInToday(day), start = cal.startOfDay(for: day), now = Date()
        func minute(_ d: Date) -> Int { cal.component(.hour, from: d) * 60 + cal.component(.minute, from: d) }
        var out: [DayRow] = []
        for h in c.habits.habits where c.habits.isPlanned(h, on: day) {
            let p = Streaks.shared.plus(h), done = Streaks.shared.isDone(h, day), run = Streaks.shared.run(h), steps = p.steps.filter { $0.due(on: day) }, wait = steps.reduce(0) { $0 + $1.wait }
            var note = Streaks.shared.hasJoker(h, day) ? "Joker, heute frei" : done ? "schon erledigt" : run > 1 ? "\(run) in Folge" : ""
            if !done, !steps.isEmpty { note = steps.count == 1 ? steps[0].title : "\(steps.count) Schritte" + (wait > 0 ? ", dauert \(wait + steps.count * 2) Minuten" : "") }
            out.append(DayRow(id: "h\(h.id)", title: h.title, note: note, minute: p.minute, area: p.area, done: done, what: .streak(h), picture: p.picture, drawing: nil))
        }
        for r in c.agenda.reminders {
            let due = r.due ?? start, late = !r.done && due < start && r.due != nil
            guard cal.isDate(due, inSameDayAs: day) || today && late || today && r.due == nil && !r.done else { continue }
            let i = Planbook.shared.item(r.id), pic = Pictures.shared.art(i, r.title)
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: due), to: start).day ?? 0
            out.append(DayRow(id: "r" + r.id, title: r.title.bare, note: late ? (days == 1 ? "seit gestern offen" : "seit \(days) Tagen offen") : r.done ? "schon erledigt" : "", minute: r.hasTime ? minute(due) : nil, area: i?.color ?? PlanArea.of(picture: pic.picture), done: r.done, late: late, what: .task(r), picture: pic.picture, drawing: pic.drawing))
        }
        for e in c.agenda.events(on: day) {
            let i = Planbook.shared.item(e.id), pic = Pictures.shared.art(i, e.title)
            if let i, i.kind == .away { out.append(DayRow(id: "e" + e.id, title: i.title, note: "", minute: nil, area: .familie, done: false, what: .away(i), picture: i.picture, drawing: i.drawing)); continue }
            let long = e.end.timeIntervalSince(e.start) > 15 * 60
            let note = [e.isAllDay || !long ? "" : "bis \(e.end.clock)", e.location].filter { !$0.isEmpty }.joined(separator: ", ")
            out.append(DayRow(id: "e" + e.id, title: e.title.bare, note: note, minute: e.isAllDay ? nil : max(0, e.start < start ? 0 : minute(e.start)), area: i?.color ?? PlanArea.of(picture: pic.picture), done: !e.isAllDay && e.end < now, what: .event(e), picture: pic.picture, drawing: pic.drawing))
        }
        return out.sorted { ($0.minute ?? -1, $0.title) < ($1.minute ?? -1, $1.title) }
    }
}

struct TodayPage: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        TimelineView(.everyMinute) { t in content(t.date) }
            .background(Ink.ground)
            .overlay(alignment: .bottomTrailing) { RoundKey(icon: "mic.fill", label: "Einsprechen", fill: Ink.primary, ink: Ink.ground, size: 56) { c.pop = .speak }.padding(20) }
    }
    private func content(_ now: Date) -> some View {
        let rows = DayRow.list(now, c), away = rows.first { if case .away = $0.what { true } else { false } }
        let open = rows.filter { if case .away = $0.what { false } else { true } }
        let word = DayWords.today(rows: open, now: now, away: away?.title)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(now.longDay).font(.read).foregroundStyle(Ink.secondary); Spacer()
                    RoundKey(icon: "ellipsis", label: "Einstellungen") { c.pop = .settings }
                }.padding(.bottom, 10)
                PageTitle(title: word.title, note: word.note).padding(.bottom, 4)
                WordKey(BriefDesk.shared.isFresh ? "Zum Briefing" : "Briefing schreiben", Tint.orange) { c.pop = .brief }
                if let u = Streaks.shared.unlocked { news(u) }
                if let pack = PlanLogic.packing(Planbook.shared.items, now: now), Planbook.shared.owns, !pack.item.pack.isEmpty, Calendar.current.component(.hour, from: now) >= 15 { packRow(pack.item) }
                if !Planbook.shared.owns { moveRow }
                part("Den ganzen Tag", open.filter { $0.minute == nil && !$0.late })
                part("Liegengeblieben", open.filter(\.late))
                part("Morgens", open.filter { !$0.late && $0.minute.map { $0 < 720 } ?? false })
                part("Nachmittags", open.filter { !$0.late && $0.minute.map { $0 >= 720 && $0 < 1080 } ?? false })
                part("Abends", open.filter { !$0.late && $0.minute.map { $0 >= 1080 } ?? false })
                if open.isEmpty {
                    Text("Sag Slimely, was ansteht. Zum Beispiel: Montag halb eins zur Post. Oder: Ich will dreimal die Woche ins Gym.").font(.read).foregroundStyle(Ink.secondary).padding(.vertical, 24)
                }
                if Calendar.current.component(.hour, from: now) >= 20, !SleepGuard.shared.asleep {
                    WordKey("Ich geh schlafen", Tint.night) { SleepGuard.shared.fall(); c.say("Gute Nacht. Bis zum Wecker kommt nichts mehr.") }.padding(.top, 6)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 96)
        }
        .scrollIndicators(.hidden)
        .refreshable { await c.agenda.refresh(); await c.system.refreshWeather(); await c.replan() }
    }
    private func news(_ text: String) -> some View {
        HStack(spacing: 12) {
            SlimeView(mood: .happy).frame(width: 52, height: 56)
            Text(text).font(.read).foregroundStyle(Ink.primary).frame(maxWidth: .infinity, alignment: .leading)
            WordKey("Anziehen", Tint.blue) { Streaks.shared.unlocked = nil; c.pop = .wardrobe }
        }.padding(.vertical, 10)
    }
    private func packRow(_ i: PlanItem) -> some View {
        Button { c.pop = .pack(i.id) } label: {
            HStack(spacing: 12) {
                PictureView(picture: i.picture ?? "familie", drawing: i.drawing).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 0) { Text("Morgen: \(i.title)").font(.ui(17, .medium)).foregroundStyle(Ink.primary); Text("\(i.packed.count) von \(i.pack.count) eingepackt").font(.small).foregroundStyle(Ink.secondary) }
                Spacer(); Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
            }.frame(minHeight: 60).contentShape(Rectangle())
        }.buttonStyle(PressStyle())
    }
    private var moveRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Noch schau ich nur in deinen Kalender. Zieh um, dann steht jede Sache genau einmal hier.").font(.read).foregroundStyle(Ink.secondary)
            WordKey("Plan umziehen", Tint.blue) { c.pop = .move }
        }.padding(.vertical, 8)
    }
    @ViewBuilder private func part(_ title: String, _ rows: [DayRow]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Line()
                Text(title).font(.ui(15, .semibold)).foregroundStyle(title == "Liegengeblieben" ? Tint.red : Ink.secondary).padding(.top, 14).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
                ForEach(rows) { DayRowView(row: $0) }
            }.padding(.top, 6)
        }
    }
}

struct DayRowView: View {
    @Environment(Conductor.self) private var c
    var row: DayRow
    var body: some View {
        let color = Tint.of(row.area)
        HStack(alignment: flat ? .center : .top, spacing: 2) {
            if case .event = row.what { Capsule().fill(row.done ? Ink.line : color).frame(width: 4, height: flat ? 22 : 34).frame(width: 44, height: flat ? 44 : 56) } else { CheckRing(title: row.title, color: row.late ? Tint.red : color, done: row.done) { check() } }
            Button { open() } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title).font(.read).foregroundStyle(row.done ? Ink.secondary : Ink.primary).multilineTextAlignment(.leading)
                            .overlay { if row.done, !isEvent { PenMark(kind: .line, color: color, seed: row.title.count).frame(height: 7).padding(.horizontal, -4) } }
                        if !flat { note(color) }
                    }.padding(.top, flat ? 0 : 10)
                    Spacer(minLength: 0)
                    if row.picture != nil || row.drawing != nil { PictureView(picture: row.picture, drawing: row.drawing).frame(width: 38, height: 38).opacity(row.done ? 0.4 : 1) }
                }.frame(minHeight: flat ? 48 : 56).contentShape(Rectangle())
            }.buttonStyle(PressStyle())
        }.padding(.leading, -10)
    }
    /// Nur ein Titel, etwa ein Feiertag
    private var flat: Bool { row.minute == nil && row.note.isEmpty }
    private var isEvent: Bool { if case .event = row.what { true } else { false } }
    private func note(_ color: Color) -> some View {
        let time = row.minute.map(clockText) ?? ""
        return HStack(spacing: 5) {
            if !time.isEmpty { Text(time + (row.note.isEmpty ? "" : ",")).foregroundStyle(row.done ? Ink.secondary : color) }
            Text(row.note).foregroundStyle(row.late ? Tint.red : Ink.secondary)
        }.font(.small).lineLimit(1)
    }
    private func check() {
        switch row.what {
        case .streak(let h): withAnimation(.quick) { Streaks.shared.tap(h) }
        case .task(let r): Task { do { try await c.agenda.toggle(r); await Signals.shared.withdraw("plan."); await c.replan() } catch { c.fail(error) } }
        default: break
        }
    }
    private func open() {
        switch row.what {
        case .streak(let h): c.start(h)
        case .task(let r): if Planbook.shared.item(r.id) != nil { c.pop = .item(r.id) }
        case .event(let e): if Planbook.shared.item(e.id) != nil { c.pop = .item(e.id) }
        case .away(let i): c.pop = .pack(i.id)
        }
    }
}

/// Der Satz oben. Kommt aus dem Tag, nicht aus der KI, deshalb steht er sofort da.
enum DayWords {
    static func today(rows: [DayRow], now: Date, away: String?) -> (title: String, note: String) {
        let cal = Calendar.current, minute = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        let left = rows.filter { !$0.done }, late = left.filter(\.late), next = left.filter { !$0.late && ($0.minute ?? -1) > minute }.first
        let running = rows.first { r in if case .event(let e) = r.what { return !e.isAllDay && e.start <= now && e.end > now } else { return false } }
        var title = "Heute ist nichts geplant", note = "Genieß es. Oder sag mir, was ansteht."
        if !rows.isEmpty, left.isEmpty { title = "Alles erledigt"; note = "Mehr wollte ich heute nicht von dir." }
        else if let r = running, case .event(let e) = r.what { title = "\(e.title) bis \(spoken(e.end))"; note = next.map { "Danach \($0.title), \(clockText($0.minute ?? 0))." } ?? "Danach ist frei." }
        else if let n = next, let m = n.minute {
            let gap = m - minute
            title = gap <= 60 ? "Gleich \(n.title)" : "Bis \(spoken(m)) hast du frei"
            note = gap <= 60 ? "Um \(clockText(m)) geht's los." : "Dann \(n.title)."
        } else if !left.isEmpty { title = left.count == 1 ? "Noch eine Sache offen" : "Noch \(left.count) Sachen offen"; note = "Zuerst \(left[0].title)." }
        // Mitten in der Nacht hat niemand „frei“
        if minute < 270, running == nil, let n = next, let m = n.minute, m >= 270 { title = "Schlaf jetzt lieber"; note = "Weiter geht's um \(clockText(m)) mit \(n.title)." }
        if late.count == 1 { note += " \(late[0].title) liegt noch von neulich." } else if late.count > 1 { note += " \(late.count) Sachen liegen noch von neulich." }
        if let away { note += " Du bist heute woanders: \(away)." }
        return (title, note)
    }
    private static let names = ["zwölf", "eins", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "elf"]
    static func spoken(_ d: Date) -> String { spoken(Calendar.current.component(.hour, from: d) * 60 + Calendar.current.component(.minute, from: d)) }
    static func spoken(_ m: Int) -> String {
        switch m % 60 { case 0: names[m / 60 % 12]; case 30: "halb \(names[(m / 60 + 1) % 12])"; case 15: "Viertel nach \(names[m / 60 % 12])"; case 45: "Viertel vor \(names[(m / 60 + 1) % 12])"; default: clockText(m) }
    }
}
extension String {
    /// Titel ohne das Emoji davor. Ein Bild steht schon daneben.
    var bare: String {
        let cut = drop { c in c.isWhitespace || c.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F } }
        return cut.isEmpty ? self : String(cut)
    }
}
