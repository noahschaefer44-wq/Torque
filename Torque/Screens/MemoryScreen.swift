import SwiftUI
import TorqueCore

/// Farben und Filter der Legende. Jede Gruppe hat zusätzlich eine eigene Form.
enum WebGroup: String, CaseIterable, Identifiable {
    case people, places, topics, facts, dates, tasks, papers, talks
    var id: String { rawValue }
    var name: String {
        switch self { case .people: "Menschen"; case .places: "Orte"; case .topics: "Themen"; case .facts: "Fakten"; case .dates: "Termine"; case .tasks: "Aufgaben"; case .papers: "Dokumente"; case .talks: "Gespräche" }
    }
    var color: Color {
        switch self {
        case .people: Color(hex: 0xFFB45C); case .places: Color(hex: 0x5FD0AA); case .topics: Color(hex: 0xF6F2EC); case .facts: Color(hex: 0xC2A98A)
        case .dates: Color(hex: 0xFF7D5E); case .tasks: Color(hex: 0xE6D84E); case .papers: Color(hex: 0x74B8F5); case .talks: Color(hex: 0xE08FC4)
        }
    }
    /// Zeichen für die Legende
    var sample: WebKind {
        switch self { case .people: .person; case .places: .place; case .topics: .topic; case .facts: .fact; case .dates: .appointment; case .tasks: .task; case .papers: .document; case .talks: .chat }
    }
}
extension WebKind {
    var group: WebGroup {
        switch self {
        case .person, .birthday: .people; case .place: .places; case .project, .topic: .topics; case .fact: .facts; case .event, .appointment: .dates
        case .task, .habit: .tasks; case .document: .papers; case .chat, .journal: .talks
        }
    }
    var name: String {
        switch self {
        case .person: "Person"; case .place: "Ort"; case .project: "Vorhaben"; case .topic: "Thema"; case .fact: "Fakt"; case .event: "Ereignis"
        case .appointment: "Termin"; case .birthday: "Geburtstag"; case .task: "Aufgabe"; case .habit: "Serie"; case .document: "Dokument"; case .chat: "Gespräch"; case .journal: "Tagebuch"
        }
    }
    /// Jede Art hat eine eigene Form, damit man sie auch ohne Farbe unterscheidet.
    func mark(_ p: CGPoint, _ r: CGFloat) -> Path {
        func poly(_ n: Int, _ turn: CGFloat, _ s: CGFloat = 1) -> Path {
            var path = Path()
            for i in 0..<n { let a = turn + CGFloat(i) / CGFloat(n) * 2 * .pi; let q = CGPoint(x: p.x + cos(a) * r * s, y: p.y + sin(a) * r * s); i == 0 ? path.move(to: q) : path.addLine(to: q) }
            path.closeSubpath(); return path
        }
        func round(_ k: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - r * k, y: p.y - r * k, width: 2 * r * k, height: 2 * r * k)) }
        func box(_ w: CGFloat, _ h: CGFloat, _ corner: CGFloat) -> Path { Path(roundedRect: CGRect(x: p.x - r * w, y: p.y - r * h, width: 2 * r * w, height: 2 * r * h), cornerRadius: r * corner) }
        switch self {
        case .person: return round(1)
        case .birthday: return round(0.85).strokedPath(StrokeStyle(lineWidth: r * 0.6))
        case .place: return poly(4, 0, 1.15)
        case .project: return poly(6, 0, 1.05)
        case .topic: return box(0.92, 0.92, 0.55)
        case .fact: return round(0.72)
        case .event: return poly(3, -.pi / 2, 1.15)
        case .appointment: return poly(3, .pi / 2, 1.15)
        case .task: return box(0.8, 0.8, 0.08)
        case .habit: return poly(5, -.pi / 2, 1.05)
        case .document: return box(0.68, 0.95, 0.1)
        case .chat: return poly(8, .pi / 8, 1)
        case .journal: return box(0.95, 0.62, 0.1)
        }
    }
}

/// Physik und Kamera des Netzes. Absichtlich nicht beobachtbar: gezeichnet wird über TimelineView.
@MainActor final class MemoryScene {
    var layout = GraphLayout()
    var nodes: [WebNode] = []
    var links: [WebLink] = []
    private var degree: [UUID: Int] = [:]
    private var birth: [UUID: Double] = [:]     // Sekunden seit Öffnen, ab denen ein Knoten herausfliegt
    private var widths: [String: CGSize] = [:]
    private var last: Date?
    private(set) var clock = 0.0

