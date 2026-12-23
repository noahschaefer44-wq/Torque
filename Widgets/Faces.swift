import AppIntents
import SwiftUI
import TorqueCore
import WidgetKit

// MARK: Nächster Termin

struct NextWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "torque.next", provider: Moments()) { m in NextFace(m: m).modifier(Stand(link: .open("day"))) }
            .configurationDisplayName("Nächster Termin").description("Der Kern zeigt zur Stunde, zu der du los musst.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}
private struct NextFace: View {
    @Environment(\.widgetFamily) private var family
    var m: Moment
    private var aim: Double? { m.next.map { fraction($0.start) } }
    private var heat: Double { m.next.map { max(0.15, 1 - max(0, $0.start.timeIntervalSince(m.date)) / (6 * 3600)) } ?? 0.1 }
    var body: some View {
        switch family {
        case .accessoryInline:
            if let e = m.next { Text("\(e.start.clock) \(e.title)") } else { Text(m.calendar ? "Heute frei" : "Torque: Kalender fehlt") }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                if let e = m.next {
                    Text(e.start.clock).font(.wide(22)).widgetAccentable()
                    Text(e.title).font(.ui(15)).lineLimit(1).privacySensitive()
                    distance(e).font(.ui(13)).opacity(0.7)
                } else { Text(m.calendar ? "Heute frei" : "Kein Zugriff").font(.wide(18)).widgetAccentable(); Text(rest).font(.ui(14)).lineLimit(2).privacySensitive() }
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .systemMedium:
            HStack(spacing: 18) {
                CoreSketch(aim: aim, heat: heat, accent: m.accent).aspectRatio(1, contentMode: .fit).scaleEffect(1.12).widgetAccentable()
                VStack(alignment: .leading, spacing: 2) {
                    words(time: 40)
                    if let a = m.after { Text("Danach \(a.start.clock) \(a.title)").font(.ui(13)).foregroundStyle(Tone.quiet).lineLimit(1).padding(.top, 6) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        default:
            VStack(alignment: .leading, spacing: 2) { Spacer(minLength: 0); words(time: 32) }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .background(alignment: .topTrailing) { CoreSketch(aim: aim, heat: heat, accent: m.accent).frame(width: 124, height: 124).offset(x: 34, y: -40).widgetAccentable() }
        }
    }
    private var rest: String { m.tomorrow.map { "Morgen \($0.start.clock) \($0.title)" } ?? (m.calendar ? "Morgen auch nichts" : "Erlaub den Kalender in Torque") }
    @ViewBuilder private func words(time: CGFloat) -> some View {
        if let e = m.next {
            Text(e.start.clock).font(.wide(time, .largeTitle)).foregroundStyle(Tone.paper).minimumScaleFactor(0.7).lineLimit(1)
            Text(e.title).font(.ui(16)).foregroundStyle(Tone.paper).lineLimit(2).minimumScaleFactor(0.85).privacySensitive()
            HStack(spacing: 4) {
                distance(e).foregroundStyle(m.accent).widgetAccentable()
                if family == .systemMedium, !e.location.isEmpty { Text(e.location).foregroundStyle(Tone.quiet) }
            }.font(.ui(13)).lineLimit(1)
        } else {
            Text(m.calendar ? "Frei" : "Kein Zugriff").font(.wide(m.calendar ? time : 20, .largeTitle)).foregroundStyle(Tone.paper)
            Text(rest).font(.ui(14)).foregroundStyle(Tone.quiet).lineLimit(3).privacySensitive()
        }
    }
    /// Zählt selbst weiter, ohne dass iOS das Widget neu zeichnet.
    @ViewBuilder private func distance(_ e: DayEvent) -> some View {
        if e.start > m.date { Text("in \(Text(e.start, style: .relative))") } else { Text("bis \(e.end.clock)") }
    }
}
func fraction(_ d: Date) -> Double { d.timeIntervalSince(Calendar.current.startOfDay(for: d)) / 86_400 }

// MARK: Tagesring

struct RingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "torque.ring", provider: Moments()) { m in RingFace(m: m).modifier(Stand(link: .open("day"))) }
            .configurationDisplayName("Tagesring").description("24 Stunden im Kreis. Was leuchtet, ist verplant.")
            .supportedFamilies([.systemSmall, .systemLarge, .accessoryCircular])
    }
}
private struct DayRing: View {
    var m: Moment
    var width = 0.13          // Strichstärke im Verhältnis zum Radius
    var body: some View {
        Canvas { g, size in
            let midX = Double(size.width) / 2, midY = Double(size.height) / 2, full = min(midX, midY), w = full * width, r = full - w / 2 - 1, mid = CGPoint(x: midX, y: midY)
            func arc(_ a: Double, _ b: Double) -> Path { Path { $0.addArc(center: mid, radius: r, startAngle: .degrees(a * 360 - 90), endAngle: .degrees(b * 360 - 90), clockwise: false) } }
            func point(_ f: Double, _ r: Double) -> CGPoint { let a: Double = (f - 0.25) * 2 * .pi; return CGPoint(x: midX + cos(a) * r, y: midY + sin(a) * r) }
            g.stroke(arc(0, 1), with: .color(Tone.paper.opacity(0.20)), lineWidth: w * 0.42)
            for h in 0..<24 {
                let big = h % 6 == 0
                let turn = Double(h) / 24, inner: Double = r - w * (big ? 1.5 : 1.05)
                g.stroke(Path { $0.move(to: point(turn, r - w * 0.75)); $0.addLine(to: point(turn, inner)) }, with: .color(Tone.paper.opacity(big ? 0.7 : 0.3)), lineWidth: big ? 1.6 : 1)
            }
            let day = Calendar.current.startOfDay(for: m.date)
            for e in m.today {
                let a = max(0, e.start.timeIntervalSince(day) / 86_400), b = min(1, max(a + 0.014, e.end.timeIntervalSince(day) / 86_400))
                g.stroke(arc(a, b), with: .color(m.accent.opacity(e.end < m.date ? 0.38 : 1)), style: StrokeStyle(lineWidth: w, lineCap: .butt))
            }
            let now = fraction(m.date)
            g.stroke(Path { $0.move(to: point(now, r - w * 1.1)); $0.addLine(to: point(now, r + w * 0.55)) }, with: .color(.white), style: StrokeStyle(lineWidth: max(2, full * 0.03), lineCap: .round))
        }.accessibilityHidden(true)
    }
}
private struct RingFace: View {
    @Environment(\.widgetFamily) private var family
    var m: Moment
    private var middle: (String, String) {
        guard m.calendar else { return ("?", "Kalender fehlt") }
        guard let e = m.next else { return ("Frei", m.tomorrow.map { "morgen \($0.start.clock)" } ?? "") }
        return e.start > m.date ? (e.start.clock, e.title) : (e.end.clock, "Ende \(e.title)")
    }
    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                DayRing(m: m, width: 0.2).padding(1).widgetAccentable()
                Text(middle.0).font(.ui(13)).minimumScaleFactor(0.7).lineLimit(1).padding(.horizontal, 14)
            }.accessibilityElement(children: .ignore).accessibilityLabel("Tagesring, \(middle.0) \(middle.1)")
        case .systemLarge:
            VStack(spacing: 14) {
                ring(34, 15).frame(maxHeight: .infinity)
                VStack(spacing: 6) {
                    let rows = Array(m.today.filter { $0.end > m.date }.prefix(3))
                    ForEach(rows) { e in
                        HStack(spacing: 12) {
                            Text(e.start.clock).font(.wide(15, .subheadline)).foregroundStyle(e.start <= m.date ? m.accent : Tone.quiet).frame(width: 56, alignment: .leading)
                            Text(e.title).font(.ui(16)).foregroundStyle(Tone.paper).lineLimit(1).privacySensitive()
                            Spacer(minLength: 0)
                        }
                    }
                    if rows.isEmpty { Text(m.tomorrow.map { "Morgen \($0.start.clock) \($0.title)" } ?? "Heute kommt nichts mehr").font(.ui(16)).foregroundStyle(Tone.quiet).frame(maxWidth: .infinity, alignment: .leading) }
                }
            }
        default: ring(24, 12)
        }
    }
    private func ring(_ big: CGFloat, _ small: CGFloat) -> some View {
        ZStack {
            DayRing(m: m).aspectRatio(1, contentMode: .fit).widgetAccentable()
            VStack(spacing: 0) {
                Text(middle.0).font(.wide(big, .title)).foregroundStyle(Tone.paper)
                Text(middle.1).font(.ui(small, .caption)).foregroundStyle(Tone.quiet).lineLimit(1).privacySensitive()
            }.minimumScaleFactor(0.7).frame(maxWidth: big * 4)
        }
    }
}

