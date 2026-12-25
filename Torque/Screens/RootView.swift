import SwiftUI

/// Wählt das Design. „Ruhig“ ist Standard, „Kern“ das alte.
struct RootView: View {
    @Environment(Conductor.self) private var c
    var body: some View { Group { if c.calm { CalmRoot() } else { KernRoot() } }.id(c.calm) }
}

struct KernRoot: View {
    @Environment(Conductor.self) private var c
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        ZStack {
            CoreView(driver: c.driver, active: phase == .active && !tubeOnly, calm: c.brain.room.isComputing || c.welcomed && c.module != .home && c.module != .voice, resting: c.brain.room.isComputing)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { c.driver.screen = $0 }
                .ignoresSafeArea()
            // Hier gemessen und nicht an den Seiten: die werden beim Wechsel skaliert, und dann säße der Kern zu tief
            Color.clear.allowsHitTesting(false)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { if $0 >= 0, $0 < 200 { c.driver.top = $0 } }
            if !c.welcomed {
                WelcomeScreen().modifier(Stage()).transition(.deep).opacity(c.booted ? 1 : 0)
            } else {
                ZStack {
                    VStack(spacing: 0) {
                        Pager()
                        InputBar()
                        PageNames()
                    }
                    .opacity(c.deep == nil ? 1 : 0).scaleEffect(c.deep == nil || calm ? 1 : 0.92).blur(radius: c.deep == nil || calm ? 0 : 12)
                    .allowsHitTesting(c.deep == nil).accessibilityHidden(c.deep != nil)
                    if let m = c.deep { DeepView(module: m).id(m).transition(.deep) }
                    VStack { Spacer(); HeatCard().padding(.horizontal, 20).padding(.bottom, 96) }
                }
                .opacity(c.booted && !c.greeting ? 1 : 0)
                if c.greeting { Greeting().transition(.asymmetric(insertion: .opacity, removal: .move(edge: .bottom).combined(with: .opacity))) }
                if c.touring { Tour().transition(.move(edge: .bottom)) }
                VStack(spacing: 6) { RecordingBadge(); WorkBadge(); Spacer() }.padding(.top, 4).animation(.torque, value: c.state)
                if c.needsKey(.home) { LockView().transition(.opacity) }
            }
        }
        .background(Ink.ground)
        // Eigener Stil für alle Knöpfe, sonst malt iOS mit „Tastenformen“ braune Flächen dahinter
        .buttonStyle(PressStyle())
        .modifier(Notices())
        .modifier(ConsentDialog())
        .sheet(isPresented: Binding(get: { c.outgoing != nil }, set: { if !$0 { c.outgoing = nil } })) { if let d = c.outgoing { SendSheet(draft: d).environment(c).environment(\.accent, c.accent) } }
        .fullScreenCover(isPresented: Binding(get: { c.meeting }, set: { c.meeting = $0 })) { MeetScreen().environment(c).environment(\.accent, c.accent) }
        .environment(\.accent, c.accent)
        .tint(c.accent)
        .preferredColorScheme(AppDesign.calm ? nil : .dark)
        .onChange(of: calm, initial: true) { c.driver.reduceMotion = calm }
        .onChange(of: phase) { _, new in
            if new == .active { Task { await c.becameActive() } } else if new == .background { c.becameInactive() }
        }
        .task {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "voicetest") { await VoiceEngine.selfTest(); return }
            #endif
            if !c.booted { await c.boot() }
        }
        .onOpenURL { if $0.scheme == "torque", $0.host() == "auth" { c.mailLink = $0.absoluteString } else { Outside.shared.handle($0) } }
        .modifier(OutsideDoor())
        .modifier(VoiceDoor())
    }
    /// Über der laufenden Bildröhre ist der Kern unsichtbar und darf ruhen.
    private var tubeOnly: Bool { c.welcomed && c.deep == nil && c.progress > 2.98 && c.linux.state == .ready }
}

/// Der Raum, in dem `CoreSlot` seine Stelle misst.
struct Stage: ViewModifier {
    func body(content: Content) -> some View {
        content.coordinateSpace(.named("page"))
    }
}