    func sync(_ nodes: [WebNode], _ links: [WebLink]) {
        let first = self.nodes.isEmpty
        self.nodes = nodes; self.links = links
        degree = [:]
        for l in links { degree[l.edge.a, default: 0] += 1; degree[l.edge.b, default: 0] += 1 }
        // Breiter als gezeichnet, damit der Name daneben Platz hat
        layout.sync(ids: nodes.map(\.id), edges: links.map(\.edge), radii: nodes.map { Float(radius($0.id)) + 16 })
        // Vorab ordnen, damit das Netz schon beim Öffnen passt
        if first { for _ in 0..<150 { layout.step(1 / 30) } }
        let fresh = nodes.filter { birth[$0.id] == nil }
        // Alle zusammen brauchen höchstens 1,2 Sekunden, egal wie viele es sind
        for (i, n) in fresh.enumerated() { birth[n.id] = clock + 1.2 * Double(i) / Double(max(fresh.count, 8)) }
    }
    func degree(_ id: UUID) -> Int { degree[id] ?? 0 }
    func radius(_ id: UUID) -> CGFloat { min(20, 8 + 3.2 * CGFloat(degree(id)).squareRoot()) }
    func grown(_ id: UUID) -> Double { let t = min(1, max(0, (clock - (birth[id] ?? 0)) / 0.6)); return 1 - pow(1 - t, 3) }
    func replay() { clock = 0; for (i, n) in nodes.enumerated() { birth[n.id] = 0.2 + 5.5 * Double(i) / Double(max(nodes.count, 1)) } }
    var settled: Bool { layout.isResting && !nodes.contains { grown($0.id) < 1 } }

    func size(of label: String, _ g: GraphicsContext, _ text: GraphicsContext.ResolvedText) -> CGSize {
        if let known = widths[label] { return known }
        let s = text.measure(in: CGSize(width: 400, height: 60)); widths[label] = s; return s
    }
    func tick(_ now: Date) {
        let dt = last.map { min(1 / 20, max(0, now.timeIntervalSince($0))) } ?? 0
        last = now
        guard dt > 0 else { return }
        clock += dt
        layout.step(Float(dt))
    }
    func pause() { last = nil }
}

struct MemoryScreen: View {
    @Environment(Conductor.self) private var c
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var linker = MemoryLinker.shared
    @State private var web = MemoryWeb()
    @State private var built = false
    @State private var building: Task<Void, Never>?
    @State private var scene = MemoryScene()
    @State private var only: Set<WebGroup> = []
    @AppStorage("memory.list") private var asList = false
    @State private var area = CGSize.zero
    @State private var steered = false          // Nutzer hat die Kamera selbst bewegt
    @State private var zoom: CGFloat = 1
    @State private var zoomStart: CGFloat = 1
    @State private var pan = CGSize.zero
    @State private var panStart = CGSize.zero
    @State private var pinching = false
    @State private var grabbed: UUID?
    @State private var touching = false
    @State private var moved = false
    @State private var focus: UUID?
    @State private var editing: MemoryNode?
    @State private var query = ""
    @State private var awake = true
    @State private var sleeper: Task<Void, Never>?
    @State private var undo: WebLink?
    @State private var forgetting = false

    var body: some View {
        VStack(spacing: 10) {
            ModuleHeader(module: .memory, sub: sub, core: 64).padding(.bottom, 14)
            if built, web.nodes.isEmpty { empty } else {
                search
                legend
                if asList { list } else { net }
                if let focus, let n = web.node(focus) { card(n).transition(.move(edge: .bottom).combined(with: .opacity)) } else { bar }
            }
        }
        .animation(calm ? .quick : .torque, value: focus)
        .onAppear { if let r = c.recalled.first { focus = r }; rebuild() }
        .onDisappear { sleeper?.cancel(); building?.cancel(); scene.pause() }
        .onChange(of: c.memory.revision) { rebuild() }
        .onChange(of: sources) { rebuild() }
        .onChange(of: only) { focus = nil; arrange(fit: true) }
        .sheet(item: $editing) { n in
            MemoryEditor(node: n).environment(c).environment(\.accent, c.accent)
                .presentationBackground(Ink.sheet).presentationDragIndicator(.visible).presentationCornerRadius(20)
        }
        .confirmationDialog("Alle Verbindungen löschen, die Slimely gefunden hat?", isPresented: $forgetting, titleVisibility: .visible) { Button("Löschen", role: .destructive) { c.memory.forgetGuesses() } } message: { Text("Deine eigenen Verbindungen bleiben.") }
    }
    private var sub: String {
        let n = web.nodes.count, e = web.links.count
        return !built ? "Sucht zusammen" : n == 0 ? "Noch leer" : "\(n) \(n == 1 ? "Eintrag" : "Einträge"), \(e) \(e == 1 ? "Verbindung" : "Verbindungen")"
    }
    /// Ändert sich, sobald eine Quelle etwas dazubekommt oder verliert.
    private var sources: [Int] {
        [c.agenda.events.count, c.agenda.reminders.count, c.links.birthdays.count, c.links.todos.count, c.habits.habits.count, c.documents.documents.count, c.chats.chats.count, c.journal.entries.count]
    }

