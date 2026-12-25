import SwiftUI
import TorqueCore
import Charts
import PhotosUI
import UniformTypeIdentifiers

struct ChatScreen: View {
    @Environment(Conductor.self) private var c
    @State private var history = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                HStack {
                    if AppDesign.calm { round("chevron.left", "Zurück") { c.back() } }
                    round("clock.arrow.circlepath", "Frühere Gespräche") { history = true }
                    Spacer()
                    round("square.and.pencil", "Neues Gespräch") { c.newChat() }.opacity(c.chat.messages.isEmpty ? 0.4 : 1).disabled(c.chat.messages.isEmpty)
                }.padding(.horizontal, 20)
                VStack(spacing: 4) {
                    CoreSlot(module: .chat, fill: 0.40).frame(width: 84, height: 84)
                    Menu {
                        BrainMenu()
                    } label: { Text(modelLine).font(.small).foregroundStyle(Ink.secondary).lineLimit(1).frame(maxWidth: 230, minHeight: 28) }
                }
            }.padding(.top, 10)
            if c.chat.messages.isEmpty, c.live.isEmpty { empty } else { list }
        }
        .sheet(isPresented: $history) { HistorySheet().environment(c).environment(\.accent, c.accent) }
    }
    private var modelLine: String {
        guard c.brain.canAnswer else { return "Noch keine KI, tippe hier" }
        guard c.brain.automatic else { return c.brain.activeModelName }
        return c.brain.lastModelName.isEmpty ? "Wählt die KI selbst" : "Zuletzt \(c.brain.lastModelName)"
    }
    private func round(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(Ink.primary).frame(width: 46, height: 46).glassEffect(.regular.interactive(), in: .circle) }.accessibilityLabel(label)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            if c.rig.watt, !AppDesign.calm { WattFigure(pose: c.state == .listening ? .listen : .idle).frame(height: 230).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6) }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(starters, id: \.self) { s in
                    Button { c.submit(s) } label: { HStack { Text(s).font(.ui(17)).foregroundStyle(Ink.primary).multilineTextAlignment(.leading); Spacer(); Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(c.accent) }.frame(minHeight: 50).contentShape(Rectangle()) }.buttonStyle(PressStyle())
                        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
                }
            }.padding(.horizontal, 24).padding(.bottom, 16)
        }
    }
    /// Vorschläge aus dem, was wirklich da ist
    private var starters: [String] {
        var s: [String] = []
        if let e = c.agenda.events.first(where: { !$0.isAllDay && $0.start > Date() }) { s.append("Was muss ich für \(e.title) vorbereiten?") }
        if let d = c.documents.documents.first { s.append("Was steht in \(d.title)?") }
        s.append("Zeig mir meine Woche als Diagramm")
        s.append("Schreib ein Python-Skript, das Primzahlen findet")
        return Array(s.prefix(3))
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(c.chat.messages) { m in MessageRow(message: m, latest: m.id == lastAnswer && c.live.isEmpty).id(m.id) }
                    if !c.live.isEmpty { AnswerRow(text: Blocks.visible(c.live), pose: .talk, big: true) }
                    else if c.state == .thinking { WorkRow() }
                    if !c.recalled.isEmpty, c.state != .thinking { Button { c.open(.memory) } label: { Text(c.recalled.count == 1 ? "1 Erinnerung benutzt" : "\(c.recalled.count) Erinnerungen benutzt").font(.small).foregroundStyle(c.accent).frame(minHeight: 32) } }
                    if let n = c.readNote, c.live.isEmpty, c.state != .thinking { Text(n).font(.small).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true) }
                    Color.clear.frame(height: 1).id("end")
                }.padding(.horizontal, 20).padding(.vertical, 16)
            }
            .scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively).defaultScrollAnchor(.bottom)
            .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04)], startPoint: .top, endPoint: .bottom) }
            .onChange(of: c.live) { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: c.state) { withAnimation(.torque) { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: c.chat.messages.count) { withAnimation(.torque) { proxy.scrollTo("end", anchor: .bottom) } }
        }
    }
    private var lastAnswer: UUID? { c.chat.messages.last { $0.role == .assistant }?.id }
}

