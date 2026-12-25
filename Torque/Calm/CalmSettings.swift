import SwiftUI
import TorqueCore

/// Einstellungen wie in iOS. Das alte Pult steckt dahinter, jede Zeile öffnet dieselben Seiten.
struct CalmSettings: View {
    @Environment(Conductor.self) private var c
    @State private var page: ConsolePage?
    @State private var quiet = false
    @State private var asking = false
    private let areas: [Module] = [.mail, .radio, .orders, .offline, .documents, .memory, .cards, .recorder, .terminal, .make, .focus]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Einstellungen").font(.ui(28, .semibold)).foregroundStyle(Ink.primary).padding(.top, 14)
                Group2("Design", foot: "„Kern“ ist das alte Design mit Energiekern und Funkgerät.") {
                    choice("Ruhig", c.calm) {}; Line(); choice("Kern", !c.calm) { c.pop = nil; Task { try? await Task.sleep(for: .milliseconds(450)); c.calm = false } }
                }
                Group2("Slimely") {
                    ValueRow(title: "Anziehen", value: "Level \(Streaks.shared.level.level)") { c.pop = .wardrobe }
                    ValueRow(title: "Ton", value: ConsoleScreen.bite(c.persona.bite).lowercased()) { page = .watt }
                    ValueRow(title: "Stimme", value: c.persona.speaks ? "liest vor" : "still") { page = .voice }
                    ValueRow(title: "Kennenlernen", value: c.meet.answered == 0 ? "" : "\(c.meet.answered) Antworten") { c.pop = nil; c.meeting = true }
                    ValueRow(title: "Ohne Nachfrage", value: "", last: true) { page = .rights }
                }
                Group2("Tag und Nacht") {
                    ValueRow(title: "Wecker", value: Waker.shared.next()?.clock ?? "aus") { c.pop = .alarm }
                    ValueRow(title: "Ruhezeiten", value: Quiet.shared.rules.isEmpty ? "keine" : Quiet.shared.rules.map(\.name).joined(separator: ", ")) { quiet = true }
                    Toggle("Merken, wenn ich schlafe", isOn: Binding(get: { SleepGuard.shared.enabled }, set: { SleepGuard.shared.enabled = $0 })).font(.read).tint(Tint.green).frame(minHeight: 50); Line()
                    Toggle("Abends nach dem Tag fragen", isOn: Binding(get: { Logbook.shared.asks }, set: { Logbook.shared.asks = $0 })).font(.read).tint(Tint.green).frame(minHeight: 50); Line()
                    if Logbook.shared.asks { ClockPicker(title: "Uhrzeit", minute: Binding(get: { Logbook.shared.minute }, set: { Logbook.shared.minute = $0 })); Line() }
                    ValueRow(title: "Mitteilungen", last: true) { page = .nudges }
                }
                Group2("KI", foot: c.brain.isConnected(.gemini) ? "Kleines geht an das kleine Gemini, Briefing und Logbuch an das große. Google setzt das Kontingent morgens gegen neun zurück." : "Am schlauesten ist Slimely mit einem kostenlosen Schlüssel von Google, erhältlich auf aistudio.google.com ab 18 Jahren.") {
                    ValueRow(title: "Wer antwortet", value: c.brain.automatic ? "automatisch" : c.brain.activeModelName) { page = .brain }
                    if c.brain.isConnected(.gemini) {
                        Toggle("Gemini von selbst aufteilen", isOn: Binding(get: { CloudTier.split }, set: { CloudTier.split = $0; c.persona = c.persona })).font(.read).tint(Tint.green).frame(minHeight: 50); Line()
                        ForEach(CloudMeter.shared.rows, id: \.model) { r in ValueRow(title: r.model, value: r.empty ? "\(r.count) heute, leer" : "\(r.count) heute") }
                    }
                    ValueRow(title: "Downloads", last: true) { page = .packs }
                }
                Group2("Plan", foot: Planbook.shared.owns ? "Dein Plan lebt in Timely. In Kalender und Todoist wurde nichts gelöscht." : "Timely schaut noch in den Kalender von iOS.") {
                    ValueRow(title: Planbook.shared.owns ? "Noch einmal einlesen" : "Plan umziehen") { c.pop = .move }
                    if Planbook.shared.owns { ValueRow(title: "Zurück zum iOS-Kalender") { asking = true } }
                    ValueRow(title: "Verbindungen", last: true) { page = .links }
                }.confirmationDialog("Wieder den Kalender von iOS benutzen? Dein Plan in Timely bleibt liegen.", isPresented: $asking, titleVisibility: .visible) { Button("Kalender von iOS benutzen") { Planbook.shared.release() } }
                Group2("Öffnen") {
                    let shown = areas.filter { c.shows($0) }
                    ValueRow(title: "Briefing") { c.pop = .brief }
                    ValueRow(title: "Videos für dich", last: shown.isEmpty) { c.pop = .videos }
                    ForEach(shown) { m in ValueRow(title: m.title, last: m == shown.last) { c.pop = nil; c.open(m) } }
                }
                Group2("Bereiche", foot: "Was aus ist, verschwindet überall. Gelöscht wird nichts.") {
                    ForEach(areas) { m in
                        Toggle(m.title, isOn: Binding(get: { c.shows(m) }, set: { if $0 { c.hidden.remove(m.rawValue) } else { c.hidden.insert(m.rawValue) } })).font(.read).tint(Tint.green).frame(minHeight: 50)
                        if m != areas.last { Line() }
                    }
                }
                Group2("Du") {
                    ValueRow(title: "Profil", value: c.nick) { page = .profile }
                    if c.account.isConfigured { ValueRow(title: "Konto und Abgleich", value: c.account.user?.name ?? "") { page = .account } }
                    ValueRow(title: "Sicherung und Import") { page = .data }
                    ValueRow(title: "Sperre", value: ["aus", "Privates", "ganze App"][min(2, max(0, c.rig.lock))]) { page = .lock }
                    ValueRow(title: "App-Symbol und Gerät", last: true) { page = .device }
                }
            }.padding(20)
        }
        .onAppear { if let s = c.sheet, let p = ConsolePage(rawValue: s) { c.sheet = nil; page = p } }
        .sheet(item: $page) { ConsoleSheet(page: $0).environment(c).environment(\.accent, c.accent) }
        .sheet(isPresented: $quiet) { QuietPage() }
    }
    private func choice(_ t: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { HStack { Text(t).font(.read).foregroundStyle(Ink.primary); Spacer(); if on { Image(systemName: "checkmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(Tint.blue) } }.frame(minHeight: 50).contentShape(Rectangle()) }.buttonStyle(PressStyle()).accessibilityAddTraits(on ? .isSelected : [])
    }
}
/// Zeiten, in denen nichts kommt
private struct QuietPage: View {
    @State private var q = Quiet.shared
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Ruhezeiten").font(.ui(28, .semibold)).foregroundStyle(Ink.primary).padding(.top, 14)
                Text("Was hineinfällt, kommt danach. Wecker und Aufträge, denen du selbst eine Uhrzeit gegeben hast, kommen trotzdem.").font(.read).foregroundStyle(Ink.secondary)
                Group2 { Toggle("Während Schule und Unterricht", isOn: $q.lessons).font(.read).tint(Tint.green).frame(minHeight: 50) }
                ForEach($q.rules) { $r in
                    Group2 {
                        HStack { TextField("", text: $r.name).font(.ui(17, .medium)).foregroundStyle(Ink.primary); Button { let id = r.id; afterTyping { q.rules.removeAll { $0.id == id } } } label: { Image(systemName: "minus.circle").foregroundStyle(Tint.red).frame(width: 44, height: 44) }.accessibilityLabel("\(r.name) löschen") }; Line()
                        DayPicker(days: Binding(get: { Set(r.weekdays) }, set: { r.weekdays = $0.sorted() }), color: Tint.night); Line()
                        ClockPicker(title: "Von", minute: $r.from); Line(); ClockPicker(title: "Bis", minute: $r.to)
                    }
                }
                WordKey("Ruhezeit dazu", Tint.night) { q.rules.append(QuietRule(name: "Ruhe", weekdays: Array(1...5), from: 480, to: 780)) }
            }.padding(20)
        }.presentationBackground(Ink.sheet).presentationDragIndicator(.visible)
    }
}
