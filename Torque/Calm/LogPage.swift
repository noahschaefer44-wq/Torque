import SwiftUI
import TorqueCore

/// Slimelys Seite: das Logbuch. Du redest, er schreibt und fragt nach Lücken.
struct LogPage: View {
    @Environment(Conductor.self) private var c
    @State private var day = Logbook.today()
    @State private var filling: Int?
    @State private var word = ""
    @State private var all = false
    @State private var typing = false
    @State private var draft = ""
    private var l: Logbook { .shared }
    var body: some View {
        let page = l.page(day)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    WordKey("Alle Tage", Tint.orange) { all = true }; Spacer()
                    WordKey("Frag mich was", Tint.orange) { c.open(.chat) }
                }.padding(.bottom, 6)
                Text(day.longDay).font(.ui(32, .semibold)).foregroundStyle(Ink.primary).accessibilityAddTraits(.isHeader).padding(.bottom, 12)
                if l.hearing, l.gap == nil { Text(c.listener.transcript.isEmpty ? "Erzähl. Pausen sind in Ordnung." : c.listener.transcript).font(.ui(21)).lineSpacing(6).foregroundStyle(c.listener.transcript.isEmpty ? Ink.muted : Ink.primary) }
                else if let page { written(page) }
                else { Text("Noch leer. Tipp auf Slimely und erzähl, was war. Ein Satz reicht, er fragt nach dem Rest.").font(.ui(21)).lineSpacing(6).foregroundStyle(Ink.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 150)
        }
        .scrollIndicators(.hidden).background(Ink.ground)
        .overlay(alignment: .bottom) { key }
        .sheet(isPresented: $all) { LogList { day = $0; all = false }.environment(c) }
        .alert(filling.flatMap { n in page?.log.gaps.first { $0.id == n }?.ask } ?? "", isPresented: Binding(get: { filling != nil }, set: { if !$0 { filling = nil } })) {
            TextField("Antwort", text: $word)
            Button("Eintragen") { if let n = filling, !word.isEmpty { l.answer(n, word, day: day) }; word = ""; filling = nil }
            Button("Lieber sagen") { if let n = filling { word = ""; filling = nil; l.talk(gap: n, day: day) } }
            Button("Abbrechen", role: .cancel) { word = ""; filling = nil }
        }
        .sheet(isPresented: $typing) {
            VStack(spacing: 14) {
                HStack { RoundKey(icon: "xmark", label: "Abbrechen") { typing = false }; Spacer(); RoundKey(icon: "checkmark", label: "Sichern", fill: Tint.orange, ink: Ink.ground) { if page == nil { l.hear(draft, day: day) } else { l.edit(draft, day: day) }; typing = false }.disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty) }
                TextEditor(text: $draft).font(.ui(19)).scrollContentBackground(.hidden)
            }.padding(20).presentationBackground(Ink.sheet).presentationDragIndicator(.visible)
        }
        .onChange(of: c.tab) { _, t in if t == .slimely { day = Logbook.today() } else { l.quiet() } }
    }
    @ViewBuilder private func written(_ p: Logbook.Page) -> some View {
        let open = p.log.gaps.filter { $0.answer == nil }.count
        // Lücken sind Links im Text, so brechen sie mit den Sätzen um
        Text(text(p.log)).font(.ui(21)).lineSpacing(7).tint(Tint.orange).fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { u in if u.scheme == "gap", let n = Int(u.host() ?? "") { filling = n }; return .handled })
        if l.writing { HStack(spacing: 10) { ProgressView(); Text("Ich schreib's schön.").font(.read).foregroundStyle(Ink.secondary) }.padding(.top, 16) }
        HStack(alignment: .center, spacing: 14) {
            SlimeKey(size: 64, mood: open > 0 ? .calm : .happy)
            Text(open == 0 ? (p.log.closed ? "Der Tag ist zu." : "Keine Lücken mehr. Passt so?") : open == 1 ? "Eine Lücke. Tipp drauf oder sag es mir." : "\(["", "", "Zwei", "Drei"][min(3, open)]) Lücken. Tipp drauf oder sag es mir, dann mach ich den Tag zu.").font(.read).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 20)
        HStack(spacing: 24) {
            WordKey("Von Hand ändern", Tint.orange) { draft = p.log.plain; typing = true }
            if open == 0, !p.log.closed { WordKey("Tag zumachen", Tint.orange) { l.close(day) } }
        }
        if !p.log.finds.isEmpty {
            Line().padding(.top, 8)
            Text("Hab ich rausgehört").font(.ui(15, .semibold)).foregroundStyle(Ink.secondary).padding(.top, 14)
            ForEach(p.log.finds) { f in
                HStack(spacing: 10) {
                    PictureView(picture: Pictures.shared.code(f.title).picture).frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 1) { Text(f.title).font(.read).foregroundStyle(Ink.primary); if !f.said.isEmpty { Text("„\(f.said)“").font(.small).foregroundStyle(Ink.secondary).lineLimit(2) } }.frame(maxWidth: .infinity, alignment: .leading)
                    WordKey("Eintragen", Tint.orange) { l.accept(f, day: day) }
                    Button { l.drop(f, day: day) } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.muted).frame(width: 36, height: 44) }.accessibilityLabel("Nicht eintragen")
                }.frame(minHeight: 60)
            }
        }
    }
    private func text(_ log: LogDay) -> AttributedString {
        var out = AttributedString()
        for p in log.pieces {
            switch p {
            case .text(let t): var a = AttributedString(t); a.foregroundColor = Ink.primary; out += a
            case .gap(let n):
                guard let g = log.gaps.first(where: { $0.id == n }) else { continue }
                var a = AttributedString(g.answer ?? g.ask)
                if g.answer == nil { a.link = URL(string: "gap://\(n)"); a.underlineStyle = .single; a.foregroundColor = Tint.orange } else { a.foregroundColor = Ink.primary }
                out += a
            }
        }
        return out
    }
    private var key: some View {
        Button { l.talk(day: day) } label: {
            SlimeView(mood: .calm, level: { c.listener.level }, talking: l.hearing).frame(width: 112, height: 118)
                .overlay(alignment: .bottomTrailing) { Image(systemName: l.hearing ? "stop.fill" : "mic.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(Ink.ground).frame(width: 44, height: 44).background(Ink.primary, in: Circle()).overlay { Circle().strokeBorder(Ink.ground, lineWidth: 3) }.offset(x: 8, y: 2) }
        }
        .buttonStyle(SquishStyle()).contextMenu { Button("Lieber tippen", systemImage: "keyboard") { draft = ""; typing = true } }
        .padding(.bottom, 10).frame(maxWidth: .infinity)
        .background { LinearGradient(colors: [Ink.ground.opacity(0), Ink.ground], startPoint: .top, endPoint: .center).allowsHitTesting(false) }
        .accessibilityLabel(l.hearing ? "Fertig erzählt" : "Slimely etwas erzählen").accessibilityAction(named: "Lieber tippen") { draft = ""; typing = true }
    }
}
/// Alle Tage zum Nachlesen, auch alte Tagebucheinträge
private struct LogList: View {
    @Environment(Conductor.self) private var c
    var choose: (Date) -> Void
    @State private var open: JournalEntry?
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Alle Tage").font(.ui(28, .semibold)).foregroundStyle(Ink.primary).padding(.top, 20).padding(.bottom, 8)
                ForEach(c.journal.entries) { e in
                    Button { if let p = Logbook.shared.pages.values.first(where: { $0.entry == e.id }), let d = StreakLogic.date(p.log.day) { choose(d) } else { open = e } } label: {
                        VStack(alignment: .leading, spacing: 2) { Text(e.date.formatted(.dateTime.locale(.de).weekday(.wide).day().month(.wide).year())).font(.ui(17, .medium)).foregroundStyle(Ink.primary); Text(e.text).font(.read).foregroundStyle(Ink.secondary).lineLimit(2).multilineTextAlignment(.leading) }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12).contentShape(Rectangle())
                    }.buttonStyle(PressStyle())
                    Line()
                }
                if c.journal.entries.isEmpty { Text("Noch kein Tag aufgeschrieben.").font(.read).foregroundStyle(Ink.secondary) }
            }.padding(.horizontal, 20)
        }.presentationBackground(Ink.sheet).presentationDragIndicator(.visible)
            .sheet(item: $open) { JournalDetail(entry: $0).environment(c).environment(\.accent, c.accent).presentationBackground(Ink.sheet) }
    }
}