struct BrainMenu: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        @Bindable var brain = c.brain
        Toggle("Automatisch wählen", isOn: $brain.automatic)
        Divider()
        if c.brain.appleState == .ready { Button("Apple Intelligence") { pick(.apple) } }
        ForEach(c.brain.catalog.filter { c.brain.isDownloaded($0.id) }) { m in Button(m.name) { pick(.local(m.id)) } }
        ForEach(CloudKind.allCases.filter { c.brain.isConnected($0) }) { k in Button(k.name) { pick(.cloud(k)) } }
        Divider()
        Button("Modelle laden") { c.open(.system) }
    }
    private func pick(_ s: BrainSource) { c.brain.automatic = false; c.switchBrain(to: s) }
}

struct MessageRow: View {
    @Environment(Conductor.self) private var c
    var message: ChatMessage
    var latest: Bool
    /// Hat eine kleine KI geantwortet, und war das zu viel für sie?
    private var hard: Bool {
        let small = message.model == "Apple Intelligence" || c.brain.catalog.contains { $0.name == message.model }
        let asked = c.chat.messages.prefix { $0.id != message.id }.last { $0.role == .user }?.text ?? ""
        return small && RelayRules.tooHard(question: asked, answer: message.text)
    }
    var body: some View {
        if message.role == .user {
            VStack(alignment: .trailing, spacing: 8) {
                ForEach(message.attachments) { AttachmentTile(item: $0) }
                if !message.text.isEmpty {
                    Text(message.text).font(.read).lineSpacing(3).foregroundStyle(Ink.primary).textSelection(.enabled)
                        .padding(.horizontal, 16).padding(.vertical, 11)
                        .background(Ink.primary.opacity(0.11), in: UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 22, bottomTrailingRadius: 6, topTrailingRadius: 22, style: .continuous))
                }
            }.frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 56)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                AnswerRow(text: message.text, pose: message.pose, big: latest)
                    .contextMenu {
                        Button("Kopieren", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
                        Button("Vorlesen", systemImage: "speaker.wave.2") { c.speaker.speak(message.text) }
                        Button("Merken", systemImage: "point.3.connected.trianglepath.dotted") { c.learn(from: message.text, source: "Gespräch", aloud: false) }
                    }
                ForEach(message.cards, id: \.self) { CardView(card: $0, message: message.id) }
                if latest, message.model != "Claude", !c.busy, !message.cards.contains(where: { if case .relay = $0 { true } else { false } }) {
                    RelayOffer(message: message, hard: hard)
                }
                if latest, !c.busy { SkillOffer() }
            }
        }
    }
}

/// Die neueste Antwort spricht Slimely selbst, ältere stehen ruhig da.
struct AnswerRow: View {
    @Environment(Conductor.self) private var c
    var text: String
    var pose: WattPose
    var big: Bool
    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            if big, c.rig.watt {
                WattFigure(pose: pose, level: { c.speaker.isSpeaking ? c.speaker.level : 0 }).frame(width: 108, height: 142).padding(.leading, -10)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
            }
            Text(text).font(.ui(18)).lineSpacing(4).foregroundStyle(big ? Ink.primary : Ink.secondary).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, big && c.rig.watt ? 14 : 0)
        }.animation(.torque, value: big)
    }
}

