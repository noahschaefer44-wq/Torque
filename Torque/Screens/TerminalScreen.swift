import SwiftUI
import TorqueCore
import WebKit

/// Linux auf einer Bildröhre. Die Röhre füllt die Seite, bedient wird sie mit Tastatur oder über Watt.
struct TerminalScreen: View {
    @Environment(Conductor.self) private var c
    @State private var wish = ""
    @State private var reply = ""
    @State private var shown: ScriptShown?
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
            if c.script != nil { ScriptPanel { shown = $0 }.transition(.move(edge: .bottom).combined(with: .opacity)) }
            else if c.linux.state == .ready { keys }
            if c.linux.running { answer } else if c.script?.busy != true { ask }
        }
        .sheet(item: $shown) { ScriptSheet(open: $0.name).environment(c).environment(\.accent, c.accent) }
        .padding(.bottom, 6)
        .animation(.torque, value: c.script?.phase)
        .animation(.quick, value: c.linux.waits)
        .onChange(of: c.linux.waits) { _, w in if w { AccessibilityNotification.Announcement("Das Programm wartet auf deine Eingabe. \(c.linux.question)").post() } }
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
        HStack(spacing: 6) {
            Button { shown = ScriptShown(name: nil) } label: { Image(systemName: "folder").font(.system(size: 18, weight: .medium)).foregroundStyle(c.accent).frame(width: 46, height: 46).contentShape(Rectangle()) }
                .buttonStyle(PressStyle()).accessibilityLabel("Deine Programme")
            TextField("", text: $wish, prompt: Text("Was soll Watt coden?").foregroundStyle(c.accent.opacity(0.6)), axis: .vertical).font(.pixel(15)).foregroundStyle(c.accent).lineLimit(1...4).focused($typing).frame(minHeight: 46)
            arrow("Watt beauftragen", off: wish.trimmingCharacters(in: .whitespaces).isEmpty || c.busy) { let w = wish; wish = ""; typing = false; c.writeScript(for: w) }
        }.modifier(Bar(strong: false))
    }
    /// Eingabe für das laufende Programm. Man kann auch direkt in die Röhre tippen.
    private var answer: some View {
        HStack(spacing: 6) {
            TextField("", text: $reply, prompt: Text(c.linux.waits ? (c.linux.question.isEmpty ? "Deine Eingabe" : c.linux.question) : "Läuft gerade").foregroundStyle(c.accent.opacity(0.6))).font(.pixel(15)).foregroundStyle(c.accent)
                .autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.send).focused($typing).frame(minHeight: 46).padding(.leading, 15)
                .onSubmit { send(); typing = true }
            arrow("Eingabe senden", off: false) { send() }
        }.modifier(Bar(strong: c.linux.waits))
    }
    private func send() { c.linux.type(reply + "\n"); reply = ""; c.sounds.play(.shift) }
    private func arrow(_ label: String, off: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold)).foregroundStyle(Ink.onLight).frame(width: 46, height: 46).background(c.accent.opacity(off ? 0.4 : 1), in: Circle()) }
            .buttonStyle(PressStyle()).disabled(off).accessibilityLabel(label)
    }
    private struct Bar: ViewModifier {
        @Environment(\.accent) private var accent
        var strong: Bool
        func body(content: Content) -> some View {
            content.padding(5).overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(accent.opacity(strong ? 1 : 0.4), lineWidth: strong ? 2 : 1).allowsHitTesting(false) }.padding(.horizontal, 16)
        }
    }
}

private struct TerminalWeb: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> UIView { let box = UIView(); attach(box); return box }
    func updateUIView(_ box: UIView, context: Context) { if view.superview !== box { attach(box) } }
    private func attach(_ box: UIView) { view.removeFromSuperview(); view.frame = box.bounds; view.autoresizingMask = [.flexibleWidth, .flexibleHeight]; box.addSubview(view) }
}

struct ScriptShown: Identifiable { var name: String?; var id: String { name ?? "" } }

