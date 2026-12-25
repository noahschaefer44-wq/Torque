import SwiftUI
import TorqueCore

/// Slimely am Mikrofon. Abschnitte lassen sich antippen und überspringen.
struct RadioScreen: View {
    @Environment(Conductor.self) private var c
    @Environment(\.accessibilityReduceMotion) private var calm
    private var r: RadioShow { Autopilot.shared.radio }
    private var onAir: Bool { r.phase == .playing }
    private var preparing: Bool { if case .preparing = r.phase { true } else { false } }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(module: .radio, sub: sub, core: 70)
            studio
            controls.padding(.horizontal, 20).padding(.vertical, 12)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                        if case .failed(let why) = r.phase { Text(why).font(.read).foregroundStyle(Ink.warn).frame(maxWidth: .infinity, alignment: .leading) }
                        if let n = r.note { Text(n).font(.small).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                        if r.newsMissing, !preparing { Text("Ohne Nachrichten: Die Quellen waren nicht erreichbar.").font(.small).foregroundStyle(Ink.warn).frame(maxWidth: .infinity, alignment: .leading) }
                        ForEach(Array(r.parts.enumerated()), id: \.element.id) { i, p in part(i, p).id(p.id).rise(i) }
                        settings
                    }.padding(.horizontal, 16).padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
                .onChange(of: r.index) { if onAir, let id = r.current?.id { withAnimation(calm ? nil : .torque) { proxy.scrollTo(id, anchor: .top) } } }
            }
        }
        .onAppear { KeepAwake.set("radio", onAir) }
        .onChange(of: r.phase) { KeepAwake.set("radio", onAir) }
        .onDisappear { KeepAwake.set("radio", false) }
    }
    private var sub: String {
        switch r.phase {
        case .idle: "Wetter, Termine, Post und Nachrichten"
        case .preparing(let what): what
        case .ready: length
        case .playing: r.current?.kind.name ?? "Auf Sendung"
        case .paused: "Angehalten"
        case .ended: "Sendeschluss"
        case .failed: "Störung"
        }
    }
    private var length: String { let m = max(1, Int((r.seconds / 60).rounded())); return m == 1 ? "Etwa eine Minute" : "Etwa \(m) Minuten" }
    private var pose: WattPose {
        switch r.phase { case .idle, .ready: .listen; case .preparing: .think; case .playing: .talk; case .paused: .sip; case .ended: .wave; case .failed: .worry }
    }

    private var studio: some View {
        ZStack(alignment: .bottom) {
            WattFigure(pose: pose, level: onAir ? { c.speaker.level } : nil).frame(width: 190, height: 236)
            Microphone(live: onAir).frame(width: 84, height: 150).offset(x: 92, y: 6)
            HStack(spacing: 8) { Lamp(on: onAir, color: Color(red: 1, green: 0.3, blue: 0.22)); Text(onAir ? "Auf Sendung" : "Aus").font(.ui(14, .semibold)).foregroundStyle(onAir ? Ink.primary : Ink.muted) }
                .padding(.horizontal, 14).frame(height: 34).background(AppDesign.calm ? Ink.plate : .black.opacity(0.55), in: .rect(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.line) }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.leading, 24)
                .animation(calm ? nil : .quick, value: onAir)
        }
        .frame(height: 236).frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    @ViewBuilder private var controls: some View {
        if preparing {
            HStack(spacing: 12) { ProgressView(); Text("Slimely sortiert seine Zettel").font(.read).foregroundStyle(Ink.secondary); Spacer(); ActionButton(title: "Abbrechen") { r.cancel() } }
        } else if r.parts.isEmpty {
            ActionButton(title: "Sendung starten", icon: "play.fill", filled: true) { r.prepare() }.frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 18) {
                round("backward.end.fill", "Voriger Abschnitt") { r.skip(-1) }.disabled(r.index == 0)
                Button { if onAir { r.pause() } else { r.play() } } label: {
                    Image(systemName: onAir ? "pause.fill" : "play.fill").font(.system(size: 24, weight: .semibold)).contentTransition(.symbolEffect(.replace)).foregroundStyle(Ink.onLight).frame(width: 68, height: 68).background(Ink.primary, in: Circle())
                }.buttonStyle(PressStyle()).accessibilityLabel(onAir ? "Anhalten" : r.phase == .ended ? "Noch einmal" : "Abspielen")
                round("forward.end.fill", "Nächster Abschnitt") { r.skip(1) }.disabled(r.index >= r.parts.count - 1)
                round("arrow.clockwise", "Neue Sendung") { r.prepare() }
            }.frame(maxWidth: .infinity)
        }
    }
    private func round(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(Ink.primary).frame(width: 50, height: 50).glassEffect(.regular.interactive(), in: .circle) }.buttonStyle(PressStyle()).accessibilityLabel(label)
    }

    private func part(_ i: Int, _ p: RadioPart) -> some View {
        let on = i == r.index && (onAir || r.phase == .paused)
        return VStack(alignment: .leading, spacing: 8) {
            Button { r.play(from: i) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) { Lamp(on: on); Text(p.kind.name).font(.wide(17)).foregroundStyle(on ? c.accent : Ink.primary); Spacer(); Text("\(max(1, Int(RadioScript.seconds(p).rounded()))) s").font(.small).monospacedDigit().foregroundStyle(Ink.muted) }
                    Text(p.text).font(.read).lineSpacing(4).foregroundStyle(on ? Ink.primary : Ink.secondary).lineLimit(on ? nil : 3).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(PressStyle()).accessibilityHint("Ab hier abspielen")
            if on, !p.sources.isEmpty {
                ForEach(p.sources, id: \.self) { s in
                    if let u = Untrusted.webAddress(s.url).flatMap(URL.init(string:)) { Link(destination: u) { Text(s.title).font(.small).foregroundStyle(Ink.secondary).underline().multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) } }
                }
            }
        }.padding(16).plate(strong: on).animation(calm ? nil : .quick, value: on)
    }

    private var settings: some View {
        Panel(title: "Sendung", note: r.parts.isEmpty ? nil : "Gilt ab der nächsten Sendung.") {
            Tuner(options: [(1, "1 Minute"), (3, "3 Minuten"), (5, "5 Minuten")], selection: Binding(get: { r.minutes }, set: { r.minutes = $0 }))
            Toggle("Slimely moderiert mit eigenen Worten", isOn: Binding(get: { r.moderated }, set: { r.moderated = $0 })).toggleStyle(.flip).padding(.top, 8)
            Text("Nachrichten: tagesschau.de und Presse Augsburg. Vorgelesen werden Überschrift und höchstens ein Satz.").font(.small).foregroundStyle(Ink.secondary).padding(.top, 8)
        }
    }
}