struct CardView: View {
    @Environment(Conductor.self) private var c
    @Environment(\.openURL) private var openURL
    var card: ChatCard
    var message: UUID
    var body: some View {
        switch card {
        case .event(let id):
            if let e = c.agenda.events.first(where: { $0.id == id }) {
                button { c.open(.day) } label: {
                    Text(e.start.clock).font(.wide(24)).monospacedDigit().foregroundStyle(c.accent)
                    VStack(alignment: .leading, spacing: 1) { Text(e.title).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(1); Text(e.start.formatted(.dateTime.locale(.de).weekday(.wide).day().month(.wide))).font(.small).foregroundStyle(Ink.secondary) }
                }
            }
        case .reminder(let id):
            if let r = c.agenda.reminders.first(where: { $0.id == id }) { button { c.open(.day) } label: { Image(systemName: r.done ? "checkmark.circle.fill" : "circle").font(.system(size: 22)).foregroundStyle(c.accent); Text(r.title).font(.ui(17, .medium)).foregroundStyle(Ink.primary) } }
        case .mail(let id):
            if let m = c.mail.threads.first(where: { $0.id == id }) { button { c.open(.mail) } label: { Image(systemName: "envelope").font(.system(size: 20)).foregroundStyle(c.accent); VStack(alignment: .leading, spacing: 1) { Text(m.fromName).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(1); Text(m.subject).font(.small).foregroundStyle(Ink.secondary).lineLimit(1) } } }
        case .document(let id):
            if let d = c.documents.documents.first(where: { $0.id == id }) { button { c.open(.documents) } label: { Image(systemName: "doc.text").font(.system(size: 20)).foregroundStyle(c.accent); Text(d.title).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(1) } }
        case .source(let title, let url):
            if let u = URL(string: url) { Link(destination: u) { HStack(spacing: 8) { Image(systemName: "link").font(.system(size: 13, weight: .semibold)); Text(title.isEmpty ? url : title).font(.small).lineLimit(1) }.foregroundStyle(c.accent).frame(minHeight: 32) } }
        case .action(let title, let command): ActionButton(title: title) { c.submit(command) }
        case .chart(let title, let unit, let labels, let values, let line): ChartCard(title: title, unit: unit, labels: labels, values: values, line: line)
        case .relay(let id, let title): RelayCard(id: id, title: title)
        case .code(let language, let source, let output): CodeCard(language: language, source: source, output: output) { c.run(source, language: language, message: message) }
        }
    }
    private func button<V: View>(_ action: @escaping () -> Void, @ViewBuilder label: () -> V) -> some View {
        Button(action: action) { HStack(spacing: 14) { label(); Spacer(minLength: 0) }.padding(.horizontal, 16).frame(minHeight: 64).plate().contentShape(Rectangle()) }.buttonStyle(PressStyle())
    }
}

/// Code in der Schrift der Röhre. Ausführen führt nach Linux.
struct CodeCard: View {
    @Environment(\.accent) private var accent
    var language: String
    var source: String
    var output: String?
    var run: () -> Void
    private var runs: Bool { ["python", "py", "python3", "bash", "sh", "shell", ""].contains(language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal) { Text(source).font(.pixel(15)).lineSpacing(6).foregroundStyle(accent.mix(with: .white, by: 0.3)).textSelection(.enabled).fixedSize() }.scrollIndicators(.hidden)
            if let output, !output.isEmpty {
                Rectangle().fill(accent.opacity(0.25)).frame(height: 1)
                Text(output.prefix(1200)).font(.pixel(13)).lineSpacing(5).foregroundStyle(accent).textSelection(.enabled)
            }
            HStack(spacing: 10) {
                ActionButton(title: "Kopieren") { UIPasteboard.general.string = source }
                Spacer()
                if runs { ActionButton(title: output == nil ? "Ausführen" : "Noch einmal", filled: true, action: run) }
            }
        }
        .padding(16)
        .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(AppDesign.calm ? Ink.plate : Color(red: 0.055, green: 0.043, blue: 0.027)); RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accent.opacity(0.22), lineWidth: 1) }
    }
}

