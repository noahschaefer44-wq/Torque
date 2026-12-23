import PhotosUI
import SwiftUI
import TorqueCore
import UIKit

/// Lernkarten: Prüfungen, Stapel und der Weg zu neuen Karten.
struct CardsScreen: View {
    @Environment(Conductor.self) private var c
    @State private var making = false
    @State private var open: DeckRef?
    struct DeckRef: Identifiable { var id: UUID }

    var body: some View {
        let exams = c.cards.exams(in: c.agenda.events)
        VStack(spacing: 0) {
            ModuleHeader(module: .cards, sub: sub, core: 84)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if c.cards.making != nil || c.cards.report != nil || c.cards.problem != nil { progress }
                    if !exams.isEmpty { calendar(exams) }
                    ForEach(Array(c.cards.decks.enumerated()), id: \.element.id) { i, d in
                        Button { open = DeckRef(id: d.id) } label: { DeckRow(deck: d) }.buttonStyle(PressStyle()).rise(i)
                    }
                    if c.cards.decks.isEmpty, c.cards.making == nil { empty }
                }.padding(.horizontal, 20).padding(.bottom, 24)
            }.scrollIndicators(.hidden)
            Button { making = true } label: {
                HStack(spacing: 12) { Image(systemName: "rectangle.stack.badge.plus"); Text("Karten machen") }.font(.ui(17, .semibold)).foregroundStyle(Ink.onLight).frame(maxWidth: .infinity, minHeight: 56).background(Ink.primary, in: Capsule())
            }.buttonStyle(PressStyle()).padding(.horizontal, 16).padding(.bottom, 12)
        }
        .sheet(isPresented: $making) { MakeCards(source: nil).environment(c).environment(\.accent, c.accent) }
        .sheet(item: Binding(get: { c.cards.pending }, set: { c.cards.pending = $0 })) { MakeCards(source: $0).environment(c).environment(\.accent, c.accent) }
        .sheet(item: $open) { d in DeckDetail(id: d.id).environment(c).environment(\.accent, c.accent) }
        .task(id: exams.map(\.deck)) {
            // Erst wenn es wirklich etwas zu erinnern gibt, fragt iOS nach der Erlaubnis
            if c.cards.reminds, exams.contains(where: { $0.deck != nil }) { _ = await Notifier.allow() }
            await c.cards.remind(events: c.agenda.events, bite: c.persona.bite)
        }
    }
    private var sub: String { let n = c.cards.due; return c.cards.decks.isEmpty ? "Noch kein Stapel" : n == 0 ? "Heute ist nichts fällig" : n == 1 ? "1 Karte ist fällig" : "\(n) Karten sind fällig" }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 16) {
            WattFigure(pose: .smirk).frame(height: 210).frame(maxWidth: .infinity)
            Text("Gib Watt ein Dokument, eine Mitschrift oder ein Foto vom Tafelbild. Er macht Karten daraus und fragt dich ab, bis es sitzt. Freundlich wird er dabei nicht.").font(.read).lineSpacing(4).foregroundStyle(Ink.secondary)
        }.padding(.vertical, 12)
    }

    private var progress: some View {
        HStack(spacing: 16) {
            WattFigure(pose: c.cards.making != nil ? .think : c.cards.problem != nil ? .worry : .point).frame(width: 84, height: 100).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                if let m = c.cards.making {
                    Text(m.total == 1 ? "Watt schreibt Karten" : "Watt liest Abschnitt \(min(m.done + 1, m.total)) von \(m.total)").font(.read).foregroundStyle(Ink.primary)
                    Meter(fraction: Double(m.done) / Double(max(1, m.total))).accessibilityHidden(true)
                    Button("Anhalten") { c.cards.cancelMaking() }.font(.small).foregroundStyle(Ink.secondary).frame(minHeight: 44)
                } else {
                    Text(c.cards.problem ?? c.cards.report ?? "").font(.read).lineSpacing(3).foregroundStyle(Ink.primary)
                    Button("Ausblenden") { withAnimation(.torque) { c.cards.dismissReport() } }.font(.small).foregroundStyle(Ink.secondary).frame(minHeight: 44)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Prüfungen

    private func calendar(_ exams: [Exam]) -> some View {
        Panel(title: exams.count == 1 ? "Prüfung im Kalender" : "Prüfungen im Kalender") {
            VStack(spacing: 0) {
                ForEach(exams) { e in
                    let deck = e.deck.flatMap(c.cards.deck)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.title).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(2)
                            Text(day(e.start) + (deck.map { ", \(shaky($0, e))" } ?? "")).font(.small).foregroundStyle(Ink.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Menu {
                            ForEach(c.cards.decks) { d in Button { c.cards.assign(e, to: d.id) } label: { if d.id == e.deck { Label(d.title, systemImage: "checkmark") } else { Text(d.title) } } }
                            Divider()
                            Button("Keine Prüfung") { withAnimation(.torque) { c.cards.assign(e, to: nil) } }
                        } label: {
                            Text(deck?.title ?? "Stapel wählen").font(.ui(15, .semibold)).foregroundStyle(Ink.primary).lineLimit(1).padding(.horizontal, 14).frame(maxWidth: 150).frame(minHeight: 44).modifier(ButtonFace(filled: false))
                        }.accessibilityLabel(deck.map { "Stapel \($0.title), ändern" } ?? "Stapel wählen")
                    }.padding(.vertical, 8)
                }
                Toggle("Eine Woche, drei Tage und einen Tag vorher melden", isOn: Binding(get: { c.cards.reminds }, set: { on in
                    c.cards.reminds = on
                    Task { if on, !(await Notifier.allow()) { c.cards.reminds = false; c.say("Mitteilungen sind aus. Erlaub sie in den iPhone-Einstellungen unter Torque.") }; await c.cards.remind(events: c.agenda.events, bite: c.persona.bite) }
                })).toggleStyle(.flip)
            }
        }
    }
    private func shaky(_ d: CardDeck, _ e: Exam) -> String { let n = d.shaky(on: e.start); return n == 0 ? "alles sitzt" : n == 1 ? "1 Karte wackelt" : "\(n) Karten wackeln" }
    private func day(_ d: Date) -> String {
        let cal = Calendar.current, n = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: d)).day ?? 0
        return n == 0 ? "Heute" : n == 1 ? "Morgen" : "In \(n) Tagen"
    }
}

