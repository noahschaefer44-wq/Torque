import SwiftUI

/// Platzhalter, zu dem der Partikelkern fliegt. Es gibt nur einen Kern, er zieht zwischen den Screens um.
struct CoreSlot: View {
    @Environment(Conductor.self) private var c
    var active: Bool
    var fill: CGFloat = 0.40      // Radius im Verhältnis zur Slotbreite
    @State private var frame = CGRect.zero

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0; report() }
            .onChange(of: active) { report() }
            .accessibilityHidden(true)
    }
    private func report() {
        guard active, frame.width > 0 else { return }
        c.driver.place(center: CGPoint(x: frame.midX, y: frame.midY), radius: frame.width * fill, in: UIScreen.main.bounds.size)
    }
}

/// Eine Eckenform für alles, was eine Fläche hat. `cut` ist die Stufe: Feld 8, Knopf 10, Karte 14.
struct Plate: InsettableShape {
    var cut: CGFloat = 14
    var inset: CGFloat = 0
    func inset(by amount: CGFloat) -> Plate { var p = self; p.inset += amount; return p }
    func path(in rect: CGRect) -> Path {
        let radius = max(3, cut * 1.45 - inset)
        return RoundedRectangle(cornerRadius: min(radius, min(rect.width, rect.height) / 2), style: .continuous).path(in: rect.insetBy(dx: inset, dy: inset))
    }
}

/// Karte. Farbe bekommt nur, was auf eine Entscheidung wartet.
struct PlateStyle: ViewModifier {
    @Environment(\.accent) private var accent
    var strong: Bool
    func body(content: Content) -> some View {
        content
            .background { Plate().fill(Ink.plate) }
            .overlay { Plate().strokeBorder(strong ? accent.opacity(0.35) : Ink.line, lineWidth: 1).allowsHitTesting(false) }
    }
}
extension View {
    func plate(strong: Bool = false) -> some View { modifier(PlateStyle(strong: strong)) }
    /// Zeilen steigen kurz gestaffelt auf. Höchstens acht Stufen, damit nichts warten muss.
    func rise(_ index: Int) -> some View { modifier(Rise(index: min(index, 8))) }
}

struct Rise: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var calm
    var index: Int
    @State private var on = false
    func body(content: Content) -> some View {
        content
            .opacity(on ? 1 : 0)
            .offset(y: on || calm ? 0 : 12)
            .blur(radius: on || calm ? 0 : 4)
            .animation(.torque.delay(calm ? 0 : Double(index) * 0.045), value: on)
            .onAppear { on = true }
    }
}

/// Buchstaben schärfen sich nacheinander ein. Kein Zeichensalat, das Layout bleibt stehen.
struct EmergeRenderer: TextRenderer, Animatable {
    var progress: Double
    var animatableData: Double { get { progress } set { progress = newValue } }
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let slices = layout.flatMap { line in line.flatMap { run in Array(run) } }
        let n = Double(max(slices.count, 1))
        for (i, slice) in slices.enumerated() {
            let start = Double(i) / n * 0.6
            let t = min(1, max(0, (progress - start) / 0.4))
            guard t > 0 else { continue }
            var copy = context
            copy.opacity = t
            if t < 1 {
                copy.addFilter(.blur(radius: (1 - t) * 8))
                copy.translateBy(x: (1 - t) * 10, y: 0)
            }
            copy.draw(slice)
        }
    }
}
struct Emerge: View {
    @Environment(\.accessibilityReduceMotion) private var calm
    var text: String
    var font: Font
    init(_ text: String, font: Font) { self.text = text; self.font = font }
    @State private var progress = 0.0
    var body: some View {
        Text(text).font(font)
            .textRenderer(EmergeRenderer(progress: progress))
            .onAppear { play() }
            .onChange(of: text) { progress = 0; play() }
    }
    private func play() { withAnimation(calm ? .quick : .easeOut(duration: 0.8)) { progress = 1 } }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.quick, value: configuration.isPressed)
    }
}

