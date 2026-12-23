import SwiftUI

extension CloudKind {
    var name: String { switch self { case .gemini: "Gemini"; case .claude: "Claude"; case .custom: "Eigener Server" } }
    var hint: String {
        switch self {
        case .gemini: "Schlüssel aus Google AI Studio. Es gibt ein kostenloses Kontingent, dessen Inhalte Google zur Verbesserung nutzen darf."
        case .claude: "API-Schlüssel aus der Claude Console, wird nach Verbrauch abgerechnet. Ein Claude-Abo gilt hier nicht."
        case .custom: "Jeder Dienst mit OpenAI-kompatibler Schnittstelle, auch dein eigener Rechner im WLAN."
        }
    }
    var link: URL? {
        switch self { case .gemini: URL(string: "https://aistudio.google.com/apikey"); case .claude: URL(string: "https://platform.claude.com"); case .custom: nil }
    }
}

/// Alle KI-Quellen in einer Liste: Apple, geladene Modelle, Cloud.
struct BrainChoice: View {
    @Environment(Conductor.self) private var c
    @State private var linking: CloudKind?
    @State private var custom = ""
    @State private var removing: ModelOption?
    private var loading: Bool { if case .downloading = c.brain.status { true } else { false } }

    var body: some View {
        @Bindable var brain = c.brain
        VStack(alignment: .leading, spacing: 0) {
            GearPanel().padding(.bottom, 20)
            group("Auf dem iPhone", "Kostenlos, privat, auch ohne Netz")
            row("Apple Intelligence", appleNote, on: c.brain.source == .apple) {
                if c.brain.source != .apple { ActionButton(title: "Nutzen") { choose(.apple) }.disabled(c.brain.appleState != .ready).opacity(c.brain.appleState == .ready ? 1 : 0.4) }
            }
            if case .downloading(let p, let detail) = c.brain.status {
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text("\(Int(p * 100)) %").font(.wide(24, .semibold)).monospacedDigit(); Spacer(); Text(detail).font(.small.monospacedDigit()).foregroundStyle(Ink.secondary) }
                    Scale(fraction: p, color: c.accent).frame(height: 12).animation(.quick, value: p)
                    HStack { Text("Lass Torque dabei offen").font(.small).foregroundStyle(Ink.muted); Spacer(); ActionButton(title: "Abbrechen") { c.brain.cancelDownload() } }
                }.foregroundStyle(Ink.primary).padding(16).plate(strong: true).padding(.vertical, 8)
            } else if case .failed(let text) = c.brain.status { Text(text).font(.small).foregroundStyle(Ink.warn).padding(.vertical, 8) }
            ForEach(c.brain.catalog) { m in model(m) }
            HStack(spacing: 8) {
                TextField("", text: $custom, prompt: Text("Anderes Modell: name/modell").foregroundStyle(Ink.muted))
                    .font(.ui(15)).textInputAutocapitalization(.never).autocorrectionDisabled().padding(12).background { Plate(cut: 8).fill(Color(white: 0.09)) }
                ActionButton(title: "Laden") {
                    let id = custom.trimmingCharacters(in: .whitespaces); custom = ""
                    load(ModelOption(id: id, name: id.split(separator: "/").last.map(String.init) ?? id, detail: "Eigenes Modell", sizeGB: 0))
                }.disabled(!custom.contains("/") || loading).opacity(custom.contains("/") ? 1 : 0.4)
            }.padding(.vertical, 12)

