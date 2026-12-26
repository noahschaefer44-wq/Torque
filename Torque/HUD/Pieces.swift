import SwiftUI

/// Slimely an der Stelle, an der er zuhört, denkt und spricht
struct SlimeSlot: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        SlimeView(mood: c.state == .alert ? .sulky : .calm, level: { c.state == .listening ? c.listener.level : c.speaker.level }, talking: c.state == .speaking || c.state == .listening).padding(4)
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
        .task(id: end) {
            let left = end.timeIntervalSinceNow
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            if !Task.isCancelled { c.stopFocus(done: true) }
        }
    }
}