/// Ein Stapel, so hoch wie die Zahl seiner Karten. Fällige Karten schauen hell heraus.
private struct DeckRow: View {
    @Environment(\.accent) private var accent
    var deck: CardDeck
    var body: some View {
        let due = deck.due(now: Date()), all = deck.cards.count
        HStack(spacing: 18) {
            Canvas { g, s in
                let n = min(12, max(1, all)), bright = all == 0 ? 0 : Int((Double(due) / Double(all) * Double(n)).rounded(.up))
                for i in 0..<n {
                    // Von Hand gestapelt: jede Karte liegt ein wenig anders
                    let off = Double((i * 7 + deck.title.count * 3) % 5) - 2, y = s.height - 8 - Double(i) * 4.4
                    let card = Path(roundedRect: CGRect(x: 4 + off, y: y, width: s.width - 10, height: 3.2), cornerRadius: 1)
                    g.fill(card, with: .color(i >= n - bright ? accent : .white.opacity(0.22)))
                }
            }.frame(width: 56, height: 64).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(deck.title).font(.ui(18, .medium)).foregroundStyle(Ink.primary).lineLimit(2)
                Text(all == 0 ? "Leer" : due == 0 ? "\(all) Karten, nichts fällig" : "\(due) von \(all) fällig").font(.small).foregroundStyle(Ink.secondary)
            }
            Spacer(minLength: 0)
        }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6).contentShape(Rectangle())
    }
}

// MARK: - Karten machen

