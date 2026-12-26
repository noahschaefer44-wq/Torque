import SwiftUI

/// Der Raum, in dem Ansichten ihre Stelle messen
struct Stage: ViewModifier {
    func body(content: Content) -> some View { content.coordinateSpace(.named("page")) }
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
            case .memory: MemoryScreen()
            case .focus: FocusScreen()
            case .documents: DocumentsScreen()
            case .offline: EmergencyScreen()
            case .voice: TalkScreen()
            case .orders: OrdersScreen()
            case .radio: RadioScreen()
            case .recorder: RecorderScreen()
            case .cards: CardsScreen()
            case .make: MakeScreen()
            case .body: BodyScreen()
            default: Color.clear.onAppear { c.back() }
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

/// Kopf der tieferen Bereiche: Name, Zustand und Schließen
struct ModuleHeader: View {
    @Environment(Conductor.self) private var c
    var module: Module
    var sub: String
    var body: some View {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Emerge(module.title, font: .wide(33, .bold)).foregroundStyle(Ink.primary)
                    Text(sub).font(.read).foregroundStyle(Ink.secondary).contentTransition(.numericText())
                }
                Spacer()
                Button { c.back() } label: {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.primary).frame(width: 46, height: 46).glassEffect(.regular.interactive(), in: .circle)
                }.accessibilityLabel("Schließen")
            }.padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 14)
    }
}

/// Eingabe im Gespräch. Tippen spricht, Halten nimmt auf, bis man loslässt.
struct InputBar: View {
    @Environment(Conductor.self) private var c
    @State private var draft = ""
    @State private var picking = false
    @State private var held = false
    @State private var pressed: Date?
    @FocusState private var typing: Bool
    private var ready: Bool { !draft.trimmingCharacters(in: .whitespaces).isEmpty || !c.attached.isEmpty }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !c.attached.isEmpty { AttachmentStrip() }
            HStack(alignment: .bottom, spacing: 4) {
                Button { picking = true } label: { Image(systemName: "plus").font(.system(size: 19, weight: .medium)).foregroundStyle(Ink.secondary).frame(width: 46, height: 46) }.accessibilityLabel("Bild oder Datei anhängen")
                Group {
                    if c.state == .listening {
                        Text(c.listener.transcript.isEmpty ? "Ich höre" : c.listener.transcript).lineLimit(3).foregroundStyle(c.listener.transcript.isEmpty ? Ink.secondary : Ink.primary).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        TextField("", text: $draft, prompt: Text(c.chat.messages.isEmpty ? "Frag oder sag was" : "Antworte Slimely").foregroundStyle(Ink.muted), axis: .vertical).lineLimit(1...5).focused($typing).submitLabel(.send)
                            .onChange(of: draft) { _, new in if new.hasSuffix("\n") { draft = String(new.dropLast()); send() } }
                    }
                }.font(.read).foregroundStyle(Ink.primary).padding(.vertical, 12)
                key
            }
            .padding(5).glassEffect(.regular, in: .rect(cornerRadius: 28))
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
        .animation(.quick, value: ready)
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
            .accessibilityLabel(busy ? "Anhalten" : ready ? "Senden" : "Sprechen").accessibilityHint(ready || busy ? "" : "Halten nimmt auf, bis du loslässt")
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
                    .glassEffect(.regular, in: .rect(cornerRadius: 18))
                    .padding(.horizontal, 20)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { withAnimation(.quick) { c.notice = nil } }
            }
        }
    }
}
