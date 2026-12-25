import SwiftUI

// Bedienteile eines alten Funkgeräts. Jedes ist auch mit VoiceOver und ohne feine Bewegung bedienbar.

/// Frontplatte aus dunklem Lack mit zwei Schrauben. Der Titel ist eingraviert.
struct Panel<V: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder var content: V
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack(spacing: 10) {
                    if !AppDesign.calm { Screw(turn: 24) }
                    Text(title).font(.wide(17, .semibold)).foregroundStyle(Ink.primary)
                    Spacer()
                    if !AppDesign.calm { Screw(turn: -38) }
                }.padding(.bottom, note == nil ? 10 : 4)
                if let note { Text(note).font(.small).foregroundStyle(Ink.secondary).padding(.bottom, 12) }
            }
            content
        }
        .padding(16)
        .background {
            if AppDesign.calm { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Ink.plate) } else {
                Plate(cut: 12).fill(LinearGradient(colors: [Color(red: 0.115, green: 0.098, blue: 0.08), Color(red: 0.07, green: 0.058, blue: 0.046)], startPoint: .top, endPoint: .bottom))
                Plate(cut: 12).strokeBorder(LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
        }
    }
}
struct Screw: View {
    var turn: Double
    var body: some View {
        Circle().fill(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay { Capsule().fill(.black.opacity(0.75)).frame(width: 8, height: 1.5).rotationEffect(.degrees(turn)) }
            .frame(width: 10, height: 10).accessibilityHidden(true)
    }
}
/// Glimmlampe
struct Lamp: View {
    @Environment(\.accent) private var accent
    var on: Bool
    var color: Color?
    var body: some View {
        if AppDesign.calm { Circle().fill(on ? (color ?? accent) : Ink.line).frame(width: 9, height: 9).animation(.quick, value: on).accessibilityHidden(true) } else { bulb }
    }
    @ViewBuilder private var bulb: some View {
        let c = color ?? accent
        Circle().fill(on ? AnyShapeStyle(RadialGradient(colors: [.white, c, c.opacity(0.6)], center: .init(x: 0.4, y: 0.35), startRadius: 0, endRadius: 6)) : AnyShapeStyle(Color.white.opacity(0.10)))
            .overlay { Circle().strokeBorder(.black.opacity(0.6), lineWidth: 1) }
            .background { Circle().fill(c.opacity(on ? 0.45 : 0)).blur(radius: 6).scaleEffect(1.7) }
            .frame(width: 11, height: 11).animation(.quick, value: on).accessibilityHidden(true)
    }
}

/// Kippschalter mit Lampe. Der Hebel fällt um, die Lampe geht an.
struct FlipStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        if AppDesign.calm {
            Toggle(isOn: configuration.$isOn) { configuration.label.font(.read).foregroundStyle(Ink.primary) }.toggleStyle(.switch).tint(Tint.green).frame(minHeight: 48)
        } else { lever(configuration) }
    }
    private func lever(_ configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 14) {
                Lamp(on: configuration.isOn)
                configuration.label.font(.read).foregroundStyle(Ink.primary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Lever(on: configuration.isOn)
            }.frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .medium, intensity: 0.8), trigger: configuration.isOn)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
extension ToggleStyle where Self == FlipStyle { static var flip: FlipStyle { FlipStyle() } }

private struct Lever: View {
    var on: Bool
    var body: some View {
        ZStack {
            Capsule().fill(.black.opacity(0.7)).overlay { Capsule().strokeBorder(LinearGradient(colors: [.black, .white.opacity(0.22)], startPoint: .top, endPoint: .bottom), lineWidth: 1) }.frame(width: 54, height: 28)
            // Stab und Kugel, um die Mitte gekippt
            ZStack {
                Capsule().fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.35)], startPoint: .top, endPoint: .bottom)).frame(width: 24, height: 9).offset(x: 9)
                Circle().fill(RadialGradient(colors: [Color(white: 0.98), Color(white: 0.55), Color(white: 0.25)], center: .init(x: 0.35, y: 0.28), startRadius: 0, endRadius: 14)).frame(width: 22, height: 22).offset(x: 20)
            }
            .rotationEffect(.degrees(on ? 0 : -180))
            Circle().fill(Color(white: 0.3)).frame(width: 8, height: 8)
        }
        .frame(width: 66, height: 34).shadow(color: .black.opacity(0.6), radius: 2, y: 2)
        .animation(.spring(duration: 0.28, bounce: 0.3), value: on)
    }
}

