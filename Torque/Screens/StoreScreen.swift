import SwiftUI

extension ExtensionKind {
    var title: String { switch self { case .skill: "Skills"; case .tool: "Werkzeuge"; case .plugin: "Plugins" } }
    var hint: String {
        switch self {
        case .skill: "Machen Torque für ein Gespräch zum Spezialisten. Laufen offline."
        case .tool: "Holen Antworten aus dem Netz. Gesendet wird nur eine Suchanfrage, nie dein Kalender oder Tagebuch."
        case .plugin: "Eigene MCP-Server. Torque fragt vor jedem Aufruf."
        }
    }
}

struct StoreScreen: View {
    @Environment(Conductor.self) private var c
    @State private var open: ExtensionItem?
    @State private var adding: ExtensionKind?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                ForEach(ExtensionKind.allCases, id: \.self) { kind in
                    let list = c.extensions.catalog.filter { $0.kind == kind }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(kind.title).font(.wide(20, .semibold)).foregroundStyle(Ink.primary)
                        Text(kind.hint).font(.small).foregroundStyle(Ink.secondary).padding(.top, 4).padding(.bottom, 8)
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, item in Button { open = item } label: { row(item) }.buttonStyle(PressStyle()) }
                        if kind != .tool { ActionButton(title: kind == .skill ? "Skill aus dem Netz" : "Server hinzufügen", icon: "plus") { adding = kind }.padding(.top, 12) }
                    }
                }
            }.padding(20).padding(.top, 16)
        }
        .scrollIndicators(.hidden)
        .sheet(item: $open) { item in sheet(ExtensionDetail(item: item)) }
        .sheet(item: $adding) { kind in sheet(ExtensionImport(kind: kind)) }
    }
    private func sheet<V: View>(_ v: V) -> some View {
        v.environment(c).environment(\.accent, c.accent).presentationBackground(Color.black.opacity(0.94)).presentationDragIndicator(.visible).presentationCornerRadius(20)
    }
    private func row(_ item: ExtensionItem) -> some View {
        let here = c.extensions.isInstalled(item.id), on = c.extensions.activeSkill?.id == item.id
        return HStack(spacing: 16) {
            Image(systemName: item.symbol).font(.ui(20)).foregroundStyle(here ? c.accent : Ink.secondary).frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.ui(17, .medium)).foregroundStyle(Ink.primary)
                Text(item.summary).font(.small).foregroundStyle(Ink.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Text(on ? "Aktiv" : here ? "Installiert" : "Holen").font(.ui(15, .medium)).foregroundStyle(here ? Ink.muted : c.accent)
        }
        .multilineTextAlignment(.leading).padding(.vertical, 12).contentShape(Rectangle())
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1).padding(.leading, 48) }
    }
}
extension ExtensionKind: Identifiable { var id: String { rawValue } }

struct ExtensionDetail: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var item: ExtensionItem
    @State private var key = ""
    @State private var problem: String?
    @State private var working = false
    private var here: Bool { c.extensions.isInstalled(item.id) }
    private var active: Bool { c.extensions.activeSkill?.id == item.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    Image(systemName: item.symbol).font(.ui(28)).foregroundStyle(c.accent)
                    Text(item.name).font(.wide(26, .semibold)).foregroundStyle(Ink.primary)
                }
                Text(item.summary).font(.ui(19)).lineSpacing(4).foregroundStyle(Ink.primary)
                Text(item.note).font(.read).lineSpacing(3).foregroundStyle(Ink.secondary)
                Label(item.worksOffline ? "Geht ohne Internet" : "Braucht Internet", systemImage: item.worksOffline ? "checkmark" : "wifi").font(.small).foregroundStyle(Ink.secondary)
                if item.needsKey, !here {
                    if let u = item.keyURL.flatMap(URL.init(string:)) { Link("Schlüssel holen", destination: u).font(.ui(16, .medium)).frame(minHeight: 44) }
                    SecureField("", text: $key, prompt: Text("API-Schlüssel").foregroundStyle(Ink.muted)).padding(12).background { Plate(cut: 8).fill(Color.white.opacity(0.07)) }
                }
                if let problem { Text(problem).font(.small).foregroundStyle(Color(hex: 0xFFB35C)) }
                HStack(spacing: 12) {
                    if here {
                        if item.kind == .skill {
                            ActionButton(title: active ? "Ausschalten" : "Im Gespräch benutzen", filled: !active) {
                                c.extensions.activeSkill = active ? nil : item
                                if !active { dismiss() }
                            }
                        }
                        ActionButton(title: "Entfernen") { c.extensions.remove(item); dismiss() }
                    } else {
                        ActionButton(title: working ? "Prüfe" : "Installieren", icon: "arrow.down", filled: true) {
                            working = true; problem = nil
                            Task {
                                do {
                                    try await c.extensions.install(item, key: item.needsKey ? key.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
                                    key = ""; c.driver.pulse(0.5); c.sounds.play(.done)
                                } catch { problem = error.localizedDescription }
                                working = false
                            }
                        }.disabled(working || (item.needsKey && key.isEmpty))
                    }
                }
                if let text = item.instructions {
                    Text("Anweisung").font(.wide(17, .semibold)).foregroundStyle(Ink.primary).padding(.top, 12)
                    Text(text).font(.ui(15)).lineSpacing(3).foregroundStyle(Ink.secondary).textSelection(.enabled)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(24).padding(.top, 16)
        }.scrollDismissesKeyboard(.interactively)
    }
}