/// Vier Seiten nebeneinander. Der Kern verwandelt sich mit dem Finger, nicht erst danach.
struct Pager: View {
    @Environment(Conductor.self) private var c
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var at: Module?
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(Module.pages) { m in
                    page(m)
                        .containerRelativeFrame(.horizontal)
                        .frame(maxHeight: .infinity)
                        .coordinateSpace(.named("page"))
                        .scrollTransition(.interactive, axis: .horizontal) { [calm] v, phase in
                            v.opacity(1 - min(1, abs(phase.value) * 1.5))
                                .scaleEffect(calm ? 1 : 1 - abs(phase.value) * 0.10)
                                .rotation3DEffect(.degrees(calm || m == .terminal ? 0 : phase.value * -26), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
                                .blur(radius: calm || m == .terminal ? 0 : abs(phase.value) * 9)
                        }
                        .id(m)
                }
            }.scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging).scrollPosition(id: $at).scrollIndicators(.hidden).scrollClipDisabled()
        .onScrollGeometryChange(for: Double.self) { g in g.containerSize.width > 0 ? g.contentOffset.x / g.containerSize.width : 0 } action: { _, x in
            c.driver.page = x; c.progress = x
        }
        .onScrollPhaseChange { _, new in c.driver.swiping = new != .idle }
        .onAppear { at = c.page }
        .onChange(of: at) { _, new in
            guard let new, new != c.page else { return }
            c.page = new; c.sounds.play(.shift)
        }
        .onChange(of: c.page) { _, new in if at != new { withAnimation(calm ? nil : .spring(duration: 0.6, bounce: 0)) { at = new } } }
        .onChange(of: c.page, initial: true) { _, new in
            c.linux.show(new == .terminal)
            if new == .terminal { c.linux.start() }
        }
    }
    @ViewBuilder private func page(_ m: Module) -> some View {
        switch m { case .home: HomeScreen(); case .day: DayScreen(); case .chat: ChatScreen(); default: TerminalScreen() }
    }
}

/// Namen der Seiten. Der Strich darüber läuft stufenlos mit.
struct PageNames: View {
    @Environment(Conductor.self) private var c
    @Environment(\.accent) private var accent
    var body: some View {
        GeometryReader { g in
            let w = g.size.width / 4
            ZStack(alignment: .topLeading) {
                Capsule().fill(accent).frame(width: w * 0.3, height: 2.5).offset(x: w * (min(3, max(0, c.progress)) + 0.35))
                HStack(spacing: 0) {
                    ForEach(Array(Module.pages.enumerated()), id: \.element) { i, m in
                        Button { c.open(m) } label: {
                            Text(m.title).font(.wide(15, .medium)).foregroundStyle(Ink.primary.opacity(1 - 0.46 * min(1, abs(Double(i) - c.progress))))
                                .frame(width: w, height: 46).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(c.page == m ? .isSelected : [])
                    }
                }
            }
        }
        .frame(height: 46).padding(.horizontal, 16)
    }
}

/// Rahmen für alles, was eine Ebene tiefer liegt.
struct DeepView: View {
    @Environment(Conductor.self) private var c
    var module: Module
    @State private var pull: CGFloat = 0
    var body: some View {
        Group {
            if c.needsKey(module) { LockView() } else { switch module {
            case .mail: MailScreen()
            case .journal: JournalScreen()
            case .memory: MemoryScreen()
            case .focus: FocusScreen()
            case .documents: DocumentsScreen()
            case .habits: HabitsScreen()
            case .offline: EmergencyScreen()
            case .voice: TalkScreen()
            case .orders: OrdersScreen()
            case .radio: RadioScreen()
            case .recorder: RecorderScreen()
            case .cards: CardsScreen()
            case .make: MakeScreen()
            case .body: BodyScreen()
            case .chat: CalmChat()
            case .terminal: CalmTerminal()
            default: ConsoleScreen()
            } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(Stage())
        .offset(x: pull)
        .opacity(1 - Double(pull / 700))
        // Vom linken Rand zurückwischen, wie überall in iOS
        .overlay(alignment: .leading) {
            Color.clear.frame(width: 18).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 8).onChanged { pull = max(0, $0.translation.width) }.onEnded { d in
                    if d.translation.width > 90 || d.predictedEndTranslation.width > 220 { c.back() }
                    withAnimation(.torque) { pull = 0 }
                }).accessibilityHidden(true)
        }
        .accessibilityAction(.escape) { c.back() }
    }
}

/// Neues kommt aus der Tiefe nach vorn, Altes fliegt am Betrachter vorbei.
struct DeepTransition: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.opacity(phase.isIdentity ? 1 : 0).scaleEffect(phase == .willAppear ? 0.86 : phase == .didDisappear ? 0.9 : 1).blur(radius: phase.isIdentity ? 0 : 14)
    }
}
extension Transition where Self == DeepTransition { static var deep: DeepTransition { DeepTransition() } }

/// Kopf der tieferen Bereiche: Zurück, Name, Zustand, und darunter der verwandelte Kern.
struct ModuleHeader: View {
    @Environment(Conductor.self) private var c
    var module: Module
    var sub: String
    var core: CGFloat = 150
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Emerge(module.title, font: .wide(33, .bold)).foregroundStyle(Ink.primary)
                    Text(sub).font(.read).foregroundStyle(Ink.secondary).contentTransition(.numericText())
                }
                Spacer()
                Button { c.back() } label: {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.primary).frame(width: 46, height: 46).glassEffect(.regular.interactive(), in: .circle)
                }.accessibilityLabel("Schließen")
            }.padding(.horizontal, 24).padding(.top, 10)
            if AppDesign.calm { Color.clear.frame(height: 14) } else { CoreSlot(module: module, fill: 0.44).frame(height: core).frame(maxWidth: .infinity) }
        }
    }
}