struct ChartCard: View {
    @Environment(\.accent) private var accent
    var title: String, unit: String, labels: [String], values: [Double], line: Bool
    private var top: Int { values.indices.max { values[$0] < values[$1] } ?? 0 }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !title.isEmpty { Text(title).font(.wide(17)).foregroundStyle(Ink.primary) }
            Chart {
                ForEach(Array(zip(labels, values).enumerated()), id: \.offset) { i, p in
                    if line {
                        LineMark(x: .value("", "\(i)"), y: .value(unit, p.1)).foregroundStyle(accent).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        if i == values.count - 1 { PointMark(x: .value("", "\(i)"), y: .value(unit, p.1)).foregroundStyle(Ink.primary).symbolSize(50) }
                    } else {
                        // Nur der höchste Wert trägt die Farbe
                        BarMark(x: .value("", "\(i)"), y: .value(unit, p.1), width: .ratio(0.62)).foregroundStyle(i == top ? accent : Ink.primary.opacity(0.26)).cornerRadius(3)
                            .annotation(position: .top) { if values.count <= 10 { Text(p.1.formatted(.number.locale(.de).precision(.fractionLength(0...1)))).font(.ui(12)).foregroundStyle(i == top ? accent : Ink.muted) } }
                    }
                }
            }
            .chartXAxis { AxisMarks { v in AxisValueLabel { if let s = v.as(String.self), let i = Int(s), labels.indices.contains(i), labels.count <= 8 || i % (labels.count / 6 + 1) == 0 { Text(labels[i]).font(.ui(12)).foregroundStyle(Ink.secondary) } } } }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { AxisGridLine().foregroundStyle(Ink.line); AxisValueLabel().font(.ui(12)).foregroundStyle(Ink.muted) } }
            .frame(height: 170)
            if !unit.isEmpty { Text(unit).font(.small).foregroundStyle(Ink.muted) }
        }.padding(16).plate()
        .accessibilityElement().accessibilityLabel(title).accessibilityValue(zip(labels, values).map { "\($0) \($1.formatted(.number.locale(.de)))" }.joined(separator: ", "))
    }
}

// MARK: Anhänge

struct AttachmentTile: View {
    @Environment(Conductor.self) private var c
    var item: ChatAttachment
    var body: some View {
        if item.kind == .image, let img = UIImage(contentsOfFile: c.chats.folder.appending(path: item.file).path(percentEncoded: false)) {
            Image(uiImage: img).resizable().scaledToFill().frame(width: 190, height: 150).clipShape(.rect(cornerRadius: 18)).accessibilityLabel("Bild")
        } else { Label(item.name, systemImage: "doc.text").font(.ui(15, .medium)).foregroundStyle(Ink.primary).lineLimit(1).padding(.horizontal, 14).frame(minHeight: 44).background(Ink.field, in: .rect(cornerRadius: 14)) }
    }
}
struct AttachmentStrip: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(c.attached) { a in
                    HStack(spacing: 4) {
                        Label(a.kind == .image ? "Bild" : a.name, systemImage: a.kind == .image ? "photo" : "doc.text").font(.ui(15, .medium)).foregroundStyle(Ink.primary).lineLimit(1)
                        Button { withAnimation(.quick) { c.attached.removeAll { $0.id == a.id } } } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.secondary).frame(width: 40, height: 44) }.accessibilityLabel("Entfernen")
                    }.padding(.leading, 14).glassEffect(.regular, in: .capsule)
                }
            }
        }.scrollIndicators(.hidden)
    }
}
struct AttachSheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State private var photo: PhotosPickerItem?
    @State private var files = false
    @State private var linux: [URL] = []
    var body: some View {
        let sees = c.brain.canSeeImages
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                PhotosPicker(selection: $photo, matching: .images) { row("photo.on.rectangle", "Foto", sees ? "Slimely schaut es sich an" : "Deine KI kann keine Bilder sehen, nur Text darin") }
                Button { files = true } label: { row("folder", "Datei", "PDF, Text oder Code") }
                Button { dismiss(); c.open(.documents) } label: { row("doc.viewfinder", "Papier scannen", "Landet bei deinen Dokumenten") }
                if !linux.isEmpty {
                    Text("Aus Linux").font(.wide(17)).foregroundStyle(Ink.primary).padding(.top, 20)
                    ForEach(linux, id: \.self) { u in Button { add(u) } label: { row("terminal", u.lastPathComponent, "") } }
                }
            }.padding(24).padding(.top, 12)
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationBackground(Ink.sheet)
        .fileImporter(isPresented: $files, allowedContentTypes: [.pdf, .text, .sourceCode, .json, .commaSeparatedText]) { r in
            guard case .success(let u) = r else { return }
            let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
            add(u)
        }
        .onChange(of: photo) { _, p in
            Task {
                guard let p, let d = try? await p.loadTransferable(type: Data.self), let i = UIImage(data: d), let small = i.preparingThumbnail(of: fit(i.size)), let jpg = small.jpegData(compressionQuality: 0.82) else { return }
                c.attach(jpg, name: "Bild", image: true); dismiss()
            }
        }
        .onAppear { linux = ((try? FileManager.default.contentsOfDirectory(at: LinuxBox.folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []).filter { !$0.hasDirectoryPath }.prefix(20).map { $0 } }
    }
    private func fit(_ s: CGSize) -> CGSize { let k = min(1, 1280 / max(s.width, s.height)); return CGSize(width: s.width * k, height: s.height * k) }
    private func add(_ u: URL) { if let d = try? Data(contentsOf: u) { c.attach(d, name: u.lastPathComponent, image: ["png", "jpg", "jpeg"].contains(u.pathExtension.lowercased())) } else { c.say("Die Datei lässt sich nicht öffnen.") }; dismiss() }
    private func row(_ icon: String, _ title: String, _ note: String) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon).font(.system(size: 20)).foregroundStyle(c.accent).frame(width: 30)
            VStack(alignment: .leading, spacing: 1) { Text(title).font(.ui(17, .medium)).foregroundStyle(Ink.primary); if !note.isEmpty { Text(note).font(.small).foregroundStyle(Ink.secondary) } }
            Spacer()
        }.frame(minHeight: 58).contentShape(Rectangle())
    }
}

