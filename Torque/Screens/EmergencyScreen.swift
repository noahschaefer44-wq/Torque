import SwiftUI
import CoreLocation
import TorqueCore

/// Alles, was ohne Netz und ohne Konto weiterhelfen muss.
struct EmergencyScreen: View {
    @Environment(Conductor.self) private var c
    @Environment(\.openURL) private var openURL
    @State private var sheet: Page?
    enum Page: String, Identifiable { case card, map, articles; var id: String { rawValue } }
    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(module: .offline, sub: NetGate.shared.offlineMode ? "Alles läuft auf dem iPhone" : "Bereit, auch ohne Netz")
            ScrollView {
                VStack(spacing: 14) {
                    Button { if let u = URL(string: "tel:112") { openURL(u) } } label: {
                        HStack { Text("112").font(.wide(40, .bold)); Spacer(); Text("Notruf wählen").font(.ui(18, .semibold)) }.foregroundStyle(.white).padding(.horizontal, 24).frame(minHeight: 84).background(Color(red: 0.78, green: 0.09, blue: 0.06), in: .rect(cornerRadius: 24))
                    }.buttonStyle(PressStyle()).accessibilityLabel("Notruf 112 wählen")
                    ForEach(c.kit.card.contacts) { p in
                        Button { if let u = URL(string: "tel:" + p.phone.filter { $0.isNumber || $0 == "+" }) { openURL(u) } } label: { HStack { Text(p.name).font(.ui(18, .medium)).foregroundStyle(Ink.primary); Spacer(); Text(p.phone).font(.read).monospacedDigit().foregroundStyle(c.accent) }.padding(.horizontal, 18).frame(minHeight: 60).plate() }.buttonStyle(PressStyle())
                    }
                    Panel(title: "Dabei haben") {
                        Jack(title: "Notrufkarte", value: c.kit.card == EmergencyCard() ? "Leer" : "Ausgefüllt", on: c.kit.card != EmergencyCard()) { sheet = .card }
                        Jack(title: "Karten", value: c.kit.regions.isEmpty ? "Keine geladen" : c.kit.regions.map(\.name).joined(separator: ", "), on: !c.kit.regions.isEmpty) { sheet = .map }
                        Jack(title: "Wissen", value: c.kit.articles.isEmpty ? "Leer" : "\(c.kit.articles.count) Artikel", on: !c.kit.articles.isEmpty) { sheet = .articles }
                    }
                    Panel { OfflineRows() }
                }.padding(.horizontal, 16).padding(.bottom, 32)
            }.scrollIndicators(.hidden)
        }
        .sheet(item: $sheet) { p in
            Group { switch p { case .card: CardEditor(); case .map: MapSheet(); case .articles: ArticleSheet() } }
                .environment(c).environment(\.accent, c.accent).modifier(Notices()).presentationDragIndicator(.visible).presentationBackground(Ink.sheet)
        }
    }
}

private struct CardEditor: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State private var card = EmergencyCard()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Notrufkarte").font(.wide(26)).foregroundStyle(Ink.primary)
                Text("Bleibt nur auf diesem iPhone und ist auch ohne Anmeldung lesbar.").font(.read).foregroundStyle(Ink.secondary)
                ForEach($card.contacts) { $p in
                    HStack(spacing: 8) {
                        TextField("Name", text: $p.name).textContentType(.name); TextField("Telefon", text: $p.phone).keyboardType(.phonePad)
                        Button { card.contacts.removeAll { $0.id == p.id } } label: { Image(systemName: "minus.circle").font(.system(size: 19)).foregroundStyle(Ink.muted).frame(width: 40, height: 44) }.accessibilityLabel("Entfernen")
                    }.font(.read).foregroundStyle(Ink.primary).padding(.leading, 14).frame(minHeight: 50).background(Ink.field, in: .rect(cornerRadius: 12))
                }
                ActionButton(title: "Person hinzufügen") { card.contacts.append(.init(name: "", phone: "")) }
                Text("Was Helfer wissen sollen").font(.wide(17)).foregroundStyle(Ink.primary)
                TextField("", text: $card.notes, prompt: Text("Zum Beispiel Allergien, Medikamente, wer Bescheid bekommen soll").foregroundStyle(Ink.muted), axis: .vertical).font(.read).foregroundStyle(Ink.primary).lineLimit(4...12).padding(14).background(Ink.field, in: .rect(cornerRadius: 12))
                ActionButton(title: "Speichern", filled: true) { card.contacts.removeAll { $0.phone.isEmpty }; c.kit.card = card; dismiss() }
            }.padding(24).padding(.top, 16)
        }.scrollDismissesKeyboard(.interactively).onAppear { card = c.kit.card }
    }
}

