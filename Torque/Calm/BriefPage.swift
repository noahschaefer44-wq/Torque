import SwiftUI
import TorqueCore
import UniformTypeIdentifiers

/// Eine Seite zum Lesen, wie eine kleine Zeitung ohne Kästen.
struct BriefPage: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var tuning = false
    private var d: BriefDesk { .shared }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack { RoundKey(icon: "xmark", label: "Schließen") { dismiss() }; Spacer(); WordKey("Anpassen", Tint.orange) { tuning = true } }
                HStack(alignment: .bottom) { Text(hello).font(.ui(32, .semibold)).lineSpacing(-2).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader); Spacer(minLength: 8); SlimeKey(size: 76) }.padding(.top, 12).padding(.bottom, 16)
                ForEach(d.wishes.shown) { part($0) }
                if let n = d.note { Text(n).font(.small).foregroundStyle(Ink.secondary).padding(.top, 8) }
                if !d.writing { WordKey("Neu schreiben", Tint.orange) { Task { await d.write(again: true) } }.padding(.top, 8) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
        .scrollIndicators(.hidden)
        .task { await c.system.refreshWeather(); await d.write(); await MediaDesk.shared.refresh() }
        .sheet(isPresented: $tuning) { BriefTuning().environment(c) }
    }
    private var hello: String {
        let h = Calendar.current.component(.hour, from: Date()), hi = h < 11 ? "Moin" : h < 18 ? "Hallo" : "Guten Abend"
        guard let w = c.system.weather else { return "\(hi)\(c.nick.isEmpty ? "" : " \(c.nick)")" }
        return "\(hi).\n\(Int(w.temperature.rounded())) Grad, \(w.text.prefix(1).lowercased() + w.text.dropFirst())"
    }
    private func para(_ head: String, _ text: String, source: String = "", link: String = "") -> some View {
        var a = AttributedString(head.isEmpty ? "" : head + " "); a.font = .ui(17, .semibold); a.foregroundColor = Ink.primary
        var b = AttributedString(text); b.foregroundColor = Ink.primary
        var out = a + b
        if !source.isEmpty { var s = AttributedString("  " + source); s.font = .ui(15); s.foregroundColor = Ink.secondary; if let u = URL(string: link), ["https", "http"].contains(u.scheme ?? "") { s.link = u }; out += s }
        return Text(out).font(.read).lineSpacing(3).tint(Ink.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 13)
    }
    @ViewBuilder private func part(_ p: BriefDesk.Part) -> some View {
        switch p {
        case .news:
            if let b = d.brief, !b.items.isEmpty { ForEach(b.items, id: \.self) { i in para(i.head.isEmpty || i.head.hasSuffix(".") ? i.head : i.head + ".", i.text, source: i.source, link: i.link) } }
            else if d.writing { HStack(spacing: 10) { ProgressView(); Text("Ich lese gerade die Nachrichten.").font(.read).foregroundStyle(Ink.secondary) }.padding(.bottom, 13) }
        case .talk:
            if let b = d.brief, !b.talk.isEmpty { VStack(alignment: .leading, spacing: 4) { Line().padding(.bottom, 10); Text("Heute kannst du mitreden bei: \(b.talkTitle)").font(.ui(20, .semibold)).foregroundStyle(Tint.orange).fixedSize(horizontal: false, vertical: true); Text(b.talk).font(.read).lineSpacing(3).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true); Line().padding(.top, 10) }.padding(.bottom, 13) }
        case .sleep:
            if let n = c.body.last { para("Schlaf.", "\(WattCoach.hours(n.asleep)), von \(n.start.clock) bis \(n.end.clock)." + (c.body.recovery.map { $0.level == .good ? " Du bist erholt." : $0.level == .fair ? " Geht so." : " Mach heute langsam." } ?? "")) }
        case .plan:
            let rows = DayRow.list(Date(), c).filter { !$0.done && !$0.late && $0.minute != nil }
            para("Heute.", rows.isEmpty ? "Nichts mit Uhrzeit." : rows.prefix(7).map { "\(clockText($0.minute ?? 0)) \($0.title)" }.joined(separator: ", ") + ".")
        case .late:
            let late = DayRow.list(Date(), c).filter(\.late)
            if !late.isEmpty { para("Liegt noch.", late.prefix(5).map(\.title).joined(separator: ", ") + ".") }
        case .streaks:
            let best = c.habits.habits.map { ($0.title, Streaks.shared.run($0)) }.filter { $0.1 > 1 }.sorted { $0.1 > $1.1 }.prefix(3)
            if !best.isEmpty { para("Streaks.", best.map { "\($0.0) \($0.1)" }.joined(separator: ", ") + (Streaks.shared.toReward == 0 ? ". \(Streaks.shared.reward.name) hast du dir verdient." : ". Noch \(Streaks.shared.toReward) gute Tage bis: \(Streaks.shared.reward.name).")) }
        case .videos:
            if let v = MediaDesk.shared.videos.first { HStack { para("Neu bei \(v.channel).", v.title, source: "YouTube", link: "https://www.youtube.com/watch?v=\(v.id)"); Spacer(minLength: 0) }; WordKey("Mehr Videos", Tint.orange) { c.pop = .videos }.padding(.top, -14) }
        case .line:
            if let l = d.brief?.line, !l.isEmpty { Text(l).font(.ui(20)).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 6) }
        }
    }
}
private struct BriefTuning: View {
    @Environment(\.dismiss) private var dismiss
    @State private var w = BriefDesk.shared.wishes
    @State private var topic = ""
    @State private var feed = ""
    var body: some View {
        NavigationStack {
            List {
                Section("Was drinsteht, Reihenfolge ziehen") {
                    ForEach(w.parts) { p in Toggle(p.name, isOn: Binding(get: { !w.off.contains(p) }, set: { if $0 { w.off.remove(p) } else { w.off.insert(p) } })).tint(Tint.green) }.onMove { w.parts.move(fromOffsets: $0, toOffset: $1) }
                }
                Section { ForEach(w.topics, id: \.self) { Text($0) }.onDelete { w.topics.remove(atOffsets: $0) }; TextField("Thema dazu, etwa Bundeswehr", text: $topic).onSubmit { add() }
                    ForEach(MediaDesk.shared.taste.topics.filter { !w.topics.contains($0) }.prefix(5), id: \.self) { t in Button("\(t) dazu") { w.topics.append(t) }.foregroundStyle(Tint.blue) }
                } header: { Text("Themen") }
                Section { TextField("Mehr Augsburg, weniger Börse", text: $w.note, axis: .vertical) } header: { Text("Wunsch an Slimely") }
                Section { ForEach(w.feeds, id: \.self) { Text($0).font(.ui(14)).lineLimit(1) }.onDelete { w.feeds.remove(atOffsets: $0) }; TextField("https://… (RSS)", text: $feed).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit { addFeed() } } header: { Text("Quellen") } footer: { Text("Dazu kommen immer die Tagesschau und Presse Augsburg.") }
            }
            .font(.read).environment(\.editMode, .constant(.active)).scrollContentBackground(.hidden).background(Ink.ground)
            .navigationTitle("Briefing").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { add(); addFeed(); BriefDesk.shared.wishes = w; dismiss() } } }
        }
    }
    private func add() { let t = topic.trimmingCharacters(in: .whitespaces); if !t.isEmpty, !w.topics.contains(t) { w.topics.append(t) }; topic = "" }
    private func addFeed() { let t = feed.trimmingCharacters(in: .whitespaces); if t.hasPrefix("https://"), URL(string: t) != nil, !w.feeds.contains(t) { w.feeds.append(t) }; feed = "" }
}

