import SwiftUI
import WebKit

/// Linux auf einer Bildröhre. Die Röhre füllt die Seite, bedient wird sie mit Tastatur oder über Watt.
struct TerminalScreen: View {
    @Environment(Conductor.self) private var c
    @State private var wish = ""
    @FocusState private var typing: Bool
    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                CoreSlot(module: .terminal, fill: 0.5)
                if let web = c.linux.web { TerminalWeb(view: web).clipShape(.rect(cornerRadius: 26)) }
                if case .failed(let why) = c.linux.state {
                    VStack(spacing: 18) {
                        Text(why).font(.pixel(16)).lineSpacing(6).foregroundStyle(c.accent).multilineTextAlignment(.center)
                        ActionButton(title: "Neu starten", filled: true) { c.linux.start(); c.linux.show(true) }
                    }.padding(28)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if c.script != nil { ScriptPanel().transition(.move(edge: .bottom).combined(with: .opacity)) }
            else { if c.linux.state == .ready { keys }; ask }
        }
        .padding(.bottom, 6)
        .animation(.torque, value: c.script == nil)
        .onChange(of: c.linux.state) { _, s in if s == .ready { c.tuneTube(); c.linux.show(c.page == .terminal) } }
    }
    /// Tasten, die der iOS-Tastatur fehlen.
    private var keys: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                key("esc", "\u{1b}"); key("tab", "\t"); key("ctrl C", "\u{3}"); key("ctrl D", "\u{4}")
                icon("arrow.up", "Hoch", "\u{1b}[A"); icon("arrow.down", "Runter", "\u{1b}[B"); icon("arrow.left", "Links", "\u{1b}[D"); icon("arrow.right", "Rechts", "\u{1b}[C")
                key("|", "|"); key("~", "~"); key("/", "/"); key("-", "-")
                Button { c.linux.hideKeyboard() } label: { Image(systemName: "keyboard.chevron.compact.down").modifier(Cap()) }.accessibilityLabel("Tastatur ausblenden")
            }.padding(.horizontal, 16)
        }.scrollIndicators(.hidden)
    }
    private func key(_ t: String, _ send: String) -> some View { Button { c.linux.type(send) } label: { Text(t).modifier(Cap()) }.buttonStyle(PressStyle()) }
    private func icon(_ n: String, _ label: String, _ send: String) -> some View { Button { c.linux.type(send) } label: { Image(systemName: n).modifier(Cap()) }.buttonStyle(PressStyle()).accessibilityLabel(label) }
    private struct Cap: ViewModifier {
        @Environment(\.accent) private var accent
        func body(content: Content) -> some View {
            content.font(.pixel(14)).foregroundStyle(accent).padding(.horizontal, 12).frame(minWidth: 46, minHeight: 44)
                .background { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(accent.opacity(0.08)); RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(accent.opacity(0.28), lineWidth: 1) }
        }
    }
    private var ask: some View {
        HStack(spacing: 10) {
            TextField("", text: $wish, prompt: Text("Was soll Watt erledigen?").foregroundStyle(c.accent.opacity(0.6)), axis: .vertical).font(.pixel(15)).foregroundStyle(c.accent).lineLimit(1...4).focused($typing).frame(minHeight: 46)
            Button { let w = wish; wish = ""; typing = false; c.writeScript(for: w) } label: {
                Group { if c.busy { ProgressView().tint(Ink.onLight) } else { Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold)) } }
                    .foregroundStyle(Ink.onLight).frame(width: 46, height: 46).background(c.accent, in: Circle())
            }.buttonStyle(PressStyle()).disabled(wish.trimmingCharacters(in: .whitespaces).isEmpty || c.busy).accessibilityLabel("Watt beauftragen")
        }
        .padding(.leading, 20).padding(5)
        .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(c.accent.opacity(0.4), lineWidth: 1).allowsHitTesting(false) }
        .padding(.horizontal, 16)
    }
}

private struct TerminalWeb: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> UIView { let box = UIView(); attach(box); return box }
    func updateUIView(_ box: UIView, context: Context) { if view.superview !== box { attach(box) } }
    private func attach(_ box: UIView) { view.removeFromSuperview(); view.frame = box.bounds; view.autoresizingMask = [.flexibleWidth, .flexibleHeight]; box.addSubview(view) }
}

struct ShellTask: Equatable { var id = UUID(); var wish: String; var script: String; var output: String?; var code = 0; var running = false }

/// Skript der KI, das eine Zustimmung braucht oder gescheitert ist.
struct ScriptPanel: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        if let t = c.script {
            VStack(alignment: .leading, spacing: 12) {
                Text(t.output == nil ? "Soll das laufen?" : "Fehler \(t.code)").font(.wide(19)).foregroundStyle(t.output == nil ? Ink.primary : Ink.warn)
                ScrollView {
                    if let out = t.output { Text(out.isEmpty ? "Keine Ausgabe" : out).font(.pixel(13)).lineSpacing(4).foregroundStyle(c.accent).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    else { TextEditor(text: Binding(get: { c.script?.script ?? "" }, set: { c.script?.script = $0 })).font(.pixel(14)).foregroundStyle(c.accent).scrollContentBackground(.hidden).autocorrectionDisabled().textInputAutocapitalization(.never).frame(minHeight: 110) }
                }.frame(maxHeight: 200)
                HStack(spacing: 12) {
                    ActionButton(title: t.output == nil ? "Verwerfen" : "Schließen") { c.stopAll(); withAnimation(.torque) { c.script = nil } }
                    Spacer()
                    if t.running { ProgressView().frame(height: 48) }
                    else if t.output == nil { ActionButton(title: "Ausführen", filled: true) { c.runScript() } }
                    else { ActionButton(title: "Reparieren", filled: true) { c.writeScript(for: t.wish, after: t) } }
                }
            }.padding(16).plate(strong: true).padding(.horizontal, 16)
        }
    }
}
