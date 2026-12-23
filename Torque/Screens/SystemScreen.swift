import SwiftUI

/// Unterseiten von „Mehr“. Immer nur eine offen, deshalb ein Enum statt vieler Schalter.
enum MorePage: String, Identifiable {
    case store, brain, voice, look, morning, account, offline, device
    var id: String { rawValue }
    var title: String {
        switch self {
        case .store: "Store"; case .brain: "KI"; case .voice: "Stimme und Töne"; case .look: "Aussehen"
        case .morning: "Morgenüberblick"; case .account: "Konto"; case .offline: "Notfall"; case .device: "Gerät"
        }
    }
    var icon: String {
        switch self {
        case .store: "bag"; case .brain: "cpu"; case .voice: "speaker.wave.2"; case .look: "paintpalette"
        case .morning: "sunrise"; case .account: "person.crop.circle"; case .offline: "wifi.slash"; case .device: "iphone"
        }
    }
}

struct SystemScreen: View {
    @Environment(Conductor.self) private var c
    @State private var page: MorePage?

    var body: some View {
        VStack(spacing: 20) {
            ModuleHeader(module: .system, sub: c.nick.isEmpty ? "Werkzeuge und Einstellungen" : c.nick)
            ScrollView {
                VStack(spacing: 28) {
                    HStack(spacing: 12) {
                        tile("Gedächtnis", Module.memory.icon, memoryNote) { c.open(.memory) }
                        tile("Linux", Module.terminal.icon, "Terminal mit Python") { c.open(.terminal) }
                    }
                    group {
                        row(.store, c.extensions.activeSkill?.name ?? "")
                        row(.brain, c.brain.activeModelName)
                    }
                    group {
                        row(.voice, c.voiceOn ? "An" : "Aus")
                        row(.look, c.theme.name)
                        row(.morning, c.morning.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) } ?? "Aus")
                    }
                    group {
                        if c.account.isConfigured { row(.account, c.account.user?.name ?? "Ohne Konto") }
                        row(.offline, NetGate.shared.offlineMode ? "Alles offline" : "")
                        row(.device, "\(Int((c.system.vitals.battery * 100).rounded())) %")
                    }
                }.padding(.horizontal, 16).padding(.bottom, 24)
            }.scrollIndicators(.hidden)
        }
        .sheet(item: $page) { MoreSheet(page: $0).environment(c).environment(\.accent, c.accent) }
    }
    private var memoryNote: String { let n = c.memory.graph.nodes.count; return n == 0 ? "Noch leer" : n == 1 ? "1 Eintrag" : "\(n) Einträge" }

    private func tile(_ title: String, _ icon: String, _ note: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: icon).font(.ui(22)).foregroundStyle(c.accent).frame(height: 28)
                Spacer(minLength: 20)
                Text(title).font(.ui(17, .semibold)).foregroundStyle(Ink.primary)
                Text(note).font(.small).foregroundStyle(Ink.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading).padding(16).plate().contentShape(Rectangle())
        }.buttonStyle(PressStyle())
    }
    private func group<V: View>(@ViewBuilder _ content: () -> V) -> some View { VStack(spacing: 0, content: content).plate() }
    private func row(_ p: MorePage, _ value: String) -> some View {
        Button { page = p } label: {
            HStack(spacing: 12) {
                Image(systemName: p.icon).font(.ui(17)).foregroundStyle(Ink.secondary).frame(width: 28)
                Text(p.title).font(.read).foregroundStyle(Ink.primary)
                Spacer(minLength: 12)
                Text(value).font(.ui(15)).foregroundStyle(Ink.secondary).lineLimit(1)
                Image(systemName: "chevron.right").font(.ui(13, .semibold)).foregroundStyle(Color.white.opacity(0.3))
            }.padding(.horizontal, 16).frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(PressStyle())
    }
}