/// Drehregler. Wischen nach oben oder rechts dreht auf, jede Raste klickt.
struct Knob: View {
    @Environment(\.accent) private var accent
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var steps = 10
    var size: CGFloat = 88
    var show: (Double) -> String
    @State private var grip: (angle: Double, raw: Double)?      // letzter Winkel des Fingers, noch nicht gerasteter Wert
    private var f: Double { (value - range.lowerBound) / (range.upperBound - range.lowerBound) }
    private var angle: Double { -135 + 270 * f }

    var body: some View {
        if AppDesign.calm {
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text(title).font(.read).foregroundStyle(Ink.primary); Spacer(); Text(show(value)).font(.small).foregroundStyle(Ink.secondary).monospacedDigit().contentTransition(.numericText()) }
                Slider(value: Binding(get: { value }, set: { set($0) }), in: range).tint(accent).accessibilityLabel(title).accessibilityValue(show(value))
            }.frame(maxWidth: .infinity).sensoryFeedback(.selection, trigger: value)
        } else { dial }
    }
    private var dial: some View {
        VStack(spacing: 8) {
            ZStack {
                Canvas { g, s in
                    let mid = CGPoint(x: s.width / 2, y: s.height / 2), r = s.width / 2 - 1
                    for i in 0...steps {
                        let p = Double(i) / Double(steps), a = (-135 + 270 * p - 90) * .pi / 180, big = i == 0 || i == steps || i * 2 == steps
                        var l = Path()
                        l.move(to: CGPoint(x: mid.x + cos(a) * r, y: mid.y + sin(a) * r)); l.addLine(to: CGPoint(x: mid.x + cos(a) * (r - (big ? 8 : 5)), y: mid.y + sin(a) * (r - (big ? 8 : 5))))
                        g.stroke(l, with: .color(p <= f + 0.001 ? accent : .white.opacity(0.28)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    }
                }
                Circle().fill(RadialGradient(colors: [Color(red: 0.27, green: 0.235, blue: 0.20), Color(red: 0.09, green: 0.075, blue: 0.06)], center: .init(x: 0.4, y: 0.25), startRadius: 0, endRadius: size * 0.5))
                    .overlay { Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.30), .black], startPoint: .top, endPoint: .bottom), lineWidth: 1) }
                    .shadow(color: .black.opacity(0.8), radius: 5, y: 4).padding(13)
                // geriffelter Rand
                Circle().strokeBorder(style: StrokeStyle(lineWidth: 5, dash: [1.6, 3.2])).foregroundStyle(.black.opacity(0.5)).padding(15).rotationEffect(.degrees(angle))
                Capsule().fill(Ink.primary).frame(width: 3.5, height: size * 0.17).offset(y: -size * 0.20).rotationEffect(.degrees(angle))
            }
            .frame(width: size, height: size).contentShape(Circle())
            .contentShape(Circle().inset(by: -14))
            // Der Regler folgt dem Finger im Kreis. Tippen neben die Mitte springt zur nächsten Marke.
            .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { d in
                let mid = size / 2
                func at(_ p: CGPoint) -> Double { atan2(Double(p.x - mid), Double(mid - p.y)) * 180 / .pi }
                let now = at(d.location), span = range.upperBound - range.lowerBound
                // In der Mitte ist der Winkel beliebig, dort nicht drehen
                guard hypot(d.location.x - mid, d.location.y - mid) > size * 0.12 else { grip = nil; return }
                guard let old = grip else { grip = (now, value); return }
                var turn = now - old.angle
                if turn > 180 { turn -= 360 } else if turn < -180 { turn += 360 }
                let raw = min(range.upperBound, max(range.lowerBound, old.raw + turn / 270 * span))
                grip = (now, raw); set(raw)
            }.onEnded { d in
                let mid = size / 2
                if hypot(d.translation.width, d.translation.height) < 6, hypot(d.location.x - mid, d.location.y - mid) > size * 0.3 {
                    let a = min(135, max(-135, atan2(Double(d.location.x - mid), Double(mid - d.location.y)) * 180 / .pi))
                    set(range.lowerBound + (a + 135) / 270 * (range.upperBound - range.lowerBound))
                }
                grip = nil
            })
            Text(title).font(.ui(15, .medium)).foregroundStyle(Ink.primary).multilineTextAlignment(.center)
            Text(show(value)).font(.small).foregroundStyle(accent).monospacedDigit().contentTransition(.numericText()).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement().accessibilityLabel(title).accessibilityValue(show(value))
        .accessibilityAdjustableAction { d in let s = (range.upperBound - range.lowerBound) / Double(steps); set(value + (d == .increment ? s : -s)) }
    }
    private func set(_ raw: Double) {
        let step = (range.upperBound - range.lowerBound) / Double(steps)
        let v = min(range.upperBound, max(range.lowerBound, range.lowerBound + ((raw - range.lowerBound) / step).rounded() * step))
        if abs(v - value) > step * 0.01 { withAnimation(.quick) { value = v } }
    }
}

