import SwiftUI

/// Seiten des Pults. Immer nur eine offen, deshalb ein Enum statt vieler Schalter.
enum ConsolePage: String, Identifiable, CaseIterable {
    case profile, brain, packs, store, watt, voice, look, home, tube, rights, nudges, links, account, data, lock, device
    var id: String { rawValue }
    var title: String {
        switch self {
        case .profile: "Profil"; case .lock: "Sperre"; case .data: "Daten"
        case .brain: "KI"; case .packs: "Downloads"; case .store: "Store"; case .watt: "Slimely"; case .voice: "Stimme und Töne"; case .look: "Kern und Farbe"
        case .home: "Startseite"; case .tube: "Bildröhre"; case .rights: "Was Slimely darf"; case .nudges: "Mitteilungen"; case .links: "Verbindungen"; case .account: "Konto und Abgleich"; case .device: "Gerät"
        }
    }
}

/// Das Pult: alle Bereiche und jede Einstellung.
struct ConsoleScreen: View {
    @Environment(Conductor.self) private var c
    @State private var page: ConsolePage?
    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(module: .system, sub: c.nick.isEmpty ? "Alle Bereiche und Einstellungen" : c.nick, core: 84)
            ScrollView {
                VStack(spacing: 14) {
                    Panel(title: "Bereiche") {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            area(.mail, mailNote); area(.journal, note(c.journal.entries.count, "Eintrag", "Einträge"))
                            area(.memory, note(c.memory.graph.nodes.count, "Eintrag", "Einträge")); area(.documents, note(c.documents.documents.count, "Dokument", "Dokumente"))
                            area(.habits, note(c.habits.habits.count, "Streak", "Streaks")); area(.offline, NetGate.shared.offlineMode ? "Alles offline" : "Karten, Wissen, 112")
                            area(.orders, note(Autopilot.shared.orders.list.count, "Auftrag", "Aufträge")); area(.radio, "\(Autopilot.shared.radio.minutes) Min.")
                            area(.make, "Dateien, Minis")
                            area(.body, c.band.bpm.map { "Puls \($0)" } ?? "Puls, Schlaf")
                            area(.recorder, c.recorder.isOn ? "Läuft gerade" : note(c.recorder.recordings.count, "Aufnahme", "Aufnahmen"))
                            area(.cards, c.cards.due == 0 ? note(c.cards.decks.count, "Stapel", "Stapel") : "\(c.cards.due) fällig")
                        }
                    }
                    Panel(title: "Du") {
                        jack(.profile, c.dossier.title.isEmpty ? (c.nick.isEmpty ? "Ohne Namen" : c.nick) : c.dossier.title, !c.dossier.text.isEmpty)
                        if c.account.isConfigured { jack(.account, c.account.user?.name ?? "Ohne Konto", c.account.user != nil) }
                        jack(.data, c.sync.conflicts.isEmpty ? (c.backup.folderName == nil ? "Abgleich, Import, Sicherung" : "Wird gesichert") : "Slimely hat eine Frage", !c.sync.conflicts.isEmpty || c.backup.folderName != nil)
                        jack(.lock, ["Aus", "Privates", "Ganze App"][min(2, max(0, c.rig.lock))], c.rig.lock > 0)
                    }
                    Panel(title: "Denken") {
                        jack(.brain, c.brain.automatic ? "Automatisch" : c.brain.activeModelName, true)
                        jack(.packs, "Modelle, Stimmen, Sprachen")
                        jack(.store, c.extensions.activeSkill?.name ?? "Skills, Werkzeuge, MCP", c.extensions.activeSkill != nil)
                    }
                    Panel(title: "Slimely") {
                        jack(.watt, Self.bite(c.persona.bite), true)
                        jack(.voice, c.persona.speaks ? "Liest vor" : "Still", c.persona.speaks)
                        jack(.rights, rights)
                        Jack(title: "Kennenlernen", value: c.meet.answered == 0 ? "Noch nicht begonnen" : "\(c.meet.answered) Antworten", on: c.meet.answered > 0) { c.meeting = true }
                    }
                    Panel(title: "Gerät") {
                        jack(.look, c.theme.name, true); jack(.home, "\(c.rig.lines) Hinweise"); jack(.tube, "")
                        jack(.nudges, c.nudges.eventSoon || c.nudges.evening ? "An" : "Aus", c.nudges.eventSoon || c.nudges.evening)
                        jack(.links, links, c.links.todoistOn || c.links.githubOn || c.links.health != nil)
                        jack(.device, "\(Int((c.system.vitals.battery * 100).rounded())) %")
                    }
                }.padding(.horizontal, 16).padding(.bottom, 32)
            }.scrollIndicators(.hidden)
        }
        .onAppear { if let s = c.sheet { page = ConsolePage(rawValue: s) } }
        .sheet(item: $page) { ConsoleSheet(page: $0).environment(c).environment(\.accent, c.accent) }
    }
    static func bite(_ b: Int) -> String { switch b { case ...2: "Höflich"; case ...5: "Trocken"; case ...7: "Sarkastisch"; case 8, 9: "Beleidigend"; default: "Gnadenlos" } }
    private var mailNote: String { c.mail.signedIn ? note(c.mail.threads.filter(\.unread).count, "neue Mail", "neue Mails") : "Nicht verbunden" }
    private var rights: String { let n = [c.rig.mayRemind, c.rig.mayPlan, c.rig.mayScript].filter { $0 }.count; return n == 0 ? "Fragt immer" : "\(n) von 3 frei" }
    private var links: String { [c.links.health != nil ? "Health" : nil, c.links.todoistOn ? "Todoist" : nil, c.links.githubOn ? "GitHub" : nil].compactMap { $0 }.joined(separator: ", ") }
    private func note(_ n: Int, _ one: String, _ many: String) -> String { n == 0 ? "Leer" : n == 1 ? "1 \(one)" : "\(n) \(many)" }
    private func jack(_ p: ConsolePage, _ value: String, _ on: Bool = false) -> some View { Jack(title: p.title, value: value, on: on) { page = p } }
    private func area(_ m: Module, _ note: String) -> some View {
        Button { c.open(m) } label: {
            VStack(alignment: .leading, spacing: 2) { Text(m.title).font(.wide(17)).foregroundStyle(Ink.primary); Text(note).font(.small).foregroundStyle(Ink.secondary).lineLimit(1) }
                .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading).padding(.horizontal, 14)
                .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppDesign.calm ? Ink.field : .black.opacity(0.42)); RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LinearGradient(colors: AppDesign.calm ? [.clear, .clear] : [.black, Ink.primary.opacity(0.14)], startPoint: .top, endPoint: .bottom), lineWidth: 1) }
                .contentShape(Rectangle())
        }.buttonStyle(PressStyle())
    }
}