    // MARK: Aufbau

    private func rebuild() {
        building?.cancel()
        building = Task {
            let new = await c.buildWeb()
            guard !Task.isCancelled else { return }
            let first = !built
            withAnimation(.quick) { web = new; built = true }
            if let focus, web.node(focus) == nil { self.focus = nil }
            arrange(fit: first)
        }
    }
    /// Gespräche, Aufgaben und Dokumente ohne Anschluss stehen nur in der Liste, sonst wird das Netz zum Sternenhimmel.
    private var shown: [WebNode] {
        web.nodes.filter { n in
            if n.id == focus { return true }
            if !only.isEmpty { return only.contains(n.kind.group) }
            return n.ref == nil || web.degree(n.id) > 0 || [.appointment, .birthday, .habit, .person].contains(n.kind)
        }.sorted { ($0.touched, $0.title) < ($1.touched, $1.title) }
    }
    private func arrange(fit: Bool) {
        let nodes = shown, ids = Set(nodes.map(\.id))
        scene.sync(nodes, web.links.filter { ids.contains($0.edge.a) && ids.contains($0.edge.b) })
        wake()
        if fit || !steered { fitAll() }
        if let focus { center(focus) }
    }
    private func fitAll() {
        guard area.width > 0, !scene.nodes.isEmpty else { return }
        let b = scene.layout.bounds, w = CGFloat(b.size.x) + 60, h = CGFloat(b.size.y) + 60
        let z = min(1.5, max(0.3, min(area.width / w, area.height / h)))
        withAnimation(calm ? nil : .torque) { zoom = z; pan = CGSize(width: -CGFloat(b.center.x) * z, height: -CGFloat(b.center.y) * z) }
        zoomStart = z; steered = false
    }
    private func center(_ id: UUID) {
        guard let p = scene.layout.position(of: id) else { return }
        withAnimation(calm ? nil : .torque) { if zoom < 0.8 { zoom = 1; zoomStart = 1 }; pan = CGSize(width: -CGFloat(p.x) * zoom, height: -CGFloat(p.y) * zoom) }
    }

