import SwiftUI
import TorqueCore

/// Einstellungen wie in iOS. Alles hier versteht Slimely auch als Satz.
struct CalmSettings: View {
    @Environment(Conductor.self) private var c
    @State private var page: ConsolePage?
    @State private var quiet = false
    @State private var asking = false
    private let areas: [Module] = [.mail, .radio, .orders, .offline, .documents, .memory, .cards, .recorder, .make, .focus]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Einstellungen").font(.ui(28, .semibold)).foregroundStyle(Ink.primary).padding(.top, 14)
                Group2("Aussehen", foot: "Geht auch gesprochen: „Mach den Dark Mode an“ oder „aus“.") {
                    HStack(spacing: 10) {
                        ForEach([Look.light, .dark, .system], id: \.self) { l in LookCard(look: l, on: c.look == l) { withAnimation(.quick) { c.look = l } } }
                    }.padding(.vertical, 14)
                }
                Group2("Slimely") {
                    ValueRow(title: "Anziehen", value: "Level \(Streaks.shared.level.level)") { c.pop = .wardrobe }
                    ValueRow(title: "Ton", value: ConsoleSheet.bite(c.persona.bite).lowercased()) { page = .watt }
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
                    ValueRow(title: "Mitteilungen") { page = .nudges }
                    ValueRow(title: "Aktionstaste", value: ActionTarget.chosen.name, last: true) { page = .key }
                }
                Group2("KI", foot: c.brain.isConnected(.gemini) ? "Kleines geht an das kleine Gemini, Briefing und Logbuch an das große. Google setzt das Kontingent morgens gegen neun zurück." : "Am schlauesten ist Slimely mit einem kostenlosen Schlüssel von Google, erhältlich auf aistudio.google.com ab 18 Jahren.") {
                    ValueRow(title: "Wer antwortet", value: c.brain.automatic ? "automatisch" : c.brain.activeModelName) { page = .brain }
                    if c.brain.isConnected(.gemini) {
                        Toggle("Gemini von selbst aufteilen", isOn: Binding(get: { CloudTier.split }, set: { CloudTier.split = $0; c.persona = c.persona })).font(.read).tint(Tint.green).frame(minHeight: 50); Line()
                        ForEach(CloudMeter.shared.rows, id: \.model) { r in ValueRow(title: r.model, value: r.empty ? "\(r.count) heute, leer" : "\(r.count) heute") }
                    }
                    Toggle("In Wikipedia nachschlagen", isOn: Binding(get: { c.extensions.looksUp }, set: { c.extensions.looksUp = $0 })).font(.read).tint(Tint.green).frame(minHeight: 50); Line()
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
}
/// Kleines Bild der App in Hell, Dunkel oder beidem
private struct LookCard: View {
    var look: Look, on: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    if look == .system { HStack(spacing: 0) { page(false); page(true) } } else { page(look == .dark) }
                }
                .frame(height: 76).clipShape(.rect(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Tint.blue : Ink.line, lineWidth: on ? 2.5 : 1) }
                Text(look.name).font(.ui(15, on ? .semibold : .regular)).foregroundStyle(on ? Ink.primary : Ink.secondary)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(PressStyle()).accessibilityLabel(look.name).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func page(_ dark: Bool) -> some View {
        let ink = dark ? Color(hex: 0xF2F2F4) : Color(hex: 0x1B1B1D)
        return VStack(alignment: .leading, spacing: 5) {
            Capsule().fill(ink).frame(width: 30, height: 5)
            Capsule().fill(ink.opacity(0.35)).frame(width: 42, height: 3)
            RoundedRectangle(cornerRadius: 3).fill(Color(hex: dark ? 0x3F74DB : 0x2B5FD0)).frame(height: 12).padding(.top, 3)
            RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x2F8F5B)).frame(height: 12)
        }.padding(9).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(dark ? Color.black : .white)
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