struct HistorySheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    ForEach(c.chats.chats) { chat in row(chat, chat.messages.last?.text ?? "") }
                } else {
                    let hits = c.chats.search(query)
                    if hits.isEmpty { Text("Nichts zu „\(query)“").font(.read).foregroundStyle(Ink.secondary).listRowBackground(Color.clear) }
                    ForEach(hits, id: \.chat.id) { row($0.chat, $0.snippet) }
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).background(Ink.sheet)
            .overlay { if c.chats.chats.isEmpty { Text("Noch keine Gespräche").font(.read).foregroundStyle(Ink.secondary) } }
            .searchable(text: $query, prompt: "In allen Gesprächen suchen")
            .navigationTitle("Gespräche").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }.preferredColorScheme(AppDesign.calm ? nil : .dark)
    }
    private func row(_ chat: Chat, _ note: String) -> some View {
        Button { c.openChat(chat); dismiss() } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack { if chat.pinned { Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(c.accent) }; Text(chat.title.isEmpty ? "Ohne Titel" : chat.title).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(1); Spacer(); Text(chat.updated.formatted(.dateTime.locale(.de).day().month(.abbreviated))).font(.small).foregroundStyle(Ink.muted) }
                Text(note).font(.small).foregroundStyle(Ink.secondary).lineLimit(2)
            }.padding(.vertical, 6).contentShape(Rectangle())
        }
        .listRowBackground(Color.clear).listRowSeparatorTint(Ink.line)
        .swipeActions { Button("Löschen", role: .destructive) { if c.chat.id == chat.id { c.newChat() }; c.chats.delete(chat.id) } }
        .swipeActions(edge: .leading) { Button(chat.pinned ? "Lösen" : "Anheften") { var x = chat; x.pinned.toggle(); c.chats.save(x); if c.chat.id == x.id { c.chat.pinned = x.pinned } }.tint(c.accent) }
    }
}