struct MoreSheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var page: MorePage
    @State private var sounds = true
    @State private var erasing = false

    var body: some View {
        NavigationStack {
            Group {
                if page == .store { StoreScreen() } else {
                    ScrollView { VStack(alignment: .leading, spacing: 24) { content }.frame(maxWidth: .infinity, alignment: .leading).padding(20) }
                        .scrollDismissesKeyboard(.interactively)
                }
            }
            .background(Color(white: 0.05))
            .navigationTitle(page.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .modifier(Notices())
        .preferredColorScheme(.dark)
        .onAppear { sounds = c.sounds.enabled }
    }

    @ViewBuilder private var content: some View {
        @Bindable var c = c
        switch page {
        case .store: EmptyView()
        case .brain: BrainChoice()
        case .offline: OfflineRows()
        case .device:
            Gauges(v: c.system.vitals)
            Text("Wetterdaten: Open-Meteo.com").font(.small).foregroundStyle(Ink.muted)
        case .look:
            Text("Der Kern wechselt in jedem Look die Farbe, wenn er zuhört, denkt oder dich warnt.").font(.read).foregroundStyle(Ink.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) { ForEach(Theme.allCases) { swatch($0) } }
        case .voice:
            Toggle("Antworten vorlesen", isOn: $c.voiceOn).font(.read)
            if c.voiceOn {
                HStack {
                    Text("Stimme").font(.read)
                    Spacer()
                    Picker("Stimme", selection: Binding(get: { c.speaker.voiceID ?? "" }, set: { c.speaker.voiceID = $0.isEmpty ? nil : $0; c.speaker.speak("So klinge ich.") })) {
                        Text("Automatisch").tag("")
                        ForEach(c.speaker.voices, id: \.id) { v in Text(v.name).tag(v.id) }
                    }.labelsHidden()
                }
                Text("Bessere Stimmen lädst du in iOS unter Bedienungshilfen, Gesprochene Inhalte, Stimmen, Deutsch. Suche nach Premium.").font(.small).foregroundStyle(Ink.secondary)
            }
            Toggle("Töne", isOn: Binding(get: { sounds }, set: { sounds = $0; c.sounds.enabled = $0 })).font(.read)
        case .morning:
            Toggle("Überblick als Mitteilung", isOn: Binding(get: { c.morning != nil }, set: { on in
                if on { Task { @MainActor in if await Notifier.allow() { c.morning = 7 * 60 } else { c.say("Erlaube Mitteilungen in den iOS-Einstellungen unter Torque."); dismiss() } } } else { c.morning = nil }
            })).font(.read)
            if let m = c.morning {
                DatePicker("Uhrzeit", selection: Binding(
                    get: { Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date() },
                    set: { let f = Calendar.current.dateComponents([.hour, .minute], from: $0); c.morning = (f.hour ?? 7) * 60 + (f.minute ?? 0) }), displayedComponents: .hourAndMinute).font(.read).environment(\.locale, .de)
            }
            Text("Enthält die Termine vom letzten Öffnen der App.").font(.small).foregroundStyle(Ink.secondary)
        case .account:
            AccountRows()
            if c.mail.signedIn { ActionButton(title: "Gmail abmelden") { c.mail.signOut() } }
            Toggle("Aus dem Tagebuch lernen", isOn: $c.learns).font(.read)
            ActionButton(title: "Gedächtnis leeren") { erasing = true }
                .confirmationDialog(c.sync.enabled ? "Alle Einträge im Gedächtnis löschen, auch auf deinen anderen Geräten?" : "Alle Einträge im Gedächtnis löschen?", isPresented: $erasing, titleVisibility: .visible) { Button("Alles löschen", role: .destructive) { c.memory.eraseAll() } }
        }
    }

    private func swatch(_ t: Theme) -> some View {
        let p = t.palette, on = c.theme == t
        func col(_ v: SIMD3<Float>) -> Color { Color(red: Double(v.x), green: Double(v.y), blue: Double(v.z)) }
        return Button { withAnimation(.torque) { c.theme = t }; c.driver.pulse(0.5); c.sounds.play(.shift) } label: {
            VStack(spacing: 8) {
                ZStack {
                    Circle().stroke(col(p.second), lineWidth: 1.5).frame(width: 52, height: 52)
                    Circle().trim(from: 0, to: 0.3).stroke(col(p.hot), style: StrokeStyle(lineWidth: 4)).frame(width: 42, height: 42)
                    Circle().fill(col(p.main)).frame(width: 24, height: 24)
                }.frame(height: 64)
                Text(t.name).font(.ui(14, on ? .semibold : .regular)).foregroundStyle(on ? Ink.primary : Ink.secondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background { Plate(cut: 10).fill(on ? Color.white.opacity(0.12) : Color.white.opacity(0.04)) }.contentShape(Rectangle())
        }.buttonStyle(PressStyle()).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Vier echte Messwerte als große Zahlen mit Skala darunter.
struct Gauges: View {
    @Environment(\.accent) private var accent
    var v: Vitals
    private let warm = Color(hex: 0xFFB35C)
    var body: some View {
        VStack(spacing: 20) {
            line("Akku", "\(Int((v.battery * 100).rounded()))", "%", v.battery, v.charging ? "lädt" : v.lowPower ? "Stromsparmodus" : "", warn: v.battery < 0.2 && !v.charging, 0)
            line("Speicher frei", v.storageFree.formatted(.number.locale(.de).precision(.fractionLength(0))), "GB", v.storageUsedFraction, "\(Int(v.storageUsedFraction * 100)) % belegt", warn: v.storageUsedFraction > 0.92, 1)
            line("Arbeitsspeicher", v.memoryUsed.formatted(.number.locale(.de).precision(.fractionLength(0))), "MB", v.memoryFraction, "von Torque benutzt", warn: v.memoryFraction > 0.85, 2)
            HStack {
                Label(v.network, systemImage: v.network == "Offline" ? "wifi.slash" : v.network == "WLAN" ? "wifi" : "antenna.radiowaves.left.and.right")
                Spacer()
                Label(["Kühl", "Warm", "Heiß", "Zu heiß"][min(3, max(0, v.thermal))], systemImage: "thermometer.medium").foregroundStyle(v.thermal >= 2 ? warm : Ink.secondary)
            }.font(.read).foregroundStyle(Ink.secondary)
        }.padding(.horizontal, 20)
    }
    private func line(_ name: String, _ value: String, _ unit: String, _ f: Double, _ note: String, warn: Bool, _ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.wide(32, .semibold)).monospacedDigit().foregroundStyle(warn ? warm : Ink.primary).contentTransition(.numericText())
                Text(unit).font(.read).foregroundStyle(Ink.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 0) { Text(name).font(.ui(15)).foregroundStyle(Ink.primary); if !note.isEmpty { Text(note).font(.ui(13)).foregroundStyle(Ink.muted) } }
            }
            Scale(fraction: f, color: warn ? warm : accent).frame(height: 12)
        }
        .animation(.torque, value: value).accessibilityElement(children: .combine)
    }
}
struct Scale: View, Animatable {
    var fraction: Double
    var color: Color
    var animatableData: Double { get { fraction } set { fraction = newValue } }
    var body: some View {
        Canvas { g, s in
            let n = 60, step = s.width / CGFloat(n)
            for i in 0..<n {
                let on = Double(i) / Double(n) < fraction
                let h = i % 10 == 0 ? s.height : s.height * 0.6
                g.fill(Path(CGRect(x: CGFloat(i) * step, y: s.height - h, width: 2, height: h)), with: .color(on ? color : .white.opacity(0.18)))
            }
        }
    }
}

struct AccountRows: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State private var asking = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let u = c.account.user {
                Text(u.email).font(.read).foregroundStyle(Ink.secondary)
                SyncRows()
                HStack(spacing: 12) {
                    ActionButton(title: "Abmelden") { Task { await c.account.signOut() } }
                    Button("Konto löschen", role: .destructive) { asking = true }.frame(minHeight: 44)
                }
            } else {
                Text("Du nutzt Torque ohne Konto.").font(.read).foregroundStyle(Ink.secondary)
                ActionButton(title: "Anmelden oder registrieren") {
                    // Erst das Sheet schließen, sonst verschwindet unter ihm der Screen, der es zeigt
                    dismiss()
                    Task { try? await Task.sleep(for: .milliseconds(450)); withAnimation(.torque) { c.welcomed = false } }
                }
            }
        }
        .confirmationDialog("Konto endgültig löschen? Deine Daten auf dem iPhone bleiben.", isPresented: $asking, titleVisibility: .visible) {
            Button("Konto löschen", role: .destructive) { Task { do { try await c.account.deleteAccount() } catch { c.say(error.localizedDescription) } } }
        }
    }
}

