import QuickLook
import QuickLookThumbnailing
import SwiftUI
import TorqueCore
import UniformTypeIdentifiers

/// Die fünf Werkbänke unter „Machen“.
enum MakeArea: String, CaseIterable, Identifiable {
    case files, minis, browser, research, skills
    var id: String { rawValue }
    var title: String { switch self { case .files: "Dateien"; case .minis: "Minis"; case .browser: "Browser"; case .research: "Recherche"; case .skills: "Skills" } }
}

/// Einstieg: Watt an der Werkbank, darunter, was er bauen kann und woran er gerade sitzt.
struct MakeScreen: View {
    @Environment(Conductor.self) private var c
    @State private var area: MakeArea?
    @State private var shown: URL?
    private let shop = Workshop.shared, minis = Minis.shared, pilot = WebPilot.shared, research = Research.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Emerge("Machen", font: .wide(33, .bold)).foregroundStyle(Ink.primary)
                    Text(works ? "Watt arbeitet" : "Was soll es werden?").font(.read).foregroundStyle(Ink.secondary).contentTransition(.opacity)
                }
                Spacer()
                Button { c.back() } label: {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.primary).frame(width: 46, height: 46).glassEffect(.regular.interactive(), in: .circle)
                }.accessibilityLabel("Schließen")
            }.padding(.horizontal, 24).padding(.top, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .bottom, spacing: 4) {
                        WattFigure(pose: works ? .think : pilot.phase.waits ? .point : .idle).frame(width: 150, height: 196)
                        Text(line).font(.wide(20)).lineSpacing(3).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 34).contentTransition(.opacity)
                    }.animation(.torque, value: line)
                    Panel {
                        ForEach(Array(MakeArea.allCases.enumerated()), id: \.element) { i, a in
                            Jack(title: a.title, value: value(a), on: isOn(a)) { area = a }.rise(i)
                            if i < MakeArea.allCases.count - 1 { Rectangle().fill(Ink.line).frame(height: 1).padding(.leading, 25) }
                        }
                    }
                    if !shop.items.isEmpty {
                        Text("Zuletzt gebaut").font(.wide(19)).foregroundStyle(Ink.primary)
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(shop.items.prefix(12)) { item in
                                    Button { if shop.exists(item) { shown = shop.url(of: item) } else { c.say("Die Datei liegt nicht mehr in der Werkstatt.") } } label: { Sheet(url: shop.url(of: item), title: item.title, kind: item.kind) }.buttonStyle(PressStyle())
                                }
                            }
                        }.scrollIndicators(.hidden).scrollClipDisabled()
                    }
                }.padding(.horizontal, 20).padding(.bottom, 32)
            }.scrollIndicators(.hidden)
        }
        .fullScreenCover(item: $area) { a in
            MakeStage(area: a).environment(c).environment(\.accent, c.accent)
        }
        .quickLookPreview($shown)
    }
    private var works: Bool { shop.busy || minis.building || pilot.phase.runs || research.active != nil }
    private var line: String {
        if case .yours = pilot.phase { return "Im Browser wartet etwas auf dich." }
        if case .asking = pilot.phase { return "Ich habe im Browser eine Frage." }
        if let s = shop.step { return s + "." }
        if minis.building { return "Ich schraube an deinem Mini." }
        if research.active != nil { return research.line + "." }
        if pilot.phase.runs { return "Ich klicke mich durch." }
        return "Sag, was du brauchst. Ich hol das Werkzeug."
    }
    private func value(_ a: MakeArea) -> String {
        switch a {
        case .files: shop.busy ? "Wird gebaut" : "Word, Excel, PowerPoint, PDF"
        case .minis: minis.building ? "Wird gebaut" : minis.minis.isEmpty ? "Kleine Werkzeuge" : minis.minis.count == 1 ? "1 Werkzeug" : "\(minis.minis.count) Werkzeuge"
        case .browser: pilot.phase.waits ? "Wartet auf dich" : pilot.phase.runs ? "Watt klickt" : pilot.driver == nil ? "Nur lesen" : "Klicken und ausfüllen"
        case .research: research.active != nil ? "Läuft" : research.runs.isEmpty ? "Bericht mit Quellen" : research.runs.count == 1 ? "1 Bericht" : "\(research.runs.count) Berichte"
        case .skills: "Eigene und von GitHub"
        }
    }
    private func isOn(_ a: MakeArea) -> Bool {
        switch a { case .files: shop.busy; case .minis: minis.building; case .browser: pilot.phase.runs || pilot.phase.waits; case .research: research.active != nil; case .skills: false }
    }
}

