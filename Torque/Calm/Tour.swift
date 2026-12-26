import SwiftUI
import TorqueCore

/// Führung durch die fünf Tabs. Slimely sitzt über der Leiste und zeigt nur, was wirklich da ist.
struct Tour: View {
    /// Hochzählen, wenn sich so viel ändert, dass man es noch einmal zeigen sollte
    static let version = 2
    @Environment(Conductor.self) private var c
    @State private var step = 0
    private let stops: [(tab: CalmTab, text: String, mood: SlimeMood)] = [
        (.today, "Dein Tag, von oben nach unten. Tipp auf den Ring, dann ist etwas erledigt. Das Mikro nimmt Neues auf.", .calm),
        (.calendar, "Hier stehen die nächsten Wochen. Mit dem Plus kommt etwas dazu, „Monat“ zeigt den ganzen Monat.", .calm),
        (.streak, "Jeder geschaffte Tag bekommt ein Kreuz. Genug gute Tage, und du hast dir was verdient.", .happy),
        (.body, "Schlaf und Puls von deiner Fitbit. Den Wecker findest du auch hier.", .calm),
        (.slimely, "Hier redest du mit mir. Frag was, oder sag „Mach den Dark Mode an“. Dein Tag kommt ins Logbuch, oben links.", .happy)
    ]
    private var last: Bool { step == stops.count - 1 }
    var body: some View {
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 14) {
                    SlimeView(mood: stops[step].mood).frame(width: 74, height: 78)
                    Text(stops[step].text).font(.ui(17)).lineSpacing(3).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).contentTransition(.opacity)
                }
                HStack {
                    Text("\(step + 1) von \(stops.count)").font(.small).foregroundStyle(Ink.secondary).monospacedDigit()
                    Spacer()
                    if !last { WordKey("Überspringen", Ink.secondary) { end() }.padding(.trailing, 14) }
                    Button { next() } label: { Text(last ? "Los" : "Weiter").font(.ui(17, .semibold)).foregroundStyle(Ink.ground).padding(.horizontal, 22).frame(minHeight: 44).background(Ink.primary, in: Capsule()) }.buttonStyle(PressStyle())
                }
            }
            .padding(16).background(Ink.plate, in: .rect(cornerRadius: 28, style: .continuous)).overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Ink.line, lineWidth: 1) }
            .shadow(color: .black.opacity(0.12), radius: 18, y: 6)
            // Die Leiste darunter bleibt frei, man soll ja sehen, wo man ist
            .padding(.horizontal, 14).padding(.bottom, 62)
        }
        .animation(.torque, value: step)
        .onAppear {
            #if targetEnvironment(simulator)
            step = min(stops.count - 1, max(0, UserDefaults.standard.integer(forKey: "tour")))
            #endif
            show()
        }
    }
    private func show() { withAnimation(.torque) { c.deep = nil; c.pop = nil; c.tab = stops[step].tab } }
    private func next() { if last { end() } else { step += 1; show() } }
    private func end() { UserDefaults.standard.set(Self.version, forKey: "tour.version"); withAnimation(.torque) { c.touring = false; c.tab = .today } }
}