private struct MakeCards: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State var source: CardSource?
    @State private var count = 20
    @State private var into: UUID?
    @State private var photos: [PhotosPickerItem] = []
    @State private var reading = false
    @State private var typed = ""
    @State private var typing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(source == nil ? "Woraus?" : "Wie viele?").font(.wide(26)).foregroundStyle(Ink.primary)
                if let source { ready(source) } else if typing { own } else { choose }
            }.padding(24).padding(.top, 16)
        }
        .scrollDismissesKeyboard(.interactively).modifier(Notices()).presentationDragIndicator(.visible).presentationBackground(Color(red: 0.05, green: 0.043, blue: 0.035))
        .onChange(of: photos) { _, new in if !new.isEmpty { read(new) } }
    }

    private var choose: some View {
        VStack(alignment: .leading, spacing: 0) {
            PhotosPicker(selection: $photos, maxSelectionCount: 6, matching: .images) { line("photo.on.rectangle", "Foto", reading ? "Text wird gelesen" : "Landet auch bei deinen Dokumenten") }.disabled(reading)
            Button { withAnimation(.torque) { typing = true } } label: { line("text.cursor", "Text einfügen", "") }
            Button { blank() } label: { line("square.and.pencil", "Leerer Stapel", "Karten selbst schreiben") }
            if reading { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12) }
            let written = c.recorder.recordings.filter(\.isWorthReading)
            if !written.isEmpty {
                Text("Mitschriften").font(.wide(17)).foregroundStyle(Ink.primary).padding(.top, 24).padding(.bottom, 4)
                ForEach(written.prefix(20)) { r in
                    Button { pick(CardSource(title: r.title, text: SpokenText.paragraphs(r.lines).map(\.text).joined(separator: "\n\n"), origin: "Mitschrift")) } label: { line("waveform", r.title, r.started.formatted(.dateTime.locale(.de).day().month(.wide))) }
                }
            }
            let papers = c.documents.documents.filter { $0.text.count > 80 }
            if !papers.isEmpty {
                Text("Dokumente").font(.wide(17)).foregroundStyle(Ink.primary).padding(.top, 24).padding(.bottom, 4)
                ForEach(papers.prefix(40)) { d in
                    Button { pick(CardSource(title: d.title, text: d.text, origin: "Dokument")) } label: { line("doc.text", d.title, d.pages == 1 ? "1 Seite" : "\(d.pages) Seiten") }
                }
            }
        }.buttonStyle(PressStyle())
    }
    private func line(_ icon: String, _ title: String, _ note: String) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon).font(.ui(19)).foregroundStyle(Ink.secondary).frame(width: 30)
            VStack(alignment: .leading, spacing: 1) { Text(title).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(2); if !note.isEmpty { Text(note).font(.small).foregroundStyle(Ink.secondary) } }
            Spacer(minLength: 0)
        }.multilineTextAlignment(.leading).frame(minHeight: 60).contentShape(Rectangle())
    }
    private var own: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("", text: $typed, prompt: Text("Text hier einfügen").foregroundStyle(Ink.muted), axis: .vertical).lineLimit(8...16).font(.read).foregroundStyle(Ink.primary).padding(16).background(Ink.field, in: .rect(cornerRadius: 14))
            HStack { ActionButton(title: "Zurück") { withAnimation(.torque) { typing = false } }; Spacer(); ActionButton(title: "Weiter", filled: true) { pick(CardSource(title: "", text: typed, origin: "Text")) }.disabled(typed.count < 80).opacity(typed.count < 80 ? 0.5 : 1) }
            if typed.count < 80 { Text("Ab etwa zwei Sätzen geht es los.").font(.small).foregroundStyle(Ink.secondary) }
        }
    }

    private func ready(_ s: CardSource) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            TextField("", text: Binding(get: { source?.title ?? "" }, set: { source?.title = $0 }), prompt: Text("Name des Stapels").foregroundStyle(Ink.muted), axis: .vertical).font(.ui(19, .medium)).foregroundStyle(Ink.primary).padding(16).background(Ink.field, in: .rect(cornerRadius: 14)).disabled(into != nil).opacity(into == nil ? 1 : 0.5)
            Tuner(options: [(10, "10"), (20, "20"), (40, "40"), (80, "80")], selection: $count)
            if !c.cards.decks.isEmpty {
                Menu {
                    Button("Neuer Stapel") { into = nil }
                    Divider()
                    ForEach(c.cards.decks) { d in Button(d.title) { into = d.id } }
                } label: {
                    HStack { Text("Kommt in").foregroundStyle(Ink.secondary); Text(into.flatMap(c.cards.deck)?.title ?? "Neuer Stapel").foregroundStyle(Ink.primary).lineLimit(1); Spacer(); Image(systemName: "chevron.up.chevron.down").foregroundStyle(Ink.muted) }.font(.read).frame(minHeight: 48).contentShape(Rectangle())
                }
            }
            Text("Watt behält nur Karten, deren Antwort wirklich im Text steht. Es können also weniger werden.").font(.small).lineSpacing(3).foregroundStyle(Ink.secondary)
            ActionButton(title: "Karten machen", icon: "rectangle.stack.badge.plus", filled: true) {
                guard let source else { return }
                c.cards.start(source, count: count, into: into); dismiss()
            }.disabled(c.cards.making != nil).opacity(c.cards.making == nil ? 1 : 0.5)
            if c.cards.making != nil { Text("Watt schreibt noch am letzten Stapel.").font(.small).foregroundStyle(Ink.secondary) }
        }
    }

    private func pick(_ s: CardSource) { withAnimation(.torque) { source = s } }
    private func blank() {
        do { try c.cards.save(CardDeck(title: "Neuer Stapel")); dismiss() } catch { c.say(error.localizedDescription) }
    }
    private func read(_ items: [PhotosPickerItem]) {
        reading = true
        Task {
            defer { reading = false; photos = [] }
            do {
                var pages: [Data] = []
                for i in items { if let d = try await i.loadTransferable(type: Data.self) { pages.append(d) } }
                let doc = try await c.documents.importScan(pages)
                guard doc.text.count > 80 else { throw Problem("Auf dem Bild war kaum Text zu lesen. Fotografier es gerade und bei gutem Licht noch einmal.") }
                pick(CardSource(title: doc.title, text: doc.text, origin: "Foto"))
            } catch { c.say(error.localizedDescription) }
        }
    }
}

