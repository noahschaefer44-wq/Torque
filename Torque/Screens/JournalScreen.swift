import SwiftUI

/// Fünf Striche, so viele hell wie die Stimmung.
struct MoodMark: View {
    @Environment(\.accent) private var accent
    var mood: Int
    var body: some View {
        HStack(alignment: .bottom, spacing: 2) { ForEach(1..<6) { i in Rectangle().fill(i <= mood ? accent : Ink.primary.opacity(0.18)).frame(width: 3, height: CGFloat(4 + i * 2)) } }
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
