import SwiftUI
import WebKit

struct TerminalScreen: View {
    @Environment(Conductor.self) private var c
    @State private var wish = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 12) {
            ModuleHeader(module: .terminal, sub: sub)
            ZStack {
                if let web = c.linux.web { TerminalWeb(view: web).opacity(c.linux.state == .ready ? 1 : 0) }
                switch c.linux.state {
                case .off, .starting: VStack(spacing: 12) { ProgressView(); Text("Linux startet").font(.small).foregroundStyle(Ink.secondary) }
                case .failed(let why):
                    VStack(spacing: 16) { Text(why).font(.read).foregroundStyle(Ink.secondary).multilineTextAlignment(.center); ActionButton(title: "Neu starten", filled: true) { c.linux.start() } }.padding(24)
                case .ready: EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 12).animation(.torque, value: c.linux.state)
            if c.linux.state == .ready { keys }
            if c.script != nil { ScriptPanel().transition(.move(edge: .bottom).combined(with: .opacity)) } else { ask }
        }
        .animation(.torque, value: c.script == nil)
        .onAppear { c.linux.start() }
    }
    private var sub: String {
        switch c.linux.state { case .ready: "Alpine Linux mit Python"; case .starting, .off: "Startet"; case .failed: "Angehalten" }
    }
    /// Tasten, die der iOS-Tastatur fehlen.
    private var keys: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                key("esc", "\u{1b}"); key("tab", "\t"); key("ctrl C", "\u{3}"); key("ctrl D", "\u{4}")
                icon("arrow.up", "Hoch", "\u{1b}[A"); icon("arrow.down", "Runter", "\u{1b}[B"); icon("arrow.left", "Links", "\u{1b}[D"); icon("arrow.right", "Rechts", "\u{1b}[C")
                key("|", "|"); key("~", "~"); key("/", "/"); key("-", "-")
                Button { c.linux.hideKeyboard() } label: { Image(systemName: "keyboard.chevron.compact.down").frame(width: 44, height: 40) }.accessibilityLabel("Tastatur ausblenden")
            }.font(.ui(14, .medium)).foregroundStyle(Ink.secondary).padding(.horizontal, 16)
        }.scrollIndicators(.hidden)
    }
    private func key(_ t: String, _ send: String) -> some View {
        Button { c.linux.type(send) } label: { Text(t).padding(.horizontal, 12).frame(minWidth: 44, minHeight: 40).background { Plate(cut: 6).fill(Color.white.opacity(0.07)) } }.buttonStyle(PressStyle())
    }
    private func icon(_ n: String, _ label: String, _ send: String) -> some View {
        Button { c.linux.type(send) } label: { Image(systemName: n).frame(width: 44, height: 40).background { Plate(cut: 6).fill(Color.white.opacity(0.07)) } }.buttonStyle(PressStyle()).accessibilityLabel(label)
    }
    private var ask: some View {
        HStack(spacing: 12) {
            TextField("", text: $wish, prompt: Text("Was soll Linux erledigen?").foregroundStyle(Ink.muted), axis: .vertical).font(.read).lineLimit(1...4).focused($typing).frame(minHeight: 48)
            Button { let w = wish; wish = ""; typing = false; c.writeScript(for: w) } label: {
                Group { if c.busy { ProgressView().tint(.black) } else { Image(systemName: "arrow.up").font(.ui(18, .semibold)) } }
                    .foregroundStyle(.black).frame(width: 48, height: 48).background(Color.white, in: Circle())
            }.buttonStyle(PressStyle()).disabled(wish.trimmingCharacters(in: .whitespaces).isEmpty || c.busy).accessibilityLabel("Skript schreiben lassen")
        }.padding(.leading, 20).padding(6).glassEffect(.regular, in: .rect(cornerRadius: 30)).padding(.horizontal, 16).padding(.bottom, 12)
    }
}

private struct TerminalWeb: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> UIView { let box = UIView(); attach(box); return box }
    func updateUIView(_ box: UIView, context: Context) { if view.superview !== box { attach(box) } }
    private func attach(_ box: UIView) { view.removeFromSuperview(); view.frame = box.bounds; view.autoresizingMask = [.flexibleWidth, .flexibleHeight]; box.addSubview(view) }
}

struct ShellTask: Equatable { var id = UUID(); var wish: String; var script: String; var output: String?; var code = 0; var summary = ""; var running = false }

/// Skript der KI. Es läuft erst, wenn der Nutzer zustimmt.
struct ScriptPanel: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        if let t = c.script {
            VStack(alignment: .leading, spacing: 12) {
                Text(t.output == nil ? "Vorschlag" : t.code == 0 ? "Fertig" : "Fehler, Code \(t.code)").font(.wide(18, .semibold)).foregroundStyle(t.code == 0 ? Ink.primary : Color(hex: 0xFFB35C))
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !t.summary.isEmpty { Text(t.summary).font(.read).lineSpacing(3).foregroundStyle(Ink.primary).textSelection(.enabled) }
                        if let out = t.output { Text(out.isEmpty ? "Keine Ausgabe" : out).font(.system(size: 13, design: .monospaced)).foregroundStyle(Ink.secondary).textSelection(.enabled) }
                        else { TextEditor(text: Binding(get: { c.script?.script ?? "" }, set: { c.script?.script = $0 })).font(.system(size: 14, design: .monospaced)).scrollContentBackground(.hidden).autocorrectionDisabled().textInputAutocapitalization(.never).frame(minHeight: 110) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 220)
                HStack(spacing: 12) {
                    ActionButton(title: t.output == nil ? "Verwerfen" : "Schließen") { c.stopAll(); withAnimation(.torque) { c.script = nil } }
                    Spacer()
                    if t.running { ProgressView().frame(height: 44) }
                    else if t.output == nil { ActionButton(title: "Ausführen", icon: "play.fill", filled: true) { c.runScript() } }
                    else if t.code != 0 { ActionButton(title: "Reparieren", filled: true) { c.writeScript(for: t.wish, after: t) } }
                }
            }.padding(16).plate(strong: true).padding(.horizontal, 16).padding(.bottom, 12)
        }
    }
}
