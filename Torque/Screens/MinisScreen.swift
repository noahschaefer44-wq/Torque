import SwiftUI
import TorqueCore
import WebKit

struct MinisScreen: View {
    @Environment(Conductor.self) private var c
    @State private var wish = ""
    @State private var open: UUID?
    @FocusState private var typing: Bool
    private let minis = Minis.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if minis.building {
                    WorkBench(line: minis.written > 0 ? "Slimely schreibt" : "Slimely überlegt sich den Aufbau", note: minis.written > 0 ? "\(minis.written.formatted(.number.locale(.de))) Zeichen" : nil) { minis.stop() }
                } else {
                    WishField(prompt: "Beschreib ein kleines Werkzeug, zum Beispiel: Quiz zu Fristen mit Punktestand", text: $wish, lines: 3...8).focused($typing)
                    VStack(alignment: .leading, spacing: 10) {
                        ActionButton(title: "Bauen", icon: "hammer", filled: true) {
                            typing = false
                            minis.build(wish) { m in wish = ""; c.sounds.play(.done); open = m.id }
                        }.disabled(wish.trimmingCharacters(in: .whitespacesAndNewlines).count < 6).opacity(wish.trimmingCharacters(in: .whitespacesAndNewlines).count < 6 ? 0.4 : 1)
                        Text(note).font(.small).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                ProblemLine(text: minis.problem)
                if !minis.minis.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Deine Minis").font(.wide(19)).foregroundStyle(Ink.primary).padding(.bottom, 6)
                        ForEach(minis.minis) { m in
                            Button { open = m.id } label: { row(m.title, m.versions.count == 1 ? m.versions[0].note : "Fassung \(m.shown + 1) von \(m.versions.count)") }.buttonStyle(PressStyle())
                                .contextMenu { Button("Löschen", systemImage: "trash", role: .destructive) { withAnimation(.torque) { minis.delete(m.id) } } }
                        }
                    }
                }
                let fresh = Minis.examples.filter { e in !minis.minis.contains { $0.title == e.title } }
                if !fresh.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Zum Ausprobieren").font(.wide(19)).foregroundStyle(Ink.primary).padding(.bottom, 6)
                        ForEach(fresh, id: \.file) { e in Button { open = minis.open(example: e.file)?.id } label: { row(e.title, e.note) }.buttonStyle(PressStyle()) }
                    }
                }
            }.padding(20).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively).scrollIndicators(.hidden)
        .animation(.torque, value: minis.building)
        .fullScreenCover(isPresented: Binding(get: { open != nil }, set: { if !$0 { open = nil } })) {
            if let open { MiniStage(id: open).environment(c).environment(\.accent, c.accent) }
        }
    }
    private var note: String {
        if let k = minis.builder { return "Baut: \(CloudDesk.name(k)). Dorthin geht nur deine Beschreibung. Was du später im Mini eintippst, bleibt auf dem iPhone." }
        return "Ohne Netz oder Gemini baut die KI auf dem iPhone. Die schafft nur ganz Einfaches."
    }
    private func row(_ title: String, _ note: String) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.ui(17, .medium)).foregroundStyle(Ink.primary); Text(note).font(.small).foregroundStyle(Ink.secondary).lineLimit(2) }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
        }.multilineTextAlignment(.leading).padding(.vertical, 12).frame(minHeight: 56).contentShape(Rectangle()).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
}