struct ConsoleSheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var page: ConsolePage
    @State private var erasing = false
    @State private var token = ""

    var body: some View {
        NavigationStack {
            Group {
                if page == .store { StoreScreen() } else {
                    ScrollView { VStack(alignment: .leading, spacing: 14) { content }.frame(maxWidth: .infinity, alignment: .leading).padding(16) }.scrollDismissesKeyboard(.interactively)
                }
            }
            .background(AppDesign.calm ? Ink.ground : Color(red: 0.035, green: 0.03, blue: 0.024))
            .navigationTitle(page.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .toggleStyle(.flip).modifier(Notices()).preferredColorScheme(AppDesign.calm ? nil : .dark)
    }
    private func percent(_ v: Double) -> String { v < 0.01 ? "Aus" : "\(Int((v * 100).rounded())) %" }

    @ViewBuilder private var content: some View {
        @Bindable var c = c
        @Bindable var brain = c.brain
        switch page {
        case .store: EmptyView()
        case .profile: ProfileRows()
        case .data: DataRows()
        case .lock:
            Panel(title: "Face ID", note: "Sperrt, sobald du Timely verlässt.") { Tuner(options: [(0, "Aus"), (1, "Privates"), (2, "Alles")], selection: Binding(get: { c.rig.lock }, set: { v in Task { @MainActor in if await c.unlock() { c.rig.lock = v } } })) }
            Text("Privates sind Tagebuch, Dokumente und Gedächtnis.").font(.small).foregroundStyle(Ink.secondary)
        case .brain:
            Panel { Toggle(isOn: $brain.automatic) { label("Automatisch wählen", "Kurzes erledigt Apple, Schweres das stärkste Modell, das du erlaubst.") } }
            BrainChoice().padding(.horizontal, 4)
        case .packs: PackShelf()
        case .watt:
            HStack(alignment: .bottom) { WattFigure(pose: c.persona.bite >= 8 ? .point : c.persona.bite >= 4 ? .smirk : .idle).frame(width: 150, height: 195); Text(sample).font(.ui(18)).lineSpacing(4).foregroundStyle(Ink.primary).padding(.bottom, 24).contentTransition(.opacity).animation(.quick, value: sample) }
            Panel(title: "Umgangston", note: "Ab 8 mit Schimpfwörtern. Geht es dir schlecht oder um einen Notfall, lässt er das sein.") {
                HStack(alignment: .top) {
                    Knob(title: "Biss", value: Binding(get: { Double(c.persona.bite) }, set: { c.persona.bite = Int($0) }), range: 0...10, size: 116) { "\(Int($0)), \(ConsoleScreen.bite(Int($0)).lowercased())" }
                    Knob(title: "Länge", value: Binding(get: { Double(c.persona.length) }, set: { c.persona.length = Int($0) }), range: 0...2, steps: 2, size: 116) { ["knapp", "normal", "ausführlich"][Int($0)] }
                }
            }
            Panel(title: "Eigene Vorgabe") {
                TextField("", text: Binding(get: { c.persona.custom }, set: { c.persona.custom = String($0.prefix(400)) }), prompt: Text("Zum Beispiel: Nenn mich Chef und rede vom Wetter").foregroundStyle(Ink.muted), axis: .vertical).font(.read).foregroundStyle(Ink.primary).lineLimit(3...8).padding(12).background(Ink.field, in: .rect(cornerRadius: 10))
            }
            Panel {
                Toggle("Figur anzeigen", isOn: $c.rig.watt)
                DatePicker("Dein Geburtstag", selection: Binding(get: { birthday }, set: { c.rig.birthday = String(DayKey.of($0).suffix(5)) }), displayedComponents: .date).font(.read).environment(\.locale, .de).frame(minHeight: 52)
                Text("Bleibt auf dem iPhone. Slimely braucht ihn für die Partymütze.").font(.small).foregroundStyle(Ink.secondary)
            }
        case .voice:
            Panel(title: "Stimme") {
                Toggle("Antworten vorlesen", isOn: $c.persona.speaks)
                if !WattVoicePack.shared.isReady { VoiceLoad().padding(.vertical, 8) }
                Toggle(isOn: $c.persona.radio) { label("Blubbern", "Zwei Blasen, bevor er spricht und wenn er fertig ist") }
                Picker("Stimme", selection: Binding(get: { c.speaker.voiceID ?? "" }, set: { c.speaker.voiceID = $0.isEmpty ? nil : $0; c.speaker.speak("Ich bin Slimely. So klinge ich also.") })) {
                    Text("Beste vorhandene").tag("")
                    ForEach(c.speaker.voices, id: \.id) { v in Text(v.name).tag(v.id) }
                }.pickerStyle(.navigationLink).font(.read).frame(minHeight: 52)
                ActionButton(title: "Probe hören") { c.speaker.speak("Hey, ich bin Slimely. Was hast du heute wieder vergessen?") }
            }
            Panel(title: "Klicks") {
                Toggle("Töne", isOn: Binding(get: { c.sounds.enabled }, set: { c.sounds.enabled = $0; c.rig.clicks = c.rig.clicks }))
                Knob(title: "Vibration", value: $c.rig.clicks, range: 0...1) { percent($0) }.padding(.top, 8)
            }
        case .look:
            Panel(title: "Frequenz") { Tuner(options: Theme.allCases.map { ($0, $0.name) }, selection: $c.theme) }
            Panel(title: "Kern") {
                HStack(alignment: .top) {
                    Knob(title: "Leuchten", value: $c.rig.look.glow, range: 0.4...1.8, steps: 14) { percent($0) }
                    Knob(title: "Funken", value: $c.rig.look.sparks, range: 0...2, steps: 10) { percent($0) }
                }
                HStack(alignment: .top) {
                    Knob(title: "Tempo", value: $c.rig.look.tempo, range: 0.2...2, steps: 9) { percent($0) }
                    Knob(title: "Dichte", value: $c.rig.look.density, range: 0.4...1.6, steps: 12) { percent($0) }
                }.padding(.top, 16)
            }
            Panel(title: "Wechselt von selbst") {
                Toggle(isOn: $c.rig.nightRed) { label("Nachts rot und dunkler", "22 bis 6 Uhr") }
                Toggle("Bei Fokus fast weiß", isOn: $c.rig.focusWhite)
                Toggle("Im Notfall rot", isOn: $c.rig.emergencyRed)
                Toggle("Startsequenz", isOn: $c.rig.intro)
                Toggle("Slimely grüßt beim Öffnen", isOn: $c.rig.greet)
            }
            Panel(title: "App-Symbol") { IconShelf() }
        case .home:
            Panel {
                Knob(title: "Hinweise unter dem Termin", value: Binding(get: { Double(c.rig.lines) }, set: { c.rig.lines = Int($0) }), range: 0...6, steps: 6) { "höchstens \(Int($0))" }
                Toggle("Wetter in der Kopfzeile", isOn: $c.rig.weather).padding(.top, 10)
            }
            ActionKeyPanel()
            Panel(title: "Beginnt mit") { Tuner(options: Module.pages.map { ($0.rawValue, $0.title) }, selection: $c.rig.startPage) }
        case .tube:
            Panel {
                HStack(alignment: .top) {
                    Knob(title: "Wölbung", value: $c.rig.tubeCurve, range: 0...2, steps: 8) { percent($0 / 2) }
                    Knob(title: "Schrift", value: Binding(get: { Double(c.rig.tubeText) }, set: { c.rig.tubeText = Int($0) }), range: 0...2, steps: 2) { ["klein", "mittel", "groß"][Int($0)] }
                }
            }
        case .rights:
            Panel(title: "Ohne Nachfrage", note: "Senden und Löschen macht er nie allein.") {
                Toggle("Erinnerungen anlegen", isOn: $c.rig.mayRemind)
                Toggle(isOn: $c.rig.mayPlan) { label("Termine eintragen", "Nur wenn sich nichts überschneidet") }
                Toggle(isOn: $c.rig.maySort) { label("Post einsortieren", "Legt Ordner an und räumt Unwichtiges weg") }
                Toggle(isOn: $c.rig.mayScript) { label("Skripte in Linux ausführen", "Verschiebt oder löscht ein Skript etwas, fragt er trotzdem") }
            }
            Panel {
                Toggle("Aus dem Tagebuch lernen", isOn: $c.learns)
                ActionButton(title: "Gedächtnis leeren") { erasing = true }
                    .confirmationDialog(c.sync.enabled ? "Alle Einträge im Gedächtnis löschen, auch auf deinen anderen Geräten?" : "Alle Einträge im Gedächtnis löschen?", isPresented: $erasing, titleVisibility: .visible) { Button("Alles löschen", role: .destructive) { c.memory.eraseAll() } }
            }
        case .nudges:
            Panel(title: "Slimely meldet sich") {
                Toggle("Termin beginnt gleich", isOn: allowed(\.eventSoon))
                Toggle("Du schiebst etwas vor dir her", isOn: allowed(\.postponed))
                Toggle("Ein Streak droht zu reißen", isOn: allowed(\.streaks))
                Toggle("Abends eine Frage zum Tag", isOn: allowed(\.evening))
                if c.nudges.evening { clock("Uhrzeit", Binding(get: { c.nudges.eveningMinutes }, set: { c.nudges.eveningMinutes = $0; Task { await c.replan() } })) }
            }
            LimitPanel()
            Panel(title: "Morgenlage", note: "Ist jetzt ein Dauerauftrag, zusammen mit allem, was Slimely von selbst macht.") { Jack(title: "Daueraufträge", value: "Öffnen") { dismiss(); Autopilot.shared.tab = .orders; c.open(.orders) } }
            Panel(title: "Sperrbildschirm") { Toggle(isOn: Binding(get: { Island.enabled }, set: { Island.enabled = $0; Task { await Island.update(events: c.agenda.events) } })) { label("Nächster Termin mit Countdown", "Auch in der Dynamic Island. Geht nur, wenn deine Installation Erweiterungen erlaubt.") } }
        case .links: LinkRows()
        case .account:
            Panel { AccountRows() }
        case .device:
            if AppDesign.calm { Panel(title: "App-Symbol") { IconShelf() } }
            Gauges(v: c.system.vitals)
            Text("Wetterdaten: Open-Meteo.com").font(.small).foregroundStyle(Ink.muted).padding(.top, 12)
        }
    }
    private func label(_ t: String, _ note: String) -> some View { VStack(alignment: .leading, spacing: 2) { Text(t); Text(note).font(.small).foregroundStyle(Ink.secondary) }.padding(.vertical, 6) }
    private var birthday: Date {
        let p = c.rig.birthday.split(separator: "-").compactMap { Int($0) }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: 2000, month: p.first ?? 1, day: p.last ?? 1)) ?? Date()
    }
    private var sample: String { Watt.sample(bite: c.persona.bite) }
    private func allowed(_ k: ReferenceWritableKeyPath<Nudges, Bool>) -> Binding<Bool> {
        Binding(get: { c.nudges[keyPath: k] }, set: { on in
            Task { @MainActor in
                if on, await !Notifier.allow() { c.say("Erlaube Mitteilungen in den iOS-Einstellungen unter Timely."); return }
                c.nudges[keyPath: k] = on; await c.replan()
            }
        })
    }
    private func clock(_ t: String, _ m: Binding<Int>) -> some View {
        DatePicker(t, selection: Binding(get: { Calendar.current.date(bySettingHour: m.wrappedValue / 60, minute: m.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
                                         set: { let f = Calendar.current.dateComponents([.hour, .minute], from: $0); m.wrappedValue = (f.hour ?? 7) * 60 + (f.minute ?? 0) }), displayedComponents: .hourAndMinute).font(.read).environment(\.locale, .de).frame(minHeight: 52)
    }
}

/// Alles zum Laden an einem Ort: Sprachmodelle, Zuhören, Stimmen, Übersetzung.
struct PackShelf: View {
    @Environment(Conductor.self) private var c
    @Environment(\.openURL) private var openURL
    @State private var kind = PackKind.language
    var body: some View {
        VStack(spacing: 14) {
            Panel { Tuner(options: PackKind.allCases.map { ($0, name($0)) }, selection: $kind) }
            Panel(title: name(kind), note: hint) {
                ForEach(c.packs.packs.filter { $0.kind == kind }) { p in row(p) }
            }
            if kind == .language { BenchPanel() }
        }
        .translationPackLoader(c.packs)
        .task { await c.packs.refresh() }
    }
    private func name(_ k: PackKind) -> String { switch k { case .language: "Denken"; case .listening: "Zuhören"; case .voice: "Stimmen"; case .translation: "Sprachen" } }
    private var hint: String {
        switch kind {
        case .language: "Laufen ganz auf dem iPhone. Lass Timely beim Laden offen."
        case .listening: "Wandelt Gesprochenes ohne Netz in Text um."
        case .voice: "Slimelys Stimme lädst du hier. Weitere lädt iOS selbst, in den Einstellungen unter Bedienungshilfen."
        case .translation: "Übersetzen ohne Netz."
        }
    }
    @ViewBuilder private func row(_ p: Pack) -> some View {
        let s = c.packs.state(p)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Lamp(on: s == .active || (s == .ready && p.kind != .language))
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).font(.ui(17, .medium)).foregroundStyle(Ink.primary)
                    Text((p.sizeGB > 0 ? "\(p.sizeGB.formatted(.number.locale(.de).precision(.fractionLength(1)))) GB. " : "") + p.detail).font(.small).foregroundStyle(Ink.secondary)
                }
                Spacer(minLength: 8)
                switch s {
                case .absent, .failed:
                    ActionButton(title: p.managedByIOS && p.kind == .voice ? "Öffnen" : "Laden") {
                        if p.managedByIOS, p.kind == .voice { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } } else { Task { await c.packs.load(p) } }
                    }
                case .loading: if p.kind == .voice { ActionButton(title: "Anhalten") { c.packs.cancelLoad(p) } }
                case .ready: ActionButton(title: "Nutzen") { c.packs.use(p) }
                case .active: Text("Aktiv").font(.small).foregroundStyle(c.accent)
                }
            }
            if case .loading(let f) = s { Meter(fraction: f) }
            if case .failed(let why) = s { Text(why).font(.small).foregroundStyle(Ink.warn) }
        }
        .padding(.vertical, 12).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
        .contextMenu { if s == .ready || s == .active, !p.managedByIOS { Button("Vom iPhone löschen", role: .destructive) { do { try c.packs.remove(p) } catch { c.say(error.localizedDescription) } } } }
    }
}