/// Rahmen einer Werkbank mit Titel und „Fertig“
struct MakeStage: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var area: MakeArea
    var body: some View {
        NavigationStack {
            Group {
                switch area {
                case .files: WorkshopScreen()
                case .minis: MinisScreen()
                case .browser: WebPilotScreen()
                case .research: ResearchScreen()
                case .skills: SkillScreen()
                }
            }
            .background(Ink.bench.ignoresSafeArea())
            .navigationTitle(area.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .toggleStyle(.flip).modifier(Notices()).preferredColorScheme(.dark).tint(c.accent)
    }
}

extension Ink { static let bench = Color(red: 0.035, green: 0.03, blue: 0.024) }

// MARK: Bausteine für alle Werkbänke

/// Mehrzeiliges Feld für einen Wunsch
struct WishField: View {
    var prompt: String
    @Binding var text: String
    var lines: ClosedRange<Int> = 2...8
    var body: some View {
        TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Ink.muted), axis: .vertical)
            .lineLimit(lines).font(.read).foregroundStyle(Ink.primary).padding(14)
            .background { Plate(cut: 8).fill(Ink.field) }
            .accessibilityLabel(prompt)
    }
}
/// Watt bei der Arbeit, mit einem Knopf zum Aufhören
struct WorkBench: View {
    var line: String
    var note: String?
    var pose = WattPose.think
    var fraction: Double?
    var stopTitle = "Aufhören"
    var stop: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom, spacing: 4) {
                WattFigure(pose: pose).frame(width: 112, height: 146)
                VStack(alignment: .leading, spacing: 4) {
                    Text(line).font(.wide(19)).foregroundStyle(Ink.primary).contentTransition(.opacity)
                    if let note { Text(note).font(.small).foregroundStyle(Ink.secondary).contentTransition(.numericText()) }
                }.fixedSize(horizontal: false, vertical: true).padding(.bottom, 24)
            }
            if let fraction { Meter(fraction: fraction).animation(.torque, value: fraction).accessibilityElement().accessibilityLabel("Fortschritt").accessibilityValue("\(Int(fraction * 100)) Prozent") }
            ActionButton(title: stopTitle, icon: "stop.fill", action: stop)
        }
        .animation(.quick, value: line)
        .accessibilityElement(children: .contain)
    }
}
struct ProblemLine: View {
    var text: String?
    var body: some View {
        if let text {
            HStack(alignment: .firstTextBaseline, spacing: 10) { Image(systemName: "exclamationmark.triangle").foregroundStyle(Ink.warn); Text(text).foregroundStyle(Ink.primary) }
                .font(.read).fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
        }
    }
}

/// Erste Seite einer Datei als Blatt Papier
struct Sheet: View {
    @Environment(\.displayScale) private var scale
    var url: URL
    var title: String
    var kind: OfficeKind
    @State private var image: UIImage?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Rectangle().fill(image == nil ? Ink.plate : .white)
                if let image { Image(uiImage: image).resizable().scaledToFit().transition(.opacity) } else { Text(kind.title).font(.wide(15)).foregroundStyle(Ink.muted) }
            }
            .frame(width: 112, height: 146).clipShape(.rect(cornerRadius: 4))
            Text(title).font(.ui(15, .medium)).foregroundStyle(Ink.primary).lineLimit(2).multilineTextAlignment(.leading)
            Text(kind.title).font(.small).foregroundStyle(Ink.secondary)
        }
        .frame(width: 112, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(title), \(kind.title)").accessibilityAddTraits(.isButton)
        .task(id: url) {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 112, height: 146), scale: scale, representationTypes: .thumbnail)
            let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            if !Task.isCancelled { withAnimation(.quick) { image = made?.uiImage } }
        }
    }
}