// MARK: - Stapel

private struct DeckDetail: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var id: UUID
    @State private var title = ""
    @State private var editing: Flashcard?
    @State private var deleting = false
    @State private var round: Round?
    private struct Round: Identifiable { let id = UUID(); let drill: Drill }
    private var exam: Exam? { c.cards.exams(in: c.agenda.events).first { $0.deck == id } }
    private func begin(aloud: Bool, all: Bool) { if let d = c.cards.deck(id) { round = Round(drill: Drill(deck: d, all: all, aloud: aloud, exam: exam?.start, conductor: c)) } }

    var body: some View {
        if let d = c.cards.deck(id) { page(d) } else { Color.clear.onAppear { dismiss() } }
    }
    private func page(_ d: CardDeck) -> some View {
        let due = d.due(now: Date())
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                TextField("Name", text: $title, axis: .vertical).font(.wide(26)).foregroundStyle(Ink.primary).submitLabel(.done).onSubmit(rename)
                Text(d.cards.isEmpty ? "Noch keine Karten" : due == 0 ? "Heute ist nichts fällig. Du kannst trotzdem alles durchgehen." : due == 1 ? "1 Karte ist fällig" : "\(due) Karten sind fällig").font(.read).foregroundStyle(Ink.secondary).padding(.top, 6)
                if !d.cards.isEmpty {
                    HStack(spacing: 10) {
                        ActionButton(title: due == 0 ? "Alle wischen" : "Wischen", icon: "rectangle.portrait.on.rectangle.portrait", filled: true) { begin(aloud: false, all: due == 0) }
                        ActionButton(title: "Mündlich", icon: "waveform") { begin(aloud: true, all: due == 0) }
                    }.padding(.top, 20)
                    if due > 0, due < d.cards.count { Button("Alle \(d.cards.count) Karten durchgehen") { begin(aloud: false, all: true) }.font(.ui(16)).foregroundStyle(Ink.secondary).frame(minHeight: 48) }
                }
                if !d.cards.isEmpty, !c.agenda.events.isEmpty { appointment.padding(.top, 12) }
                Button { editing = Flashcard(front: "", back: "") } label: { HStack(spacing: 14) { Image(systemName: "plus").font(.ui(17, .medium)); Text("Karte schreiben").font(.read); Spacer() }.foregroundStyle(Ink.primary).frame(minHeight: 56).contentShape(Rectangle()) }.buttonStyle(PressStyle()).padding(.top, 12)
                ForEach(d.cards) { k in
                    Button { editing = k } label: { row(k) }.buttonStyle(PressStyle())
                }
                Button("Stapel löschen", role: .destructive) { deleting = true }.font(.ui(16)).frame(minHeight: 44).padding(.top, 24)
            }.padding(24).padding(.top, 16)
        }
        .scrollDismissesKeyboard(.interactively).modifier(Notices()).presentationDragIndicator(.visible).presentationBackground(Color(red: 0.05, green: 0.043, blue: 0.035))
        .onAppear { title = d.title }
        .onDisappear(perform: rename)
        .confirmationDialog(d.cards.count == 1 ? "Stapel mit 1 Karte löschen?" : "Stapel mit \(d.cards.count) Karten löschen?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { do { try c.cards.delete(id); dismiss() } catch { c.say(error.localizedDescription) } }
        }
        .sheet(item: $editing) { CardEditor(card: $0, deck: id, isNew: !d.cards.map(\.id).contains($0.id)).environment(c).environment(\.accent, c.accent) }
        .fullScreenCover(item: $round) { DrillScreen(drill: $0.drill).environment(c).environment(\.accent, c.accent) }
    }
    /// Für Prüfungen, die im Kalender anders heißen
    private var appointment: some View {
        let exam = exam
        return Menu {
            if let exam { Button("Nicht für „\(exam.title)“") { c.cards.assign(exam, to: nil) }; Divider() }
            ForEach(c.agenda.events.filter { $0.start > Date() }.prefix(25)) { e in
                Button("\(e.start.formatted(.dateTime.locale(.de).weekday(.abbreviated).day().month())) \(e.title)") { c.cards.assign(Exam(id: e.id, title: e.title, start: e.start), to: id) }
            }
        } label: {
            HStack { Text("Für Prüfung").foregroundStyle(Ink.secondary); Text(exam?.title ?? "Termin wählen").foregroundStyle(Ink.primary).lineLimit(1); Spacer(); Image(systemName: "chevron.up.chevron.down").foregroundStyle(Ink.muted) }.font(.read).frame(minHeight: 52).contentShape(Rectangle())
        }
    }
    private func row(_ k: Flashcard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(k.front).font(.ui(17, .medium)).foregroundStyle(Ink.primary)
            Text(k.back).font(.small).lineSpacing(3).foregroundStyle(Ink.secondary)
            if k.memory.lapses > 2 { Text("\(k.memory.lapses)-mal vergessen").font(.small).foregroundStyle(Ink.muted) }
        }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14).contentShape(Rectangle()).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
    private func rename() {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, var d = c.cards.deck(id), d.title != t else { return }
        d.title = String(t.prefix(80))
        do { try c.cards.save(d) } catch { c.say(error.localizedDescription) }
    }
}