struct LinkRows: View {
    @Environment(Conductor.self) private var c
    @State private var todoist = ""
    @State private var github = ""
    @State private var working = false
    var body: some View {
        VStack(spacing: 14) {
            RelayPanel()
            Panel(title: "Apple Health", note: c.links.healthProblem ?? "Schritte, Schlaf und Trainings. Wird nur gelesen.") {
                if c.links.health == nil { ActionButton(title: "Verbinden", filled: true) { run { await c.links.connectHealth() } } } else { Text("Verbunden").font(.read).foregroundStyle(c.accent) }
            }
            Panel(title: "Geburtstage", note: "Aus deinen Kontakten. Bleiben auf dem iPhone.") {
                if c.links.birthdays.isEmpty { ActionButton(title: "Kontakte erlauben") { run { try await c.links.connectContacts() } } }
                else { ForEach(c.links.birthdays.prefix(5)) { b in HStack { Text(b.name).foregroundStyle(Ink.primary); Spacer(); Text(b.next.formatted(.dateTime.locale(.de).day().month(.wide))).foregroundStyle(Ink.secondary) }.font(.read).frame(minHeight: 40) } }
            }
            Panel(title: "Todoist", note: c.links.todoistOn ? "\(c.links.todos.count) offene Aufgaben" : "Den Schlüssel findest du in Todoist unter Einstellungen, Integrationen, Entwickler.") {
                if c.links.todoistOn { ActionButton(title: "Trennen") { c.links.disconnect(todoist: true, github: false) } }
                else { key($todoist) { try await c.links.connectTodoist(token: todoist); todoist = "" } }
            }
            Panel(title: "GitHub", note: c.links.githubOn ? nil : "Ein fein abgestufter Schlüssel mit Leserecht für Actions reicht.") {
                if c.links.githubOn {
                    ForEach(c.links.repos.prefix(8)) { r in if let u = URL(string: r.url) { Link(destination: u) { HStack(spacing: 12) { Lamp(on: true, color: r.state == "success" ? .green : r.state == "failure" ? .red : nil); Text(r.name).foregroundStyle(Ink.primary).lineLimit(1); Spacer(); Text(r.run).foregroundStyle(Ink.secondary).lineLimit(1) }.font(.read).frame(minHeight: 44) } } }
                    ActionButton(title: "Trennen") { c.links.disconnect(todoist: false, github: true) }
                } else { key($github) { try await c.links.connectGitHub(token: github); github = "" } }
            }
            if working { ProgressView() }
        }
    }
    private func key(_ t: Binding<String>, _ go: @escaping @MainActor () async throws -> Void) -> some View {
        HStack(spacing: 8) {
            SecureField("", text: t, prompt: Text("Schlüssel").foregroundStyle(Ink.muted)).font(.read).foregroundStyle(Ink.primary).padding(.horizontal, 14).frame(minHeight: 48).background(Ink.field, in: .rect(cornerRadius: 12))
            ActionButton(title: "Verbinden", filled: true) { run(go) }.disabled(t.wrappedValue.isEmpty || working)
        }
    }
    private func run(_ work: @escaping @MainActor () async throws -> Void) { working = true; Task { @MainActor in do { try await work() } catch { c.say(error.localizedDescription) }; working = false } }
}