// MARK: Dateien

struct WorkshopScreen: View {
    @Environment(Conductor.self) private var c
    @State private var kind = OfficeKind.word
    @State private var tone = OfficeTone.ink
    @State private var wish = ""
    @State private var source: TorqueDocument?
    @State private var picking = false
    @State private var shown: URL?
    @State private var open: Workshop.Item?
    @FocusState private var typing: Bool
    private let shop = Workshop.shared

    var body: some View {
        @Bindable var shop = shop
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let step = shop.step {
                    WorkBench(line: step, note: "Schreibt: \(writer)", pose: .think) { shop.stop() }
                } else {
                    maker
                }
                ProblemLine(text: shop.problem)
                templates
                list
            }.padding(20).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively).scrollIndicators(.hidden)
        .animation(.torque, value: shop.busy)
        .fileImporter(isPresented: $picking, allowedContentTypes: Self.types) { r in
            switch r { case .success(let url): shop.add(template: url); case .failure(let e): shop.problem = e.localizedDescription }
        }
        .sheet(item: $shop.filling) { _ in FillSheet { show($0) }.environment(c).environment(\.accent, c.accent) }
        .sheet(item: $open) { ItemSheet(item: $0) { show($0) }.environment(c).environment(\.accent, c.accent) }
        .quickLookPreview($shown)
    }
    private static let types: [UTType] = ["docx", "xlsx", "pptx"].compactMap { UTType(filenameExtension: $0) }
    private var writer: String {
        switch c.brain.expected(for: .plan, personal: true) {
        case .cloud(let k): CloudDesk.name(k)
        case .local(let id): c.brain.catalog.first { $0.id == id }?.name ?? "KI auf dem iPhone"
        case .apple: "Apple Intelligence"
        case nil: "keine KI bereit"
        }
    }
    private func show(_ item: Workshop.Item) { c.sounds.play(.done); c.driver.pulse(0.6); shown = shop.url(of: item) }

    private var maker: some View {
        VStack(alignment: .leading, spacing: 14) {
            Tuner(options: OfficeKind.allCases.map { ($0, $0.title) }, selection: $kind)
            WishField(prompt: Self.hint(kind), text: $wish, lines: 3...10).focused($typing)
            if !c.documents.documents.isEmpty {
                Menu {
                    if source != nil { Button("Ohne Dokument", systemImage: "xmark") { source = nil } }
                    ForEach(c.documents.documents.prefix(20)) { d in Button(d.title) { source = d } }
                } label: {
                    HStack(spacing: 12) {
                        Lamp(on: source != nil)
                        Text(source?.title ?? "Dokument als Grundlage").font(.read).foregroundStyle(source == nil ? Ink.secondary : Ink.primary).lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
                    }.frame(minHeight: 48).contentShape(Rectangle())
                }
            }
            HStack(spacing: 8) {
                ForEach(OfficeTone.allCases) { t in
                    Button { withAnimation(.quick) { tone = t } } label: {
                        VStack(spacing: 4) {
                            Rectangle().fill(Color(hex: UInt32(t.hex, radix: 16) ?? 0)).frame(height: 22).overlay { Rectangle().strokeBorder(tone == t ? Ink.primary : Ink.line, lineWidth: tone == t ? 2 : 1) }.clipShape(.rect(cornerRadius: 4))
                            Text(t.title).font(.small).foregroundStyle(tone == t ? Ink.primary : Ink.muted)
                        }.frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                    }.buttonStyle(PressStyle()).accessibilityLabel("Farbe \(t.title)").accessibilityAddTraits(tone == t ? .isSelected : [])
                }
            }.sensoryFeedback(.selection, trigger: tone)
            HStack(spacing: 14) {
                ActionButton(title: "\(kind.title) bauen", icon: "hammer", filled: true) {
                    typing = false
                    let text = wish, material = source?.text ?? ""
                    shop.make(kind, wish: text, material: material, tone: tone) { wish = ""; show($0) }
                }.disabled(wish.trimmingCharacters(in: .whitespacesAndNewlines).count < 4).opacity(wish.trimmingCharacters(in: .whitespacesAndNewlines).count < 4 ? 0.4 : 1)
                Text("Schreibt: \(writer)").font(.small).foregroundStyle(Ink.secondary)
            }
        }
    }
    private static func hint(_ k: OfficeKind) -> String {
        switch k {
        case .word: "Was soll drinstehen? Zum Beispiel: Übergabeprotokoll für eine Wohnung mit Tabelle für die Zähler"
        case .pdf: "Was soll drinstehen? Zum Beispiel: Packliste für drei Tage Hütte, eine Seite"
        case .excel: "Was willst du ausrechnen? Zum Beispiel: Stromkosten je Gerät mit Watt, Stunden und Preis"
        case .powerpoint: "Worum geht es, wie viele Folien? Zum Beispiel: Fünf Folien über Kündigungsfristen"
        }
    }

    private var templates: some View {
        Panel(title: "Eigene Vorlagen", note: "Eine Word-, Excel- oder PowerPoint-Datei mit deinem Aufbau. Watt findet {{Platzhalter}}, Linien zum Ausfüllen und leere Tabellenzellen.") {
            ForEach(shop.templates) { t in
                HStack(spacing: 0) {
                    Jack(title: t.name, value: t.kind.title) { shop.open(t) }
                    Menu { Button("Vorlage entfernen", systemImage: "trash", role: .destructive) { withAnimation(.torque) { shop.remove(t) } } } label: { Image(systemName: "ellipsis").foregroundStyle(Ink.secondary).frame(width: 44, height: 44) }.accessibilityLabel("Mehr zu \(t.name)")
                }
            }
            ActionButton(title: "Vorlage holen", icon: "plus") { picking = true }.padding(.top, 6)
        }
    }
    @ViewBuilder private var list: some View {
        if !shop.items.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("Werkstatt").font(.wide(19)).foregroundStyle(Ink.primary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 14, alignment: .top)], alignment: .leading, spacing: 20) {
                    ForEach(shop.items) { item in Button { open = item } label: { Sheet(url: shop.url(of: item), title: item.title, kind: item.kind) }.buttonStyle(PressStyle()) }
                }
                Text("Liegt auch in der Dateien-App unter Torque, Werkstatt.").font(.small).foregroundStyle(Ink.muted)
            }
        }
    }
}