private struct ArticleSheet: View {
    @Environment(Conductor.self) private var c
    @State private var query = ""
    @State private var progress: Double?
    @State private var open: Article?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Wissen").font(.wide(26)).foregroundStyle(Ink.primary)
                Text("Artikel aus der deutschen Wikipedia, zum Lesen ohne Netz.").font(.read).foregroundStyle(Ink.secondary)
                HStack(spacing: 8) {
                    TextField("", text: $query, prompt: Text("Suchen oder Thema laden").foregroundStyle(Ink.muted)).font(.read).foregroundStyle(Ink.primary).padding(.horizontal, 16).frame(minHeight: 48).background(Ink.field, in: .rect(cornerRadius: 14))
                    ActionButton(title: "Laden") { let q = query; Task { do { try await c.kit.fetchArticle(q); query = "" } catch { c.say(error.localizedDescription) } } }.disabled(query.count < 2)
                }
                if let progress { Meter(fraction: progress) }
                else if c.kit.articles.count < 20 { ActionButton(title: "Grundausstattung laden", filled: true) { progress = 0; Task { do { try await c.kit.fetchEssentials { progress = $0 } } catch { c.say(error.localizedDescription) }; progress = nil } } }
                ForEach(query.count > 1 ? c.kit.searchArticles(query) : c.kit.articles) { a in
                    Button { open = a } label: { HStack { Text(a.title).font(.ui(17, .medium)).foregroundStyle(Ink.primary); Spacer() }.frame(minHeight: 50).contentShape(Rectangle()) }.buttonStyle(PressStyle())
                        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
                        .contextMenu { Button("Löschen", role: .destructive) { c.kit.deleteArticle(a.id) } }
                }
            }.padding(24).padding(.top, 16)
        }.scrollDismissesKeyboard(.interactively)
        .sheet(item: $open) { a in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(a.title).font(.wide(28)).foregroundStyle(Ink.primary)
                    Text(a.text).font(.read).lineSpacing(6).foregroundStyle(Ink.primary.opacity(0.88)).textSelection(.enabled)
                    if let u = URL(string: a.url) { Link(a.credit, destination: u).font(.small) }
                }.padding(24).padding(.top, 16)
            }.presentationDragIndicator(.visible).presentationBackground(Ink.sheet)
        }
    }
}

// MARK: Karte

private struct MapSheet: View {
    @Environment(Conductor.self) private var c
    @State private var place = ""
    @State private var radius = 10.0
    @State private var found: MapRegion?
    @State private var progress: Double?
    @State private var shown: MapRegion?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let r = shown {
                OfflineMap(region: r).id(r.id).overlay(alignment: .topLeading) { ActionButton(title: "Alle Karten") { withAnimation(.torque) { shown = nil } }.padding(16).padding(.top, 14) }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Karten").font(.wide(26)).foregroundStyle(Ink.primary)
                        ForEach(c.kit.regions) { r in
                            HStack {
                                Button { withAnimation(.torque) { shown = r } } label: { VStack(alignment: .leading, spacing: 2) { Text(r.name).font(.ui(18, .medium)).foregroundStyle(Ink.primary); Text("\(Int(r.radiusKm)) km Umkreis, \(Int(r.megabytes.rounded(.up))) MB").font(.small).foregroundStyle(Ink.secondary) }.frame(maxWidth: .infinity, minHeight: 60, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(PressStyle())
                                Button { c.kit.delete(r) } label: { Image(systemName: "trash").foregroundStyle(Ink.muted).frame(width: 46, height: 46) }.accessibilityLabel("\(r.name) löschen")
                            }.padding(.leading, 18).padding(.trailing, 6).plate()
                        }
                        Panel(title: "Gebiet laden") {
                            TextField("", text: $place, prompt: Text("Ort oder Adresse").foregroundStyle(Ink.muted)).font(.read).foregroundStyle(Ink.primary).padding(.horizontal, 14).frame(minHeight: 48).background(Ink.field, in: .rect(cornerRadius: 12)).submitLabel(.search).onSubmit(search)
                            HStack(alignment: .center) {
                                Knob(title: "Umkreis", value: $radius, range: 2...50, steps: 24) { "\(Int($0)) km" }
                                VStack(alignment: .leading, spacing: 10) {
                                    if let f = target { Text(f.name).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(2); Text(c.kit.estimate(f) == 0 ? "Zu groß, dreh den Umkreis zurück" : "etwa \(Int(c.kit.estimate(f).rounded(.up))) MB").font(.read).foregroundStyle(Ink.secondary) }
                                    if let progress { Meter(fraction: progress) }
                                    else if let f = target { ActionButton(title: "Laden", filled: true) { load(f) } } else { ActionButton(title: "Suchen", filled: true, action: search).disabled(place.count < 2) }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(.top, 16)
                        }
                        Text(OfflineKit.mapCredit).font(.small).foregroundStyle(Ink.muted)
                    }.padding(20).padding(.top, 20)
                }
            }
        }.onChange(of: place) { found = nil }
    }
    private var target: MapRegion? { found.map { var r = $0; r.radiusKm = radius; return r } }
    private func search() {
        let q = place
        Task {
            guard let p = try? await CLGeocoder().geocodeAddressString(q, in: nil, preferredLocale: .de).first, let l = p.location else { c.say("Diesen Ort finde ich nicht."); return }
            found = MapRegion(name: p.locality ?? p.name ?? q, lat: l.coordinate.latitude, lon: l.coordinate.longitude, radiusKm: radius, megabytes: 0)
        }
    }
    private func load(_ r: MapRegion) {
        progress = 0
        Task { do { try await c.kit.fetch(r) { progress = $0 }; found = nil; place = ""; c.sounds.play(.done) } catch { c.say(error.localizedDescription) }; progress = nil }
    }
}

