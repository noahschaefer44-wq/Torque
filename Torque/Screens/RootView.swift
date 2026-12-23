import SwiftUI

struct RootView: View {
    @Environment(Conductor.self) private var c
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        ZStack {
            CoreView(driver: c.driver, active: phase == .active, calm: c.welcomed && c.module != .home)
                .ignoresSafeArea()
            if !c.welcomed { WelcomeScreen().transition(.hud).opacity(c.booted ? 1 : 0) }
            else { VStack(spacing: 0) {
                ZStack {
                    switch c.module {
                    case .home: HomeScreen().transition(.hud)
                    case .day: DayScreen().transition(.hud)
                    case .mail: MailScreen().transition(.hud)
                    case .journal: JournalScreen().transition(.hud)
                    case .memory: MemoryScreen().transition(.hud)
                    case .terminal: TerminalScreen().transition(.hud)
                    case .system: SystemScreen().transition(.hud)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Dock()
            }
            .opacity(c.booted ? 1 : 0)
            .transition(.hud) }
        }
        .modifier(Notices())
        .confirmationDialog("Plugin benutzen?", isPresented: Binding(get: { c.consent != nil }, set: { shown in
            guard !shown, let q = c.consent else { return }
            c.consent = nil
            // iOS kann das Schließen vor dem Knopf melden. Erst danach zählt es als Nein.
            Task { @MainActor in try? await Task.sleep(for: .milliseconds(400)); q.answer(false) }
        }), titleVisibility: .visible, presenting: c.consent) { q in
            Button("Erlauben") { q.answer(true); c.consent = nil }
            Button("Ablehnen", role: .cancel) { q.answer(false); c.consent = nil }
        } message: { Text($0.text) }
        .environment(\.accent, c.accent)
        .tint(c.accent)
        .preferredColorScheme(.dark)
        .onChange(of: calm, initial: true) { c.driver.reduceMotion = calm }
        .onChange(of: phase) { _, new in
            if new == .active { Task { await c.becameActive() } } else if new == .background { c.becameInactive() }
        }
        .task { if !c.booted { await c.boot() } }
    }
}

/// Kurze Meldungen. Auch an Sheets nötig, sonst liegen sie unsichtbar dahinter.
struct Notices: ViewModifier {
    @Environment(Conductor.self) private var c
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let n = c.notice {
                Text(n).font(.small).foregroundStyle(Ink.primary)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background { Plate(cut: 10).fill(Color.black.opacity(0.9)); Plate(cut: 10).strokeBorder(c.accent.opacity(0.6), lineWidth: 1) }
                    .padding(.horizontal, 20)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { withAnimation(.quick) { c.notice = nil } }
            }
        }
    }
}

/// Alter Screen löst sich nach hinten auf, der neue kommt von vorn.
struct HUDTransition: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .scaleEffect(phase == .willAppear ? 1.05 : (phase == .didDisappear ? 0.94 : 1), anchor: .topTrailing)
            .blur(radius: phase.isIdentity ? 0 : 10)
    }
}
extension Transition where Self == HUDTransition { static var hud: HUDTransition { HUDTransition() } }

/// Fünf Ziele mit Namen. Gedächtnis und Linux gehören zu „Mehr“.
struct Dock: View {
    @Environment(Conductor.self) private var c
    @Namespace private var space
    private let tabs: [Module] = [.home, .day, .mail, .journal, .system]
    private var current: Module { tabs.contains(c.module) ? c.module : .system }
    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { m in
                let on = m == current
                Button { c.open(m) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: m.icon).font(.system(size: 19, weight: on ? .semibold : .regular)).frame(height: 22)
                        Text(m.title).font(.system(size: 11, weight: on ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(on ? Color.white : Ink.muted)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background { if on { Capsule().fill(Color.white.opacity(0.12)).matchedGeometryEffect(id: "tab", in: space) } }
                    .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(m.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 16).padding(.bottom, 4)
        .animation(.torque, value: current)
    }
}

/// Kopf der Module. Rechts oben sitzt der kleine Kern, Antippen führt nach Hause.
struct ModuleHeader: View {
    @Environment(Conductor.self) private var c
    var module: Module
    var sub: String
    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Emerge(module.title, font: .wide(32, .bold)).foregroundStyle(Ink.primary)
                Text(sub).font(.small).foregroundStyle(Ink.secondary).contentTransition(.numericText())
            }
            Spacer()
            Button { c.open(.home) } label: { CoreSlot(active: c.module == module, fill: 0.34).frame(width: 72, height: 72).contentShape(Rectangle()) }
                .accessibilityLabel("Zurück zu Torque")
        }
        .padding(.horizontal, 20).padding(.top, 8)
    }
}
