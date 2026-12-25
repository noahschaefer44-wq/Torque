import QuickLook
import SwiftUI
import TorqueCore

struct ResearchScreen: View {
    @Environment(Conductor.self) private var c
    @State private var question = ""
    @State private var depth = ResearchDepth.medium
    @State private var open: UUID?
    @FocusState private var typing: Bool
    private let research = Research.shared
    private var ready: Bool { question.trimmingCharacters(in: .whitespacesAndNewlines).count > 7 && NetGate.shared.allowed }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let id = research.active, let r = research.runs.first(where: { $0.id == id }) {
                    WorkBench(line: research.line, note: state(r), pose: research.cooling ? .sip : r.phase == .read ? .listen : .think, fraction: research.progress(r), stopTitle: "Anhalten") { research.pause() }
                    if !r.claims.isEmpty { ActionButton(title: "Jetzt schon den Bericht") { research.finishNow(id) } }
                } else {
                    WishField(prompt: "Was willst du genau wissen?", text: $question, lines: 3...8).focused($typing)
                    Panel(title: "Dauer", note: length) { Tuner(options: ResearchDepth.allCases.map { ($0, $0.title) }, selection: $depth) }
                    VStack(alignment: .leading, spacing: 10) {
                        ActionButton(title: "Losschicken", icon: "magnifyingglass", filled: true) { typing = false; let q = question; question = ""; research.start(q, depth: depth) }.disabled(!ready).opacity(ready ? 1 : 0.4)
                        Text(NetGate.shared.allowed ? "Sucht mit \(research.tools.map(\.title).joined(separator: ", ")). Ins Netz gehen nur deine Frage und Suchwörter daraus." : "Dafür braucht Slimely das Internet.").font(.small).foregroundStyle(Ink.secondary)
                        if research.tools.count == 1 { Text("Mit einem Schlüssel für Brave oder Perplexity im Store findet er auch Aktuelles.").font(.small).foregroundStyle(Ink.secondary) }
                    }.fixedSize(horizontal: false, vertical: true)
                }
                ProblemLine(text: research.problem)
                list
            }.padding(20).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively).scrollIndicators(.hidden)
        .animation(.torque, value: research.active)
        .sheet(isPresented: Binding(get: { open != nil }, set: { if !$0 { open = nil } })) {
            if let open { ReportSheet(id: open).environment(c).environment(\.accent, c.accent) }
        }
    }
    private var length: String {
        let base = "Liest bis zu \(depth.pages) Seiten und hört nach etwa \(depth.minutes) Minuten auf."
        return research.usual(depth).map { base + " Zuletzt \($0) \($0 == 1 ? "Minute" : "Minuten")." } ?? base
    }
    private func state(_ r: Research.Run) -> String {
        "\(r.pages.count) \(r.pages.count == 1 ? "Seite" : "Seiten") gelesen, \(r.claims.count) \(r.claims.count == 1 ? "Aussage" : "Aussagen") belegt"
    }
    @ViewBuilder private var list: some View {
        let rest = research.runs.filter { $0.id != research.active }
        if !rest.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Bisher").font(.wide(19)).foregroundStyle(Ink.primary).padding(.bottom, 6)
                ForEach(rest) { r in
                    HStack(spacing: 8) {
                        Button { if r.isDone { open = r.id } else { research.resume(r.id) } } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.report?.title ?? r.question).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(2)
                                Text(r.isDone ? "\(r.started.formatted(.dateTime.locale(.de).day().month(.wide))), \(r.report?.sources.count ?? 0) Quellen" : "Angehalten, tippen zum Weitermachen").font(.small).foregroundStyle(r.isDone ? Ink.secondary : c.accent)
                            }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(PressStyle())
                        Menu { Button("Löschen", systemImage: "trash", role: .destructive) { withAnimation(.torque) { research.delete(r.id) } } } label: { Image(systemName: "ellipsis").foregroundStyle(Ink.secondary).frame(width: 44, height: 44) }.accessibilityLabel("Mehr zu diesem Bericht")
                    }.padding(.vertical, 4).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
                }
            }
        }
    }
}

