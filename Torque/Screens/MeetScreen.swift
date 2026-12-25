import SwiftUI
import TorqueCore

/// Slimely lernt dich kennen. Erst feste Fragen, danach denkt er sich aus deinen Antworten neue aus.
struct MeetScreen: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State private var question: QuizQuestion?
    @State private var own = ""
    @State private var searching = false
    @State private var away = false
    @FocusState private var typing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(c.meet.answered == 0 ? "Kennenlernen" : c.meet.answered == 1 ? "1 Antwort" : "\(c.meet.answered) Antworten").font(.read).foregroundStyle(Ink.secondary).monospacedDigit().contentTransition(.numericText())
                Spacer()
                Button(c.meet.answered == 0 ? "Später" : "Genug") { dismiss() }.font(.ui(17, .medium)).foregroundStyle(Ink.primary).frame(minHeight: 46)
            }.padding(.horizontal, 24)
            Spacer(minLength: 0)
            if !typing { WattFigure(pose: searching ? .think : question == nil ? .sip : .talk, facingLeft: away).frame(maxWidth: .infinity).frame(height: 240) }
            VStack(alignment: .leading, spacing: 16) {
                if let q = question {
                    Emerge(q.text, font: .wide(26)).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 8) {
                        ForEach(q.options, id: \.self) { o in
                            Button { take(o) } label: { Text(o).font(.ui(17, .medium)).foregroundStyle(Ink.primary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).padding(.horizontal, 18).background(Ink.field, in: .rect(cornerRadius: 16)).contentShape(Rectangle()) }.buttonStyle(PressStyle())
                        }
                    }.id(q.text).transition(.opacity)
                    HStack(spacing: 8) {
                        TextField("", text: $own, prompt: Text("Oder in deinen Worten").foregroundStyle(Ink.muted), axis: .vertical).font(.read).foregroundStyle(Ink.primary).focused($typing).padding(.leading, 18).frame(minHeight: 48)
                        if own.isEmpty { Button("Auslassen") { take("") }.font(.ui(16)).foregroundStyle(Ink.secondary).padding(.trailing, 14).frame(minHeight: 46) }
                        else { Button { take(own) } label: { Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold)).foregroundStyle(Ink.onLight).frame(width: 44, height: 44).background(Ink.primary, in: Circle()) }.accessibilityLabel("Antworten") }
                    }.padding(4).background { Capsule().strokeBorder(Ink.line, lineWidth: 1) }
                } else if searching { Text("Ich denk mir noch was aus.").font(.wide(24)).foregroundStyle(Ink.primary) }
                else {
                    Text("Reicht fürs Erste.").font(.wide(26)).foregroundStyle(Ink.primary)
                    Text("Was du gesagt hast, liegt im Gedächtnis. Dort kannst du es ansehen, ändern und löschen.").font(.read).lineSpacing(4).foregroundStyle(Ink.secondary)
                    ActionButton(title: "Gedächtnis öffnen", filled: true) { dismiss(); c.open(.memory) }
                }
            }.padding(24)
        }
        .background(Ink.ground).animation(.torque, value: question).animation(.torque, value: typing).preferredColorScheme(AppDesign.calm ? nil : .dark)
        .onDisappear { Task { await c.writeDossier() }; if !UserDefaults.standard.bool(forKey: "toured") { UserDefaults.standard.set(true, forKey: "toured"); withAnimation(.torque) { c.touring = true } } }
        .onAppear { question = c.meet.next(); if question == nil { more() } }
    }
    private func take(_ text: String) {
        guard let q = question else { return }
        typing = false; own = ""; c.sounds.play(.shift); away.toggle()
        if let fact = c.meet.answer(q, text) { c.memory.settle(fact) }
        question = c.meet.next()
        if question == nil { more() }
    }
    /// Eigene Fragen der KI, nur wenn eine auf dem iPhone oder eine freigegebene da ist
    private func more() {
        guard c.brain.canAnswerPersonal, !searching else { return }
        searching = true
        Task {
            let p = c.meet.followUps()
            if let out = try? await c.brain.completePersonal(system: p.system, prompt: p.prompt, maxTokens: 600) { c.meet.add(out) }
            searching = false; question = c.meet.next()
        }
    }
}