// MARK: Watt

struct WattWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "torque.watt", provider: Moments(limit: 7)) { m in WattFace(m: m).modifier(Stand(link: .listen)) }
            .configurationDisplayName("Watt").description("Er sieht deinen Tag und hat eine Meinung dazu. Antippen, um zu reden.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge]).contentMarginsDisabled()
    }
}
private struct WattFace: View {
    @Environment(\.widgetFamily) private var family
    var m: Moment
    var body: some View {
        let line = m.line, pose = WattPose(rawValue: line.pose) ?? .idle
        GeometryReader { g in
            switch family {
            case .systemMedium:
                HStack(alignment: .bottom, spacing: 0) {
                    figure(pose, g.size.height * 0.96)
                    Text(line.text).font(.wide(18, .headline)).lineSpacing(3).foregroundStyle(Tone.paper).minimumScaleFactor(0.7).privacySensitive()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.leading, 10).padding(.trailing, 18).padding(.vertical, 16)
                }
            case .systemLarge:
                VStack(alignment: .leading, spacing: 0) {
                    Text(line.text).font(.wide(24, .title2)).lineSpacing(4).foregroundStyle(Tone.paper).minimumScaleFactor(0.7).privacySensitive().padding(20)
                    Spacer(minLength: 0)
                    figure(pose, g.size.height * 0.66).frame(maxWidth: .infinity, alignment: .trailing)
                }
            default:
                // Kleine Fläche: er redet, sein Gesicht schaut von unten herein
                VStack(alignment: .leading, spacing: 0) {
                    Text(line.text).font(.ui(14)).foregroundStyle(Tone.paper).minimumScaleFactor(0.75).privacySensitive().padding([.horizontal, .top], 14)
                    Spacer(minLength: 4)
                    figure(pose, g.size.height * 0.92).frame(maxWidth: .infinity).frame(height: g.size.height * 0.5, alignment: .top).clipped()
                }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Watt sagt: \(line.text)")
    }
    @ViewBuilder private func figure(_ pose: WattPose, _ height: CGFloat) -> some View {
        if let i = WattPicture.make(pose, height: height, accent: m.accent, date: m.date) {
            Image(uiImage: i).resizable().widgetAccentedRenderingMode(.desaturated).aspectRatio(contentMode: .fit).frame(height: height)
        }
    }
}

// MARK: Serien

struct StreakWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "torque.streaks", provider: Moments()) { m in StreakFace(m: m).modifier(Stand(link: .open("habits"))) }
            .configurationDisplayName("Serien").description("Heute abhaken, ohne die App zu öffnen.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular])
    }
}
private struct StreakFace: View {
    @Environment(\.widgetFamily) private var family
    var m: Moment
    private var done: Int { m.planned.filter { $0.isDone(m.date) }.count }
    var body: some View {
        if family == .accessoryCircular {
            Gauge(value: Double(done), in: 0...Double(max(1, m.planned.count))) { Image(systemName: "checkmark") } currentValueLabel: { Text(m.snapshot == nil ? "?" : "\(done)/\(m.planned.count)").font(.ui(14)) }
                .gaugeStyle(.accessoryCircularCapacity).widgetAccentable().accessibilityLabel("Serien, \(done) von \(m.planned.count) erledigt")
        } else if m.snapshot == nil {
            hint("Öffne Torque einmal.", "Bleibt es hier leer, trennt deine Signatur Widget und App. Termine und Aufgaben gehen trotzdem.")
        } else if m.planned.isEmpty {
            hint(m.streaks.isEmpty ? "Noch keine Serie" : "Heute frei", m.streaks.isEmpty ? "Leg in Torque fest, was du durchhalten willst." : "Für heute ist keine Serie geplant.")
        } else if family == .systemSmall, let s = m.planned.first {
            Button(intent: ToggleHabitIntent(habit: s.id)) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Mark(done: s.isDone(m.date), accent: m.accent, size: 34); Spacer(); Text("\(done)/\(m.planned.count)").font(.ui(13)).foregroundStyle(Tone.quiet) }
                    Spacer(minLength: 0)
                    Text("\(s.count(m.date))").font(.wide(40, .largeTitle)).foregroundStyle(Tone.paper).contentTransition(.numericText())
                    Text(s.title).font(.ui(16)).foregroundStyle(Tone.paper).lineLimit(2)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("\(s.title), \(s.count(m.date)) in Folge, heute \(s.isDone(m.date) ? "erledigt" : "offen")")
        } else {
            VStack(spacing: 0) { ForEach(m.planned.prefix(family == .systemLarge ? 7 : 3)) { row($0) } }.frame(maxHeight: .infinity, alignment: .top)
        }
    }
    private func row(_ s: OutsideSnapshot.Streak) -> some View {
        Button(intent: ToggleHabitIntent(habit: s.id)) {
            HStack(spacing: 12) {
                Mark(done: s.isDone(m.date), accent: m.accent, size: 26)
                Text(s.title).font(.ui(16)).foregroundStyle(Tone.paper).lineLimit(1)
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    ForEach((0..<7).reversed(), id: \.self) { back in
                        let d = Calendar.current.date(byAdding: .day, value: -back, to: m.date) ?? m.date, hit = s.isDone(d), wanted = s.planned(d)
                        Capsule().fill(hit ? m.accent : Tone.paper.opacity(wanted ? 0.28 : 0.10)).frame(width: 5, height: hit ? 18 : wanted ? 10 : 4)
                    }
                }.frame(height: 18).widgetAccentable()
                Text("\(s.count(m.date))").font(.wide(17, .headline)).foregroundStyle(Tone.paper).frame(minWidth: 30, alignment: .trailing).contentTransition(.numericText())
            }.frame(maxWidth: .infinity, minHeight: 40, maxHeight: 46).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("\(s.title), \(s.count(m.date)) in Folge, heute \(s.isDone(m.date) ? "erledigt" : "offen")")
    }
}
/// Haken mit Form und Füllung, damit er auch ohne Farbe lesbar bleibt.
private struct Mark: View {
    var done: Bool, accent: Color, size: CGFloat
    var body: some View {
        ZStack {
            Circle().strokeBorder(done ? accent : Tone.quiet, lineWidth: 2)
            if done { Circle().fill(accent).padding(4); Image(systemName: "checkmark").font(.system(size: size * 0.38, weight: .black)).foregroundStyle(Tone.ink).blendMode(.destinationOut) }
        }.compositingGroup().frame(width: size, height: size).widgetAccentable()
    }
}
private func hint(_ title: String, _ text: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
        Spacer(minLength: 0)
        Text(title).font(.wide(18, .headline)).foregroundStyle(Tone.paper)
        Text(text).font(.ui(13)).foregroundStyle(Tone.quiet)
    }.minimumScaleFactor(0.75).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
}