/// Slimelys Schrank: Mit jedem Level kommt etwas dazu.
struct WardrobePage: View {
    @Environment(Conductor.self) private var c
    private var s: Streaks { .shared }
    var body: some View {
        let l = s.level
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Button {} label: { SlimeView(mood: .happy).frame(height: 230).frame(maxWidth: .infinity) }.buttonStyle(SquishStyle()).padding(.top, 16)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Level \(l.level)").font(.ui(28, .semibold)).foregroundStyle(Ink.primary)
                    GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Ink.plate); Capsule().fill(Color(ink: s.tint.color)).frame(width: max(10, g.size.width * Double(l.into) / Double(max(1, l.size)))) } }.frame(height: 10)
                    Text("Noch \(l.size - l.into) Punkte bis Level \(l.level + 1)").font(.small).foregroundStyle(Ink.secondary)
                }
                Text("Farbe").font(.ui(15, .semibold)).foregroundStyle(Ink.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) { ForEach(SlimeTint.allCases, id: \.self) { t in item(t.name, t.level, on: s.tint == t, look: SlimeLook(color: t.color, gear: .none)) { s.tint = t; dress() } } }
                Text("Anziehen").font(.ui(15, .semibold)).foregroundStyle(Ink.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) { ForEach(SlimeGear.allCases, id: \.self) { g in item(g.name, g.level, on: s.gear == g, look: SlimeLook(color: s.tint.color, gear: g)) { s.gear = g; dress() } } }
            }.padding(20)
        }
    }
    private func dress() { withAnimation(.quick) { SlimeWardrobe.shared.look = SlimeLook(color: s.tint.color, gear: s.gear) }; c.sounds.play(.squish); Feed.soon() }
    private func item(_ name: String, _ level: Int, on: Bool, look: SlimeLook, _ action: @escaping () -> Void) -> some View {
        let free = s.level.level >= level
        return Button(action: action) {
            VStack(spacing: 4) {
                SlimeStill(mood: .calm, look: look).frame(height: 84).opacity(free ? 1 : 0.3).grayscale(free ? 0 : 1)
                Text(name).font(.small).foregroundStyle(free ? Ink.primary : Ink.secondary)
                if !free { Text("ab Level \(level)").font(.ui(13)).foregroundStyle(Ink.secondary) }
            }.frame(maxWidth: .infinity, minHeight: 130).overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? Tint.blue : .clear, lineWidth: 2) }.contentShape(Rectangle())
        }.buttonStyle(PressStyle()).disabled(!free).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Gespräch mit Slimely, eine Ebene über den Tabs
struct CalmChat: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        VStack(spacing: 0) {
            HStack { RoundKey(icon: "chevron.left", label: "Zurück") { c.back() }; Spacer() }.padding(.horizontal, 20).padding(.top, 6)
            ChatScreen()
            InputBar()
        }
    }
}
struct CalmTerminal: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        VStack(spacing: 8) {
            HStack { RoundKey(icon: "chevron.left", label: "Zurück") { c.linux.show(false); c.back() }; Spacer() }.padding(.horizontal, 20).padding(.top, 6)
            TerminalScreen()
        }
    }
}