private struct CardEditor: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State var card: Flashcard
    var deck: UUID
    var isNew: Bool
    @State private var deleting = false
    private var ready: Bool { [card.front, card.back].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                field("Frage", $card.front); field("Antwort", $card.back)
                if !card.quote.isEmpty { Text("Im Text: „\(card.quote)“").font(.small).lineSpacing(3).foregroundStyle(Ink.secondary) }
                HStack {
                    if !isNew { Button("Löschen", role: .destructive) { deleting = true }.font(.ui(16)).frame(minHeight: 48) }
                    Spacer()
                    ActionButton(title: "Speichern", filled: true) { save() }.disabled(!ready).opacity(ready ? 1 : 0.5)
                }
            }.padding(24).padding(.top, 16)
        }
        .scrollDismissesKeyboard(.interactively).modifier(Notices()).presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationBackground(Color(red: 0.05, green: 0.043, blue: 0.035))
        .confirmationDialog("Diese Karte löschen?", isPresented: $deleting, titleVisibility: .visible) { Button("Löschen", role: .destructive) { do { try c.cards.remove(card.id, from: deck); dismiss() } catch { c.say(error.localizedDescription) } } }
    }
    private func field(_ name: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.small).foregroundStyle(Ink.secondary)
            TextField(name, text: text, prompt: Text(""), axis: .vertical).lineLimit(2...8).font(.ui(19)).foregroundStyle(Ink.primary).padding(16).background(Ink.field, in: .rect(cornerRadius: 14))
        }
    }
    private func save() {
        card.front = card.front.trimmingCharacters(in: .whitespacesAndNewlines); card.back = card.back.trimmingCharacters(in: .whitespacesAndNewlines)
        do { try c.cards.put(card, in: deck); dismiss() } catch { c.say(error.localizedDescription) }
    }
}

// MARK: - Lernen