    /// Voller Bildtakt nur, solange sich Knoten bewegen.
    private func wake() {
        awake = true
        sleeper?.cancel()
        sleeper = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                if Task.isCancelled { return }
                if scene.settled, !touching { awake = false; return }
            }
        }
    }
    /// Das Licht wandert mit halbem Takt und ruht, wenn die KI rechnet oder der Akku geschont wird.
    private var lights: Bool { !calm && !c.busy && linker.progress == nil && !ProcessInfo.processInfo.isLowPowerModeEnabled && !scene.links.isEmpty }

    // MARK: Bedienung

    private var empty: some View {
        VStack(alignment: .leading, spacing: 16) {
            WattFigure(pose: .peek).frame(maxWidth: .infinity).frame(height: 210)
            Text("Hier ist noch nichts.").font(.wide(24)).foregroundStyle(Ink.primary)
            Text("Sag „Merk dir“ und einen Satz dazu, oder lass Slimely ein paar Fragen stellen. Termine, Geburtstage und Dokumente kommen von selbst dazu.")
                .font(.read).lineSpacing(4).foregroundStyle(Ink.secondary)
            ViewThatFits(in: .horizontal) { HStack(spacing: 10) { starters }; VStack(alignment: .leading, spacing: 10) { starters } }
            Spacer(minLength: 0)
        }.padding(.horizontal, 24).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private var starters: some View {
        ActionButton(title: "Kennenlernen", filled: true) { c.meeting = true }
        ActionButton(title: "Selbst anlegen", icon: "plus") { editing = MemoryNode(title: "", kind: .topic) }
    }

    private var search: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                TextField("", text: $query, prompt: Text("Suchen").foregroundStyle(Ink.muted)).foregroundStyle(Ink.primary).autocorrectionDisabled().submitLabel(.search)
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark").foregroundStyle(Ink.muted).frame(width: 44, height: 44) }.accessibilityLabel("Suche leeren") }
            }.font(.read).padding(.leading, 12).frame(minHeight: 46).background { Plate(cut: 8).fill(Ink.field) }
            Button { withAnimation(.quick) { asList.toggle() } } label: { face(asList ? "point.3.connected.trianglepath.dotted" : "list.bullet") }
                .buttonStyle(PressStyle()).accessibilityLabel(asList ? "Als Netz zeigen" : "Als Liste zeigen")
            Menu {
                Button("Neuer Eintrag", systemImage: "plus") { editing = MemoryNode(title: "", kind: .topic) }
                if !asList {
                    Button("Alles zeigen", systemImage: "arrow.up.left.and.arrow.down.right") { focus = nil; fitAll() }
                    if !calm { Button("Wachstum abspielen", systemImage: "play") { focus = nil; fitAll(); scene.replay(); wake() } }
                }
                Section("Slimely") {
                    Toggle("Neues von selbst verknüpfen", isOn: $linker.auto)
                    if !c.memory.graph.guesses.isEmpty { Button("Slimelys Verbindungen löschen", systemImage: "trash", role: .destructive) { forgetting = true } }
                }
            } label: { face("ellipsis") }.accessibilityLabel("Mehr")
        }.padding(.horizontal, 16)
    }
    private func face(_ name: String) -> some View {
        Image(systemName: name).font(.ui(17, .medium)).foregroundStyle(Ink.primary).frame(width: 46, height: 46).background { Plate(cut: 8).fill(Ink.field) }.contentShape(Rectangle())
    }

    /// Legende und Filter in einem. Nichts gewählt heißt alles.
    private var legend: some View {
        let count = Dictionary(grouping: web.nodes, by: \.kind.group).mapValues(\.count)
        return ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(WebGroup.allCases.filter { count[$0] != nil }) { g in
                    let on = only.contains(g), quiet = !only.isEmpty && !on
                    Button { UISelectionFeedbackGenerator().selectionChanged(); withAnimation(.quick) { if on { only.remove(g) } else { only.insert(g) } } } label: {
                        HStack(spacing: 7) {
                            Canvas { x, s in x.fill(g.sample.mark(CGPoint(x: s.width / 2, y: s.height / 2), 6), with: .color(g.color)) }.frame(width: 16, height: 16)
                            Text(g.name).foregroundStyle(on ? Ink.primary : Ink.secondary)
                            Text("\(count[g] ?? 0)").foregroundStyle(Ink.muted).monospacedDigit()
                        }
                        .font(.ui(15, on ? .semibold : .regular)).opacity(quiet ? 0.5 : 1).padding(.horizontal, 10).frame(minHeight: 44)
                        .background(alignment: .bottom) { if on { Capsule().fill(g.color).frame(height: 2).padding(.horizontal, 10) } }.contentShape(Rectangle())
                    }.buttonStyle(PressStyle()).accessibilityLabel("\(g.name), \(count[g] ?? 0)").accessibilityAddTraits(on ? .isSelected : [])
                }
            }.padding(.horizontal, 10)
        }.scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
    }

    /// Unterer Rand ohne Auswahl: Slimely sucht Zusammenhänge, oder eine Trennung lässt sich zurücknehmen.
    private var bar: some View {
        HStack(spacing: 12) {
            if let undo {
                Text("Getrennt. Kommt nicht wieder.").font(.read).foregroundStyle(Ink.secondary)
                Spacer(minLength: 0)
                ActionButton(title: "Rückgängig") { c.memory.restore(undo); self.undo = nil }
            } else if let p = linker.progress {
                WattFigure(pose: .think).frame(width: 52, height: 66)
                VStack(alignment: .leading, spacing: 6) {
                    Text(linker.added == 0 ? "Slimely vergleicht" : "\(linker.added) gefunden").font(.read).foregroundStyle(Ink.primary).contentTransition(.numericText())
                    ProgressView(value: Double(p.done), total: Double(max(p.total, 1))).tint(c.accent).accessibilityLabel("Fortschritt")
                }
                ActionButton(title: "Aufhören") { linker.stop() }
            } else {
                ActionButton(title: "Slimely verknüpfen lassen", icon: "link") { linker.start() }.disabled(web.nodes.count < 2)
                Spacer(minLength: 0)
            }
        }.padding(.horizontal, 16).padding(.bottom, 12).frame(minHeight: 66).animation(.quick, value: linker.progress?.done)
    }

    // MARK: Liste

    private func fits(_ n: WebNode) -> Bool { query.isEmpty || n.title.localizedStandardContains(query) || n.text.localizedStandardContains(query) }

    private var list: some View {
        let groups = Dictionary(grouping: web.nodes.filter { fits($0) && (only.isEmpty || only.contains($0.kind.group)) }, by: \.kind.group)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if groups.isEmpty { Text("Nichts gefunden.").font(.read).foregroundStyle(Ink.secondary).padding(.top, 24) }
                ForEach(WebGroup.allCases.filter { groups[$0] != nil }) { g in
                    Text(g.name).font(.wide(17)).foregroundStyle(Ink.primary).padding(.top, 20).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                    ForEach((groups[g] ?? []).sorted { g == .dates ? $0.touched < $1.touched : $0.title.localizedStandardCompare($1.title) == .orderedAscending }) { n in
                        Button { focus = focus == n.id ? nil : n.id } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Canvas { x, s in x.fill(n.kind.mark(CGPoint(x: s.width / 2, y: s.height / 2), 7), with: .color(g.color)) }.frame(width: 22, height: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(n.title).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(2)
                                    if !n.text.isEmpty { Text(plain(n.text)).font(.small).foregroundStyle(Ink.secondary).lineLimit(2) }
                                }.multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                if web.degree(n.id) > 0 { HStack(spacing: 4) { Image(systemName: "link").font(.ui(12)); Text("\(web.degree(n.id))").monospacedDigit() }.font(.small).foregroundStyle(Ink.muted).accessibilityLabel("\(web.degree(n.id)) Verbindungen") }
                            }.padding(.vertical, 10).frame(minHeight: 48).contentShape(Rectangle())
                        }.buttonStyle(PressStyle()).accessibilityAddTraits(focus == n.id ? .isSelected : [])
                    }
                }
            }.padding(.horizontal, 24).padding(.bottom, 16)
        }.scrollDismissesKeyboard(.interactively)
    }
    private func plain(_ s: String) -> String { s.replacingOccurrences(of: "[[", with: "").replacingOccurrences(of: "]]", with: "") }

    // MARK: Netz

    private var lit: Set<UUID>? {
        if !query.isEmpty { return Set(web.nodes.filter(fits).map(\.id)) }
        if let focus { return Set(web.neighbors(of: focus).map(\.node.id)).union([focus]) }
        return nil
    }

    private var net: some View {
        let lit = lit, recalled = c.recalled, focus = focus, zoom = zoom, pan = pan, lights = lights, awake = awake
        return TimelineView(.animation(minimumInterval: awake ? 1 / 60 : 1 / 30, paused: !awake && !lights)) { t in
            CameraCanvas(x: pan.width, y: pan.height, zoom: zoom) { g, size, pan, zoom in
                if awake || lights { scene.tick(t.date) }
                draw(g, size, lit: lit, recalled: recalled, focus: focus, zoom: zoom, pan: pan, lights: lights)
            }
        }
        .contentShape(Rectangle())
        .gesture(drag)
        .simultaneousGesture(pinch)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { new in
            let first = area == .zero
            area = new
            if first || !steered, self.focus == nil { fitAll() }
        }
        .onChange(of: focus) { _, new in if let new { center(new) } }
        .clipped()
        .accessibilityElement()
        .accessibilityLabel("Wissensnetz mit \(web.nodes.count) Einträgen und \(web.links.count) Verbindungen. Die Liste zeigt dasselbe zum Durchblättern.")
        .accessibilityAction(named: "Als Liste zeigen") { asList = true }
    }

    private func screen(_ p: SIMD2<Float>, _ size: CGSize, _ zoom: CGFloat, _ pan: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 + pan.width + CGFloat(p.x) * zoom, y: size.height / 2 + pan.height + CGFloat(p.y) * zoom)
    }

    private func draw(_ g: GraphicsContext, _ size: CGSize, lit: Set<UUID>?, recalled: Set<UUID>, focus: UUID?, zoom: CGFloat, pan: CGSize, lights: Bool) {
        let gate = CGPoint(x: size.width / 2, y: -80)      // dort sitzt der Kern, von dort kommen die Knoten
        var at: [UUID: CGPoint] = [:]
        for n in scene.nodes {
            guard let p = scene.layout.position(of: n.id) else { continue }
            let k = scene.grown(n.id), goal = screen(p, size, zoom, pan)
            guard k > 0 else { continue }
            at[n.id] = CGPoint(x: gate.x + (goal.x - gate.x) * k, y: gate.y + (goal.y - gate.y) * k)
        }
        // Verbindungen: selbst gezogene kräftig, Regeln dünn. Slimelys Vorschläge sind gestrichelt.
        var rule = Path(), guess = Path(), hand = Path(), strong = Path()
        for (i, l) in scene.links.enumerated() {
            guard let a = at[l.edge.a], let b = at[l.edge.b], scene.grown(l.edge.a) > 0.9, scene.grown(l.edge.b) > 0.9 else { continue }
            let on = focus.map { l.edge.a == $0 || l.edge.b == $0 } ?? false
            func line(_ p: inout Path) { p.move(to: a); p.addLine(to: b) }
            if on { line(&strong) } else { switch l.origin { case .rule: line(&rule); case .guess: line(&guess); case .hand: line(&hand) } }
            let hot = on || recalled.contains(l.edge.a) || recalled.contains(l.edge.b)
            guard lights, hot || focus == nil else { continue }
            // Jede Verbindung hat ihren eigenen Takt. Ohne Auswahl leuchtet nur etwa jede dritte.
            let beat = scene.clock * (hot ? 0.55 : 0.22) + Double(i) * 0.618, f = beat.truncatingRemainder(dividingBy: 1)
            guard hot || (Int(beat) + i) % 3 == 0 else { continue }
            let out = focus == l.edge.b ? (b, a) : (a, b), tail = max(0, f - 0.16)
            func spot(_ t: Double) -> CGPoint { CGPoint(x: out.0.x + (out.1.x - out.0.x) * t, y: out.0.y + (out.1.y - out.0.y) * t) }
            var streak = Path(); streak.move(to: spot(tail)); streak.addLine(to: spot(f))
            g.stroke(streak, with: .linearGradient(Gradient(colors: [.clear, Ink.primary.opacity((hot ? 1 : 0.8) * sin(f * .pi))]), startPoint: spot(tail), endPoint: spot(f)), style: StrokeStyle(lineWidth: hot ? 3 : 2, lineCap: .round))
        }
        let dim = lit == nil ? 1 : 0.3
        g.stroke(rule, with: .color(Ink.primary.opacity(0.30 * dim)), lineWidth: 1)
        g.stroke(guess, with: .color(Ink.primary.opacity(0.48 * dim)), style: StrokeStyle(lineWidth: 1.25, dash: [5, 4]))
        g.stroke(hand, with: .color(Ink.primary.opacity(0.58 * dim)), lineWidth: 1.75)
        g.stroke(strong, with: .color(Ink.primary.opacity(0.8)), lineWidth: 1.75)
        // Knoten
        var taken: [CGRect] = [], named: [(WebNode, CGPoint, CGFloat, Bool)] = []
        for n in scene.nodes {
            guard let p = at[n.id], p.x > -40, p.x < size.width + 40, p.y > -90, p.y < size.height + 40 else { continue }
            let on = lit?.contains(n.id) ?? true, hot = recalled.contains(n.id) || n.id == focus
            let r = scene.radius(n.id) * min(1.5, max(0.6, zoom.squareRoot()))
            let shape = n.kind.mark(p, r), ink = n.kind.group.color
            g.fill(shape, with: .color(.black))
            g.fill(shape, with: .color(ink.opacity(on ? (hot ? 1 : 0.55) : 0.12)))
            g.stroke(shape, with: .color(hot ? .white : ink.opacity(on ? 1 : 0.3)), lineWidth: hot ? 2 : 1.25)
            taken.append(CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            if on, scene.grown(n.id) > 0.95 { named.append((n, p, r, hot)) }
        }
        // Namen: wichtige zuerst, jeder dort, wo Platz ist. Näher heran passen mehr.
        named.sort { ($0.3 ? 1 : 0, scene.degree($0.0.id), $1.0.title) > ($1.3 ? 1 : 0, scene.degree($1.0.id), $0.0.title) }
        for (n, p, r, hot) in named {
            let label = n.title.count > 26 ? n.title.prefix(25) + "…" : n.title
            let text = g.resolve(Text(label).font(.ui(13, hot ? .semibold : .medium)).foregroundStyle(hot ? Color.white : Ink.primary.opacity(0.86)))
            let s = scene.size(of: label, g, text), w = s.width / 2, h = s.height / 2
            let spots = [CGPoint(x: p.x, y: p.y + r + 3 + h), CGPoint(x: p.x, y: p.y - r - 3 - h), CGPoint(x: p.x + r + 5 + w, y: p.y), CGPoint(x: p.x - r - 5 - w, y: p.y)]
            func box(_ q: CGPoint) -> CGRect { CGRect(x: q.x - w, y: q.y - h, width: s.width, height: s.height) }
            let inside = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 0)
            let free = spots.first { q in inside.contains(box(q)) && !taken.contains { $0.intersects(box(q)) } }
            guard let q = free ?? (n.id == focus ? CGPoint(x: min(size.width - 8 - w, max(8 + w, p.x)), y: spots[0].y) : nil) else { continue }
            taken.append(box(q).insetBy(dx: -3, dy: -1))
            g.draw(text, at: q)
        }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                if !pinching {
                    pinching = true; steered = true; zoomStart = zoom; panStart = pan
                    if let grabbed { scene.layout.release(grabbed); self.grabbed = nil }
                }
                let z = min(4, max(0.25, zoomStart * v.magnification)), k = z / zoomStart
                // Der Punkt unter den Fingern bleibt stehen.
                let a = CGPoint(x: (v.startAnchor.x - 0.5) * area.width, y: (v.startAnchor.y - 0.5) * area.height)
                zoom = z; pan = CGSize(width: a.x - (a.x - panStart.width) * k, height: a.y - (a.y - panStart.height) * k)
            }
            .onEnded { _ in zoomStart = zoom; panStart = pan; pinching = false; moved = true }
    }
    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                if !touching {
                    touching = true; moved = false; panStart = pan; grabbed = hit(v.startLocation); wake()
                }
                guard !pinching else { moved = true; return }
                if !moved, abs(v.translation.width) + abs(v.translation.height) > 8 {
                    moved = true
                    // Ohne Sprung um die ersten Punkte loslaufen
                    panStart = CGSize(width: pan.width - v.translation.width, height: pan.height - v.translation.height)
                }
                guard moved else { return }
                if let grabbed {
                    scene.layout.pin(grabbed, at: SIMD2(Float((v.location.x - area.width / 2 - pan.width) / zoom), Float((v.location.y - area.height / 2 - pan.height) / zoom)))
                } else { steered = true; pan = CGSize(width: panStart.width + v.translation.width, height: panStart.height + v.translation.height) }
            }
            .onEnded { v in
                if !moved, !pinching { focus = grabbed == focus ? nil : grabbed; UISelectionFeedbackGenerator().selectionChanged() }
                else if grabbed == nil, !pinching, moved, !calm {
                    // Schwung mitnehmen
                    let x = v.predictedEndTranslation.width - v.translation.width, y = v.predictedEndTranslation.height - v.translation.height
                    if abs(x) + abs(y) > 20 { withAnimation(.torque) { pan.width += x * 0.6; pan.height += y * 0.6 } }
                }
                if let grabbed { scene.layout.release(grabbed) }
                grabbed = nil; touching = false; wake()
            }
    }
    private func hit(_ p: CGPoint) -> UUID? {
        scene.nodes.compactMap { n -> (UUID, CGFloat)? in
            guard let q = scene.layout.position(of: n.id) else { return nil }
            let s = screen(q, area, zoom, pan), d = hypot(s.x - p.x, s.y - p.y)
            return d < max(26, scene.radius(n.id) + 12) ? (n.id, d) : nil
        }.min { $0.1 < $1.1 }?.0
    }

    // MARK: Karte

    private func card(_ n: WebNode) -> some View {
        let near = web.neighbors(of: n.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(n.title).font(.wide(19)).foregroundStyle(Ink.primary).lineLimit(2)
                    Text(n.kind.name).font(.small).foregroundStyle(n.kind.group.color)
                }
                Spacer(minLength: 0)
                if let ref = n.ref { Button { c.openSource(ref) } label: { Text(ref.kind == .person ? "Profil" : "Öffnen").font(.ui(16, .medium)).foregroundStyle(Ink.primary).padding(.horizontal, 10).frame(minHeight: 44) }.accessibilityHint("Springt zur Quelle") }
                else if let own = c.memory.graph.nodes.first(where: { $0.id == n.id }) { Button { editing = own } label: { Image(systemName: "pencil").font(.ui(17)).foregroundStyle(Ink.primary).frame(width: 44, height: 44) }.accessibilityLabel("Bearbeiten") }
                Button { focus = nil } label: { Image(systemName: "xmark").font(.ui(16, .medium)).foregroundStyle(Ink.secondary).frame(width: 44, height: 44) }.accessibilityLabel("Auswahl aufheben")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !n.text.isEmpty { Text(plain(String(n.text.prefix(400)))).font(.ui(16)).lineSpacing(3).foregroundStyle(Ink.secondary).padding(.bottom, 6) }
                    if near.isEmpty { Text("Noch mit nichts verbunden.").font(.small).foregroundStyle(Ink.muted).frame(minHeight: 32) }
                    ForEach(near) { x in
                        let m = x.node, link = x.link
                        HStack(spacing: 4) {
                            Button { focus = m.id } label: {
                                HStack(spacing: 10) {
                                    Canvas { g, s in g.fill(m.kind.mark(CGPoint(x: s.width / 2, y: s.height / 2), 6), with: .color(m.kind.group.color)) }.frame(width: 18, height: 18)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(m.title).font(.ui(16, .medium)).foregroundStyle(Ink.primary).lineLimit(1)
                                        Text(link.origin == .guess ? "Slimely: \(link.reason)" : link.reason).font(.ui(14)).foregroundStyle(Ink.secondary).lineLimit(2)
                                    }.multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }.frame(minHeight: 48).contentShape(Rectangle())
                            }.buttonStyle(PressStyle())
                            Button { cut(link) } label: { Image(systemName: "scissors").font(.ui(15)).foregroundStyle(Ink.muted).frame(width: 44, height: 44) }.accessibilityLabel("Verbindung zu \(m.title) trennen")
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 210).fixedSize(horizontal: false, vertical: true)
            if undo != nil { bar.padding(.horizontal, -16).padding(.bottom, -12) }
        }
        .padding(16).plate(strong: true).id(n.id).padding(.horizontal, 16).padding(.bottom, 12)
    }
    private func cut(_ link: WebLink) {
        c.memory.unlink(link.edge.a, link.edge.b)
        withAnimation(.quick) { undo = link }
        Task { try? await Task.sleep(for: .seconds(6)); if undo == link { withAnimation(.quick) { undo = nil } } }
    }
}

