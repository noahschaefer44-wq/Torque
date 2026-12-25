import AppIntents
import SwiftUI
import TorqueCore
import WidgetKit

// MARK: Nächster Termin

struct NextWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "torque.next", provider: Moments()) { m in NextFace(m: m).modifier(Stand(link: .open("day"))) }
            .configurationDisplayName("Nächster Termin").description("Was als Nächstes kommt und wie lange noch.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}
private struct NextFace: View {
    @Environment(\.widgetFamily) private var family
    var m: Moment
    /// Bild zum Termin, sonst Slimely
    @ViewBuilder private var picture: some View { if let e = m.next, let p = PictureBook.match(e.title) { PictureView(picture: p) } else { SlimeStill(mood: m.humor.mood, look: m.look) } }
    var body: some View {
        switch family {
        case .accessoryInline:
            if let e = m.next { Text("\(e.start.clock) \(e.title)") } else { Text(m.calendar ? "Heute frei" : "Timely: Kalender fehlt") }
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
                picture.frame(width: 104, height: 104)
                VStack(alignment: .leading, spacing: 2) {
                    words(time: 40)
                    if let a = m.after { Text("Danach \(a.start.clock) \(a.title)").font(.ui(13)).foregroundStyle(Tone.quiet).lineLimit(1).padding(.top, 6) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        default:
            VStack(alignment: .leading, spacing: 2) { Spacer(minLength: 0); words(time: 32) }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .background(alignment: .topTrailing) { picture.frame(width: 62, height: 62) }
        }
    }
    private var rest: String { m.tomorrow.map { "Morgen \($0.start.clock) \($0.title)" } ?? (m.calendar ? "Morgen auch nichts" : "Erlaub den Kalender in Timely") }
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
            g.stroke(Path { $0.move(to: point(now, r - w * 1.1)); $0.addLine(to: point(now, r + w * 0.55)) }, with: .color(Tone.paper), style: StrokeStyle(lineWidth: max(2, full * 0.03), lineCap: .round))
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
