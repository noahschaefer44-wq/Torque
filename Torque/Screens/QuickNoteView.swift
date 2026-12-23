import SwiftUI
import TorqueCore

/// Blitznotiz: reden, fertig. Danach steht da, wo es gelandet ist, und ein Tippen räumt es um.
struct QuickNoteView: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var note = QuickNote.shared
    @FocusState private var typing: Bool
    /// Startet das Mikrofon beim Öffnen.
    var speakNow = true

    private var pose: WattPose {
        switch note.phase {
        case .listening: .listen
        case .sorting: .think
        case .done: note.problem == nil ? .smirk : .worry
        case .idle: note.problem == nil ? .idle : .worry
        }
    }
    private var words: String {
        switch note.phase {
        case .listening: c.listener.transcript.isEmpty ? "Ich höre." : c.listener.transcript
        case .sorting: "Moment, ich suche das Fach."
        case .done: note.problem ?? note.filed?.kind.filed ?? ""
        case .idle: note.problem ?? (note.draft.isEmpty ? "Was war das gerade für ein Gedanke?" : "Noch nicht abgelegt.")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 12) {
                WattFigure(pose: pose, level: { c.listener.level }).frame(width: 118, height: 154)
                ScrollView {
                    Text(words).font(note.phase == .listening ? .ui(20) : .wide(20)).lineSpacing(4).foregroundStyle(Ink.primary)
                        .frame(maxWidth: .infinity, alignment: .leading).contentTransition(.opacity).animation(calm ? nil : .quick, value: words)
                }.defaultScrollAnchor(.bottom).scrollIndicators(.hidden).frame(height: 132).padding(.bottom, 10)
            }.padding(.horizontal, 20).padding(.top, 24)
            ScrollView {
                VStack(spacing: 16) {
                    if let f = note.filed { result(f).transition(.move(edge: .bottom).combined(with: .opacity)) } else { history }
                }.padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 24)
            }.scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
            if note.filed == nil { entry } else { closing }
        }
        .animation(calm ? .quick : .torque, value: note.filed)
        .sensoryFeedback(.success, trigger: note.filed) { _, new in new != nil }
        .presentationDetents([.medium, .large]).presentationBackground(Color.black.opacity(0.94)).presentationDragIndicator(.visible).presentationCornerRadius(20)
        .onAppear { if speakNow, note.draft.isEmpty { note.listen() } }
        .onDisappear { note.close() }
    }

    private func result(_ f: QuickNote.Filed) -> some View {
        Panel(title: f.kind.name) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(f.title).font(.ui(19, .medium)).foregroundStyle(Ink.primary).lineLimit(4)
                    if let t = f.time { Text(t).font(.read).foregroundStyle(c.accent) } else if f.kind == .task { Text("Ohne Datum").font(.read).foregroundStyle(Ink.secondary) }
                }
                Text("Falsches Fach?").font(.small).foregroundStyle(Ink.secondary)
                HStack(spacing: 8) {
                    ForEach(NoteKind.allCases.filter { $0 != f.kind }, id: \.self) { k in
                        Button { note.move(f, to: k) } label: {
                            VStack(spacing: 6) { Image(systemName: k.symbol).font(.system(size: 18, weight: .medium)); Text(k.name).font(.ui(13, .medium)).lineLimit(1).minimumScaleFactor(0.75) }
                                .foregroundStyle(Ink.primary).frame(maxWidth: .infinity, minHeight: 62).background(Ink.field, in: Plate(cut: 10)).contentShape(Rectangle())
                        }.buttonStyle(PressStyle()).accessibilityLabel("Umsortieren nach \(k.name)")
                    }
                }.disabled(note.phase == .sorting).opacity(note.phase == .sorting ? 0.5 : 1)
            }
        }
    }
    private var closing: some View {
        HStack(spacing: 12) {
            ActionButton(title: "Rückgängig", icon: "arrow.uturn.backward") { if let f = note.filed { note.undo(f) } }
            Spacer()
            ActionButton(title: "Passt", filled: true) { dismiss() }
        }.disabled(note.phase == .sorting).padding(.horizontal, 20).padding(.bottom, 12)
    }

    private var entry: some View {
        HStack(alignment: .bottom, spacing: 4) {
            TextField("", text: $note.draft, prompt: Text("Oder tippen").foregroundStyle(Ink.muted), axis: .vertical).lineLimit(1...4).focused($typing).font(.read).foregroundStyle(Ink.primary)
                .padding(.leading, 14).padding(.vertical, 12).disabled(note.phase == .listening || note.phase == .sorting)
            Button(action: press) {
                Image(systemName: note.phase == .listening ? "checkmark" : note.draft.isEmpty ? "mic.fill" : "arrow.up").font(.system(size: 19, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(Ink.onLight).frame(width: 46, height: 46).background(note.phase == .listening ? c.accent : Ink.primary, in: Circle())
            }.disabled(note.phase == .sorting).accessibilityLabel(note.phase == .listening ? "Fertig" : note.draft.isEmpty ? "Sprechen" : "Ablegen")
        }.padding(5).glassEffect(.regular, in: .rect(cornerRadius: 28)).padding(.horizontal, 16).padding(.bottom, 12)
    }
    private func press() {
        if note.phase == .listening { note.finishListening() }
        else if note.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { typing = false; note.listen() }
        else { typing = false; note.submit(note.draft) }
    }

    /// Zuletzt Abgelegtes, auch von Siri. Hinter Face ID bleibt es weg.
    @ViewBuilder private var history: some View {
        if !note.recent.isEmpty, !c.needsKey(.memory), note.phase != .listening {
            Panel(title: "Zuletzt") {
                VStack(spacing: 0) {
                    ForEach(note.recent.prefix(5)) { f in
                        HStack(spacing: 12) {
                            Image(systemName: f.kind.symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(Ink.secondary).frame(width: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(f.title).font(.read).foregroundStyle(Ink.primary).lineLimit(1)
                                Text([f.kind.name, f.time].compactMap { $0 }.joined(separator: ", ")).font(.small).foregroundStyle(Ink.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Button { note.undo(f) } label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 16, weight: .semibold)).foregroundStyle(Ink.primary).frame(width: 46, height: 46).contentShape(Rectangle()) }
                                .accessibilityLabel("\(f.title) rückgängig machen")
                        }.frame(minHeight: 54)
                    }
                }
            }
        }
    }
}
