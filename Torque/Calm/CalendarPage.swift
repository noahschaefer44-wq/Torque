import SwiftUI
import TorqueCore

/// Alles untereinander wie im Google Kalender: links der Tag, rechts farbige Blöcke mit Bildern.
struct CalendarPage: View {
    @Environment(Conductor.self) private var c
    @State private var month = false
    @State private var picked = Date()
    @State private var days = 21
    private let cal = Calendar.current
    var body: some View {
        ScrollViewReader { reader in
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(picked.formatted(.dateTime.locale(.de).month(.wide))).font(.ui(26, .medium)).foregroundStyle(Ink.primary).contentTransition(.opacity).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if !cal.isDateInToday(picked) { WordKey("Heute", Tint.blue) { picked = Date(); withAnimation(.torque) { reader.scrollTo(DayKey.of(Date()), anchor: .top) } }.padding(.trailing, 10) }
                    WordKey(month ? "Liste" : "Monat", Tint.blue) { withAnimation(.torque) { month.toggle() } }.padding(.trailing, 6)
                    RoundKey(icon: "plus", label: "Neuer Eintrag") { c.pop = .newItem(picked) }
                }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 8)
                if month { MonthGrid(picked: $picked) { d in withAnimation(.torque) { reader.scrollTo(DayKey.of(d), anchor: .top) } }.padding(.horizontal, 14).padding(.bottom, 8).transition(.move(edge: .top).combined(with: .opacity)); Line() }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(0..<days, id: \.self) { n in
                            if let d = cal.date(byAdding: .day, value: n, to: cal.startOfDay(for: Date())) { DayBlock(day: d).id(DayKey.of(d)).onAppear { if n > days - 4, days < 180 { days += 14 } } }
                        }
                    }.padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 40)
                }
                .refreshable { await c.agenda.refresh() }
            }.background(Ink.ground)
        }
    }
}