            group("Per Internet", "Mit eigenem Schlüssel, der im Schlüsselbund bleibt").padding(.top, 16)
            ForEach(CloudKind.allCases) { k in
                let on = c.brain.source == .cloud(k), here = c.brain.isConnected(k)
                row(k.name, here ? (c.brain.cloudModel(k) ?? "Verbunden") : "Nicht verbunden", on: on) {
                    if here, !on { ActionButton(title: "Nutzen") { choose(.cloud(k)) } }
                    if here { Button { linking = k } label: { Image(systemName: "slider.horizontal.3").font(.ui(17)).foregroundStyle(Ink.secondary).frame(width: 44, height: 44) }.accessibilityLabel("\(k.name) einstellen") }
                    else { ActionButton(title: "Verbinden") { linking = k } }
                }
            }
            Toggle(isOn: $brain.shareWithCloud) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Persönliches an die Cloud geben").font(.read).foregroundStyle(Ink.primary)
                    Text("Termine, Mails, Tagebuch und Gedächtnis. Ist das aus, übernimmt dafür die KI auf dem iPhone.").font(.small).foregroundStyle(Ink.secondary)
                }
            }.padding(.vertical, 12)
            .onChange(of: brain.shareWithCloud) { c.guardConversation() }
        }
        .sheet(item: $linking) { k in
            CloudSheet(kind: k).environment(c).environment(\.accent, c.accent)
                .presentationBackground(Color.black.opacity(0.92)).presentationDragIndicator(.visible).presentationCornerRadius(20)
        }
        .confirmationDialog("Modell vom iPhone löschen?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { m in
            Button("Löschen", role: .destructive) { do { try c.brain.deleteModel(id: m.id) } catch { c.say(error.localizedDescription) } }
        }
    }
    private var appleNote: String {
        switch c.brain.appleState { case .ready: "Sofort bereit, gut für kurze Aufgaben"; case .loading: "iOS lädt das Modell noch"; case .off: "In den iOS-Einstellungen einschalten"; case .unsupported: "Auf diesem iPhone nicht verfügbar" }
    }
    private func choose(_ s: BrainSource) { c.switchBrain(to: s) }
    private func load(_ m: ModelOption) { Task { await c.brain.download(m); if c.brain.isDownloaded(m.id) { c.driver.pulse(1); c.sounds.play(.done) } } }

    private func group(_ t: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(t).font(.wide(17, .semibold)).foregroundStyle(Ink.primary); Text(sub).font(.small).foregroundStyle(Ink.secondary) }.padding(.bottom, 8)
    }
    private func row<V: View>(_ name: String, _ note: String, on: Bool, @ViewBuilder _ trailing: () -> V) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(on ? c.accent : .clear).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.ui(17, .medium)).foregroundStyle(on ? c.accent : Ink.primary)
                Text(note).font(.small).foregroundStyle(Ink.secondary)
            }.padding(.leading, 4)
            Spacer(minLength: 8)
            if on { Text("Aktiv").font(.small).foregroundStyle(c.accent) }
            trailing()
        }
        .fixedSize(horizontal: false, vertical: true).frame(minHeight: 48).padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
    private func model(_ m: ModelOption) -> some View {
        let here = c.brain.isDownloaded(m.id), on = c.brain.source == .local(m.id)
        let size = m.sizeGB > 0 ? "\(m.sizeGB.formatted(.number.locale(.de).precision(.fractionLength(1)))) GB. " : ""
        return row(m.name, size + m.detail, on: on) {
            if here {
                if !on { ActionButton(title: "Nutzen") { choose(.local(m.id)) } }
                Button { removing = m } label: { Image(systemName: "trash").font(.ui(16)).foregroundStyle(Ink.muted).frame(width: 44, height: 44) }.accessibilityLabel("\(m.name) löschen")
            } else { ActionButton(title: "Laden", icon: "arrow.down") { load(m) }.disabled(loading).opacity(loading ? 0.4 : 1) }
        }
    }
}

struct CloudSheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var kind: CloudKind
    @State private var key = ""
    @State private var base = ""
    @State private var problem: String?
    @State private var working = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(kind.name).font(.wide(26, .semibold)).foregroundStyle(Ink.primary)
                Text(kind.hint).font(.read).lineSpacing(3).foregroundStyle(Ink.secondary)
                if let l = kind.link { Link("Schlüssel holen", destination: l).font(.ui(16, .medium)).frame(minHeight: 44) }
                if c.brain.isConnected(kind) {
                    let list = c.brain.cloudModels(kind)
                    Picker("Modell", selection: Binding(get: { c.brain.cloudModel(kind) ?? list.first ?? "" }, set: { c.brain.setCloudModel(kind, $0) })) { ForEach(list, id: \.self) { Text($0).tag($0) } }
                        .pickerStyle(.menu).labelsHidden().disabled(list.isEmpty)
                    ActionButton(title: "Verbindung trennen") { c.brain.disconnect(kind); dismiss() }
                } else {
                    if kind == .custom { TextField("", text: $base, prompt: Text("https://server/v1").foregroundStyle(Ink.muted)).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().padding(12).background { Plate(cut: 8).fill(Color.white.opacity(0.07)) } }
                    SecureField("", text: $key, prompt: Text(kind == .custom ? "Schlüssel, falls nötig" : "API-Schlüssel").foregroundStyle(Ink.muted)).padding(12).background { Plate(cut: 8).fill(Color.white.opacity(0.07)) }
                    if let problem { Text(problem).font(.small).foregroundStyle(Ink.warn) }
                    ActionButton(title: working ? "Prüfe" : "Verbinden", filled: true) {
                        working = true; problem = nil
                        Task {
                            do { _ = try await c.brain.connect(kind, key: key.trimmingCharacters(in: .whitespacesAndNewlines), baseURL: kind == .custom ? base : nil); c.switchBrain(to: .cloud(kind)); dismiss() }
                            catch { problem = error.localizedDescription }
                            working = false
                        }
                    }.disabled(working || (kind == .custom ? base.isEmpty : key.isEmpty))
                }
            }.padding(24).padding(.top, 16)
        }.scrollDismissesKeyboard(.interactively)
    }
}