private struct DrillScreen: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var drill: Drill

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(left).font(.read).monospacedDigit().foregroundStyle(Ink.secondary).contentTransition(.numericText()).animation(.quick, value: drill.queue.waiting.count)
                Spacer()
                Menu {
                    Button(c.cards.isGentle ? "Sprüche wieder an" : "Heute ohne Sprüche", systemImage: c.cards.isGentle ? "flame" : "leaf") { if c.cards.isGentle { c.cards.bringBack() } else { c.cards.calmDown() } }
                    if drill.canUndo { Button("Letzte Karte zurückholen", systemImage: "arrow.uturn.backward") { withAnimation(.torque) { drill.takeBack() } } }
                } label: { Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.primary).frame(width: 46, height: 46).glassEffect(.regular.interactive(), in: .circle) }.accessibilityLabel("Mehr")
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.primary).frame(width: 46, height: 46).glassEffect(.regular.interactive(), in: .circle) }.accessibilityLabel("Runde beenden")
            }.padding(.horizontal, 24).padding(.top, 10)
            if drill.step == .done { DrillResult(drill: drill) { dismiss() }.transition(.opacity) }
            else if drill.aloud { SpokenDrill(drill: drill) } else { SwipeDrill(drill: drill) }
        }
        .animation(.torque, value: drill.step == .done)
        .background(Color.black).modifier(Notices())
        .onAppear { if drill.aloud { KeepAwake.set("drill", true) }; if drill.queue.total > 0, !drill.aloud { c.stopAll() } }
        .onDisappear { drill.close(); KeepAwake.set("drill", false) }
        .onChange(of: drill.problem) { _, new in if let new { c.say(new) } }
    }
    private var left: String { let n = drill.queue.waiting.count; return drill.step == .done ? "Runde vorbei" : n == 1 ? "Letzte Karte" : "Noch \(n) Karten" }
}

/// Watt mit Sprechtext daneben
private struct DrillWatt: View {
    var drill: Drill
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            WattFigure(pose: drill.pose).frame(width: 108, height: 132).accessibilityHidden(true)
            Text(drill.line).font(.ui(17, .medium)).lineSpacing(4).foregroundStyle(Ink.primary).frame(maxWidth: .infinity, alignment: .leading).id(drill.line).transition(.opacity)
                .accessibilityLabel("Watt sagt: \(drill.line)")
        }.animation(.quick, value: drill.line).padding(.horizontal, 24)
    }
}

private struct SwipeDrill: View {
    @Environment(Conductor.self) private var c
    @Environment(\.accessibilityReduceMotion) private var calm
    var drill: Drill
    @State private var drag = CGSize.zero
    @State private var turned = false
    @State private var leaving = false
    private let edge: CGFloat = 105

    var body: some View {
        VStack(spacing: 16) {
            DrillWatt(drill: drill).padding(.top, 8)
            ZStack {
                // Darunter liegt, was noch kommt
                ForEach(0..<min(2, max(0, drill.queue.waiting.count - 1)), id: \.self) { i in
                    paper.opacity(0.32 - Double(i) * 0.14).rotationEffect(.degrees(i == 0 ? 1.8 : -2.4)).offset(y: CGFloat(i + 1) * 7)
                }.accessibilityHidden(true)
                if let card = drill.card { face(card).id("\(card.id)-\(drill.queue.known + drill.queue.missed)").transition(.scale(scale: 0.96).combined(with: .opacity)) }
                else { Color.clear.onAppear { drill.skipDeleted() } }
            }.padding(.horizontal, 28).frame(maxHeight: .infinity)
            HStack(spacing: 12) {
                key("Nicht gewusst", "xmark") { throwCard(false) }
                key(turned ? "Frage" : "Umdrehen", "arrow.trianglehead.2.clockwise.rotate.90") { flip() }
                key("Gewusst", "checkmark") { throwCard(true) }
            }.padding(.horizontal, 20).padding(.bottom, 16)
        }
    }