/// Was Watt gerade mit einem Programm macht, Schritt für Schritt mit laufender Zeit.
struct ScriptPanel: View {
    @Environment(Conductor.self) private var c
    var show: (ScriptShown) -> Void
    var body: some View {
        if let t = c.script {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title(t)).font(.wide(18)).foregroundStyle(failed(t) ? Ink.warn : Ink.primary).fixedSize(horizontal: false, vertical: true)
                        if let line = detail(t) { Text(line).font(.ui(15)).foregroundStyle(Ink.secondary).lineLimit(5).fixedSize(horizontal: false, vertical: true) }
                        if t.busy, !t.model.isEmpty { Text("Es schreibt: \(t.model)").font(.small).foregroundStyle(Ink.muted) }
                    }
                    Spacer(minLength: 0)
                    if c.rig.watt { WattFigure(pose: pose(t)).frame(width: 60, height: 78).accessibilityHidden(true) }
                }
                if t.phase == .working || t.phase == .stopped || failed(t) { steps(t) }
                content(t)
                buttons(t)
            }.padding(16).plate(strong: true).padding(.horizontal, 16)
        }
    }

    private func steps(_ t: ShellTask) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(t.steps.suffix(4)) { s in
                HStack(spacing: 10) {
                    Lamp(on: s.end == nil)
                    Text(s.title).font(.small).foregroundStyle(s.end == nil ? Ink.primary : Ink.muted).contentTransition(.numericText())
                    Spacer(minLength: 8)
                    Group { if let end = s.end { Text("\(max(1, Int(end.timeIntervalSince(s.start).rounded()))) s") } else { Text(s.start, style: .timer) } }
                        .font(.small).monospacedDigit().foregroundStyle(Ink.muted).multilineTextAlignment(.trailing)
                }.accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func content(_ t: ShellTask) -> some View {
        switch t.phase {
        case .working where !t.code.isEmpty:
            ScrollView { Text(t.code).font(.pixel(12)).lineSpacing(3).foregroundStyle(c.accent).frame(maxWidth: .infinity, alignment: .leading) }
                .defaultScrollAnchor(.bottom).frame(height: 120).accessibilityLabel("Code, \(t.code.components(separatedBy: "\n").count) Zeilen")
        case .approve:
            TextEditor(text: Binding(get: { c.script?.code ?? "" }, set: { c.script?.code = $0 })).font(.pixel(13)).foregroundStyle(c.accent).scrollContentBackground(.hidden)
                .autocorrectionDisabled().textInputAutocapitalization(.never).frame(height: 160).accessibilityLabel("Code")
        default: EmptyView()
        }
    }

    @ViewBuilder private func buttons(_ t: ShellTask) -> some View {
        HStack(spacing: 10) {
            if t.busy {
                ActionButton(title: t.stopping ? "Bricht ab" : "Abbrechen") { c.stopScript() }.disabled(t.stopping).opacity(t.stopping ? 0.5 : 1)
                Spacer()
                if t.phase == .running, let s = t.steps.last { Text(s.start, style: .timer).font(.small).monospacedDigit().foregroundStyle(Ink.muted).frame(minHeight: 48) }
            } else {
                ActionButton(title: "Schließen") { c.closeScript() }
                Spacer()
                switch t.phase {
                case .approve: ActionButton(title: "Ausführen", filled: true) { c.approveScript() }
                case .install: ActionButton(title: "Installieren", filled: true) { c.installForScript() }
                case .failed:
                    if !t.code.isEmpty { ActionButton(title: "Code") { keep(t) } }
                    ActionButton(title: t.code.isEmpty ? "Noch einmal" : "Reparieren", filled: true) { c.repairScript() }
                default:
                    if !t.code.isEmpty {
                        ActionButton(title: "Code") { keep(t) }
                        ActionButton(title: "Starten", filled: true) { c.runCode(t.code, name: t.name, wish: t.wish) }
                    } else { ActionButton(title: "Noch einmal", filled: true) { c.repairScript() } }
                }
            }
        }
    }
    /// Auch ein Programm, das noch nie lief, lässt sich ansehen und ändern.
    private func keep(_ t: ShellTask) { show(ScriptShown(name: t.name)) }

    private func failed(_ t: ShellTask) -> Bool { if case .failed = t.phase { true } else { false } }
    private func title(_ t: ShellTask) -> String {
        if t.stopping, t.busy { return "Bricht ab" }
        switch t.phase {
        case .working: return t.round > 0 ? "Versuch \(t.round + 1) von 3" : "Watt arbeitet"
        case .running: return c.linux.waits ? "Du bist dran" : c.linux.running ? "\(t.name.isEmpty ? "Es" : t.name) läuft" : "Startet"
        case .approve: return "Soll das laufen?"
        case .install: return "Es fehlt etwas"
        case .failed: return "Das ging nicht"
        case .stopped: return "Abgebrochen"
        case .done: return t.name
        }
    }
    private func detail(_ t: ShellTask) -> String? {
        switch t.phase {
        case .running: c.linux.waits ? "Tipp deine Eingabe unten ein." : t.steps.last?.title
        case .approve(let why): why
        case .install(let p): "Das Programm braucht \(p.joined(separator: ", ")). Geprüft aus dem Alpine-Archiv, dafür ist Netz nötig."
        case .failed(let why): why
        case .done: t.say
        default: nil
        }
    }
    private func pose(_ t: ShellTask) -> WattPose {
        switch t.phase { case .working: .think; case .running: c.linux.waits ? .point : .listen; case .approve, .install: .listen; case .failed: .worry; case .stopped: .sip; case .done: .smirk }
    }
}

