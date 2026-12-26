import SwiftUI

/// Karte mit Titel
struct Panel<V: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder var content: V
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title).font(.wide(17, .semibold)).foregroundStyle(Ink.primary).padding(.bottom, note == nil ? 10 : 4)
                if let note { Text(note).font(.small).foregroundStyle(Ink.secondary).padding(.bottom, 12) }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading).background(Ink.plate, in: .rect(cornerRadius: 24, style: .continuous))
    }
}
/// Punkt, der zeigt, ob etwas läuft
struct Lamp: View {
    @Environment(\.accent) private var accent
    var on: Bool
    var color: Color?
    var body: some View { Circle().fill(on ? (color ?? accent) : Ink.line).frame(width: 9, height: 9).animation(.quick, value: on).accessibilityHidden(true) }
}

/// Schalter wie in iOS, in der Schrift der App
struct FlipStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(isOn: configuration.$isOn) { configuration.label.font(.read).foregroundStyle(Ink.primary) }.toggleStyle(.switch).tint(Tint.green).frame(minHeight: 48)
    }
}
extension ToggleStyle where Self == FlipStyle { static var flip: FlipStyle { FlipStyle() } }

/// Regler mit Beschriftung und Wert
struct Knob: View {
    @Environment(\.accent) private var accent
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var steps = 10
    var show: (Double) -> String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(title).font(.read).foregroundStyle(Ink.primary); Spacer(); Text(show(value)).font(.small).foregroundStyle(Ink.secondary).monospacedDigit().contentTransition(.numericText()) }
            Slider(value: Binding(get: { value }, set: { set($0) }), in: range).tint(accent).accessibilityLabel(title).accessibilityValue(show(value))
        }.frame(maxWidth: .infinity).sensoryFeedback(.selection, trigger: value)
    }
    private func set(_ raw: Double) {
        let step = (range.upperBound - range.lowerBound) / Double(steps)
        let v = min(range.upperBound, max(range.lowerBound, range.lowerBound + ((raw - range.lowerBound) / step).rounded() * step))
        if abs(v - value) > step * 0.01 { value = v }
    }
}

/// Auswahl aus wenigen Möglichkeiten
struct Tuner<T: Hashable>: View {
    var options: [(value: T, name: String)]
    @Binding var selection: T
    private var index: Int { options.firstIndex { $0.value == selection } ?? 0 }
    var body: some View {
        Picker("", selection: Binding(get: { index }, set: { selection = options[$0].value })) { ForEach(options.indices, id: \.self) { Text(options[$0].name).tag($0) } }
            .pickerStyle(.segmented).labelsHidden().padding(.vertical, 8).sensoryFeedback(.selection, trigger: selection)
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