private struct DayBlock: View {
    @Environment(Conductor.self) private var c
    var day: Date
    var body: some View {
        let rows = CalendarRows.list(day, c), today = Calendar.current.isDateInToday(day)
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Text(DayPicker.short[HabitLogic.weekday(day) - 1]).font(.ui(14)).foregroundStyle(today ? Tint.blue : Ink.secondary)
                Text("\(Calendar.current.component(.day, from: day))").font(.ui(20)).foregroundStyle(today ? Color.white : Ink.primary).frame(width: 38, height: 38).background(today ? Color(hex: 0x2B5FD0) : .clear, in: Circle())
            }.frame(width: 38).accessibilityElement(children: .ignore).accessibilityLabel(day.longDay)
            VStack(spacing: 5) {
                ForEach(rows) { CalendarBlock(row: $0, day: day) }
                if rows.isEmpty { Line().padding(.top, 38) }
            }.frame(maxWidth: .infinity)
        }
    }
}
@MainActor enum CalendarRows {
    /// Weiter als zwei Wochen reicht die geladene Liste nicht, danach zählt nur der eigene Plan.
    static func list(_ day: Date, _ c: Conductor) -> [DayRow] {
        let near = day.timeIntervalSinceNow < 14 * 86_400
        guard !near, Planbook.shared.owns else { return DayRow.list(day, c) }
        var out: [DayRow] = c.habits.habits.filter { c.habits.isPlanned($0, on: day) }.map { h in
            let p = Streaks.shared.plus(h)
            return DayRow(id: "h\(h.id)", title: h.title, note: "", minute: p.minute, area: p.area, done: false, what: .streak(h), picture: p.picture, drawing: nil)
        }
        let cal = Calendar.current
        for h in Planbook.shared.hits(on: day) {
            let i = h.item, m = i.hasTime && !i.allDay ? cal.component(.hour, from: h.start) * 60 + cal.component(.minute, from: h.start) : nil
            let what: DayRow.What = i.kind == .away ? .away(i) : .event(DayEvent(id: h.id, title: i.title, start: h.start, end: h.end, isAllDay: i.allDay, location: i.place, calendar: "", colorHex: 0))
            out.append(DayRow(id: h.id, title: i.title, note: m == nil || i.minutes == 0 ? "" : "bis \(h.end.clock)", minute: m, area: i.color, done: h.isDone, what: what, picture: i.picture, drawing: i.drawing))
        }
        return out.sorted { ($0.minute ?? -1, $0.title) < ($1.minute ?? -1, $1.title) }
    }
}
private struct CalendarBlock: View {
    @Environment(Conductor.self) private var c
    var row: DayRow
    var day: Date
    private var minutes: Int { if case .event(let e) = row.what, !e.isAllDay { return Int(e.end.timeIntervalSince(e.start) / 60) }; return row.area == .gym ? 90 : 30 }
    private var line: String {
        guard let m = row.minute else { return "" }
        if case .event(let e) = row.what, e.end > e.start { return "\(clockText(m)) bis \(e.end.clock)" }
        return clockText(m)
    }
    var body: some View {
        let paint = Tint.block(row.area), tall = min(96.0, max(50, 40 + Double(minutes) * 0.42)), pic = row.picture != nil && row.picture != "punkt" || row.drawing != nil
        Button { open() } label: {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.title).font(.ui(17, .medium)).lineLimit(2).multilineTextAlignment(.leading)
                    if !line.isEmpty { Text(line).font(.small).opacity(0.92) }
                }
                Spacer(minLength: 4)
                // Das Bild darf größer sein als der Block und wird am Rand angeschnitten
                if pic, row.minute != nil { PictureView(picture: row.picture, drawing: row.drawing, plain: row.area != .arbeit).frame(width: tall * 0.95, height: tall * 0.95).rotationEffect(.degrees(-5)).padding(.trailing, -4) }
            }
            .foregroundStyle(paint.text).padding(.leading, 12).padding(.trailing, 8)
            .frame(maxWidth: .infinity, minHeight: row.minute == nil ? 36 : tall, maxHeight: row.minute == nil ? nil : max(tall, 64), alignment: .leading)
            .background(paint.fill).clipShape(.rect(cornerRadius: 9, style: .continuous))
            .opacity(row.done ? 0.55 : 1)
        }.buttonStyle(PressStyle()).accessibilityLabel("\(row.title) \(line)\(row.done ? ", vorbei" : "")")
    }
    private func open() {
        switch row.what {
        case .streak(let h): c.pop = .streak(h.id)
        case .task(let r): if Planbook.shared.item(r.id) != nil { c.pop = .item(r.id) } else { c.say("Der Eintrag kommt aus deinen Erinnerungen. Ändern kannst du ihn nach dem Umzug.") }
        case .event(let e): if Planbook.shared.item(e.id) != nil { c.pop = .item(e.id) } else { c.say("Der Termin kommt aus dem Kalender von iOS. Ändern kannst du ihn nach dem Umzug.") }
        case .away(let i): c.pop = .pack(i.id)
        }
    }
}
/// Monat zum Springen. Punkte zeigen, wo etwas steht.
private struct MonthGrid: View {
    @Binding var picked: Date
    var jump: (Date) -> Void
    private let cal = Calendar.current
    private var first: Date { cal.date(from: cal.dateComponents([.year, .month], from: picked)) ?? picked }
    var body: some View {
        let lead = HabitLogic.weekday(first) - 1, count = cal.range(of: .day, in: .month, for: first)?.count ?? 30
        VStack(spacing: 4) {
            HStack {
                RoundKey(icon: "chevron.left", label: "Voriger Monat", fill: .clear) { move(-1) }; Spacer(); RoundKey(icon: "chevron.right", label: "Nächster Monat", fill: .clear) { move(1) }
            }.frame(height: 32)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                ForEach(DayPicker.short, id: \.self) { Text($0).font(.ui(13)).foregroundStyle(Ink.secondary) }
                ForEach(0..<(lead + count), id: \.self) { n in
                    if n < lead { Color.clear.frame(height: 40) } else if let d = cal.date(byAdding: .day, value: n - lead, to: first) { cell(d) }
                }
            }
        }
    }
    private func cell(_ d: Date) -> some View {
        let on = cal.isDate(d, inSameDayAs: picked), today = cal.isDateInToday(d), hits = Planbook.shared.hits(on: d)
        return Button { picked = d; jump(d) } label: {
            VStack(spacing: 1) {
                Text("\(cal.component(.day, from: d))").font(.ui(17, today ? .semibold : .regular)).foregroundStyle(on ? Color.white : today ? Tint.blue : Ink.primary).frame(width: 32, height: 30).background(on ? Color(hex: 0x2B5FD0) : .clear, in: Capsule())
                HStack(spacing: 2) { ForEach(hits.prefix(3)) { h in Circle().fill(Tint.of(h.item.color)).frame(width: 4, height: 4) } }.frame(height: 4)
            }.frame(maxWidth: .infinity, minHeight: 42).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("\(d.longDay), \(hits.count) Einträge")
    }
    private func move(_ n: Int) { if let d = cal.date(byAdding: .month, value: n, to: first) { withAnimation(.quick) { picked = d } } }
}