    private var paper: some View { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(red: 0.95, green: 0.925, blue: 0.875)) }

    private func face(_ card: Flashcard) -> some View {
        ZStack {
            paper
            // Linien wie auf einer Karteikarte, die erste kräftiger
            Canvas { g, s in
                for (i, y) in stride(from: 58.0, to: s.height - 20, by: 34).enumerated() { g.fill(Path(CGRect(x: 0, y: y, width: s.width, height: i == 0 ? 2 : 1)), with: .color(i == 0 ? Color(red: 0.75, green: 0.25, blue: 0.16).opacity(0.65) : Color(red: 0.25, green: 0.38, blue: 0.55).opacity(0.18))) }
            }.clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 0) {
                Text(turned ? "Antwort" : "Frage").font(.ui(17, .semibold)).foregroundStyle(Ink.onLight.opacity(0.7)).frame(height: 58)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(turned ? card.back : card.front).font(.ui(turned ? 22 : 24, .medium)).lineSpacing(6).foregroundStyle(Ink.onLight)
                        if turned, !card.quote.isEmpty, card.quote != card.back { Text("„\(card.quote)“").font(.small).lineSpacing(3).foregroundStyle(Ink.onLight.opacity(0.72)) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 14)
                }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
            }.padding(.horizontal, 22).padding(.bottom, 18)
                .rotation3DEffect(.degrees(turned && !calm ? 180 : 0), axis: (x: 0, y: 1, z: 0))
        }
        .rotation3DEffect(.degrees(turned && !calm ? 180 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
        .overlay(alignment: drag.width > 0 ? .topLeading : .topTrailing) {
            // Was passiert, wenn du jetzt loslässt
            let pull = min(1, abs(drag.width) / edge)
            Label(drag.width > 0 ? "Gewusst" : "Nicht gewusst", systemImage: drag.width > 0 ? "checkmark" : "xmark").font(.ui(17, .semibold)).foregroundStyle(pull >= 1 ? Ink.primary : Ink.onLight).padding(.horizontal, 14).padding(.vertical, 9)
                .background(pull >= 1 ? Ink.onLight : Color(red: 0.86, green: 0.82, blue: 0.75), in: .rect(cornerRadius: 8)).rotationEffect(.degrees(drag.width > 0 ? -6 : 6)).padding(12).opacity(pull)
        }
        .rotationEffect(.degrees(calm ? 0 : Double(drag.width) / 22), anchor: .bottom)
        .offset(x: drag.width, y: drag.height * 0.25)
        .onTapGesture(perform: flip)
        // Lange Antworten scrollen senkrecht, deshalb zählt nur deutlich waagerechtes Ziehen
        .simultaneousGesture(DragGesture(minimumDistance: 14).onChanged { d in if !leaving, drag != .zero || abs(d.translation.width) > abs(d.translation.height) { drag = d.translation } }.onEnded { d in
            guard !leaving, drag != .zero else { return }
            let far = abs(d.translation.width) > edge ? d.translation.width : abs(d.predictedEndTranslation.width) > 260 && abs(d.translation.width) > 40 ? d.predictedEndTranslation.width : 0
            if far != 0 { throwCard(far > 0) } else { withAnimation(.spring(duration: 0.4, bounce: calm ? 0 : 0.25)) { drag = .zero } }
        })
        .sensoryFeedback(.selection, trigger: abs(drag.width) > edge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(turned ? "Antwort: \(card.back)" : "Frage: \(card.front)").accessibilityHint("Doppeltippen dreht um. Bewerten über Aktionen oder die Knöpfe darunter.")
        .accessibilityAction { flip() }.accessibilityAction(named: "Gewusst") { throwCard(true) }.accessibilityAction(named: "Nicht gewusst") { throwCard(false) }
    }

    private func key(_ title: String, _ icon: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 6) { Image(systemName: icon).font(.system(size: 19, weight: .semibold)); Text(title).font(.ui(14, .medium)).lineLimit(1).minimumScaleFactor(0.8) }
                .foregroundStyle(Ink.primary).frame(maxWidth: .infinity, minHeight: 64).glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18)).contentShape(Rectangle())
        }.buttonStyle(PressStyle()).disabled(leaving)
    }

    private func flip() { guard !leaving else { return }; withAnimation(calm ? .quick : .spring(duration: 0.5, bounce: 0.1)) { turned.toggle() }; c.sounds.play(.shift) }
    private func throwCard(_ knew: Bool) {
        guard !leaving, drill.card != nil else { return }
        leaving = true
        withAnimation(calm ? .quick : .easeOut(duration: 0.24)) { drag = CGSize(width: calm ? 0 : knew ? 520 : -520, height: drag.height) }
        Task {
            try? await Task.sleep(for: .milliseconds(calm ? 60 : 210))
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { drag = .zero; turned = false }
            withAnimation(.torque) { drill.mark(knew) }
            c.sounds.play(knew ? .done : .warn)
            leaving = false
        }
    }
}

