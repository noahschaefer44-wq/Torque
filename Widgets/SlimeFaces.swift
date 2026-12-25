import AppIntents
import SwiftUI
import TorqueCore
import WidgetKit

// Widgets im ruhigen Design: Slimely mit Laune, Heute zum Abhaken, Streaks mit Kreuzen.

extension Moment {
    var look: SlimeLook { SlimeLook(color: snapshot?.color ?? SlimeTint.blue.color, gear: SlimeGear(rawValue: snapshot?.gear ?? "") ?? .none) }
    var crosses: Int { planned.filter { $0.isDone(date) }.count }
    /// Laune, großer Satz, Zeile darunter, Grund und Schrift
    var humor: (mood: SlimeMood, title: String, note: String, ground: Color, ink: Color) {
        let hour = Calendar.current.component(.hour, from: date), late = due.filter { $0.late(date) }.count
        if snapshot?.asleep == true || hour >= 22 || hour < 5 {
            return (.asleep, "Gute Nacht", tomorrow.map { "Morgen \($0.start.clock) \($0.title)" } ?? "Morgen steht nichts Frühes an", Color(ink: 0x1B2A5C), Color(ink: 0xEAF0FF))
        }
        if late > 0 { return (.sulky, late == 1 ? "1 überfällig" : "\(late) überfällig", due.first { $0.late(date) }?.title ?? "", Color(ink: 0xF2B8AE), Color(ink: 0x4A120B)) }
        if !planned.isEmpty, crosses == planned.count {
            let words = ["", "Ein Kreuz", "Zwei Kreuze", "Drei Kreuze", "Vier Kreuze", "Fünf Kreuze", "Sechs Kreuze"]
            return (.happy, crosses < words.count ? words[crosses] : "\(crosses) Kreuze", "Für heute alles geschafft", Color(ink: 0xBFE5CB), Color(ink: 0x0E3A20))
        }
        let next = next.map { "\($0.start.clock) \($0.title)" } ?? planned.first { !$0.isDone(date) }?.title ?? "Heute ist nichts mehr"
        return (.calm, "Alles gut", next, Color(ink: 0xFFE08A), Color(ink: 0x3A2A00))
    }
}

struct WattWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "torque.watt", provider: Moments(limit: 7)) { m in
            SlimeFace(m: m).widgetURL(TorqueLink.listen.url).containerBackground(for: .widget) { m.humor.ground }
        }
        .configurationDisplayName("Slimely").description("Ihm geht es wie deinem Tag. Antippen, um etwas einzusprechen.")
        .supportedFamilies([.systemSmall, .systemMedium]).contentMarginsDisabled()
    }
}
private struct SlimeFace: View {
    @Environment(\.widgetFamily) private var family
    var m: Moment
    var body: some View {
        let h = m.humor
        GeometryReader { g in
            VStack(alignment: .leading, spacing: 1) {
                Text(h.title).font(.wide(family == .systemSmall ? 21 : 26)).foregroundStyle(h.ink).minimumScaleFactor(0.7).lineLimit(1)
                Text(h.note).font(.ui(14)).foregroundStyle(h.ink.opacity(0.85)).lineLimit(2).privacySensitive()
            }.padding(15).frame(maxWidth: family == .systemSmall ? .infinity : g.size.width * 0.6, alignment: .leading)
            // Er sitzt auf dem unteren Rand, nicht in einem Kasten
            SlimeStill(mood: h.mood, look: m.look).frame(width: g.size.height * 0.66, height: g.size.height * 0.72)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).offset(x: -8, y: 3)
        }.accessibilityElement(children: .ignore).accessibilityLabel("Slimely: \(h.title). \(h.note)")
    }
}