/// Bericht mit Quellennummern. Jede Aussage klappt ihr wörtliches Zitat auf.
private struct ReportSheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    var id: UUID
    @State private var unfolded: Set<Int> = []
    @State private var exporting = false
    @State private var shown: URL?
    var body: some View {
        NavigationStack {
            ScrollView {
                if let run = Research.shared.runs.first(where: { $0.id == id }), let r = run.report {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(r.title).font(.wide(26)).foregroundStyle(Ink.primary)
                            if r.title != run.question { Text(run.question).font(.read).foregroundStyle(Ink.secondary) }
                        }
                        if !r.answer.isEmpty { Text(r.answer).font(.ui(18)).lineSpacing(5).foregroundStyle(Ink.primary).textSelection(.enabled) }
                        ForEach(Array(r.sections.enumerated()), id: \.offset) { _, s in
                            VStack(alignment: .leading, spacing: 0) {
                                Text(s.heading).font(.wide(19)).foregroundStyle(Ink.primary).padding(.bottom, 4)
                                ForEach(s.claims) { claim($0, r) }
                            }
                        }
                        if !r.open.isEmpty {
                            VStack(alignment: .leading, spacing: 6) { Text("Offen geblieben").font(.wide(19)).foregroundStyle(Ink.primary); ForEach(r.open, id: \.self) { Text($0).font(.read).foregroundStyle(Ink.secondary) } }
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Quellen").font(.wide(19)).foregroundStyle(Ink.primary).padding(.bottom, 4)
                            ForEach(r.sources) { source($0) }
                        }
                        Text(footer(run, r)).font(.small).foregroundStyle(Ink.muted)
                    }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(22).padding(.bottom, 20)
                }
            }
            .background(Ink.sheet).navigationTitle("Bericht").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Menu { Button("Als Word") { export(.word) }; Button("Als PDF") { export(.pdf) } } label: { if exporting { ProgressView() } else { Image(systemName: "square.and.arrow.up") } }.accessibilityLabel("Als Datei").disabled(exporting)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
        .modifier(Notices()).preferredColorScheme(AppDesign.calm ? nil : .dark).quickLookPreview($shown)
    }
    private func claim(_ k: ResearchClaim, _ r: ResearchReport) -> some View {
        let on = unfolded.contains(k.id)
        return Button { withAnimation(.torque) { if on { unfolded.remove(k.id) } else { unfolded.insert(k.id) } } } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(k.text).font(.read).lineSpacing(3).foregroundStyle(Ink.primary).frame(maxWidth: .infinity, alignment: .leading)
                    Text("[\(k.source)]").font(.small).monospacedDigit().foregroundStyle(c.accent)
                }
                if k.shaky { Label("Das Zitat stützt das nur teilweise", systemImage: "exclamationmark.triangle").font(.small).foregroundStyle(Ink.warn) }
                if on { Text("„\(k.quote)“").font(.small).lineSpacing(3).foregroundStyle(Ink.secondary).padding(.leading, 12).overlay(alignment: .leading) { Rectangle().fill(c.accent).frame(width: 2) } }
            }.multilineTextAlignment(.leading).padding(.vertical, 11).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint(on ? "Zitat ausblenden" : "Zitat zeigen").overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
    private func source(_ s: ResearchReport.Source) -> some View {
        Button { if let u = URL(string: s.url) { openURL(u) } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("[\(s.number)]").font(.small).monospacedDigit().foregroundStyle(c.accent)
                VStack(alignment: .leading, spacing: 1) { Text(s.title).font(.read).foregroundStyle(Ink.primary).lineLimit(2); Text(URL(string: s.url)?.host ?? s.url).font(.small).foregroundStyle(Ink.secondary).lineLimit(1) }
                Spacer(minLength: 0)
            }.multilineTextAlignment(.leading).frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(PressStyle()).accessibilityHint("Öffnet die Seite")
    }
    private func footer(_ run: Research.Run, _ r: ResearchReport) -> String {
        var s = "\(run.pages.count) Seiten gelesen, gesucht mit \(run.tools.joined(separator: ", "))."
        if run.unread > 0 { s += " \(run.unread) ließen sich nicht öffnen." }
        if r.dropped > 0 { s += " \(r.dropped) \(r.dropped == 1 ? "Aussage" : "Aussagen") ohne Beleg gestrichen." }
        return s + " Geprüft ist, dass jedes Zitat so auf der Seite steht. Ob die Seite recht hat, prüfst du."
    }
    private func export(_ kind: OfficeKind) {
        guard let run = Research.shared.runs.first(where: { $0.id == id }), let r = run.report else { return }
        exporting = true
        Task { @MainActor in
            do {
                let day = run.started.formatted(.dateTime.locale(.de).day().month(.wide).year())
                let item = try await Workshop.shared.export(ResearchLogic.document(r, question: run.question, date: day), as: kind)
                shown = Workshop.shared.url(of: item)
            } catch { c.say(error.localizedDescription) }
            exporting = false
        }
    }
}
