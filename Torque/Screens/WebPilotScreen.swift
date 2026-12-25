import SwiftUI
import TorqueCore
import WebKit

/// Browser, den Slimely bedient. Die Seite bleibt immer sichtbar, unten steht, was er gerade tut.
struct WebPilotScreen: View {
    @Environment(Conductor.self) private var c
    @Environment(\.scenePhase) private var scene
    @State private var address = ""
    @State private var wish = ""
    @State private var answer = ""
    @State private var log = false
    @FocusState private var focus: Field?
    private enum Field { case address, wish, answer }
    private let pilot = WebPilot.shared

    var body: some View {
        VStack(spacing: 0) {
            bar
            ZStack {
                if let web = pilot.web, pilot.hasPage {
                    PilotWeb(view: web).allowsHitTesting(!pilot.phase.runs)
                        .overlay { Rectangle().strokeBorder(c.accent, lineWidth: 3).opacity(pilot.phase.runs ? 1 : 0).allowsHitTesting(false).animation(.quick, value: pilot.phase.runs) }
                } else { empty }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            deck
        }
        .task { await pilot.prepare() }
        // Slimely klickt nur, solange du zusehen kannst
        .onDisappear { pilot.takeOver() }
        // Im Hintergrund steht WebKit still. Slimely gibt das Steuer ab, statt ins Leere zu klicken.
        .onChange(of: scene) { _, new in if new == .background { pilot.takeOver() } }
        .onChange(of: pilot.domain) { _, new in if focus != .address { address = new } }
        .sheet(isPresented: $log) { StepLog(steps: pilot.steps).environment(c).environment(\.accent, c.accent) }
        .alert("Die Seite fragt", isPresented: Binding(get: { pilot.question != nil }, set: { shown in
            guard !shown, let q = pilot.question else { return }
            pilot.question = nil
            // iOS kann das Schließen vor dem Knopf melden. Erst danach zählt es als Nein.
            Task { @MainActor in try? await Task.sleep(for: .milliseconds(400)); q.answer(false) }
        }), presenting: pilot.question) { q in
            Button("Ja") { q.answer(true); pilot.question = nil }
            Button("Nein", role: .cancel) { q.answer(false); pilot.question = nil }
        } message: { Text($0.text) }
    }

    private var bar: some View {
        HStack(spacing: 2) {
            Button { pilot.back() } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("Zurück").disabled(!pilot.hasPage || pilot.phase.runs)
            TextField("", text: $address, prompt: Text("Adresse oder Suche").foregroundStyle(Ink.muted)).focused($focus, equals: .address)
                .keyboardType(.webSearch).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go)
                .font(.read).foregroundStyle(Ink.primary).padding(.horizontal, 14).frame(minHeight: 44).background { Plate(cut: 8).fill(Ink.field) }
                .onSubmit { let a = address; Task { await pilot.go(to: a) } }.disabled(pilot.phase.runs)
            Button { pilot.reload() } label: { Image(systemName: "arrow.clockwise").symbolEffect(.pulse, isActive: pilot.loading).frame(width: 44, height: 44) }.accessibilityLabel(pilot.loading ? "Lädt" : "Neu laden").disabled(!pilot.hasPage || pilot.phase.runs)
        }
        .font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.primary).padding(.horizontal, 8).padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    private var empty: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WattFigure(pose: .point).frame(width: 150, height: 196)
                Text(pilot.driver == nil ? "Ich lese dir vor, was drinsteht." : "Sag mir, was ich im Netz erledigen soll.").font(.wide(22)).foregroundStyle(Ink.primary)
                Text(pilot.driver == nil ? "Zum Klicken und Ausfüllen brauche ich Netz und Gemini. Öffne oben eine Seite, dann fasse ich sie zusammen." : "Du siehst jeden Schritt. Kaufen, Buchen, Löschen, Passwörter und Kartendaten tippst immer du.").font(.read).lineSpacing(3).foregroundStyle(Ink.secondary)
            }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(24)
        }.scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Unten

    private var deck: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let n = pilot.notice {
                Button { withAnimation(.quick) { pilot.notice = nil } } label: { ProblemLine(text: n).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityHint("Tippen zum Ausblenden")
            }
            if pilot.reading || pilot.summary != nil { reader } else { stage }
        }
        .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.sheet)
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
        .animation(.torque, value: pilot.phase).animation(.quick, value: pilot.notice)
    }

    @ViewBuilder private var stage: some View {
        switch pilot.phase {
        case .looking, .thinking, .acting:
            HStack(alignment: .center, spacing: 10) {
                WattFigure(pose: pilot.phase == .looking ? .listen : pilot.phase == .thinking ? .think : .point).frame(width: 62, height: 81)
                Button { log = true } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pilot.phase == .looking ? "Schaut hin" : pilot.phase == .thinking ? "Überlegt" : "Tippt").font(.ui(17, .medium)).foregroundStyle(Ink.primary)
                        Text(last).font(.small).foregroundStyle(moved ? c.accent : Ink.secondary).lineLimit(2).multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Zeigt alle Schritte")
            }
            HStack(spacing: 10) {
                ActionButton(title: "Stopp", icon: "stop.fill", filled: true) { pilot.stop() }
                ActionButton(title: "Ich mach kurz selbst") { pilot.takeOver() }
            }
        case .yours(let why):
            speech(why, .worry)
            Text("Danach lese ich die Seite wieder mit, auch was nach einer Anmeldung dort steht.").font(.small).foregroundStyle(Ink.secondary)
            HStack(spacing: 10) {
                ActionButton(title: "Weiter, Slimely", filled: true) { pilot.resume() }
                ActionButton(title: "Aufhören") { pilot.stop() }
            }
        case .asking(let text):
            speech(text, .listen)
            WishField(prompt: "Deine Antwort", text: $answer, lines: 1...4).focused($focus, equals: .answer)
            HStack(spacing: 10) {
                ActionButton(title: "Antworten", filled: true) { let a = answer; answer = ""; focus = nil; pilot.resume(a) }.disabled(answer.trimmingCharacters(in: .whitespaces).isEmpty)
                ActionButton(title: "Aufhören") { focus = nil; pilot.stop() }
            }
        case .done(let text):
            ScrollView { speech(text, .smirk) }.frame(maxHeight: 220).scrollBounceBehavior(.basedOnSize)
            order
        case .failed(let text):
            ProblemLine(text: text)
            order
        case .idle: order
        }
    }

    @ViewBuilder private var order: some View {
        if let k = pilot.driver {
            HStack(alignment: .bottom, spacing: 8) {
                WishField(prompt: pilot.hasPage ? "Was soll Slimely hier tun?" : "Such mir die Öffnungszeiten vom Hallenbad", text: $wish, lines: 1...4).focused($focus, equals: .wish)
                Button { let w = wish; wish = ""; focus = nil; pilot.begin(w) } label: { Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold)).foregroundStyle(Ink.onLight).frame(width: 48, height: 48).background(Ink.primary, in: Circle()) }
                    .buttonStyle(PressStyle()).accessibilityLabel("Slimely losschicken").disabled(wish.trimmingCharacters(in: .whitespacesAndNewlines).count < 4).opacity(wish.trimmingCharacters(in: .whitespacesAndNewlines).count < 4 ? 0.4 : 1)
            }
            Text("\(CloudDesk.name(k)) bekommt deinen Auftrag und den Text jeder Seite, die Slimely dabei öffnet. Was in Feldern steht, nicht.").font(.small).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if pilot.hasPage {
            HStack(spacing: 10) {
                ActionButton(title: "Seite zusammenfassen", filled: pilot.driver == nil) { focus = nil; pilot.summarize() }
                if !pilot.steps.isEmpty { ActionButton(title: "Verlauf") { log = true } }
                Button { withAnimation(.torque) { address = ""; pilot.close() } } label: { Image(systemName: "xmark.bin").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.secondary).frame(width: 46, height: 46) }.accessibilityLabel("Browser leeren, Anmeldungen vergessen")
            }
        }
    }
    @ViewBuilder private var reader: some View {
        HStack(alignment: .top, spacing: 10) {
            WattFigure(pose: pilot.summary == nil ? .think : .talk).frame(width: 62, height: 81)
            ScrollView { Text(pilot.summary ?? "Liest die Seite").font(.read).lineSpacing(3).foregroundStyle(Ink.primary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 220).scrollBounceBehavior(.basedOnSize)
        }
        ActionButton(title: pilot.reading ? "Aufhören" : "Schließen") { withAnimation(.torque) { pilot.closeSummary() } }
    }
    private func speech(_ text: String, _ pose: WattPose) -> some View {
        HStack(alignment: .top, spacing: 10) {
            WattFigure(pose: pose).frame(width: 62, height: 81)
            Text(text).font(.read).lineSpacing(3).foregroundStyle(Ink.primary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
        }
    }
    private var last: String { pilot.steps.last?.text ?? "Noch kein Schritt" }
    private var moved: Bool { pilot.steps.last?.isMove ?? false }
}

private struct StepLog: View {
    @Environment(\.accent) private var accent
    var steps: [WebPilot.Step]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Was Slimely getan hat").font(.wide(22)).foregroundStyle(Ink.primary).padding(.bottom, 12)
                if steps.isEmpty { Text("Noch nichts.").font(.read).foregroundStyle(Ink.secondary) }
                ForEach(Array(steps.enumerated()), id: \.element.id) { i, s in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(i + 1)").font(.small).monospacedDigit().foregroundStyle(Ink.muted).frame(width: 26, alignment: .trailing)
                        Text(s.text).font(.read).foregroundStyle(s.isMove ? accent : Ink.primary).textSelection(.enabled)
                    }.padding(.vertical, 9)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
        }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationBackground(Ink.sheet).preferredColorScheme(AppDesign.calm ? nil : .dark)
    }
}

private struct PilotWeb: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> UIView { let box = UIView(); attach(box); return box }
    func updateUIView(_ box: UIView, context: Context) { if view.superview !== box { attach(box) } }
    private func attach(_ box: UIView) { view.removeFromSuperview(); view.frame = box.bounds; view.autoresizingMask = [.flexibleWidth, .flexibleHeight]; box.addSubview(view) }
}