/// Ring zum Abhaken, mit Form lesbar auch ohne Farbe
struct TapRing: View {
    var done: Bool, color: Color, size: CGFloat = 24
    var body: some View {
        ZStack {
            Circle().strokeBorder(color, lineWidth: 1.8)
            if done { Circle().fill(color); Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(Tone.ground) }
        }.frame(width: size, height: size).widgetAccentable()
    }
}
/// Handgezeichnetes Kreuz
struct Cross: View {
    var color: Color, seed: Int
    var body: some View {
        Canvas { g, size in
            let k = min(size.width, size.height) / 46
            g.translateBy(x: (size.width - 46 * k) / 2, y: (size.height - 46 * k) / 2); g.scaleBy(x: k, y: k)
            let n = Double(seed % 24)
            for (i, p) in [[InkPoint(11, 11 + sin(n) * 2), InkPoint(23, 22), InkPoint(36, 36)], [InkPoint(36, 10), InkPoint(24, 24 + cos(n) * 2), InkPoint(10, 35)]].enumerated() {
                let s = InkEngine.stroke(p, width: 4.4, seed: seed % 24 + i * 30 + 1)
                g.fill(Path { q in q.addLines(s.map { CGPoint(x: $0.x, y: $0.y) }); q.closeSubpath() }, with: .color(color))
            }
        }.widgetAccentable().accessibilityHidden(true)
    }
}

// MARK: Heute

struct TodayEntry: Identifiable { var id: String, title: String, note: String, at: Int, done: Bool, late: Bool, color: Color, picture: String?, drawing: String?, habit: UUID?, plan: String?, reminder: String? }
extension Moment {
    /// Offenes zuerst nach Uhrzeit, Erledigtes unten
    var list: [TodayEntry] {
        let cal = Calendar.current
        func minute(_ d: Date) -> Int { cal.component(.hour, from: d) * 60 + cal.component(.minute, from: d) }
        func clock(_ m: Int) -> String { "\(m / 60):" + (m % 60 < 10 ? "0" : "") + "\(m % 60)" }
        var out = planned.map { s in
            TodayEntry(id: s.id.uuidString, title: s.title, note: s.minute.map(clock) ?? "", at: s.minute ?? 0, done: s.isDone(date), late: false, color: Tone.of(PlanArea(rawValue: s.area ?? "") ?? .haus), picture: s.picture, drawing: nil, habit: s.id, plan: nil, reminder: nil)
        }
        for t in todos where t.done || (t.due ?? date) < (cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: date)) ?? date) {
            let late = t.late(date)
            out.append(TodayEntry(id: t.id, title: t.title, note: late ? "überfällig" : t.hasTime ? t.due?.clock ?? "" : "", at: late ? -1 : t.hasTime ? t.due.map(minute) ?? 0 : 0, done: t.done, late: late, color: late ? Tone.pair(0xC8322B, 0xFF7D73) : Tone.of(PlanArea(rawValue: t.plan?.area ?? "") ?? .haus),
                                  picture: t.plan?.picture ?? PictureBook.match(t.title), drawing: t.plan?.drawing, habit: nil, plan: t.plan?.id, reminder: t.reminder))
        }
        return out.sorted { ($0.done ? 1 : 0, $0.at, $0.title) < ($1.done ? 1 : 0, $1.at, $1.title) }
    }
}
struct AgendaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "torque.agenda", provider: Moments()) { m in TodayFace(m: m).modifier(Stand(link: .open("home"))) }
            .configurationDisplayName("Heute").description("Streaks und Aufgaben abhaken, ohne die App zu öffnen.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}
private struct TodayFace: View {
    @Environment(\.widgetFamily) private var family
    var m: Moment
    var body: some View {
        let list = m.list, open = list.filter { !$0.done }.count
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                if let e = m.next { Text("\(e.start.clock) \(e.title)").widgetAccentable() }
                ForEach(list.filter { !$0.done }.prefix(m.next == nil ? 3 : 2)) { Text($0.title) }
                if open == 0 { Text("Alles erledigt") }
            }.font(.ui(14)).lineLimit(1).privacySensitive().frame(maxWidth: .infinity, alignment: .leading)
        default:
            let room = family == .systemLarge ? 7 : 3
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(family == .systemSmall ? (open == 0 ? "Fertig" : "\(open) offen") : m.date.weekday).font(.wide(family == .systemLarge ? 24 : 19)).foregroundStyle(Tone.paper)
                    Spacer(minLength: 4)
                    if family != .systemSmall { Text(m.next.map { "\($0.start.clock) \($0.title)" } ?? (open == 0 ? "alles erledigt" : "\(open) offen")).font(.ui(14)).foregroundStyle(Tone.quiet).lineLimit(1).privacySensitive() }
                }.padding(.bottom, family == .systemLarge ? 6 : 2)
                ForEach(list.prefix(room)) { row($0) }
                if list.isEmpty { Text(m.snapshot == nil ? "Öffne Timely einmal, dann steht hier dein Tag." : "Heute steht nichts an.").font(.ui(15)).foregroundStyle(Tone.quiet).padding(.top, 6) }
                Spacer(minLength: 0)
                if family == .systemLarge {
                    HStack(alignment: .bottom) { if list.count > room { Text("und \(list.count - room) weitere").font(.ui(14)).foregroundStyle(Tone.quiet) }; Spacer(); SlimeStill(mood: m.humor.mood, look: m.look).frame(width: 62, height: 66) }
                }
            }
        }
    }
    @ViewBuilder private func row(_ e: TodayEntry) -> some View {
        let small = family == .systemSmall
        let label = HStack(spacing: 10) {
            TapRing(done: e.done, color: e.color, size: small ? 20 : 23)
            Text(e.title).font(.ui(small ? 15 : 16)).foregroundStyle(e.done ? Tone.quiet : Tone.paper).strikethrough(e.done).lineLimit(1).privacySensitive()
            Spacer(minLength: 4)
            if !small {
                Text(e.note).font(.ui(14)).foregroundStyle(e.late ? e.color : Tone.quiet)
                if family == .systemLarge { PictureView(picture: e.picture, drawing: e.drawing).frame(width: 28, height: 28) }
            }
        }.frame(minHeight: small ? 32 : 36).contentShape(Rectangle())
        if let h = e.habit { Button(intent: ToggleHabitIntent(habit: h)) { label }.buttonStyle(.plain).accessibilityLabel(say(e)) }
        else if let p = e.plan { Button(intent: TogglePlanIntent(item: p)) { label }.buttonStyle(.plain).accessibilityLabel(say(e)) }
        else if let r = e.reminder { Button(intent: FinishReminderIntent(reminder: r)) { label }.buttonStyle(.plain).accessibilityLabel(say(e)) }
        else { label }
    }
    private func say(_ e: TodayEntry) -> String { "\(e.title), \(e.done ? "erledigt" : e.late ? "überfällig" : "offen")" }
}

