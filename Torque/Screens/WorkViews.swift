import SwiftUI

/// Laufende Funkwelle. Zeigt auf einen Blick, dass Slimely arbeitet und die App nicht hängt.
struct SignalWave: View {
    @Environment(\.accent) private var accent
    @Environment(\.accessibilityReduceMotion) private var calm
    var height: CGFloat = 22
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: calm)) { t in
            Canvas { g, s in
                let now = t.date.timeIntervalSinceReferenceDate, n = Int(s.width / 5)
                // Ein Paket läuft durch die Leitung, dahinter klingt sie nach
                let head = (now * 0.55).truncatingRemainder(dividingBy: 1.25)
                for i in 0..<max(1, n) {
                    let x = Double(i) / Double(max(1, n)), behind = head - x
                    let loud = calm ? 0.45 : behind >= 0 ? exp(-behind * 5.5) : exp(behind * 26)
                    let wobble = 0.55 + 0.45 * sin(Double(i) * 1.7 + now * 9)
                    let h = max(2, s.height * loud * wobble)
                    g.fill(Path(roundedRect: CGRect(x: CGFloat(i) * 5 + 1, y: (s.height - h) / 2, width: 3, height: h), cornerRadius: 1.5), with: .color(accent.opacity(0.25 + 0.75 * loud)))
                }
            }
        }
        .frame(height: height).accessibilityHidden(true)
    }
}

/// Sekunden seit Beginn der laufenden Aufgabe.
struct Elapsed: View {
    var since: Date
    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { t in
            let s = max(0, Int(t.date.timeIntervalSince(since)))
            Text(s < 60 ? "\(s) s" : "\(s / 60):\(String(format: "%02d", s % 60))").font(.small.monospacedDigit()).foregroundStyle(Ink.secondary).contentTransition(.numericText())
        }
    }
}

/// Im Gespräch, solange noch kein Wort da ist: Slimely am Sender, was er tut, wie lange schon, und der Weg hinaus.
struct WorkRow: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            if c.rig.watt { WattFigure(pose: .think).frame(width: 108, height: 142).padding(.leading, -10) }
            VStack(alignment: .leading, spacing: 8) {
                Text(c.step ?? "Ich bin dran.").font(.ui(17)).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true).contentTransition(.opacity)
                SignalWave()
                WorkLine()
                HStack {
                    if let s = c.workSince { Elapsed(since: s) }
                    Spacer()
                    Button("Abbrechen") { c.stopAll() }.font(.small).foregroundStyle(Ink.secondary).frame(minHeight: 44)
                }
            }.padding(.bottom, 4)
        }
        .accessibilityElement(children: .contain)
    }
}

/// Dieselbe Auskunft auf allen anderen Seiten, klein am oberen Rand.
struct WorkBadge: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        if c.state == .thinking, c.page != .chat || c.deep != nil, c.deep != .voice, c.notice == nil {
            Button { c.open(.chat) } label: {
                HStack(spacing: 10) {
                    SignalWave(height: 14).frame(width: 60)
                    Text(c.step ?? "Slimely arbeitet").font(.small).foregroundStyle(Ink.primary).lineLimit(1)
                    if let s = c.workSince { Elapsed(since: s) }
                }.padding(.horizontal, 16).frame(minHeight: 44).glassEffect(AppDesign.calm ? .regular : .regular.tint(.black.opacity(0.55)), in: .capsule)
            }.buttonStyle(PressStyle()).padding(.horizontal, 20).transition(.move(edge: .top).combined(with: .opacity)).accessibilityLabel("Slimely arbeitet. Zum Gespräch")
        }
    }
}