/// Eine fertige Datei: ansehen, teilen, ändern
private struct ItemSheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var item: Workshop.Item
    var done: (Workshop.Item) -> Void
    @State private var wish = ""
    @State private var sure = false
    @State private var shown: URL?
    private let shop = Workshop.shared
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(item.title).font(.wide(26)).foregroundStyle(Ink.primary)
                Text("\(item.kind.title), \(item.made.formatted(.dateTime.locale(.de).day().month(.wide).hour().minute()))").font(.read).foregroundStyle(Ink.secondary)
                if shop.exists(item) {
                    HStack(spacing: 10) {
                        ActionButton(title: "Ansehen", filled: true) { shown = shop.url(of: item) }
                        ShareLink(item: shop.url(of: item)) { Label("Teilen", systemImage: "square.and.arrow.up").font(.ui(15, .semibold)).foregroundStyle(Ink.primary).padding(.horizontal, 20).frame(minHeight: 48).modifier(ButtonFace(filled: false)) }
                    }
                } else { ProblemLine(text: "Die Datei wurde in der Dateien-App gelöscht oder verschoben.") }
                if item.plan != nil {
                    Panel(title: "Ändern", note: "Die alte Fassung bleibt liegen.") {
                        WishField(prompt: "Zum Beispiel: kürzer, und die Tabelle nach Datum", text: $wish)
                        HStack(spacing: 10) {
                            ActionButton(title: "Überarbeiten") { let w = wish; dismiss(); shop.improve(item, wish: w, done: done) }.disabled(wish.trimmingCharacters(in: .whitespaces).count < 3)
                            if let other { ActionButton(title: "Als \(other.title)") { dismiss(); shop.rebuild(item, tone: item.tone, kind: other, done: done) } }
                        }.padding(.top, 10)
                    }
                }
                Button("In den Papierkorb", role: .destructive) { sure = true }.font(.ui(16)).frame(minHeight: 44)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(24).padding(.top, 12)
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationBackground(Ink.bench)
        .confirmationDialog("„\(item.title)“ in den Papierkorb der Dateien-App legen?", isPresented: $sure, titleVisibility: .visible) { Button("Weglegen", role: .destructive) { shop.delete(item); dismiss() } }
        .quickLookPreview($shown)
    }
    private var other: OfficeKind? { switch item.kind { case .word: .pdf; case .pdf: .word; default: nil } }
}