/// Weiß heißt: das ist der nächste Schritt. Alles andere bleibt Glas.
struct ActionButton: View {
    var title: String
    var icon: String?
    var filled = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.ui(15, .medium)) }
                Text(title).font(.ui(15, .semibold))
            }
            .padding(.horizontal, 16).frame(minHeight: 44)
            .foregroundStyle(filled ? Color.black : Ink.primary)
            .modifier(ButtonFace(filled: filled))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
    }
}
struct ButtonFace: ViewModifier {
    var filled: Bool
    func body(content: Content) -> some View {
        if filled { content.background(Color.white, in: Capsule()) } else { content.glassEffect(.regular.interactive(), in: .capsule) }
    }
}

/// Der Tag als Ring um den Kern: 24 Stunden, Termine als Bögen, Zeiger auf jetzt.
struct DayRing: View {
    @Environment(\.accent) private var accent
    var events: [DayEvent]
    var shown: Bool
    @State private var sweep = 0.0

    var body: some View {
        TimelineView(.everyMinute) { tl in
            RingCanvas(events: events, now: tl.date, sweep: sweep, accent: accent)
        }
        .onAppear { update() }
        .onChange(of: shown) { update() }
        .accessibilityElement()
        .accessibilityLabel(events.isEmpty ? "Heute keine Termine" : "Heute \(events.count) Termine")
    }
    private func update() { withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: shown ? 1.4 : 0.35)) { sweep = shown ? 1 : 0 } }
}

private struct RingCanvas: View, Animatable {
    var events: [DayEvent]
    var now: Date
    var sweep: Double
    var accent: Color
    var animatableData: Double { get { sweep } set { sweep = newValue } }

    private func fraction(_ d: Date) -> Double {
        let start = Calendar.current.startOfDay(for: now)
        return min(1, max(0, d.timeIntervalSince(start) / 86_400))
    }
    var body: some View {
        Canvas { g, size in
            let mid = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = min(size.width, size.height) / 2 - 18
            func at(_ f: Double, _ radius: CGFloat) -> CGPoint {
                let a = f * 2 * .pi - .pi / 2
                return CGPoint(x: mid.x + cos(a) * radius, y: mid.y + sin(a) * radius)
            }
            let nowF = fraction(now)
            var past = Path(), ahead = Path()
            for i in 0..<96 {
                let f = Double(i) / 96
                guard f <= sweep else { break }
                let len: CGFloat = i % 24 == 0 ? 12 : (i % 4 == 0 ? 8 : 4)
                var line = Path()
                line.move(to: at(f, r)); line.addLine(to: at(f, r - len))
                if f < nowF { past.addPath(line) } else { ahead.addPath(line) }
            }
            g.stroke(past, with: .color(.white.opacity(0.22)), lineWidth: 1)
            g.stroke(ahead, with: .color(.white.opacity(0.62)), lineWidth: 1)
            for h in [0, 6, 12, 18] where Double(h) / 24 <= sweep {
                g.draw(Text("\(h)").font(.wide(11)).foregroundStyle(Ink.secondary), at: at(Double(h) / 24, r + 11))
            }
            for e in events where !e.isAllDay {
                let from = fraction(e.start), to = min(max(fraction(e.end), from + 0.006), sweep)
                guard to > from else { continue }
                var arc = Path()
                arc.addArc(center: mid, radius: r - 18, startAngle: .degrees(from * 360 - 90), endAngle: .degrees(to * 360 - 90), clockwise: false)
                g.stroke(arc, with: .color(e.end < now ? .white.opacity(0.28) : accent), style: StrokeStyle(lineWidth: 5, lineCap: .butt))
            }
            let f = min(nowF, sweep)
            var hand = Path()
            hand.move(to: at(f, r - 26)); hand.addLine(to: at(f, r + 3))
            g.stroke(hand, with: .color(.white), lineWidth: 2)
        }
    }
}