/// Eintrag anlegen oder ändern
struct PlanEditor: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var day = Date()
    var hit: String?
    @State private var item = PlanItem(title: "", kind: .event, start: Date())
    @State private var days: Set<Int> = []
    @State private var end = Date()
    @State private var pack = ""
    @State private var choosing = false
    @State private var asking = false
    @State private var ready = false
    private var old: Bool { hit.flatMap { Planbook.shared.item($0) } != nil }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    RoundKey(icon: "xmark", label: "Abbrechen") { dismiss() }; Spacer()
                    Text(old ? "Eintrag" : "Neuer Eintrag").font(.ui(17, .semibold)).foregroundStyle(Ink.primary); Spacer()
                    RoundKey(icon: "checkmark", label: "Sichern", fill: Tint.of(item.color), ink: Ink.ground) { save() }.disabled(item.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                HStack(spacing: 14) {
                    Button { choosing = true } label: { PictureView(picture: item.picture, drawing: item.drawing).frame(width: 74, height: 74) }.buttonStyle(PressStyle()).accessibilityLabel("Bild tauschen")
                    TextField("", text: $item.title, prompt: Text(item.kind == .away ? "Bei Oma" : "Was steht an?").foregroundStyle(Ink.muted), axis: .vertical).font(.ui(24, .medium)).foregroundStyle(Ink.primary)
                        .onChange(of: item.title) { _, t in if ready, item.drawing == nil { item.picture = PictureBook.match(t) } }
                }
                Picker("Art", selection: $item.kind) { Text("Termin").tag(PlanItem.Kind.event); Text("Aufgabe").tag(PlanItem.Kind.task); Text("Woanders").tag(PlanItem.Kind.away) }.pickerStyle(.segmented)
                Group2(foot: item.kind == .away ? "Tage, an denen du woanders schläfst. Am Abend davor erinnert dich Slimely an die Packliste, und der Wecker kann an diesen Tagen anders stehen." : nil) {
                    if item.kind != .away {
                        Toggle(item.kind == .event ? "Ganzer Tag" : "Mit Uhrzeit", isOn: item.kind == .event ? $item.allDay : $item.hasTime).font(.read).tint(Tint.green).frame(minHeight: 50); Line()
                    }
                    DatePicker(item.kind == .event ? "Beginn" : "Wann", selection: $item.start, displayedComponents: timed ? [.date, .hourAndMinute] : .date).font(.read).frame(minHeight: 50)
                    if item.kind == .event || item.kind == .away { Line(); DatePicker(item.kind == .away ? "Bis" : "Ende", selection: $end, in: item.start..., displayedComponents: timed ? [.date, .hourAndMinute] : .date).font(.read).frame(minHeight: 50) }
                    if item.kind == .event { Line(); TextField("", text: $item.place, prompt: Text("Ort").foregroundStyle(Ink.muted)).font(.read).frame(minHeight: 50) }
                }.environment(\.locale, .de)
                Group2("Wiederholen") {
                    DayPicker2(days: $days, color: Tint.of(item.color))
                    if !days.isEmpty { Line(); Picker("Abstand", selection: Binding(get: { item.rule?.every ?? 1 }, set: { item.rule = PlanRule(weekdays: days, every: $0) })) { Text("jede Woche").tag(1); Text("jede zweite").tag(2); Text("jede dritte").tag(3); Text("jede vierte").tag(4) }.font(.read).frame(minHeight: 50) }
                }
                if item.kind == .away {
                    Group2("Packliste") {
                        ForEach(item.pack, id: \.self) { t in HStack { Text(t).font(.read).foregroundStyle(Ink.primary); Spacer(); Button { item.pack.removeAll { $0 == t } } label: { Image(systemName: "minus.circle").foregroundStyle(Tint.red).frame(width: 44, height: 44) }.accessibilityLabel("\(t) streichen") }; Line() }
                        TextField("", text: $pack, prompt: Text("Ladekabel, Zahnbürste …").foregroundStyle(Ink.muted)).font(.read).frame(minHeight: 50).onSubmit(addPack)
                    }
                }
                Group2("Bereich") {
                    Picker("Farbe", selection: Binding(get: { item.color }, set: { item.area = $0 })) { ForEach(PlanArea.allCases, id: \.self) { Text($0.name).tag($0) } }.font(.read).frame(minHeight: 50)
                }
                if old {
                    Button("Löschen", role: .destructive) { asking = true }.font(.read).foregroundStyle(Tint.red).frame(maxWidth: .infinity, minHeight: 48)
                        .confirmationDialog("„\(item.title)“ löschen?", isPresented: $asking, titleVisibility: .visible) {
                            if item.rule != nil, let hit { Button("Nur dieses Mal") { Planbook.shared.skip(hit); dismiss() } }
                            Button(item.rule == nil ? "Löschen" : "Alle löschen", role: .destructive) { Planbook.shared.delete(item.id); dismiss() }
                        }
                }
            }.padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear(perform: load)
        .sheet(isPresented: $choosing) { PicturePicker(title: item.title) { p, d in item.picture = p; item.drawing = d }.environment(c) }
    }
    private var timed: Bool { item.kind == .event ? !item.allDay : item.kind == .task && item.hasTime }
    private func load() {
        guard !ready else { return }
        if let hit, let found = Planbook.shared.item(hit) { item = found; days = Set(found.rule?.weekdays ?? []); end = found.start.addingTimeInterval(Double(found.allDay ? max(0, found.minutes - 1440) : found.minutes) * 60) } else {
            let cal = Calendar.current, hour = min(22, cal.component(.hour, from: Date()) + 1)
            item.start = cal.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day; end = item.start.addingTimeInterval(3600)
        }
        Task { try? await Task.sleep(for: .milliseconds(200)); ready = true }
    }
    private func addPack() { let t = pack.trimmingCharacters(in: .whitespaces); if !t.isEmpty, !item.pack.contains(t) { item.pack.append(t) }; pack = "" }
    private func save() {
        addPack()
        item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines); guard !item.title.isEmpty else { return }
        let cal = Calendar.current
        if item.kind == .away { item.allDay = true; item.hasTime = false }
        if item.kind == .task { item.allDay = false; item.minutes = 0 }
        else if item.allDay { item.minutes = max(1, (cal.dateComponents([.day], from: cal.startOfDay(for: item.start), to: cal.startOfDay(for: max(end, item.start))).day ?? 0) + 1) * 1440 }
        else { item.minutes = max(5, Int(end.timeIntervalSince(item.start) / 60)); item.hasTime = true }
        // Eine Wiederholung gilt je Tag, mehrere Tage am Stück sind dann mehrere Wochentage
        if days.isEmpty { item.rule = nil } else { item.rule = PlanRule(weekdays: days, every: item.rule?.every ?? 1, until: item.rule?.until); if item.allDay { item.minutes = 1440 } }
        if !Planbook.shared.owns { Planbook.shared.own() }
        Planbook.shared.save(item); c.sounds.play(.done); dismiss()
    }
}
/// Wie `DayPicker`, darf aber leer sein.
private struct DayPicker2: View {
    @Binding var days: Set<Int>
    var color: Color
    var body: some View {
        HStack(spacing: 0) {
            ForEach(1..<8, id: \.self) { d in
                let on = days.contains(d)
                Button { if on { days.remove(d) } else { days.insert(d) } } label: { Text(DayPicker.short[d - 1]).font(.ui(17, on ? .semibold : .regular)).foregroundStyle(on ? color : Ink.muted).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.sensoryFeedback(.selection, trigger: days)
    }
}
/// Alle Bilder des Katalogs
struct PicturePicker: View {
    @Environment(\.dismiss) private var dismiss
    var title: String
    var choose: (String?, String?) -> Void
    @State private var search = ""
    private var list: [PictureBook.Picture] {
        let q = search.lowercased().trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? PictureBook.all : PictureBook.all.filter { $0.name.contains(q) || $0.words.contains { $0.contains(q) } }
    }
    var body: some View {
        VStack(spacing: 12) {
            TextField("", text: $search, prompt: Text("Suchen").foregroundStyle(Ink.muted)).font(.read).padding(.horizontal, 16).frame(minHeight: 48).background(Ink.plate, in: Capsule()).padding(.horizontal, 20).padding(.top, 24)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 14) {
                    ForEach(list, id: \.name) { p in
                        Button { choose(p.name, nil); dismiss() } label: { PictureView(picture: p.name).frame(height: 66).frame(maxWidth: .infinity).contentShape(Rectangle()) }.buttonStyle(PressStyle()).accessibilityLabel(p.words.first ?? p.name)
                    }
                }.padding(20)
            }
        }.presentationDetents([.medium, .large]).presentationBackground(Ink.sheet).presentationDragIndicator(.visible)
    }
}

/// Packliste vor einem Tag woanders
struct PackPage: View {
    @Environment(Conductor.self) private var c
    var id: UUID
    var body: some View {
        let item = Planbook.shared.items.first { $0.id == id }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let item {
                    HStack(alignment: .top) { Text(item.title).font(.ui(32, .semibold)).foregroundStyle(Ink.primary); Spacer(); PictureView(picture: item.picture ?? "familie", drawing: item.drawing).frame(width: 72, height: 72) }.padding(.top, 12)
                    if item.pack.isEmpty { Text("Noch keine Packliste. Trag unter Bearbeiten ein, was mitmuss, dann fragt Slimely am Abend davor danach.").font(.read).foregroundStyle(Ink.secondary) }
                    ForEach(item.pack, id: \.self) { t in
                        let on = item.packed.contains(t)
                        HStack(spacing: 4) {
                            CheckRing(title: t, color: Tint.sand, done: on) { withAnimation(.quick) { Planbook.shared.setPacked(id, t) } }
                            Text(t).font(.read).foregroundStyle(on ? Ink.secondary : Ink.primary).overlay { if on { PenMark(kind: .line, color: Tint.sand, seed: t.count).frame(height: 7) } }
                        }.padding(.leading, -10)
                    }
                    WordKey("Bearbeiten", Tint.sand) { c.pop = .item("plan.\(item.id.uuidString).\(HabitLogic.key(item.start))") }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }.presentationDetents([.medium, .large])
    }
}