/// Verschlüsselter Abgleich über den Server.
struct SyncRows: View {
    @Environment(Conductor.self) private var c
    @State private var code = ""
    @State private var showing = false
    @State private var stopping = false
    @State private var removing = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { c.sync.enabled }, set: { on in
                if on { c.sync.enabled = true; showing = true } else { stopping = true }
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Geräte abgleichen").font(.read).foregroundStyle(Ink.primary)
                    Text("Tagebuch und Gedächtnis, auf dem iPhone verschlüsselt, bevor sie zum Server gehen.").font(.small).foregroundStyle(Ink.secondary)
                }
            }.frame(minHeight: 48)
            switch c.sync.state {
            case .off: EmptyView()
            case .syncing: Text("Gleicht ab").font(.small).foregroundStyle(Ink.muted)
            case .idle:
                HStack {
                    Text(c.sync.lastSync.map { "Zuletzt \($0.formatted(.dateTime.locale(.de).day().month().hour().minute()))" } ?? "Bereit").font(.small).foregroundStyle(Ink.muted)
                    Spacer()
                    ActionButton(title: "Jetzt abgleichen") { Task { await c.sync.syncNow() } }
                }
            case .failed(let why): Text(why).font(.small).foregroundStyle(Color(hex: 0xFFB35C))
            case .needsCode:
                Text("Zu diesem Konto gibt es schon Daten. Gib den Code von deinem anderen Gerät ein.").font(.small).foregroundStyle(Ink.secondary)
                TextField("", text: $code, prompt: Text("Wiederherstellungscode").foregroundStyle(Ink.muted)).textInputAutocapitalization(.characters).autocorrectionDisabled().font(.system(size: 15, design: .monospaced))
                    .padding(12).background { Plate(cut: 8).fill(Color.white.opacity(0.07)) }
                ActionButton(title: "Übernehmen", filled: true) { attempt { try await c.sync.enterCode(code); code = "" } }.disabled(code.isEmpty)
            case .foreignData:
                Text("Auf diesem iPhone liegen noch Daten eines anderen Kontos.").font(.small).foregroundStyle(Ink.secondary)
                HStack(spacing: 12) {
                    ActionButton(title: "Übernehmen") { Task { await c.sync.adoptForeignData() } }
                    ActionButton(title: "Vom iPhone entfernen") { removing = true }
                }
            }
            if let secret = c.sync.recoveryCode {
                if showing {
                    Text("Schreib diesen Code auf. Ohne ihn und ohne dieses iPhone kann niemand deine Daten auf dem Server lesen, auch wir nicht.").font(.small).foregroundStyle(Ink.secondary)
                    Text(secret).font(.system(size: 16, weight: .medium, design: .monospaced)).foregroundStyle(Ink.primary).textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading).background { Plate(cut: 8).fill(Color.white.opacity(0.07)) }.privacySensitive()
                }
                ActionButton(title: showing ? "Code verbergen" : "Wiederherstellungscode zeigen") { showing.toggle() }
            }
        }
        .confirmationDialog("Abgleich ausschalten?", isPresented: $stopping, titleVisibility: .visible) {
            Button("Nur ausschalten") { attempt { try await c.sync.turnOff(deleteRemote: false) } }
            Button("Ausschalten und Serverkopie löschen", role: .destructive) { attempt { try await c.sync.turnOff(deleteRemote: true) } }
        } message: { Text("Deine Daten auf diesem iPhone bleiben.") }
        .confirmationDialog("Tagebuch und Gedächtnis des anderen Kontos vom iPhone löschen?", isPresented: $removing, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { attempt { try await c.sync.removeForeignData() } }
        } message: { Text("Was dort nicht abgeglichen wurde, geht verloren.") }
    }
    private func attempt(_ work: @escaping @MainActor () async throws -> Void) { Task { @MainActor in do { try await work() } catch { c.say(error.localizedDescription) } } }
}