/// Eine Eingabe für alle Seiten. Tippen spricht, Halten ist wie die Taste am Funkgerät.
struct InputBar: View {
    @Environment(Conductor.self) private var c
    @State private var draft = ""
    @State private var picking = false
    @State private var held = false
    @State private var pressed: Date?
    @FocusState private var typing: Bool
    private var shown: Bool { c.progress < 2.5 && c.plan == nil }
    private var ready: Bool { !draft.trimmingCharacters(in: .whitespaces).isEmpty || !c.attached.isEmpty }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !c.attached.isEmpty { AttachmentStrip() }
            HStack(alignment: .bottom, spacing: 4) {
                Button { picking = true } label: { Image(systemName: "plus").font(.system(size: 19, weight: .medium)).foregroundStyle(Ink.secondary).frame(width: 46, height: 46) }.accessibilityLabel("Bild oder Datei anhängen")
                Group {
                    if c.state == .listening, !c.recording {
                        Text(c.listener.transcript.isEmpty ? "Ich höre" : c.listener.transcript).lineLimit(3).foregroundStyle(c.listener.transcript.isEmpty ? Ink.secondary : Ink.primary).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        TextField("", text: $draft, prompt: Text(c.module == .chat ? "Antworte Slimely" : "Sag, was ansteht").foregroundStyle(Ink.muted), axis: .vertical).lineLimit(1...5).focused($typing).submitLabel(.send)
                            .onChange(of: draft) { _, new in if new.hasSuffix("\n") { draft = String(new.dropLast()); send() } }
                    }
                }.font(.read).foregroundStyle(Ink.primary).padding(.vertical, 12)
                key
            }
            .padding(5).glassEffect(.regular, in: .rect(cornerRadius: 28))
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
        .opacity(shown ? 1 - max(0, (c.progress - 2.1) * 2.6) : 0).allowsHitTesting(shown).frame(maxHeight: shown ? nil : 0).clipped(antialiased: false)
        .animation(.quick, value: shown).animation(.quick, value: ready)
        .sheet(isPresented: $picking) { AttachSheet().environment(c).environment(\.accent, c.accent) }
    }
    private var key: some View {
        let busy = c.state == .thinking || c.state == .speaking, listening = c.state == .listening
        return Image(systemName: busy ? "stop.fill" : ready ? "arrow.up" : "mic.fill").font(.system(size: 19, weight: .semibold))
            .contentTransition(.symbolEffect(.replace))
            .foregroundStyle(Ink.onLight).frame(width: 46, height: 46)
            .background(listening ? AnyShapeStyle(c.accent) : AnyShapeStyle(Ink.primary), in: Circle())
            .scaleEffect(listening ? 1.14 : 1).animation(.quick, value: listening)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                guard pressed == nil else { return }
                let now = Date(); pressed = now
                guard !busy, !ready, !listening else { return }
                Task { try? await Task.sleep(for: .milliseconds(280)); if pressed == now { held = true; typing = false; c.listen(autoStop: false) } }
            }.onEnded { _ in
                pressed = nil
                if held { held = false; c.listener.stop(); return }
                if busy { c.stopAll() } else if ready { send() } else { typing = false; c.toggleListening() }
            })
            .accessibilityElement().accessibilityAddTraits(.isButton)
            .accessibilityLabel(busy ? "Anhalten" : ready ? "Senden" : "Sprechen").accessibilityHint(ready || busy ? "" : "Halten, um wie am Funkgerät zu sprechen")
            .accessibilityAction { if busy { c.stopAll() } else if ready { send() } else { c.toggleListening() } }
    }
    private func send() { guard ready else { return }; let t = draft; draft = ""; typing = false; c.submit(t) }
}

struct ConsentDialog: ViewModifier {
    @Environment(Conductor.self) private var c
    func body(content: Content) -> some View {
        content.confirmationDialog("Plugin benutzen?", isPresented: Binding(get: { c.consent != nil }, set: { shown in
            guard !shown, let q = c.consent else { return }
            c.consent = nil
            // iOS kann das Schließen vor dem Knopf melden. Erst danach zählt es als Nein.
            Task { @MainActor in try? await Task.sleep(for: .milliseconds(400)); q.answer(false) }
        }), titleVisibility: .visible, presenting: c.consent) { q in
            Button("Erlauben") { q.answer(true); c.consent = nil }
            Button("Ablehnen", role: .cancel) { q.answer(false); c.consent = nil }
        } message: { Text($0.text) }
    }
}

/// Kurze Meldungen. Auch an Sheets nötig, sonst liegen sie unsichtbar dahinter.
struct Notices: ViewModifier {
    @Environment(Conductor.self) private var c
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let n = c.notice {
                HStack(spacing: 12) { Lamp(on: true, color: c.state == .alert ? Ink.warn : nil); Text(n).font(.small).foregroundStyle(Ink.primary).multilineTextAlignment(.leading) }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .glassEffect(AppDesign.calm ? .regular : .regular.tint(.black.opacity(0.55)), in: .rect(cornerRadius: 18))
                    .padding(.horizontal, 20)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { withAnimation(.quick) { c.notice = nil } }
            }
        }
    }
}