/// Vorlage ausfüllen: Watt schlägt vor, jedes Feld lässt sich ändern.
private struct FillSheet: View {
    @Environment(\.dismiss) private var dismiss
    var done: (Workshop.Item) -> Void
    @State private var notes = ""
    private let shop = Workshop.shared
    private var filled: Int { shop.filling?.values.values.filter { !$0.isEmpty }.count ?? 0 }
    var body: some View {
        NavigationStack {
            ScrollView {
                if let f = shop.filling {
                    VStack(alignment: .leading, spacing: 18) {
                        if let step = shop.step { WorkBench(line: step) { shop.stop() } } else {
                            WishField(prompt: "Erzähl, was hineinsoll. Watt verteilt es auf die Felder.", text: $notes, lines: 3...10)
                            ActionButton(title: "Watt ausfüllen lassen", icon: "wand.and.stars") { shop.suggest(from: notes) }.disabled(notes.trimmingCharacters(in: .whitespacesAndNewlines).count < 4)
                        }
                        ProblemLine(text: shop.problem)
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(f.fields) { field in
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack { Text(field.label).foregroundStyle(Ink.primary); Spacer(); Text(field.place).foregroundStyle(Ink.muted) }.font(.small)
                                    WishField(prompt: "Bleibt leer", text: binding(field.id), lines: 1...6).accessibilityLabel(field.label)
                                }
                            }
                        }
                    }.padding(20)
                }
            }
            .scrollDismissesKeyboard(.interactively).background(Ink.bench)
            .safeAreaInset(edge: .bottom) {
                HStack { Text("\(filled) von \(shop.filling?.fields.count ?? 0) ausgefüllt").font(.small).foregroundStyle(Ink.secondary).contentTransition(.numericText()); Spacer(); ActionButton(title: "Datei bauen", filled: true) { shop.fill(done: done) }.disabled(filled == 0 || shop.busy).opacity(filled == 0 ? 0.4 : 1) }
                    .padding(.horizontal, 20).padding(.vertical, 10).background(Ink.bench.opacity(0.96))
            }
            .navigationTitle(shop.filling?.name ?? "Vorlage").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { shop.stop(); shop.filling = nil; dismiss() } } }
        }.preferredColorScheme(.dark)
    }
    private func binding(_ id: String) -> Binding<String> { Binding(get: { shop.filling?.values[id] ?? "" }, set: { shop.filling?.values[id] = $0 }) }
}
