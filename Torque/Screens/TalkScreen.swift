import SwiftUI

/// Live-Gespräch. Der Kern füllt die Bühne und bewegt sich mit der echten Stimme.
struct TalkScreen: View {
    @Environment(Conductor.self) private var c
    @State private var held = false
    private var line: String {
        switch c.talk.phase {
        case .listening: c.listener.transcript.isEmpty ? "Ich höre zu" : c.listener.transcript
        case .thinking: c.step ?? "Moment"
        case .speaking: Blocks.visible(c.live.isEmpty ? c.chat.messages.last?.text ?? "" : c.live)
        case .idle: c.talk.problem ?? "Halt die Taste und red. Oder tipp Slimely an."
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(c.brain.lastModelName.isEmpty ? c.brain.activeModelName : c.brain.lastModelName).font(.small).foregroundStyle(Ink.secondary)
                Spacer()
                Button { c.back() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.primary).frame(width: 46, height: 46).glassEffect(.regular.interactive(), in: .circle) }.accessibilityLabel("Gespräch beenden")
            }.padding(.horizontal, 24).padding(.top, 10)
            SlimeSlot().frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle()).onTapGesture { c.talk.tap() }
                .accessibilityLabel("Unterbrechen oder weiterreden").accessibilityAddTraits(.isButton)
            ScrollView {
                Text(line).font(.wide(24, .medium)).lineSpacing(7).multilineTextAlignment(.center).foregroundStyle(c.talk.phase == .listening && c.listener.transcript.isEmpty ? Ink.secondary : Ink.primary)
                    .frame(maxWidth: .infinity).padding(.horizontal, 32).padding(.bottom, 22).contentTransition(.opacity).animation(.quick, value: line)
            }.scrollIndicators(.hidden).defaultScrollAnchor(.bottom).frame(height: 190)
            Text(held ? "Loslassen zum Senden" : "Halten zum Sprechen").font(.ui(17, .semibold)).foregroundStyle(Ink.onLight)
                .frame(maxWidth: .infinity, minHeight: 64).background(held ? c.accent : Ink.primary, in: Capsule()).scaleEffect(held ? 0.97 : 1)
                .contentShape(Capsule())
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !held { held = true; c.talk.press() } }.onEnded { _ in held = false; c.talk.release() })
                .sensoryFeedback(.impact(weight: .heavy), trigger: held).animation(.quick, value: held)
                .padding(.horizontal, 24).padding(.bottom, 20)
                .accessibilityElement().accessibilityLabel("Sprechen").accessibilityAddTraits(.isButton).accessibilityAction { c.talk.tap() }
        }
    }
}

/// Fokus: Die Feder läuft mit der echten Restzeit ab.
struct FocusScreen: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            ZStack {
                SlimeSlot()
                if let end = c.focusEnd { FocusClock(end: end) }
            }.frame(height: 400)
            Spacer()
            if let next = c.agenda.events.first(where: { !$0.isAllDay && $0.start > Date() }), let end = c.focusEnd, next.start < end.addingTimeInterval(1800) {
                Text("Danach \(next.start.clock) \(next.title)").font(.read).foregroundStyle(Ink.secondary)
            }
            ActionButton(title: "Beenden") { c.stopFocus(done: false) }.padding(.vertical, 24)
        }
    }
}
