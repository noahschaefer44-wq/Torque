import SwiftUI

struct JournalScreen: View {
    @Environment(Conductor.self) private var c
    @State private var open: JournalEntry?

    var body: some View {
        VStack(spacing: 16) {
            ModuleHeader(module: .journal, sub: c.recording ? "Aufnahme läuft" : count)
            if c.recording { recorder.transition(.opacity) } else { list.transition(.opacity) }
        }
        .animation(.torque, value: c.recording)
        .sheet(item: $open) { e in
            JournalDetail(entry: e).environment(c).environment(\.accent, c.accent)
                .presentationBackground(Color.black.opacity(0.9)).presentationDragIndicator(.visible).presentationCornerRadius(20)
        }
    }
    private var count: String { let n = c.journal.entries.count; return n == 0 ? "Noch leer" : n == 1 ? "1 Eintrag" : "\(n) Einträge" }

    private var recorder: some View {
        VStack(alignment: .leading, spacing: 20) {
            LevelTrace(level: { c.listener.level }).frame(height: 96)
            ScrollView {
                Text(c.listener.transcript.isEmpty ? (c.question ?? "Erzähl einfach. Pausen sind kein Problem.") : c.listener.transcript)
                    .font(.ui(20)).lineSpacing(6)
                    .foregroundStyle(c.listener.transcript.isEmpty ? Ink.muted : Ink.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.defaultScrollAnchor(.bottom)
            HStack {
                ActionButton(title: "Verwerfen") { c.discardJournal() }
                Spacer()
                ActionButton(title: "Fertig", icon: "checkmark", filled: true) { c.finishJournal() }
            }
        }
        .padding(20)
    }
    private var list: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if c.journal.entries.filter({ $0.mood > 0 }).count >= 3 { MoodStrip(entries: c.journal.entries).padding(.horizontal, 20).padding(.bottom, 16) }
                    ForEach(Array(c.journal.entries.enumerated()), id: \.element.id) { i, e in
                        Button { open = e } label: { row(e) }.buttonStyle(PressStyle())
                    }
                    if c.journal.entries.isEmpty {
                        Text("Sprich deinen Tag ein. Torque macht daraus einen lesbaren Eintrag und behält den Originaltext.")
                            .font(.read).lineSpacing(4).foregroundStyle(Ink.secondary).padding(20)
                    }
                }.padding(.bottom, 24)
            }.scrollIndicators(.hidden)
            HStack(spacing: 12) {
            ActionButton(title: "Frag mich", icon: "questionmark") { c.askAboutDay() }.disabled(c.busy).opacity(c.busy ? 0.5 : 1)
            Button { c.startJournal() } label: {
                HStack(spacing: 12) { Image(systemName: "mic.fill"); Text("Sprechen") }
                    .font(.ui(17, .semibold)).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color.white, in: Capsule())
            }.buttonStyle(PressStyle())
            }.padding(.horizontal, 16).padding(.bottom, 12)
        }
    }
    private func row(_ e: JournalEntry) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 0) {
                Text(e.date.formatted(.dateTime.day())).font(.wide(24, .semibold)).foregroundStyle(Ink.primary)
                Text(e.date.formatted(.dateTime.locale(.de).month(.abbreviated))).font(.ui(13)).foregroundStyle(Ink.muted)
            }.frame(width: 52)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(e.title).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(1)
                    Spacer()
                    if c.polishing == e.id { ProgressView().controlSize(.small) } else if e.mood > 0 { MoodMark(mood: e.mood) }
                }
                Text(e.text).font(.small).lineSpacing(2).foregroundStyle(Ink.secondary).lineLimit(3)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 20).padding(.vertical, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1).padding(.leading, 88) }
        .contentShape(Rectangle())
    }
}

/// Fünf Striche, so viele hell wie die Stimmung.
struct MoodMark: View {
    @Environment(\.accent) private var accent
    var mood: Int
    var body: some View {
        HStack(alignment: .bottom, spacing: 2) { ForEach(1..<6) { i in Rectangle().fill(i <= mood ? accent : Color.white.opacity(0.18)).frame(width: 3, height: CGFloat(4 + i * 2)) } }
            .accessibilityElement().accessibilityLabel("Stimmung \(mood) von 5")
    }
}

struct JournalDetail: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State private var entry: JournalEntry
    private let opened: JournalEntry
    init(entry: JournalEntry) { _entry = State(initialValue: entry); opened = entry }
    @State private var original = false
    @State private var asking = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(entry.date.formatted(.dateTime.locale(.de).weekday(.wide).day().month(.wide).year())).font(.small).foregroundStyle(Ink.secondary)
                TextField("Titel", text: $entry.title, axis: .vertical).font(.wide(24, .semibold)).foregroundStyle(Ink.primary)
                Picker("Fassung", selection: $original) { Text("Geordnet").tag(false); Text("Original").tag(true) }.pickerStyle(.segmented)
                if original { Text(entry.raw).font(.read).lineSpacing(5).foregroundStyle(Ink.secondary).textSelection(.enabled) }
                else { TextField("Text", text: $entry.text, axis: .vertical).font(.ui(18)).lineSpacing(5).foregroundStyle(Ink.primary) }
                Button("Eintrag löschen", role: .destructive) { asking = true }.font(.ui(15)).frame(minHeight: 44).padding(.top, 16)
            }.padding(20).padding(.top, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .confirmationDialog("Diesen Eintrag endgültig löschen?", isPresented: $asking, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { removed = true; do { try c.journal.delete(entry) } catch { c.say(error.localizedDescription) }; dismiss() }
        }
        .onDisappear { if !removed, entry != opened { do { try c.journal.save(entry, basedOn: opened) } catch { c.say(error.localizedDescription) } } }
    }
    @State private var removed = false
}