/// Fremde Skills und Server zeigt Torque erst, bevor sie installiert werden.
struct ExtensionImport: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var kind: ExtensionKind
    @State private var address = ""
    @State private var token = ""
    @State private var found: ExtensionItem?
    @State private var tools: [String] = []
    @State private var problem: String?
    @State private var working = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(kind == .skill ? "Skill aus dem Netz" : "MCP-Server").font(.wide(26, .semibold)).foregroundStyle(Ink.primary)
                Text(kind == .skill ? "Adresse einer SKILL.md, zum Beispiel von GitHub." : "Adresse eines Servers mit Streamable HTTP.").font(.read).foregroundStyle(Ink.secondary)
                TextField("", text: $address, prompt: Text("https://").foregroundStyle(Ink.muted)).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().padding(12).background { Plate(cut: 8).fill(Color.white.opacity(0.07)) }
                if kind == .plugin { SecureField("", text: $token, prompt: Text("Zugangstoken, falls nötig").foregroundStyle(Ink.muted)).padding(12).background { Plate(cut: 8).fill(Color.white.opacity(0.07)) } }
                if let problem { Text(problem).font(.small).foregroundStyle(Color(hex: 0xFFB35C)) }
                if let found {
                    Text(found.name).font(.wide(20, .semibold)).foregroundStyle(Ink.primary).padding(.top, 8)
                    Text(found.summary).font(.read).foregroundStyle(Ink.secondary)
                    if !tools.isEmpty { Text("Kann: \(tools.joined(separator: ", "))").font(.small).foregroundStyle(Ink.secondary) }
                    if let t = found.instructions { Text(t).font(.ui(14)).lineSpacing(2).foregroundStyle(Ink.secondary).padding(12).background { Plate(cut: 8).fill(Color.white.opacity(0.05)) } }
                    Text("Von Fremden geschrieben. Installiere nur, was du gelesen hast und dem du vertraust.").font(.small).foregroundStyle(Ink.muted)
                    ActionButton(title: "Installieren", filled: true) { work { try await c.extensions.install(found, key: token.isEmpty ? nil : token); c.driver.pulse(0.5); dismiss() } }.disabled(working)
                } else {
                    ActionButton(title: working ? "Lade" : "Ansehen", filled: true) {
                        work {
                            if kind == .skill { found = try await c.extensions.previewSkill(from: address) }
                            else { let r = try await c.extensions.previewPlugin(address: address, token: token.isEmpty ? nil : token); found = r.item; tools = r.tools }
                        }
                    }.disabled(address.count < 10 || working)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(24).padding(.top, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: address) { found = nil; tools = [] }
    }
    private func work(_ job: @escaping @MainActor () async throws -> Void) {
        working = true; problem = nil
        Task { @MainActor in do { try await job() } catch { problem = error.localizedDescription }; working = false }
    }
}

/// Notfallmodus: Torque fasst das Netz nicht mehr an.
struct OfflineRows: View {
    @Environment(Conductor.self) private var c
    @State private var ready: OfflineReadiness?
    var body: some View {
        @Bindable var net = NetGate.shared
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $net.offlineMode) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Alles offline").font(.read).foregroundStyle(Ink.primary)
                    Text("Kein Konto, keine Cloud, kein Netzzugriff. KI, Sprache, Termine, Tagebuch, Gedächtnis und Linux laufen auf dem iPhone.").font(.small).foregroundStyle(Ink.secondary)
                }
            }
            if let ready {
                check("KI auf dem iPhone", ready.model, "Lade oben ein Modell, solange du Netz hast")
                check("Deutsch verstehen", ready.speech, "Lade in iOS die Diktiersprache Deutsch")
                check("Deutsch sprechen", ready.voice, "Lade in iOS eine deutsche Stimme")
            }
            Text("Ohne Netz wechselt Torque von selbst zur KI auf dem iPhone. Lebensgefahr: 112 wählen, das geht auch über fremde Mobilfunknetze.").font(.small).foregroundStyle(Ink.muted)
        }
        .task(id: c.brain.activeModelName) { ready = await NetGate.shared.readiness() }
    }
    private func check(_ t: String, _ ok: Bool, _ fix: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: ok ? "checkmark" : "exclamationmark").font(.ui(14, .semibold)).foregroundStyle(ok ? c.accent : Color(hex: 0xFFB35C)).frame(width: 20)
            VStack(alignment: .leading, spacing: 0) { Text(t).font(.ui(16)).foregroundStyle(Ink.primary); if !ok { Text(fix).font(.small).foregroundStyle(Ink.secondary) } }
        }.accessibilityElement(children: .combine)
    }
}