/// Ein laufendes Mini. Ändern, zurückgehen und Fehler melden liegen darunter.
struct MiniStage: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var id: UUID
    @State private var errors: [String] = []
    @State private var wish = ""
    @State private var changing = false
    @State private var sure = false
    @State private var fresh = 0
    @State private var naming = false
    @State private var name = ""
    @FocusState private var typing: Bool
    private let minis = Minis.shared
    private var mini: Minis.Mini? { minis.minis.first { $0.id == id } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let m = mini {
                    ZStack {
                        MiniWeb(mini: m) { e in if errors.count < 8, !errors.contains(e) { withAnimation(.torque) { errors.append(e) } } }
                            // Neue Fassung oder geleerter Speicher: frisch laden
                            .id("\(m.versions[min(m.shown, m.versions.count - 1)].id)-\(fresh)")
                            .opacity(minis.building ? 0.25 : 1).allowsHitTesting(!minis.building)
                        if minis.building { WorkBench(line: "Slimely baut um", note: minis.written > 0 ? "\(minis.written.formatted(.number.locale(.de))) Zeichen" : nil) { minis.stop() }.padding(18).plate().padding(20).transition(.opacity) }
                    }
                    if !minis.building { bottom(m) }
                }
            }
            .background(Ink.sheet)
            .navigationTitle(mini?.title ?? "").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if let m = mini { menu(m) } }
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
        .animation(.torque, value: minis.building)
        .onAppear { minis.touch(id) }
        .onChange(of: mini?.shown) { errors = [] }
        .onDisappear { minis.flush(id); if minis.building { minis.stop() } }
        .modifier(Notices()).preferredColorScheme(AppDesign.calm ? nil : .dark)
        .confirmationDialog("Dieses Mini mit allem, was darin gespeichert ist, löschen?", isPresented: $sure, titleVisibility: .visible) { Button("Löschen", role: .destructive) { dismiss(); minis.delete(id) } }
        .alert("Name", isPresented: $naming) { TextField("Name", text: $name); Button("Sichern") { minis.rename(id, name) }; Button("Abbrechen", role: .cancel) {} }
    }

    @ViewBuilder private func bottom(_ m: Minis.Mini) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ProblemLine(text: minis.problem)
            if let first = errors.first {
                // Die Meldung ist vollständig zu sehen, bevor sie jemand verschickt
                VStack(alignment: .leading, spacing: 8) {
                    Text("Das Mini meldet einen Fehler").font(.ui(17, .medium)).foregroundStyle(Ink.primary)
                    Text(errors.joined(separator: "\n")).font(.small).foregroundStyle(Ink.secondary).lineLimit(5).textSelection(.enabled)
                    HStack(spacing: 10) {
                        ActionButton(title: "Reparieren", filled: true) { let f = errors.joined(separator: "\n"); errors = []; minis.repair(m, failure: f) }
                        ActionButton(title: "Egal") { withAnimation(.torque) { errors = [] } }
                    }
                }.transition(.move(edge: .bottom).combined(with: .opacity)).id(first)
            }
            if changing {
                WishField(prompt: "Was soll anders werden?", text: $wish, lines: 1...5).focused($typing)
                HStack(spacing: 10) {
                    ActionButton(title: "Ändern", filled: errors.isEmpty) { let w = wish; wish = ""; changing = false; typing = false; errors = []; minis.improve(m, wish: w) }.disabled(wish.trimmingCharacters(in: .whitespaces).count < 3)
                    ActionButton(title: "Doch nicht") { withAnimation(.torque) { changing = false } }
                }
                Text(minis.builder.map { "An \(CloudDesk.name($0)) gehen die Datei und dein Satz, nichts aus dem Speicher des Minis." } ?? "Ohne Netz kann ich nur kleine Minis ändern.").font(.small).foregroundStyle(Ink.secondary)
            } else if errors.isEmpty {
                ActionButton(title: "Verbessern", icon: "slider.horizontal.3") { withAnimation(.torque) { changing = true }; typing = true }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
        .animation(.torque, value: errors)
    }
    private func menu(_ m: Minis.Mini) -> some View {
        Menu {
            Button("Umbenennen", systemImage: "pencil") { name = m.title; naming = true }
            Menu("Verlauf", systemImage: "clock.arrow.circlepath") {
                ForEach(Array(m.versions.enumerated().reversed()), id: \.element.id) { i, v in
                    Button { minis.show(i, of: id) } label: { if i == m.shown { Label("\(i + 1). \(String(v.note.prefix(40)))", systemImage: "checkmark") } else { Text("\(i + 1). \(String(v.note.prefix(40)))") } }
                }
            }
            ShareLink(item: m.html, preview: SharePreview(m.title)) { Label("Quelltext teilen", systemImage: "square.and.arrow.up") }
            Button("Speicher leeren", systemImage: "eraser") { minis.clearData(id); fresh += 1 }.disabled(m.data.isEmpty)
            Button("Löschen", systemImage: "trash", role: .destructive) { sure = true }
        } label: { Image(systemName: "ellipsis") }.accessibilityLabel("Mehr zu diesem Mini")
    }
}

private struct MiniWeb: UIViewRepresentable {
    var mini: Minis.Mini
    var onError: (String) -> Void
    @MainActor final class Holder { var cage: MiniCage?; var gone = false }
    func makeCoordinator() -> Holder { Holder() }
    func makeUIView(context: Context) -> UIView {
        let box = UIView(), holder = context.coordinator, mini = mini, onError = onError
        box.backgroundColor = .black
        Task { @MainActor in
            guard let rules = await MiniCage.rules() else { onError("Der Schutz ließ sich nicht laden, deshalb bleibt das Mini aus."); return }
            guard !holder.gone else { return }
            let cage = MiniCage(id: mini.id, rules: rules, onError: onError)
            holder.cage = cage
            cage.web.frame = box.bounds
            cage.web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            box.addSubview(cage.web)
            cage.load(mini)
        }
        return box
    }
    func updateUIView(_ box: UIView, context: Context) {}
    static func dismantleUIView(_ box: UIView, coordinator: Holder) { coordinator.gone = true; coordinator.cage?.close(); coordinator.cage = nil }
}