/// Altes Studiomikrofon. Der Korb glimmt, solange gesendet wird.
private struct Microphone: View {
    @Environment(\.accent) private var accent
    var live: Bool
    var body: some View {
        Canvas { g, s in
            let k = s.width / 84, dark = Color(red: 0.10, green: 0.085, blue: 0.07), steel = Gradient(colors: [Color(white: 0.72), Color(white: 0.30), Color(white: 0.52)])
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x * k, y: y * k, width: w * k, height: h * k) }
            g.fill(Path(box(39, 86, 6, 54)), with: .linearGradient(steel, startPoint: .init(x: 39 * k, y: 0), endPoint: .init(x: 45 * k, y: 0)))
            g.fill(Path(ellipseIn: box(16, 134, 52, 14)), with: .linearGradient(steel, startPoint: .zero, endPoint: .init(x: s.width, y: 0)))
            let head = Path(roundedRect: box(18, 4, 48, 84), cornerRadius: 24 * k)
            g.fill(head, with: .linearGradient(steel, startPoint: .init(x: 18 * k, y: 0), endPoint: .init(x: 66 * k, y: 0)))
            let grille = Path(roundedRect: box(23, 9, 38, 74), cornerRadius: 19 * k)
            g.fill(grille, with: .color(dark))
            if live { g.fill(grille, with: .radialGradient(Gradient(colors: [accent.opacity(0.55), .clear]), center: .init(x: 42 * k, y: 40 * k), startRadius: 0, endRadius: 40 * k)) }
            var inner = g
            inner.clip(to: grille)
            for i in 0..<9 { inner.fill(Path(box(20, CGFloat(12 + i * 8), 44, 3)), with: .linearGradient(steel, startPoint: .init(x: 20 * k, y: 0), endPoint: .init(x: 64 * k, y: 0))) }
            g.fill(Path(box(18, 44, 48, 6)), with: .linearGradient(steel, startPoint: .init(x: 18 * k, y: 0), endPoint: .init(x: 66 * k, y: 0)))
        }.accessibilityHidden(true)
    }
}