// MARK: Streaks

struct StreakWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "torque.streaks", provider: Moments()) { m in StreakFace(m: m).modifier(Stand(link: .open("habits"))) }
            .configurationDisplayName("Streaks").description("Deine Woche in Kreuzen. Heute abhaken geht direkt hier.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular])
    }
}
private struct StreakFace: View {
    @Environment(\.widgetFamily) private var family
    var m: Moment
    private var week: [Date] {
        let cal = Calendar.current, day = cal.startOfDay(for: m.date)
        return (0..<7).compactMap { cal.date(byAdding: .day, value: 1 - HabitLogic.weekday(day) + $0, to: day) }
    }
    var body: some View {
        if family == .accessoryCircular {
            Gauge(value: Double(m.crosses), in: 0...Double(max(1, m.planned.count))) { Image(systemName: "xmark") } currentValueLabel: { Text(m.snapshot == nil ? "?" : "\(m.crosses)/\(m.planned.count)").font(.ui(14)) }
                .gaugeStyle(.accessoryCircularCapacity).widgetAccentable().accessibilityLabel("Streaks, \(m.crosses) von \(m.planned.count) erledigt")
        } else if m.snapshot == nil { hint("Öffne Timely einmal", "Bleibt es hier leer, trennt deine Signatur Widget und App.") }
        else if m.streaks.isEmpty { hint("Noch kein Streak", "Sag Slimely, was du durchhalten willst.") }
        else if family == .systemSmall {
            if let s = m.planned.first ?? m.streaks.first {
                Button(intent: ToggleHabitIntent(habit: s.id)) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .top) { Text("\(s.count(m.date))").font(.wide(42, .largeTitle)).foregroundStyle(Tone.paper).contentTransition(.numericText()); Spacer(); PictureView(picture: s.picture).frame(width: 48, height: 48) }
                        Spacer(minLength: 0)
                        Text(s.title).font(.ui(16)).foregroundStyle(Tone.paper).lineLimit(2)
                        HStack(spacing: 8) { TapRing(done: s.isDone(m.date), color: color(s), size: 22); Text(s.isDone(m.date) ? "heute drin" : "heute offen").font(.ui(13)).foregroundStyle(Tone.quiet) }.padding(.top, 4)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("\(s.title), \(s.count(m.date)) in Folge, heute \(s.isDone(m.date) ? "erledigt" : "offen")")
            }
        } else {
            let today = Calendar.current.startOfDay(for: m.date), days = week
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow { Color.clear.frame(width: 96, height: 1); ForEach(days, id: \.self) { d in Text(["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"][HabitLogic.weekday(d) - 1]).font(.ui(13)).foregroundStyle(d == today ? Tone.paper : Tone.quiet).frame(maxWidth: .infinity) } }
                ForEach((m.planned + m.streaks.filter { !$0.planned(m.date) }).prefix(family == .systemLarge ? 7 : 3)) { s in
                    GridRow {
                        Text(s.title).font(.ui(15)).foregroundStyle(Tone.paper).lineLimit(1).frame(width: 96, alignment: .leading)
                        ForEach(days, id: \.self) { d in
                            if d == today { Button(intent: ToggleHabitIntent(habit: s.id)) { cell(s, d).background(Tone.faint.opacity(0.6)) }.buttonStyle(.plain).accessibilityLabel("\(s.title) heute, \(s.isDone(d) ? "erledigt" : "offen")") } else { cell(s, d) }
                        }
                    }
                }
            }.frame(maxHeight: .infinity, alignment: .top)
        }
    }
    private func color(_ s: OutsideSnapshot.Streak) -> Color { Tone.of(PlanArea(rawValue: s.area ?? "") ?? .haus) }
    private func cell(_ s: OutsideSnapshot.Streak, _ d: Date) -> some View {
        ZStack {
            if s.isDone(d) { Cross(color: color(s), seed: Int(d.timeIntervalSinceReferenceDate / 86_400) + s.title.count).frame(width: 25, height: 25) }
            else if s.planned(d) { Circle().fill(Tone.quiet.opacity(0.6)).frame(width: 5, height: 5) }
        }.frame(maxWidth: .infinity, minHeight: 35).contentShape(Rectangle())
    }
    private func hint(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) { SlimeStill(mood: .calm, look: m.look).frame(width: 52, height: 56); Spacer(minLength: 0); Text(title).font(.wide(17, .headline)).foregroundStyle(Tone.paper); Text(text).font(.ui(13)).foregroundStyle(Tone.quiet) }.minimumScaleFactor(0.75).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// MARK: Einsprechen