/// Zeichnet die gespeicherten Kacheln selbst, in den Farben von Timely.
private struct OfflineMap: View {
    @Environment(Conductor.self) private var c
    var region: MapRegion
    @State private var zoom = 12.0
    @State private var zoom0: Double?
    @State private var mid = SIMD2<Double>(0, 0)       // Mitte in Weltkoordinaten 0…1
    @State private var mid0: SIMD2<Double>?
    @State private var tiles: [TileID: MapTile] = [:]
    @State private var missing: Set<TileID> = []
    @State private var size = CGSize.zero
    @State private var me: SIMD2<Double>?

    private var range: ClosedRange<Int> { c.kit.zooms(of: region) }
    private var level: Int { min(range.upperBound, max(range.lowerBound, Int(zoom.rounded(.down)))) }
    private var span: Double { 256 * pow(2, zoom) }    // Punkte für die ganze Welt
    private func world(_ lat: Double, _ lon: Double) -> SIMD2<Double> { let p = TileMath.position(lat: lat, lon: lon, z: 0); return SIMD2(p.x, p.y) }
    private var needed: [TileID] {
        guard size.width > 0 else { return [] }
        let n = Double(1 << level), hw = size.width / span / 2, hh = size.height / span / 2
        let x0 = Int(((mid.x - hw) * n).rounded(.down)), x1 = Int(((mid.x + hw) * n).rounded(.down)), y0 = Int(((mid.y - hh) * n).rounded(.down)), y1 = Int(((mid.y + hh) * n).rounded(.down))
        guard x1 - x0 < 9, y1 - y0 < 14 else { return [] }
        return (x0...max(x0, x1)).flatMap { x in (y0...max(y0, y1)).map { TileID(z: level, x: x, y: $0) } }
    }
    var body: some View {
        Canvas { g, s in
            let need = needed
            var labels: [(MapTile.Place, CGPoint)] = []
            for id in need { if let t = tiles[id] { draw(t, id, g, s, &labels) } }
            var used: [CGRect] = []
            for (p, at) in labels.sorted(by: { $0.0.rank < $1.0.rank }).prefix(60) {
                let text = g.resolve(Text(p.name).font(.ui(p.rank < 6 ? 16 : 13, .medium)).foregroundStyle(Ink.primary)), z = text.measure(in: CGSize(width: 200, height: 40))
                let r = CGRect(x: at.x - z.width / 2, y: at.y - z.height / 2, width: z.width, height: z.height)
                guard !used.contains(where: { $0.insetBy(dx: -8, dy: -4).intersects(r) }) else { continue }
                used.append(r); g.draw(text, in: r)
            }
            if let me { let p = CGPoint(x: s.width / 2 + (me.x - mid.x) * span, y: s.height / 2 + (me.y - mid.y) * span); g.fill(Path(ellipseIn: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18)), with: .color(.white)); g.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(c.accent)) }
        }
        .background(Ink.sheet)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2).onChanged { d in let m = mid0 ?? mid; mid0 = m; mid = SIMD2(m.x - d.translation.width / span, m.y - d.translation.height / span) }.onEnded { _ in mid0 = nil })
        .simultaneousGesture(MagnifyGesture().onChanged { m in let z = zoom0 ?? zoom; zoom0 = z; zoom = min(Double(range.upperBound) + 2.5, max(Double(range.lowerBound), z + log2(m.magnification))) }.onEnded { _ in zoom0 = nil })
        .overlay(alignment: .bottomTrailing) { Text(OfflineKit.mapCredit).font(.ui(12)).foregroundStyle(Ink.secondary).padding(10) }
        .overlay(alignment: .bottomLeading) { if me != nil { ActionButton(title: "Zu mir") { if let me { withAnimation(.torque) { mid = me } } }.padding(16) } }
        .task(id: needed) {
            for id in needed where tiles[id] == nil && !missing.contains(id) {
                if let t = await c.kit.tile(id, in: region) { tiles[id] = t } else { missing.insert(id) }
                if Task.isCancelled { return }
            }
            if tiles.count > 90 { let keep = Set(needed); tiles = tiles.filter { keep.contains($0.key) } }
        }
        .onAppear { mid = world(region.lat, region.lon); zoom = Double(range.upperBound) - 1 }
        .task { do { for try await u in CLLocationUpdate.liveUpdates() { if let l = u.location { me = world(l.coordinate.latitude, l.coordinate.longitude) } } } catch {} }
        .accessibilityLabel("Karte von \(region.name)")
    }
    private func draw(_ t: MapTile, _ id: TileID, _ g: GraphicsContext, _ s: CGSize, _ labels: inout [(MapTile.Place, CGPoint)]) {
        let n = Double(1 << id.z), side = span / n, ox = s.width / 2 + (Double(id.x) / n - mid.x) * span, oy = s.height / 2 + (Double(id.y) / n - mid.y) * span
        var h = g; h.clip(to: Path(CGRect(x: ox - 0.5, y: oy - 0.5, width: side + 1, height: side + 1)))
        func pt(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: ox + Double(p.x) * side, y: oy + Double(p.y) * side) }
        for kind in [MapAreaKind.forest, .water, .building] {
            var path = Path()
            for a in t.areas where a.kind == kind { for r in a.rings where r.count > 2 { path.addLines(r.map(pt)); path.closeSubpath() } }
            let col: Color = switch kind { case .water: Color(red: 0.10, green: 0.20, blue: 0.28); case .forest: Color(red: 0.07, green: 0.11, blue: 0.06); case .building: Ink.primary.opacity(0.07) }
            h.fill(path, with: .color(col), style: FillStyle(eoFill: true))
        }
        let k = max(0.6, (zoom - 10) / 3)
        for road in [MapRoad.path, .rail, .minor, .secondary, .primary, .motorway] {
            var path = Path()
            for l in t.lines where l.road == road { path.addLines(l.points.map(pt)) }
            let style: (Color, Double) = switch road { case .motorway: (c.accent, 3.2); case .primary: (c.accent.opacity(0.75), 2.4); case .secondary: (Ink.primary.opacity(0.55), 1.8); case .minor: (Ink.primary.opacity(0.30), 1.1); case .path: (Ink.primary.opacity(0.18), 0.7); case .rail: (Color(red: 0.6, green: 0.7, blue: 0.8).opacity(0.4), 0.9) }
            h.stroke(path, with: .color(style.0), style: StrokeStyle(lineWidth: style.1 * k, lineCap: .round, lineJoin: .round, dash: road == .rail ? [5, 4] : []))
        }
        var river = Path(); for l in t.lines where l.road == nil { river.addLines(l.points.map(pt)) }
        h.stroke(river, with: .color(Color(red: 0.14, green: 0.28, blue: 0.38)), lineWidth: 1.4 * k)
        for p in t.places { let at = pt(p.point); if at.x > 0, at.y > 0, at.x < s.width, at.y < s.height { labels.append((p, at)) } }
    }
}