/// Programme im Linux-Ordner: ansehen, ändern, starten.
struct ScriptSheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State var open: String?
    @State private var files: [URL] = []
    @State private var code = ""
    @State private var saved = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let name = open {
                HStack {
                    Button { open = nil } label: { Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).foregroundStyle(c.accent).frame(width: 44, height: 44) }.accessibilityLabel("Alle Programme")
                    Text(name).font(.wide(19)).foregroundStyle(Ink.primary).lineLimit(1)
                }
                TextEditor(text: $code).font(.pixel(13)).foregroundStyle(c.accent).scrollContentBackground(.hidden).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityLabel("Code von \(name)")
                HStack(spacing: 10) {
                    if let old = c.script?.previous, c.script?.name == name, old != code { ActionButton(title: "Alte Fassung") { code = old } }
                    Spacer()
                    if code != saved { ActionButton(title: "Sichern") { c.saveScript(name, code); saved = code } }
                    ActionButton(title: "Starten", filled: true) { dismiss(); c.runCode(code, name: name, wish: "\(name) starten") }.disabled(c.script?.busy == true || code.isEmpty)
                }
            } else {
                Text("Deine Programme").font(.wide(19)).foregroundStyle(Ink.primary)
                if files.isEmpty { Text("Noch keine. Sag Watt, was er coden soll, dann liegt es hier und in der Dateien-App unter Torque.").font(.ui(15)).foregroundStyle(Ink.secondary) }
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(files, id: \.self) { u in
                            Button { open = u.lastPathComponent } label: {
                                HStack { Text(u.lastPathComponent).font(.pixel(15)).foregroundStyle(c.accent); Spacer(); Image(systemName: "chevron.right").font(.small).foregroundStyle(Ink.muted) }.frame(minHeight: 50).contentShape(Rectangle())
                            }.buttonStyle(PressStyle())
                            Rectangle().fill(Ink.line).frame(height: 1)
                        }
                    }
                }
            }
        }
        .padding(20).padding(.top, 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationBackground(Color(red: 0.05, green: 0.043, blue: 0.035))
        .onAppear { files = LinuxBox.scripts(); load() }
        .onChange(of: open) { files = LinuxBox.scripts(); load() }
    }
    private func load() {
        guard let name = open else { return }
        // Was Watt zuletzt schrieb, kann noch unterwegs zum Ordner sein
        saved = (try? String(contentsOf: LinuxBox.folder.appending(path: name), encoding: .utf8)) ?? ""
        code = c.script.flatMap { $0.name == name ? $0.code : nil } ?? saved
    }
}