struct KeysWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "torque.keys", provider: Moments(limit: 3)) { m in KeysFace(m: m).modifier(Stand(link: .note)) }
            .configurationDisplayName("Einsprechen").description("Einmal tippen, reinsprechen, Slimely trägt ein.")
            .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}
private struct KeysFace: View {
    @Environment(\.widgetFamily) private var family
    var m: Moment
    var body: some View {
        if family == .accessoryCircular { ZStack { AccessoryWidgetBackground(); Image(systemName: "mic.fill").font(.system(size: 22, weight: .semibold)).widgetAccentable() }.accessibilityLabel("Einsprechen") } else {
            VStack(alignment: .leading, spacing: 0) {
                SlimeStill(mood: .calm, look: m.look).frame(width: 82, height: 88).overlay(alignment: .bottomTrailing) { Image(systemName: "mic.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Tone.ground).frame(width: 34, height: 34).background(Tone.paper, in: Circle()).offset(x: 8) }
                Spacer(minLength: 4)
                Text("Sprich los").font(.wide(17, .headline)).foregroundStyle(Tone.paper)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).accessibilityElement(children: .ignore).accessibilityLabel("Einsprechen").accessibilityAddTraits(.isButton)
        }
    }
}

/// Weiß oder schwarz wie die App
struct Stand: ViewModifier {
    var link: TorqueLink
    func body(content: Content) -> some View { content.widgetURL(link.url).containerBackground(for: .widget) { Tone.ground } }
}