/// Notfallmodus: Timely fasst das Netz nicht mehr an.
struct OfflineRows: View {
    @Environment(Conductor.self) private var c
    @State private var ready: OfflineReadiness?
    var body: some View {
        @Bindable var net = NetGate.shared
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $net.offlineMode) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Alles offline").font(.read).foregroundStyle(Ink.primary)
                    Text("Kein Konto, keine Cloud, kein Netzzugriff. KI, Sprache, Termine, Logbuch und Gedächtnis laufen auf dem iPhone.").font(.small).foregroundStyle(Ink.secondary)
                }
            }
            if let ready {
                check("KI auf dem iPhone", ready.model, "Lade eins in den Einstellungen unter Downloads")
                check("Deutsch verstehen", ready.speech, "Lade in iOS die Diktiersprache Deutsch")
                check("Deutsch sprechen", ready.voice, "Lade in iOS eine deutsche Stimme")
            }
            Text("Ohne Netz wechselt Timely von selbst zur KI auf dem iPhone. Lebensgefahr: 112 wählen, das geht auch über fremde Mobilfunknetze.").font(.small).foregroundStyle(Ink.muted)
        }
        .task(id: c.brain.activeModelName) { ready = await NetGate.shared.readiness() }
    }
    private func check(_ t: String, _ ok: Bool, _ fix: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: ok ? "checkmark" : "exclamationmark").font(.ui(14, .semibold)).foregroundStyle(ok ? c.accent : Ink.warn).frame(width: 20)
            VStack(alignment: .leading, spacing: 0) { Text(t).font(.ui(16)).foregroundStyle(Ink.primary); if !ok { Text(fix).font(.small).foregroundStyle(Ink.secondary) } }
        }.accessibilityElement(children: .combine)
    }
}
