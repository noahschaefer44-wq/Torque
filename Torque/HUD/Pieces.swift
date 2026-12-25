import SwiftUI

/// Platz des Kerns auf einer Seite. Es gibt nur einen Kern, er zieht zwischen den Plätzen um und verwandelt sich dabei.
struct CoreSlot: View {
    @Environment(Conductor.self) private var c
    var module: Module
    var fill: CGFloat = 0.42      // Radius im Verhältnis zur kürzeren Seite
    var body: some View {
        // Im ruhigen Design gibt es keinen Kern, dort sitzt Slimely
        if AppDesign.calm {
            SlimeView(mood: c.state == .alert ? .sulky : .calm, level: { c.speaker.level }, talking: c.state == .speaking).padding(4)
        } else { gauge }
    }
    private var gauge: some View {
        Color.clear
            // Im Raum der eigenen Seite gemessen, damit der Kern beim Wischen nicht seitlich wegläuft
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("page")) } action: { f in
                guard f.width > 0 else { return }
                c.driver.slots[module] = CoreDriver.Slot(center: CGPoint(x: f.midX, y: f.midY), radius: min(f.width, f.height) * fill)
            }
            .accessibilityHidden(true)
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
            .onChange(of: text) { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { progress = 0 }; play() }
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
                Text(title).font(.ui(15, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 20).frame(minHeight: 48)
            .foregroundStyle(filled ? Ink.onLight : Ink.primary)
            .modifier(ButtonFace(filled: filled))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
    }
}
struct ButtonFace: ViewModifier {
    var filled: Bool
    func body(content: Content) -> some View {
        if filled { content.background(Ink.primary, in: Capsule()) } else { content.glassEffect(.regular.interactive(), in: .capsule) }
    }
}

struct FocusClock: View {
    @Environment(Conductor.self) private var c
    var end: Date
    var body: some View {
        Text(timerInterval: Date()...max(end, Date()), countsDown: true).font(.wide(44, .semibold)).monospacedDigit().foregroundStyle(Ink.primary).multilineTextAlignment(.center)
            .padding(34)
            // Dunkle Mitte, damit die Zeit nicht in der hellen Spirale verschwindet
            .background { Circle().fill(RadialGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.94), location: 0.66), .init(color: .clear, location: 1)], center: .center, startRadius: 0, endRadius: 128)).frame(width: 256, height: 256) }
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
                    else { g.fill(Path(CGRect(x: x, y: s.height - 2, width: step * 0.6, height: 2)), with: .color(Ink.primary.opacity(0.2))) }
                }
            }.frame(height: 48)
            Text("Stimmung, letzte 30 Tage").font(.small).foregroundStyle(Ink.muted)
        }.accessibilityElement(children: .combine)
    }
}