/// Echte Pegelkurve der Aufnahme.
struct LevelTrace: View {
    @Environment(\.accent) private var accent
    var level: () -> Float
    @State private var history: [CGFloat] = Array(repeating: 0, count: 64)
    var body: some View {
        Canvas { g, size in
            let step = size.width / CGFloat(history.count)
            var p = Path()
            for (i, v) in history.enumerated() {
                let h = max(2, v * size.height)
                p.addRect(CGRect(x: CGFloat(i) * step, y: (size.height - h) / 2, width: max(1.5, step * 0.45), height: h))
            }
            g.fill(p, with: .color(accent))
        }
        .task {
            while !Task.isCancelled {
                history.removeFirst(); history.append(CGFloat(level()))
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Fokuszeit als aufgezogene Feder: Der Bogen läuft mit der echten Restzeit ab.
struct FocusRing: View {
    @Environment(\.accent) private var accent
    var end: Date
    var length: TimeInterval
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { t in
            let left = min(1, max(0, end.timeIntervalSince(t.date) / length))
            Canvas { g, size in
                let mid = CGPoint(x: size.width / 2, y: size.height / 2), r = min(size.width, size.height) / 2 - 26
                for i in 0..<120 {
                    let f = Double(i) / 120, a = f * 2 * .pi - .pi / 2, on = f < left
                    var p = Path()
                    p.move(to: CGPoint(x: mid.x + cos(a) * r, y: mid.y + sin(a) * r))
                    p.addLine(to: CGPoint(x: mid.x + cos(a) * (r - (on ? 16 : 5)), y: mid.y + sin(a) * (r - (on ? 16 : 5))))
                    g.stroke(p, with: .color(on ? accent : .white.opacity(0.2)), lineWidth: on ? 2 : 1)
                }
            }
        }.accessibilityHidden(true)
    }
}
struct FocusClock: View {
    @Environment(Conductor.self) private var c
    var end: Date
    var body: some View {
        VStack(spacing: 16) {
            Text(timerInterval: Date()...max(end, Date()), countsDown: true).font(.wide(48, .semibold)).monospacedDigit().foregroundStyle(Ink.primary).multilineTextAlignment(.center)
            ActionButton(title: "Beenden") { c.stopFocus(done: false) }
        }
        .task(id: end) {
            let left = end.timeIntervalSinceNow
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            if !Task.isCancelled { c.stopFocus(done: true) }
        }
    }
}

/// Stimmung der letzten 30 Tage. Tage ohne Angabe bleiben leer.
struct MoodStrip: View {
    @Environment(\.accent) private var accent
    var entries: [JournalEntry]
    private var days: [Double?] {
        let cal = Calendar.current, today = cal.startOfDay(for: Date())
        let byDay = Dictionary(grouping: entries.filter { $0.mood > 0 }) { cal.startOfDay(for: $0.date) }
        return (0..<30).map { i in
            guard let d = cal.date(byAdding: .day, value: i - 29, to: today), let l = byDay[d] else { return nil }
            return Double(l.reduce(0) { $0 + $1.mood }) / Double(l.count)
        }
    }
    var body: some View {
        let days = days
        VStack(alignment: .leading, spacing: 8) {
            Canvas { g, s in
                let step = s.width / 30
                for (i, m) in days.enumerated() {
                    let x = CGFloat(i) * step
                    if let m { let h = s.height * CGFloat(m / 5); g.fill(Path(CGRect(x: x, y: s.height - h, width: step * 0.6, height: h)), with: .color(accent.opacity(0.35 + m * 0.13))) }
                    else { g.fill(Path(CGRect(x: x, y: s.height - 2, width: step * 0.6, height: 2)), with: .color(.white.opacity(0.2))) }
                }
            }.frame(height: 48)
            Text("Stimmung, letzte 30 Tage").font(.small).foregroundStyle(Ink.muted)
        }.accessibilityElement(children: .combine)
    }
}