// MARK: Lage

struct AgendaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "torque.agenda", provider: Moments()) { m in AgendaFace(m: m).modifier(Stand(link: .open("day"))) }
            .configurationDisplayName("Lage").description("Termine und offene Aufgaben. Erinnerungen hakst du hier ab.")
            .supportedFamilies([.systemMedium, .systemLarge, .accessoryRectangular])
    }
}
private struct AgendaFace: View {
    @Environment(\.widgetFamily) private var family
    var m: Moment
    private var coming: [DayEvent] { m.today.filter { $0.end > m.date } }
    var body: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                if let e = m.next { Text("\(e.start.clock) \(e.title)").widgetAccentable() } else { Text("Kein Termin mehr").widgetAccentable() }
                if let t = m.due.first { Text(t.title) } else { Text("Keine Aufgabe offen") }
                if m.due.count > 1 { Text("und \(m.due.count - 1) weitere").opacity(0.7) }
            }.font(.ui(14)).lineLimit(1).privacySensitive().frame(maxWidth: .infinity, alignment: .leading)
        case .systemLarge:
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(m.date.weekday).font(.wide(24)).foregroundStyle(Tone.paper)
                    Spacer()
                    Text(m.due.isEmpty ? "alles erledigt" : "\(m.due.count) offen").font(.ui(14)).foregroundStyle(m.due.contains { $0.late(m.date) } ? m.accent : Tone.quiet)
                }.padding(.bottom, 10)
                ForEach(coming.prefix(3)) { event($0, wide: true).padding(.vertical, 5) }
                if coming.isEmpty { Text(m.calendar ? "Heute kein Termin mehr" : "Erlaub den Kalender in Torque").font(.ui(15)).foregroundStyle(Tone.quiet).padding(.vertical, 5) }
                Rectangle().fill(Tone.faint).frame(height: 1).padding(.vertical, 8)
                ForEach(m.due.prefix(coming.count > 1 ? 4 : 5)) { todo($0) }
                if m.due.isEmpty { Text("Keine Aufgabe für heute").font(.ui(15)).foregroundStyle(Tone.quiet) }
                Spacer(minLength: 0)
            }
        default:
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(coming.prefix(3)) { event($0, wide: false) }
                    if coming.isEmpty { Text(m.calendar ? "Frei" : "Kein Zugriff").font(.wide(20)).foregroundStyle(Tone.paper); Text(m.tomorrow.map { "Morgen \($0.start.clock) \($0.title)" } ?? "Kein Termin").font(.ui(13)).foregroundStyle(Tone.quiet).lineLimit(2) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Rectangle().fill(Tone.faint).frame(width: 1)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(m.due.prefix(3)) { todo($0) }
                    if m.due.isEmpty { Text("Keine Aufgabe für heute").font(.ui(13)).foregroundStyle(Tone.quiet) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
    private func event(_ e: DayEvent, wide: Bool) -> some View {
        let l = wide ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        return l {
            Text(e.start.clock).font(.wide(wide ? 16 : 14, .subheadline)).foregroundStyle(e.start <= m.date ? m.accent : Tone.quiet).frame(width: wide ? 58 : nil, alignment: .leading)
            Text(e.title).font(.ui(wide ? 17 : 15)).foregroundStyle(Tone.paper).lineLimit(1).privacySensitive()
        }.accessibilityElement(children: .combine)
    }
    @ViewBuilder private func todo(_ t: Todo) -> some View {
        let label = HStack(spacing: 10) {
            if t.reminder != nil { Circle().strokeBorder(t.late(m.date) ? m.accent : Tone.quiet, lineWidth: 2).frame(width: 20, height: 20) } else { Circle().fill(Tone.quiet).frame(width: 5, height: 5).frame(width: 20) }
            Text(t.title).font(.ui(15)).foregroundStyle(t.late(m.date) ? m.accent : Tone.paper).lineLimit(1).privacySensitive()
            Spacer(minLength: 0)
        }.frame(minHeight: 38).contentShape(Rectangle())
        if let id = t.reminder { Button(intent: FinishReminderIntent(reminder: id)) { label }.buttonStyle(.plain).accessibilityLabel("\(t.title) abhaken\(t.late(m.date) ? ", überfällig" : "")") } else { label }
    }
}

// MARK: Tasten

struct KeysWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "torque.keys", provider: Moments()) { m in KeysFace(m: m).modifier(Stand(link: .note)) }
            .configurationDisplayName("Blitznotiz").description("Einmal tippen, reinsprechen, Watt sortiert ein.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
    }
}
private struct KeysFace: View {
    @Environment(\.widgetFamily) private var family
    var m: Moment
    var body: some View {
        switch family {
        case .accessoryCircular: ZStack { AccessoryWidgetBackground(); Image(systemName: "mic.fill").font(.system(size: 22, weight: .semibold)).widgetAccentable() }.accessibilityLabel("Blitznotiz einsprechen")
        case .systemMedium:
            HStack(spacing: 12) {
                note.frame(maxWidth: .infinity)
                VStack(spacing: 10) { small("Gespräch", "waveform", .talk); small("Tagebuch", "book.closed.fill", .journal) }.frame(maxWidth: .infinity)
            }
        default: note
        }
    }
    /// Sprechtaste wie am Funkgerät: runde Kappe mit geriffeltem Rand
    private var note: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Circle().strokeBorder(style: StrokeStyle(lineWidth: 5, dash: [2, 3.4])).foregroundStyle(m.accent.opacity(0.55))
                Circle().fill(m.accent).padding(9)
                Image(systemName: "mic.fill").font(.system(size: 26, weight: .semibold)).foregroundStyle(Tone.ink).blendMode(.destinationOut)
            }.compositingGroup().frame(width: 78, height: 78).widgetAccentable()
            Spacer(minLength: 6)
            Text("Sprich los").font(.wide(18, .headline)).foregroundStyle(Tone.paper)
            Text("Ich sortiere ein").font(.ui(13)).foregroundStyle(Tone.quiet)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).accessibilityElement(children: .ignore).accessibilityLabel("Blitznotiz einsprechen").accessibilityAddTraits(.isButton)
    }
    @ViewBuilder private func small(_ title: String, _ icon: String, _ link: TorqueLink) -> some View {
        if let url = link.url {
            Link(destination: url) {
                HStack(spacing: 10) { Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(m.accent).frame(width: 24).widgetAccentable(); Text(title).font(.ui(16)).foregroundStyle(Tone.paper).lineLimit(1).minimumScaleFactor(0.8); Spacer(minLength: 0) }
                    .padding(.horizontal, 12).frame(maxHeight: .infinity).background(Tone.paper.opacity(0.09), in: .rect(cornerRadius: 14, style: .continuous))
            }
        }
    }
}

// MARK: Rahmen

/// Schwarz wie die App. In getönter und klarer Darstellung nimmt iOS den Grund weg und legt Glas darunter.
private struct Stand: ViewModifier {
    var link: TorqueLink
    func body(content: Content) -> some View { content.widgetURL(link.url).containerBackground(for: .widget) { Color.black } }
}