/// Senderskala: Der Zeiger läuft zur gewählten Station.
struct Tuner<T: Hashable>: View {
    @Environment(\.accent) private var accent
    var options: [(value: T, name: String)]
    @Binding var selection: T
    private var index: Int { options.firstIndex { $0.value == selection } ?? 0 }
    var body: some View {
        if AppDesign.calm {
            Picker("", selection: Binding(get: { index }, set: { selection = options[$0].value })) { ForEach(options.indices, id: \.self) { Text(options[$0].name).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().padding(.vertical, 8).sensoryFeedback(.selection, trigger: selection)
        } else { scale }
    }
    private var scale: some View {
        GeometryReader { geo in
            let w = geo.size.width / CGFloat(max(1, options.count))
            ZStack(alignment: .topLeading) {
                Canvas { g, s in
                    let n = options.count * 10
                    for i in 0...n {
                        let x = min(s.width - 1, CGFloat(i) / CGFloat(n) * s.width + 0.5), big = i % 10 == 5
                        g.fill(Path(CGRect(x: x, y: 0, width: 1, height: big ? 14 : 7)), with: .color(.white.opacity(big ? 0.6 : 0.24)))
                    }
                }.frame(height: 16)
                Rectangle().fill(accent).frame(width: 2.5, height: 26).shadow(color: accent, radius: 5).offset(x: w * (CGFloat(index) + 0.5) - 1)
                HStack(spacing: 0) {
                    ForEach(options.indices, id: \.self) { i in
                        let on = i == index
                        Button { withAnimation(.spring(duration: 0.5, bounce: 0.2)) { selection = options[i].value } } label: {
                            Text(options[i].name).font(.ui(15, on ? .semibold : .regular)).foregroundStyle(on ? Ink.primary : Ink.muted).lineLimit(1).minimumScaleFactor(0.7)
                                .frame(width: w, height: 58, alignment: .bottom).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
        .frame(height: 60).padding(.horizontal, 4)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// Zeile, die weiterführt. Die Lampe zeigt, ob dort etwas läuft.
struct Jack: View {
    var title: String
    var value: String
    var on = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Lamp(on: on)
                Text(title).font(.read).foregroundStyle(Ink.primary)
                Spacer(minLength: 12)
                Text(value).font(.small).foregroundStyle(Ink.secondary).lineLimit(1)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
            }.frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(PressStyle())
    }
}

/// Pegel eines Ladevorgangs, wie die Skala eines Messgeräts
struct Meter: View, Animatable {
    @Environment(\.accent) private var accent
    var fraction: Double
    var animatableData: Double { get { fraction } set { fraction = newValue } }
    var body: some View { Scale(fraction: fraction, color: accent).frame(height: 14) }
}