/// Was du gern schaust, und Neues davon
struct VideoPage: View {
    @Environment(Conductor.self) private var c
    @Environment(\.openURL) private var openURL
    @State private var picking = false
    @State private var asking = false
    private var m: MediaDesk { .shared }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Videos für dich").font(.ui(32, .semibold)).foregroundStyle(Ink.primary).padding(.top, 14)
                if m.working { HStack(spacing: 10) { ProgressView(); Text("Ich schau mir deinen Verlauf an.").font(.read).foregroundStyle(Ink.secondary) } }
                if let p = m.problem { Text(p).font(.read).foregroundStyle(Tint.red) }
                if !m.taste.summary.isEmpty { Text(m.taste.summary).font(.read).lineSpacing(3).foregroundStyle(Ink.primary) }
                if m.taste.titles.isEmpty, m.taste.tiktoks.isEmpty {
                    Text("Exportiere bei Google Takeout nur YouTube, darin nur den Verlauf, Format JSON. Bei TikTok unter Einstellungen, Konto, Daten herunterladen, ebenfalls JSON. Nachrichten und Chats aus der TikTok-Datei liest Timely nicht.").font(.read).foregroundStyle(Ink.secondary)
                }
                HStack(spacing: 24) { WordKey("Datei einlesen", Tint.orange) { picking = true }; if m.taste.read != nil { WordKey("Vergessen", Tint.red) { asking = true } } }
                    .confirmationDialog("Alles Eingelesene löschen?", isPresented: $asking, titleVisibility: .visible) { Button("Löschen", role: .destructive) { m.forget() } }
                if !m.taste.topics.isEmpty {
                    Text("Auf Deutsch suchen").font(.ui(15, .semibold)).foregroundStyle(Ink.secondary)
                    ForEach(m.taste.topics, id: \.self) { t in ValueRow(title: t) { var u = URLComponents(string: "https://www.youtube.com/results"); u?.queryItems = [URLQueryItem(name: "search_query", value: t + " deutsch")]; if let url = u?.url { openURL(url) } } }
                }
                if !m.videos.isEmpty { Text("Neu von deinen Kanälen").font(.ui(15, .semibold)).foregroundStyle(Ink.secondary).padding(.top, 6) }
                ForEach(m.videos) { v in
                    Button { if let u = URL(string: "https://www.youtube.com/watch?v=\(v.id)") { openURL(u) } } label: {
                        VStack(alignment: .leading, spacing: 1) { Text(v.title).font(.read).foregroundStyle(Ink.primary).multilineTextAlignment(.leading); Text([v.channel, v.date?.formatted(.relative(presentation: .named).locale(.de)) ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")).font(.small).foregroundStyle(Ink.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6).contentShape(Rectangle())
                    }.buttonStyle(PressStyle())
                    Line()
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
        .task { await m.refresh() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .plainText]) { r in if case .success(let u) = r { Task { await m.take(u) } } }
    }
}

/// Umzug: einmal alles aus Kalender, Erinnerungen und Todoist holen, ansehen, übernehmen.
struct MovePage: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State private var found: Planbook.Found?
    @State private var out: Set<UUID> = []
    @State private var working = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Umziehen").font(.ui(32, .semibold)).foregroundStyle(Ink.primary).padding(.top, 14)
                if let f = found { list(f) } else {
                    Text("Ich lese einmal deinen Kalender, deine Erinnerungen und Todoist, falls verbunden. Doppeltes fliegt raus, Wiederkehrendes wird ein Eintrag mit Wiederholung oder ein Streak. Danach lebt dein Plan nur noch in Timely.").font(.read).lineSpacing(3).foregroundStyle(Ink.primary)
                    Text("Im Kalender und in Todoist ändere ich nichts. Zurück geht jederzeit in den Einstellungen.").font(.read).foregroundStyle(Ink.secondary)
                    if !c.links.todoistOn { WordKey("Erst Todoist verbinden", Tint.blue) { c.sheet = "links"; c.pop = .settings } }
                    WideKey(title: working ? "Ich lese …" : "Lesen", fill: Tint.blue) { read() }.disabled(working)
                    WordKey("Lieber leer anfangen", Ink.secondary) { Planbook.shared.own(); dismiss() }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
        .safeAreaInset(edge: .bottom) { if let f = found { WideKey(title: "\(f.items.count + f.streaks.count - out.count) übernehmen", fill: Tint.blue) { take(f) }.padding(.horizontal, 20).padding(.vertical, 10).background(Ink.ground) } }
        .interactiveDismissDisabled(working)
    }
    private func read() { working = true; Task { found = await Planbook.shared.scan(); working = false } }
    private func take(_ f: Planbook.Found) {
        Planbook.shared.adopt(.init(items: f.items.filter { !out.contains($0.id) }, streaks: f.streaks.filter { !out.contains($0.habit.id) }, problems: []))
        c.sounds.play(.done); dismiss(); c.say("Umgezogen. Ab jetzt steht jede Sache einmal hier.")
    }
    @ViewBuilder private func list(_ f: Planbook.Found) -> some View {
        ForEach(f.problems, id: \.self) { Text($0).font(.read).foregroundStyle(Tint.red) }
        Text(f.items.isEmpty && f.streaks.isEmpty ? "Ich habe nichts Neues gefunden." : "Tipp weg, was nicht mitsoll.").font(.read).foregroundStyle(Ink.secondary)
        if !f.streaks.isEmpty { Text("Wird ein Streak").font(.ui(15, .semibold)).foregroundStyle(Ink.secondary).padding(.top, 6) }
        ForEach(f.streaks, id: \.habit.id) { s in row(s.habit.id, s.habit.title, s.habit.weekdays.count == 7 ? "täglich" : s.habit.weekdays.sorted().map { DayPicker.short[$0 - 1] }.joined(separator: ", "), s.plus.picture, s.plus.minute) }
        if !f.items.isEmpty { Text("Termine und Aufgaben").font(.ui(15, .semibold)).foregroundStyle(Ink.secondary).padding(.top, 6) }
        ForEach(f.items) { i in row(i.id, i.title, i.rule.map { ($0.every == 1 ? "jede Woche " : "alle \($0.every) Wochen ") + $0.weekdays.map { DayPicker.short[$0 - 1] }.joined(separator: ", ") } ?? i.start.formatted(.dateTime.locale(.de).weekday(.abbreviated).day().month()), i.picture, i.hasTime ? Calendar.current.component(.hour, from: i.start) * 60 + Calendar.current.component(.minute, from: i.start) : nil) }
    }
    private func row(_ id: UUID, _ title: String, _ note: String, _ picture: String?, _ minute: Int?) -> some View {
        let on = !out.contains(id)
        return HStack(spacing: 4) {
            CheckRing(title: title, color: Tint.blue, done: on) { if on { out.insert(id) } else { out.remove(id) } }
            VStack(alignment: .leading, spacing: 0) { Text(title).font(.read).foregroundStyle(on ? Ink.primary : Ink.muted); Text(note + (minute.map { ", \(clockText($0))" } ?? "")).font(.small).foregroundStyle(Ink.secondary) }
            Spacer(); PictureView(picture: picture).frame(width: 34, height: 34).opacity(on ? 1 : 0.3)
        }.frame(minHeight: 54).padding(.leading, -10)
    }
}