struct IconShelf: View {
    @Environment(Conductor.self) private var c
    private let icons = [("AppIcon", "Slimely"), ("IconMuetze", "Mit Mütze"), ("IconNacht", "Schläft")]
    var body: some View {
        HStack(spacing: 12) {
            ForEach(icons, id: \.0) { id, name in
                let on = c.rig.icon == id
                Button {
                    UIApplication.shared.setAlternateIconName(id == "AppIcon" ? nil : id) { error in Task { @MainActor in if error == nil { c.rig.icon = id } else { c.say("iOS hat das Symbol nicht gewechselt.") } } }
                } label: {
                    VStack(spacing: 6) {
                        Image(id + "Vorschau").resizable().aspectRatio(1, contentMode: .fit).clipShape(.rect(cornerRadius: 16)).overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? c.accent : Ink.line, lineWidth: on ? 2 : 1) }
                        Text(name).font(.ui(14, on ? .semibold : .regular)).foregroundStyle(on ? Ink.primary : Ink.secondary)
                    }
                }.buttonStyle(PressStyle()).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Vier echte Messwerte als große Zahlen mit Skala darunter.
struct Gauges: View {
    @Environment(\.accent) private var accent
    var v: Vitals
    private let warm = Ink.warn
    var body: some View {
        VStack(spacing: 20) {
            line("Akku", "\(Int((v.battery * 100).rounded()))", "%", v.battery, v.charging ? "lädt" : v.lowPower ? "Stromsparmodus" : "", warn: v.battery < 0.2 && !v.charging, 0)
            line("Speicher frei", v.storageFree.formatted(.number.locale(.de).precision(.fractionLength(0))), "GB", v.storageUsedFraction, "\(Int(v.storageUsedFraction * 100)) % belegt", warn: v.storageUsedFraction > 0.92, 1)
            line("Arbeitsspeicher", v.memoryUsed.formatted(.number.locale(.de).precision(.fractionLength(0))), "MB", v.memoryFraction, "von Timely benutzt", warn: v.memoryFraction > 0.85, 2)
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
                g.fill(Path(CGRect(x: CGFloat(i) * step, y: s.height - h, width: 2, height: h)), with: .color(on ? color : Ink.primary.opacity(0.18)))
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
                HStack(spacing: 12) {
                    ActionButton(title: "Abmelden") { Task { await c.account.signOut() } }
                    Button("Konto löschen", role: .destructive) { asking = true }.frame(minHeight: 44)
                }
            } else {
                Text("Du nutzt Timely ohne Konto.").font(.read).foregroundStyle(Ink.secondary)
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
    @State private var scanning = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { c.sync.enabled }, set: { on in
                if on { c.sync.enabled = true; showing = true } else { stopping = true }
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Geräte abgleichen").font(.read).foregroundStyle(Ink.primary)
                    Text("Wird auf dem iPhone verschlüsselt, bevor es zum Server geht.").font(.small).foregroundStyle(Ink.secondary)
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
            case .failed(let why): Text(why).font(.small).foregroundStyle(Ink.warn)
            case .needsCode:
                Text("Zu diesem Konto gibt es schon Daten. Gib den Code von deinem anderen Gerät ein.").font(.small).foregroundStyle(Ink.secondary)
                TextField("", text: $code, prompt: Text("Wiederherstellungscode").foregroundStyle(Ink.muted)).textInputAutocapitalization(.characters).autocorrectionDisabled().font(.system(size: 15, design: .monospaced))
                    .padding(12).background { Plate(cut: 8).fill(Ink.primary.opacity(0.07)) }
                HStack(spacing: 12) {
                    if CodeScanner.works { ActionButton(title: "QR-Code scannen", filled: true) { scanning = true } }
                    ActionButton(title: "Übernehmen") { attempt { try await c.sync.enterCode(code); code = "" } }.disabled(code.isEmpty)
                }.sheet(isPresented: $scanning) { CodeScanner { t in scanning = false; attempt { try await c.sync.enterCode(t); c.sounds.play(.done) } }.ignoresSafeArea() }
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
                    Text(secret).font(.system(size: 16, weight: .medium, design: .monospaced)).foregroundStyle(Ink.primary).textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading).background { Plate(cut: 8).fill(Ink.primary.opacity(0.07)) }.privacySensitive()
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
