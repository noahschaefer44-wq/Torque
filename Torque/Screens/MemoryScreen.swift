import SwiftUI
import TorqueCore

/// Physik und Kamera des Netzes. Absichtlich nicht beobachtbar: gezeichnet wird über TimelineView.
@MainActor final class MemoryScene {
    var layout = GraphLayout()
    var nodes: [MemoryNode] = []
    var edges: [MemoryEdge] = []
    var degree: [UUID: Int] = [:]
    private var birth: [UUID: Double] = [:]     // Sekunden seit Öffnen, ab denen ein Knoten herausfliegt
    private var last: Date?
    private(set) var clock = 0.0

    func sync(_ graph: MemoryGraph) {
        nodes = graph.nodes.sorted { $0.created < $1.created }
        edges = Array(graph.edges)
        degree = [:]
        for e in edges { degree[e.a, default: 0] += 1; degree[e.b, default: 0] += 1 }
        layout.sync(ids: nodes.map(\.id), edges: edges, radii: nodes.map { Float(radius($0.id)) + 10 })
        let fresh = nodes.filter { birth[$0.id] == nil }
        // Alle zusammen brauchen höchstens 1,2 Sekunden, egal wie viele es sind
        for (i, n) in fresh.enumerated() { birth[n.id] = clock + 1.2 * Double(i) / Double(max(fresh.count, 8)) }
    }
    func radius(_ id: UUID) -> CGFloat { min(20, 6 + 2.2 * CGFloat(degree[id] ?? 0).squareRoot() * 1.6) }
    func grown(_ id: UUID) -> Double { let t = min(1, max(0, (clock - (birth[id] ?? 0)) / 0.6)); return 1 - pow(1 - t, 3) }
    func replay() { clock = 0; for (i, n) in nodes.enumerated() { birth[n.id] = 0.2 + 5.5 * Double(i) / Double(max(nodes.count, 1)) } }
    var settled: Bool { layout.isResting && !nodes.contains { grown($0.id) < 1 } }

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
    @State private var scene = MemoryScene()
    @State private var zoom: CGFloat = 1
    @State private var zoomStart: CGFloat = 1
    @State private var pan = CGSize.zero
    @State private var panStart = CGSize.zero
    @State private var grabbed: UUID?
    @State private var touching = false
    @State private var moved = false
    @State private var focus: UUID?
    @State private var editing: MemoryNode?
    @State private var query = ""
    @State private var awake = true
    @State private var sleeper: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 12) {
            ModuleHeader(module: .memory, sub: sub, core: 104)
            if c.memory.graph.nodes.isEmpty { empty } else {
                search
                net
                if let focus, let n = c.memory.graph.nodes.first(where: { $0.id == focus }) { card(n).transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
        }
        .animation(.torque, value: focus)
        .onAppear { scene.sync(c.memory.graph); if let r = c.recalled.first { focus = r }; wake() }
        .onDisappear { sleeper?.cancel(); scene.pause() }
        .onChange(of: c.memory.revision) { scene.sync(c.memory.graph); wake() }
        .sheet(item: $editing) { n in
            MemoryEditor(node: n).environment(c).environment(\.accent, c.accent)
                .presentationBackground(Color.black.opacity(0.9)).presentationDragIndicator(.visible).presentationCornerRadius(20)
        }
    }
    private var sub: String {
        let n = c.memory.graph.nodes.count, e = c.memory.graph.edges.count
        return n == 0 ? "Noch leer" : "\(n) Einträge, \(e) Verbindungen"
    }

    /// Bildtakt nur, solange sich etwas bewegt. Danach steht das Bild und kostet keinen Akku.
    private func wake() {
        awake = true
        sleeper?.cancel()
        sleeper = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                if Task.isCancelled { return }
                if scene.settled, !touching, c.recalled.isEmpty { awake = false; scene.pause(); return }
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Sag „Merk dir“ und einen Satz dazu. Personen, Orte und Vorhaben werden zu Knoten, die sich von selbst verbinden. Auch dein Tagebuch wächst hier hinein.")
                .font(.read).lineSpacing(4).foregroundStyle(Ink.secondary)
            ActionButton(title: "Selbst anlegen", icon: "plus") { editing = MemoryNode(title: "", kind: .topic) }
            Spacer()
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var search: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                TextField("", text: $query, prompt: Text("Suchen").foregroundStyle(Ink.muted)).autocorrectionDisabled().submitLabel(.search)
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark").foregroundStyle(Ink.muted).frame(width: 32, height: 44) }.accessibilityLabel("Suche leeren") }
            }.font(.read).padding(.horizontal, 12).frame(minHeight: 44).background { Plate(cut: 8).fill(Color.white.opacity(0.07)) }
            icon("play", "Wachstum abspielen") { focus = nil; withAnimation(.torque) { pan = .zero; zoom = 1 }; scene.replay(); wake() }
            icon("plus", "Neuer Eintrag") { editing = MemoryNode(title: "", kind: .topic) }
        }.padding(.horizontal, 16)
    }
    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.ui(17, .medium)).foregroundStyle(Ink.primary).frame(width: 44, height: 44).background { Plate(cut: 8).fill(Color.white.opacity(0.07)) } }
            .buttonStyle(PressStyle()).accessibilityLabel(label)
    }

    // MARK: Netz

    private var lit: Set<UUID>? {
        if !query.isEmpty { return Set(c.memory.graph.nodes.filter { $0.title.localizedStandardContains(query) || $0.text.localizedStandardContains(query) }.map(\.id)) }
        if let focus { return Set(c.memory.graph.neighbors(of: focus).map(\.id)).union([focus]) }
        return nil
    }

    private var net: some View {
        GeometryReader { geo in
            let lit = lit, recalled = c.recalled, focus = focus, zoom = zoom, pan = pan, accent = c.accent
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !awake)) { t in
                CameraCanvas(x: pan.width, y: pan.height, zoom: zoom) { g, size, pan, zoom in
                    if awake { scene.tick(t.date) }
                    draw(g, size, lit: lit, recalled: recalled, focus: focus, zoom: zoom, pan: pan, accent: accent)
                }
            }
            .contentShape(Rectangle())
            .gesture(drag(geo.size))
            .simultaneousGesture(MagnifyGesture()
                .onChanged { self.zoom = min(3.5, max(0.3, zoomStart * $0.magnification)) }
                .onEnded { _ in zoomStart = self.zoom })
        }
        .onChange(of: focus) { _, new in
            // Gewählten Knoten sanft in die Mitte holen
            guard let new, let p = scene.layout.position(of: new) else { return }
            withAnimation(.torque) { self.pan = CGSize(width: -CGFloat(p.x) * self.zoom, height: -CGFloat(p.y) * self.zoom) }
        }
        .clipped()
        .accessibilityElement()
        .accessibilityLabel("Wissensnetz mit \(c.memory.graph.nodes.count) Einträgen. Nutze die Suche, um einen Eintrag zu öffnen.")
    }

    private func screen(_ p: SIMD2<Float>, _ size: CGSize, _ zoom: CGFloat, _ pan: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 + pan.width + CGFloat(p.x) * zoom, y: size.height / 2 + pan.height + CGFloat(p.y) * zoom)
    }

    private func draw(_ g: GraphicsContext, _ size: CGSize, lit: Set<UUID>?, recalled: Set<UUID>, focus: UUID?, zoom: CGFloat, pan: CGSize, accent: Color) {
        let gate = CGPoint(x: size.width / 2, y: -80)      // dort sitzt der Kern, von dort kommen die Knoten
        var at: [UUID: CGPoint] = [:]
        for n in scene.nodes {
            guard let p = scene.layout.position(of: n.id) else { continue }
            let k = scene.grown(n.id), goal = screen(p, size, zoom, pan)
            guard k > 0 else { continue }
            at[n.id] = CGPoint(x: gate.x + (goal.x - gate.x) * k, y: gate.y + (goal.y - gate.y) * k)
        }
        // Verbindungen
        var quiet = Path(), strong = Path()
        for e in scene.edges {
            guard let a = at[e.a], let b = at[e.b], scene.grown(e.a) > 0.9, scene.grown(e.b) > 0.9 else { continue }
            let on = focus.map { e.a == $0 || e.b == $0 } ?? false
            if on { strong.move(to: a); strong.addLine(to: b) } else { quiet.move(to: a); quiet.addLine(to: b) }
            // Ein Lichtpunkt läuft nur über Verbindungen, die in der letzten Antwort benutzt wurden
            if recalled.contains(e.a) || recalled.contains(e.b) {
                let f = (scene.clock * 0.7).truncatingRemainder(dividingBy: 1), s = recalled.contains(e.a) ? a : b, z = recalled.contains(e.a) ? b : a
                let p = CGPoint(x: s.x + (z.x - s.x) * f, y: s.y + (z.y - s.y) * f)
                g.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(.white.opacity(1 - f)))
            }
        }
        g.stroke(quiet, with: .color(.white.opacity(lit == nil ? 0.20 : 0.08)), lineWidth: 1)
        g.stroke(strong, with: .color(accent.opacity(0.85)), lineWidth: 1.5)
        // Sternbilder: Thema mit seinen Nachbarn, aus der Ferne mit Namen
        for n in scene.nodes where n.kind == .topic && (scene.degree[n.id] ?? 0) >= 2 {
            guard let p = at[n.id], scene.grown(n.id) > 0.95 else { continue }
            let near = scene.edges.compactMap { $0.a == n.id ? at[$0.b] : $0.b == n.id ? at[$0.a] : nil }, all = near + [p]
            guard near.count > 1 else { continue }
            let mid = CGPoint(x: all.map(\.x).reduce(0, +) / CGFloat(all.count), y: all.map(\.y).reduce(0, +) / CGFloat(all.count)), r = (all.map { hypot($0.x - mid.x, $0.y - mid.y) }.max() ?? 0) + 34
            g.fill(Path(ellipseIn: CGRect(x: mid.x - r, y: mid.y - r, width: r * 2, height: r * 2)), with: .radialGradient(Gradient(colors: [accent.opacity(lit == nil ? 0.13 : 0.04), .clear]), center: mid, startRadius: 0, endRadius: r))
            if zoom < 0.85, lit == nil { g.draw(Text(n.title).font(.wide(17)).foregroundStyle(Ink.primary.opacity(0.75)), at: CGPoint(x: mid.x, y: mid.y - r + 14)) }
        }
        // Knoten
        for n in scene.nodes {
            guard let p = at[n.id], p.x > -40, p.x < size.width + 40, p.y > -90, p.y < size.height + 40 else { continue }
            let on = lit?.contains(n.id) ?? true, hot = recalled.contains(n.id) || n.id == focus
            let r = scene.radius(n.id) * min(1.5, max(0.55, zoom.squareRoot()))
            let shape = Self.mark(n.kind, p, r)
            let ink: Color = hot ? .white : accent
            g.fill(shape, with: .color(.black))
            g.fill(shape, with: .color(ink.opacity(on ? (hot ? 1 : 0.30) : 0.08)))
            g.stroke(shape, with: .color(ink.opacity(on ? 1 : 0.22)), lineWidth: hot ? 2 : 1.25)
            // Beschriftung: je weiter weg, desto weniger Namen
            let important = (scene.degree[n.id] ?? 0) >= 3
            if on, scene.grown(n.id) > 0.95, hot || lit != nil || zoom > 0.85 || important {
                let half = min(size.width / 2 - 8, CGFloat(n.title.count) * 3.7)   // grobe halbe Textbreite, hält Namen im Bild
                g.draw(Text(n.title).font(.system(size: 13, weight: hot ? .semibold : .regular)).foregroundStyle(hot ? Color.white : Ink.secondary), at: CGPoint(x: min(size.width - 8 - half, max(8 + half, p.x)), y: p.y + r + 10))
            }
        }
    }
    /// Jede Art hat eine eigene Form, damit man sie auch ohne Farbe unterscheidet.
    static func mark(_ kind: MemoryKind, _ p: CGPoint, _ r: CGFloat) -> Path {
        func poly(_ n: Int, _ turn: CGFloat, _ s: CGFloat = 1) -> Path {
            var path = Path()
            for i in 0..<n { let a = turn + CGFloat(i) / CGFloat(n) * 2 * .pi; let q = CGPoint(x: p.x + cos(a) * r * s, y: p.y + sin(a) * r * s); i == 0 ? path.move(to: q) : path.addLine(to: q) }
            path.closeSubpath(); return path
        }
        switch kind {
        case .person: return Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        case .place: return poly(4, 0, 1.15)
        case .project: return poly(6, 0, 1.05)
        case .topic: return Plate(cut: r * 0.6).path(in: CGRect(x: p.x - r * 0.9, y: p.y - r * 0.9, width: r * 1.8, height: r * 1.8))
        case .fact: return Path(ellipseIn: CGRect(x: p.x - r * 0.6, y: p.y - r * 0.6, width: r * 1.2, height: r * 1.2))
        case .event: return poly(3, -.pi / 2, 1.15)
        }
    }

    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                if !touching {
                    touching = true; moved = false; panStart = pan; grabbed = hit(v.startLocation, size); wake()
                }
                if abs(v.translation.width) + abs(v.translation.height) > 8 { moved = true }
                guard moved else { return }
                if let grabbed {
                    let p = SIMD2(Float((v.location.x - size.width / 2 - pan.width) / zoom), Float((v.location.y - size.height / 2 - pan.height) / zoom))
                    scene.layout.pin(grabbed, at: p); scene.layout.reheat()
                } else { pan = CGSize(width: panStart.width + v.translation.width, height: panStart.height + v.translation.height) }
            }
            .onEnded { v in
                if !moved { focus = grabbed == focus ? nil : grabbed; UISelectionFeedbackGenerator().selectionChanged() }
                if let grabbed { scene.layout.release(grabbed) }
                grabbed = nil; touching = false; wake()
            }
    }
    private func hit(_ p: CGPoint, _ size: CGSize) -> UUID? {
        scene.nodes.compactMap { n -> (UUID, CGFloat)? in
            guard let q = scene.layout.position(of: n.id) else { return nil }
            let s = screen(q, size, zoom, pan), d = hypot(s.x - p.x, s.y - p.y)
            return d < max(26, scene.radius(n.id) + 12) ? (n.id, d) : nil
        }.min { $0.1 < $1.1 }?.0
    }

    private func card(_ n: MemoryNode) -> some View {
        let near = c.memory.graph.neighbors(of: n.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(n.title).font(.wide(18, .semibold)).foregroundStyle(Ink.primary)
                Spacer()
                Text(n.kind.name).font(.small).foregroundStyle(Ink.muted)
            }
            if !n.text.isEmpty { Text(n.text.replacingOccurrences(of: "[[", with: "").replacingOccurrences(of: "]]", with: "")).font(.ui(15)).lineSpacing(2).foregroundStyle(Ink.secondary).lineLimit(5) }
            HStack(spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(near) { m in
                            Button { focus = m.id } label: { Text(m.title).font(.ui(14, .medium)).foregroundStyle(c.accent).padding(.horizontal, 12).frame(minHeight: 36).background { Plate(cut: 6).strokeBorder(Ink.line) } }.buttonStyle(PressStyle())
                        }
                    }
                }.scrollIndicators(.hidden)
                Button { editing = n } label: { Image(systemName: "pencil").font(.ui(17)).foregroundStyle(Ink.primary).frame(width: 44, height: 44) }.accessibilityLabel("Bearbeiten")
            }
        }
        .padding(16).plate(strong: true).id(n.id).padding(.horizontal, 16).padding(.bottom, 12)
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
                TextField("", text: $node.text, prompt: Text("Was soll Torque darüber wissen? Mit [[Name]] verweist du auf andere Einträge.").foregroundStyle(Ink.muted), axis: .vertical)
                    .font(.ui(17)).lineSpacing(4).lineLimit(5...).padding(12).background { Plate(cut: 8).fill(Color.white.opacity(0.06)) }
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