/// Mündlich: Watt fragt, hört zu und urteilt.
private struct SpokenDrill: View {
    @Environment(Conductor.self) private var c
    var drill: Drill
    var body: some View {
        VStack(spacing: 0) {
            Button { drill.hurry() } label: {
                WattFigure(pose: pose, level: voice).frame(maxWidth: .infinity, maxHeight: 280).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Watt").accessibilityHint(drill.step == .listening ? "Antwort abschicken" : "Vorlesen überspringen")
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let card = shown, drill.step != .stopped { Text(card.front).font(.wide(24, .medium)).lineSpacing(6).foregroundStyle(Ink.primary) }
                    status
                    if drill.step == .deciding || drill.step == .answer, let card = shown {
                        Text("Lösung: \(card.back)").font(.ui(19)).lineSpacing(5).foregroundStyle(Ink.primary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }.scrollBounceBehavior(.basedOnSize)
            buttons.padding(.horizontal, 20).padding(.bottom, 16)
        }
        .task { c.stopAll(); drill.begin() }
        .onChange(of: drill.step, initial: true) { _, new in if new == .question { asked = drill.card } }
        .onChange(of: drill.card?.id) { if drill.step == .question { asked = drill.card } }
    }
    /// Nach dem Urteil liegt schon die nächste Karte oben. Gezeigt wird weiter die gefragte.
    @State private var asked: Flashcard?
    private var shown: Flashcard? { drill.step == .answer ? asked : drill.card }
    private var voice: (() -> Float)? { let speaker = c.speaker; return speaker.isSpeaking ? { speaker.level } : nil }
    private var pose: WattPose {
        if drill.needsCare { return .worry }
        switch drill.step {
        case .listening: return .listen
        case .checking: return .think
        case .stopped: return .sip
        default: return c.speaker.isSpeaking ? .talk : drill.pose
        }
    }
    @ViewBuilder private var status: some View {
        switch drill.step {
        case .listening: Text(c.listener.transcript.isEmpty ? "Ich höre" : c.listener.transcript).font(.ui(19)).lineSpacing(5).foregroundStyle(Ink.secondary)
        case .checking: Text("„\(drill.said)“").font(.ui(19)).foregroundStyle(Ink.secondary)
        case .deciding, .answer:
            VStack(alignment: .leading, spacing: 8) {
                if !drill.said.isEmpty { Text("„\(drill.said)“").font(.ui(19)).foregroundStyle(Ink.secondary) }
                if let knew = drill.knew, drill.step == .answer { Label(knew ? "Gewusst" : "Nicht gewusst", systemImage: knew ? "checkmark" : "xmark").font(.ui(17, .semibold)).foregroundStyle(c.accent) }
                Text(drill.line).font(.read).lineSpacing(4).foregroundStyle(Ink.primary)
            }
        case .stopped: Text(drill.needsCare ? drill.line : "Pause. Watt wartet, der Kaffee ist noch warm.").font(.ui(20)).lineSpacing(6).foregroundStyle(Ink.primary).textSelection(.enabled)
        case .question, .done: EmptyView()
        }
    }
    @ViewBuilder private var buttons: some View {
        switch drill.step {
        case .deciding:
            HStack(spacing: 12) { ActionButton(title: "Stimmte nicht", icon: "xmark") { drill.decide(false) }; Spacer(); ActionButton(title: "Stimmte", icon: "checkmark", filled: true) { drill.decide(true) } }
        case .stopped:
            if drill.needsCare { HStack { ActionButton(title: "Weiterlernen") { drill.begin() }; Spacer(); if let url = URL(string: "tel:08001110111") { Link(destination: url) { Text("TelefonSeelsorge anrufen").font(.ui(15, .semibold)).foregroundStyle(Ink.onLight).padding(.horizontal, 20).frame(minHeight: 48).background(Ink.primary, in: Capsule()) } } } }
            else { ActionButton(title: "Weiter", icon: "play.fill", filled: true) { drill.begin() }.frame(maxWidth: .infinity, alignment: .trailing) }
        default:
            HStack { ActionButton(title: "Pause", icon: "pause.fill") { drill.halt() }; Spacer(); if drill.step == .listening { ActionButton(title: "Fertig", icon: "arrow.up", filled: true) { drill.hurry() } } }
        }
    }
}

private struct DrillResult: View {
    @Environment(Conductor.self) private var c
    var drill: Drill
    var close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer()
            WattFigure(pose: drill.pose).frame(height: 300).frame(maxWidth: .infinity)
            if drill.queue.total == 0 { Text("Hier ist nichts zu lernen.").font(.ui(20)).foregroundStyle(Ink.primary) } else {
                Text("\(drill.queue.clean) von \(drill.queue.total)").font(.wide(48, .semibold)).monospacedDigit().foregroundStyle(c.accent)
                Text("saßen beim ersten Versuch").font(.read).foregroundStyle(Ink.secondary)
                Text(drill.line).font(.ui(20)).lineSpacing(6).foregroundStyle(Ink.primary)
            }
            Spacer()
            ActionButton(title: "Fertig", filled: true, action: close).frame(maxWidth: .infinity, alignment: .trailing)
        }.padding(24)
    }
}