/// Canvas mit animierbarer Kamera.
private struct CameraCanvas: View, Animatable {
    var x: CGFloat, y: CGFloat, zoom: CGFloat
    var render: (GraphicsContext, CGSize, CGSize, CGFloat) -> Void
    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(x, AnimatablePair(y, zoom)) }
        set { x = newValue.first; y = newValue.second.first; zoom = newValue.second.second }
    }
    var body: some View { Canvas { g, size in render(g, size, CGSize(width: x, height: y), zoom) } }
}

extension MemoryKind {
    var name: String { switch self { case .person: "Person"; case .place: "Ort"; case .project: "Vorhaben"; case .topic: "Thema"; case .fact: "Fakt"; case .event: "Ereignis" } }
}

struct MemoryEditor: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State var node: MemoryNode
    @State private var asking = false
    private var known: Bool { c.memory.graph.nodes.contains { $0.id == node.id } }
    private var near: Set<UUID> { Set(c.memory.graph.neighbors(of: node.id).map(\.id)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                TextField("", text: $node.title, prompt: Text("Name").foregroundStyle(Ink.muted), axis: .vertical).font(.wide(26, .semibold)).foregroundStyle(Ink.primary)
                Picker("Art", selection: $node.kind) { ForEach(MemoryKind.allCases, id: \.self) { Text($0.name).tag($0) } }.pickerStyle(.menu)
                TextField("", text: $node.text, prompt: Text("Was soll Slimely darüber wissen? Mit [[Name]] verweist du auf andere Einträge.").foregroundStyle(Ink.muted), axis: .vertical)
                    .font(.ui(17)).lineSpacing(4).lineLimit(5...).padding(12).background { Plate(cut: 8).fill(Ink.primary.opacity(0.06)) }
                HStack {
                    ActionButton(title: "Speichern", icon: "checkmark", filled: true) { node.touched = Date(); c.memory.upsert(node); c.driver.pulse(0.3); dismiss() }
                        .disabled(node.title.trimmingCharacters(in: .whitespaces).isEmpty)
                    Spacer()
                    if known { Button("Löschen", role: .destructive) { asking = true }.frame(minHeight: 44) }
                }
                if known, c.memory.graph.nodes.count > 1 {
                    Text("Verbunden mit").font(.wide(17, .semibold)).foregroundStyle(Ink.primary).padding(.top, 8)
                    VStack(spacing: 0) {
                        ForEach(c.memory.graph.nodes.filter { $0.id != node.id }.sorted { (near.contains($0.id) ? 0 : 1, $0.title) < (near.contains($1.id) ? 0 : 1, $1.title) }) { m in
                            Button { near.contains(m.id) ? c.memory.unlink(node.id, m.id) : c.memory.link(node.id, m.id) } label: {
                                HStack { Text(m.title).foregroundStyle(Ink.primary); Spacer(); Image(systemName: near.contains(m.id) ? "link" : "plus").foregroundStyle(near.contains(m.id) ? c.accent : Ink.muted) }.font(.read).frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(PressStyle())
                        }
                    }
                }
            }.padding(20).padding(.top, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .confirmationDialog("Diesen Eintrag aus dem Gedächtnis löschen?", isPresented: $asking, titleVisibility: .visible) { Button("Löschen", role: .destructive) { c.memory.delete(node.id); dismiss() } }
    }
}
