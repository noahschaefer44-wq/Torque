import SwiftUI
import TorqueCore

/// „Von selbst“: Aufträge, Wächter, Dranbleiben und Orte.
struct OrdersScreen: View {
    @Environment(Conductor.self) private var c
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var sheet: Sheet?
    private var a: Autopilot { .shared }

    enum Sheet: Identifiable {
        case newOrder(ParsedOrder?), order(UUID), newWatcher, watcher(Watcher), newPlace(PlaceWish?), place(PlaceNote)
        var id: String {
            switch self {
            case .newOrder: "neuerAuftrag"; case .order(let id): id.uuidString; case .newWatcher: "neuerWächter"
            case .watcher(let w): w.id.uuidString; case .newPlace: "neuerOrt"; case .place(let p): p.id.uuidString
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(module: .orders, sub: sub, core: 84)
            Tuner(options: Autopilot.Tab.allCases.map { ($0, $0.name) }, selection: Binding(get: { a.tab }, set: { a.tab = $0 })).padding(.horizontal, 16).padding(.bottom, 12)
            ScrollView {
                VStack(spacing: 12) {
                    switch a.tab {
                    case .orders: OrderList(open: { sheet = $0 })
                    case .watchers: WatcherList(open: { sheet = $0 })
                    case .nags: NagList()
                    case .places: PlaceList(open: { sheet = $0 })
                    }
                }
                .id(a.tab).transition(.opacity)
                .padding(.horizontal, 16).padding(.bottom, 32)
            }.scrollIndicators(.hidden)
        }
        .animation(calm ? nil : .torque, value: a.tab)
        .sheet(item: $sheet) { s in
            Group {
                switch s {
                case .newOrder(let p): NewOrderSheet(found: p)
                case .order(let id): OrderSheet(id: id)
                case .newWatcher: WatcherSheet(watcher: Watcher(title: "", url: "", kind: .price(below: nil)), isNew: true)
                case .watcher(let w): WatcherSheet(watcher: w, isNew: false)
                case .newPlace(let w): PlaceSheet(wish: w)
                case .place(let p): PlaceSheet(note: p)
                }
            }.environment(c).environment(\.accent, c.accent)
        }
        .onAppear(perform: arrive)
        .onChange(of: a.draft?.id) { arrive() }
        .onChange(of: a.focus) { arrive() }
    }

    /// Aus dem Eingabefeld oder einer Mitteilung hierher geschickt
    private func arrive() {
        if let d = a.draft {
            a.draft = nil
            switch d { case .order(let o): sheet = .newOrder(o); case .place(let p): sheet = .newPlace(p) }
        } else if let id = a.focus {
            a.focus = nil
            if a.orders.list.contains(where: { $0.id == id }) { sheet = .order(id) }
            else if let w = a.watchers.list.first(where: { $0.id == id }) { sheet = .watcher(w) }
        }
    }
    private var sub: String {
        switch a.tab {
        case .orders: count(a.orders.list.filter { !$0.paused }.count, "Auftrag läuft", "Aufträge laufen", "Noch kein Auftrag")
        case .watchers: count(a.watchers.list.filter { !$0.paused }.count, "Seite im Blick", "Seiten im Blick", "Noch keine Seite")
        case .nags: count(a.nags.list.count, "Aufgabe unter Beobachtung", "Aufgaben unter Beobachtung", "Watt drängelt gerade nicht")
        case .places: count(a.places.activeCount, "Ort wartet auf dich", "Orte warten auf dich", "Noch kein Ort")
        }
    }
    private func count(_ n: Int, _ one: String, _ many: String, _ none: String) -> String { n == 0 ? none : n == 1 ? "1 \(one)" : "\(n) \(many)" }
}

// MARK: Bausteine

/// Leerer Zustand mit Watt
struct WattSays: View {
    var pose: WattPose
    var text: String
    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            WattFigure(pose: pose).frame(width: 104, height: 136)
            Text(text).font(.read).lineSpacing(4).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 16)
        }.padding(.top, 4)
    }
}
/// Solange das iPhone nach einem Neustart noch gesperrt war, sind die Dateien nicht lesbar.
private struct Locked: View {
    var body: some View { HStack(spacing: 12) { ProgressView(); Text("Wird geladen").font(.read).foregroundStyle(Ink.secondary) }.frame(maxWidth: .infinity, minHeight: 120) }
}
private struct Field: View {
    var prompt: String
    @Binding var text: String
    var lines = 1
    var body: some View {
        TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Ink.muted), axis: lines > 1 ? .vertical : .horizontal)
            .lineLimit(1...max(1, lines)).font(.read).foregroundStyle(Ink.primary).padding(12).frame(minHeight: 48).background(Ink.field, in: .rect(cornerRadius: 12)).accessibilityLabel(prompt)
    }
}
private struct SheetFrame<V: View>: View {
    var title: String
    @ViewBuilder var content: V
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Emerge(title, font: .wide(26)).foregroundStyle(Ink.primary).accessibilityAddTraits(.isHeader)
                content
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20).padding(.top, 12)
        }
        .scrollDismissesKeyboard(.interactively).toggleStyle(.flip).modifier(Notices())
        .presentationDetents([.large]).presentationDragIndicator(.visible).presentationBackground(Color(red: 0.05, green: 0.043, blue: 0.035))
    }
}
/// Löschen fragt immer nach.
private struct DeleteButton: View {
    var question: String
    var action: () -> Void
    @State private var asking = false
    var body: some View {
        Button("Löschen", role: .destructive) { asking = true }.font(.ui(16)).frame(minHeight: 48)
            .confirmationDialog(question, isPresented: $asking, titleVisibility: .visible) { Button("Löschen", role: .destructive, action: action) }
    }
}
private func ago(_ d: Date) -> String {
    let cal = Calendar.current
    let day = cal.isDateInToday(d) ? "heute" : cal.isDateInYesterday(d) ? "gestern" : cal.isDateInTomorrow(d) ? "morgen" : d.formatted(.dateTime.locale(.de).weekday(.abbreviated).day().month())
    return "\(day) \(d.clock)"
}

// MARK: Aufträge

private struct OrderList: View {
    @Environment(Conductor.self) private var c
    var open: (OrdersScreen.Sheet) -> Void
    private var o: Orders { Autopilot.shared.orders }
    var body: some View {
        if !o.isLoaded { Locked() } else {
            if o.saveFailed { Text("Speichern hat nicht geklappt. Prüfe, ob auf dem iPhone noch Platz ist.").font(.small).foregroundStyle(Ink.warn).frame(maxWidth: .infinity, alignment: .leading) }
            if o.running != nil {
                HStack(spacing: 12) {
                    WattFigure(pose: .think).frame(width: 64, height: 84)
                    VStack(alignment: .leading, spacing: 2) { Text("Watt sitzt dran").font(.ui(17, .medium)).foregroundStyle(Ink.primary); Text(o.list.first { $0.id == o.running }?.title ?? "").font(.small).foregroundStyle(Ink.secondary).lineLimit(1) }
                    Spacer()
                    ActionButton(title: "Anhalten") { o.stop() }
                }.padding(12).plate().transition(.opacity)
            }
            if o.list.isEmpty { WattSays(pose: .listen, text: "Sag mir, was ich regelmäßig tun soll. Zum Beispiel: jeden Freitag um 16 Uhr meine Woche zusammenfassen.") }
            ForEach(Array(o.list.enumerated()), id: \.element.id) { i, order in
                Button { open(.order(order.id)) } label: { row(order) }.buttonStyle(PressStyle()).rise(i)
            }
            ActionButton(title: "Auftrag geben", icon: "plus", filled: true) { open(.newOrder(nil)) }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
            if !o.list.contains(where: { $0.kind == .morning }) || !o.list.contains(where: { $0.kind == .week }) {
                Panel(title: "Vorlagen") {
                    if !o.list.contains(where: { $0.kind == .morning }) { Jack(title: "Morgenlage", value: "Täglich 7:00") { add(.morning()) } }
                    if !o.list.contains(where: { $0.kind == .week }) { Jack(title: "Wochenrückblick", value: "Sonntags 18:00") { add(.week()) } }
                }
            }
            LimitPanel()
        }
    }
    private func add(_ order: Order) {
        Task {
            await o.save(order)
            c.sounds.play(.done); c.driver.pulse(0.5)
            if await !Notifier.allow() { c.say("Der Auftrag steht. Ohne Mitteilungen erfährst du davon erst beim Öffnen.") }
        }
    }
    private func row(_ order: Order) -> some View {
        let last = o.results(of: order.id).first, new = o.unseen.contains(order.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Lamp(on: !order.paused)
                VStack(alignment: .leading, spacing: 2) {
                    Text(order.title).font(.ui(18, .medium)).foregroundStyle(Ink.primary).lineLimit(2).multilineTextAlignment(.leading)
                    Text(order.schedule.text).font(.small).foregroundStyle(Ink.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                if new { Text("Neu").font(.ui(14, .semibold)).foregroundStyle(c.accent) }
            }
            if let why = o.waiting[order.id] { Text(why).font(.small).foregroundStyle(Ink.warn).multilineTextAlignment(.leading) }
            else if order.paused { Text("Pausiert").font(.small).foregroundStyle(Ink.muted) }
            else if let next = order.schedule.next(after: .now) { Text("Nächstes Mal \(ago(next))").font(.small).monospacedDigit().foregroundStyle(Ink.muted) }
            if let last { Text(last.text).font(.small).lineSpacing(3).foregroundStyle(new ? Ink.primary : Ink.secondary).lineLimit(new ? 4 : 2).multilineTextAlignment(.leading) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16).plate(strong: new).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

/// Obergrenze für alles, was Watt schickt. Auch im Pult unter Mitteilungen.
struct LimitPanel: View {
    var body: some View {
        let s = Signals.shared
        Panel(title: "Höchstens am Tag", note: s.allowed ? "Heute schon \(s.sentToday) von \(s.limit). Reicht der Platz nicht, gehen Aufträge und Termine vor." : "Mitteilungen sind in den iOS-Einstellungen aus.") {
            Knob(title: "Mitteilungen von Watt", value: Binding(get: { Double(s.limit) }, set: { s.limit = Int($0.rounded()) }), range: 0...20, steps: 20) { $0 < 0.5 ? "keine" : "\(Int($0.rounded()))" }
        }
    }
}

private struct NewOrderSheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var found: ParsedOrder?
    @State private var text = ""
    @State private var order: ParsedOrder?
    @State private var problem: String?
    @State private var asking = false
    @State private var saving = false
    var body: some View {
        SheetFrame(title: "Neuer Auftrag") {
            Text("Schreib in einem Satz, wann und was.").font(.read).foregroundStyle(Ink.secondary)
            Field(prompt: "jeden Freitag um 16 Uhr meine Woche zusammenfassen", text: $text, lines: 4)
                .onChange(of: text) { if found == nil || !text.isEmpty { read() } }
            if let order {
                Panel(title: "So verstehe ich es") {
                    line("Wann", order.schedule.text)
                    line("Was", OrderNeeds.isReminder(order.task) ? "Erinnerung: \(OrderNeeds.reminderText(order.task))" : order.task)
                    if let next = order.schedule.next(after: .now) { line("Zuerst", ago(next)) }
                    if order.guessedTime { Text("Du hast keine Uhrzeit genannt, die ist von mir.").font(.small).foregroundStyle(Ink.secondary).padding(.top, 8) }
                }.transition(.opacity)
                ActionButton(title: "Anlegen", icon: "checkmark", filled: true) { save(order) }.disabled(saving)
            } else if let problem {
                Text(problem).font(.read).lineSpacing(3).foregroundStyle(Ink.warn)
                if asking { HStack(spacing: 12) { ProgressView(); Text("Watt überlegt, was du meinst").font(.read).foregroundStyle(Ink.secondary) }.frame(minHeight: 48) }
                else { ActionButton(title: "Watt soll es deuten") { ask() } }
            }
        }
        .animation(.quick, value: order)
        .onAppear { if let found, order == nil { order = found } }
    }
    private func line(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) { Text(k).font(.small).foregroundStyle(Ink.secondary).frame(width: 60, alignment: .leading); Text(v).font(.read).foregroundStyle(Ink.primary).frame(maxWidth: .infinity, alignment: .leading) }.padding(.vertical, 6).accessibilityElement(children: .combine)
    }
    private func read() {
        problem = nil
        guard text.trimmingCharacters(in: .whitespaces).count > 5 else { order = nil; return }
        switch OrderParser.parse(text) {
        case .success(let o): order = o
        case .failure(let p):
            order = nil
            problem = switch p {
            case .noRepeat: "Mir fehlt, wie oft. Sag zum Beispiel „jeden Freitag“, „werktags“ oder „jeden ersten Montag im Monat“."
            case .badTime: "Die Uhrzeit passt nicht."
            case .tooOften: "Öfter als jede Stunde geht nicht."
            case .noTask: "Und was soll ich dann tun?"
            }
        }
    }
    private func ask() {
        let asked = text
        asking = true
        Task {
            do { let o = try await Autopilot.shared.orders.understand(asked); if text == asked { order = o; problem = nil } } catch { if text == asked { problem = error.localizedDescription } }
            asking = false
        }
    }
    private func save(_ p: ParsedOrder) {
        saving = true
        Task {
            await Autopilot.shared.orders.save(Order(p))
            c.sounds.play(.done); c.driver.pulse(0.6)
            let allowed = await Notifier.allow()
            dismiss()
            if !allowed { c.say("Der Auftrag steht. Ohne Mitteilungen erfährst du davon erst beim Öffnen.") }
        }
    }
}

private struct OrderSheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var id: UUID
    @State private var draft: Order?
    @State private var plan = ""
    @State private var editing = false
    private var o: Orders { Autopilot.shared.orders }
    private var order: Order? { o.list.first { $0.id == id } }
    var body: some View {
        SheetFrame(title: order?.title ?? "Auftrag") {
            if let order {
                Text(order.schedule.text).font(.read).foregroundStyle(Ink.secondary)
                if let why = o.waiting[id] { Text(why).font(.read).foregroundStyle(Ink.warn) }
                if o.running == id {
                    HStack(spacing: 12) { WattFigure(pose: .think).frame(width: 64, height: 84); Text("Watt sitzt dran").font(.read).foregroundStyle(Ink.primary); Spacer(); ActionButton(title: "Anhalten") { o.stop() } }
                } else if order.kind != .remind {
                    ActionButton(title: "Jetzt ausführen", icon: "play.fill", filled: true) { Task { await o.runNow(id); o.seen(id) } }.disabled(o.running != nil).opacity(o.running != nil ? 0.5 : 1)
                }
                results
                Panel(title: "Einstellen") {
                    Toggle("Läuft", isOn: Binding(get: { !order.paused }, set: { on in var n = order; n.paused = !on; Task { await o.save(n) } }))
                    if editing { editor } else { ActionButton(title: "Bearbeiten") { draft = order; plan = order.schedule.text; withAnimation(.quick) { editing = true } } }
                }
                DeleteButton(question: "Auftrag und seine Ergebnisse löschen?") { dismiss(); Task { await o.delete(id) } }
            } else { Text("Diesen Auftrag gibt es nicht mehr.").font(.read).foregroundStyle(Ink.secondary) }
        }
        .onAppear { o.seen(id) }
        .onChange(of: o.results(of: id).first?.id) { o.seen(id) }
    }
    @ViewBuilder private var results: some View {
        let list = o.results(of: id)
        if list.isEmpty { if order?.kind != .remind { Text("Noch kein Ergebnis.").font(.read).foregroundStyle(Ink.secondary) } }
        ForEach(list) { r in
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text(ago(r.due)).font(.small).monospacedDigit().foregroundStyle(Ink.secondary); Spacer(); Text(r.model.isEmpty ? "Ohne KI" : r.model).font(.small).foregroundStyle(Ink.muted).lineLimit(1) }
                Text(r.text).font(.read).lineSpacing(4).foregroundStyle(Ink.primary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    Button { c.speaker.speak(r.text) } label: { Image(systemName: "speaker.wave.2").frame(width: 44, height: 44) }.accessibilityLabel("Vorlesen")
                    ShareLink(item: r.text) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }.accessibilityLabel("Teilen")
                    Spacer()
                    Button { withAnimation(.quick) { o.deleteResult(r.id) } } label: { Image(systemName: "trash").frame(width: 44, height: 44) }.accessibilityLabel("Ergebnis löschen")
                }.font(.system(size: 17)).foregroundStyle(Ink.secondary).buttonStyle(PressStyle())
            }.padding(16).plate()
        }
    }
    @ViewBuilder private var editor: some View {
        if let draft {
            let schedule = read(plan, old: draft.schedule)
            VStack(alignment: .leading, spacing: 10) {
                Field(prompt: "Name", text: Binding(get: { draft.title }, set: { self.draft?.title = $0 }))
                Field(prompt: "Wann", text: $plan, lines: 2)
                if schedule == nil { Text("Den Zeitplan verstehe ich nicht. Zum Beispiel: werktags um 7 Uhr").font(.small).foregroundStyle(Ink.warn) }
                Field(prompt: "Was", text: Binding(get: { draft.task }, set: { self.draft?.task = $0 }), lines: 8)
                ActionButton(title: "Speichern", filled: true) {
                    guard let schedule else { return }
                    var n = draft
                    n.schedule = schedule; n.title = n.title.trimmingCharacters(in: .whitespaces); n.paused = order?.paused ?? n.paused
                    if n.kind == .free || n.kind == .remind { n.kind = OrderNeeds.isReminder(n.task) ? .remind : .free }
                    withAnimation(.quick) { editing = false }
                    Task { await o.save(n); c.sounds.play(.done) }
                }.disabled(schedule == nil || draft.title.trimmingCharacters(in: .whitespaces).isEmpty || draft.task.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(.top, 8)
        }
    }
    private func read(_ text: String, old: Schedule) -> Schedule? {
        if text == old.text { return old }
        guard case .success(let p) = OrderParser.parse(text + " erledigen"), p.task == "Erledigen" else { return nil }
        return p.schedule
    }
}

// MARK: Wächter

private struct WatcherList: View {
    @Environment(Conductor.self) private var c
    var open: (OrdersScreen.Sheet) -> Void
    private var w: Watchers { Autopilot.shared.watchers }
    var body: some View {
        if !w.isLoaded { Locked() } else {
            if w.list.isEmpty { WattSays(pose: .peek, text: "Gib mir eine Seite, dann sehe ich regelmäßig nach. Fällt der Preis oder ändert sich ein Text, melde ich mich.") }
            if !NetGate.shared.allowed, !w.list.isEmpty { Text("Gerade ohne Netz. Ich sehe nach, sobald es wieder geht.").font(.small).foregroundStyle(Ink.warn).frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(Array(w.list.enumerated()), id: \.element.id) { i, watcher in
                Button { open(.watcher(watcher)) } label: { row(watcher) }.buttonStyle(PressStyle()).rise(i)
            }
            if w.list.count < Watchers.most { ActionButton(title: "Seite beobachten", icon: "plus", filled: true) { open(.newWatcher) }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4) }
            else { Text("20 Seiten sind das Maximum.").font(.small).foregroundStyle(Ink.secondary) }
        }
    }
    private func row(_ x: Watcher) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Lamp(on: !x.paused && x.problem == nil)
                Text(x.title).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if w.checking == x.id { ProgressView() } else if let p = x.latest { Text(p.text).font(.wide(18)).monospacedDigit().foregroundStyle(c.accent) }
            }
            if let p = x.problem { Text(p).font(.small).foregroundStyle(Ink.warn).multilineTextAlignment(.leading) }
            else if case .price = x.kind { PriceTrace(points: x.points).frame(height: 34) }
            else if let p = x.points.first { Text(p.text).font(.small).foregroundStyle(Ink.secondary).lineLimit(2).multilineTextAlignment(.leading) }
            Text(x.paused ? "Pausiert" : x.checked.map { "Zuletzt \(ago($0))" } ?? "Noch nicht nachgesehen").font(.small).monospacedDigit().foregroundStyle(Ink.muted)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).plate().contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}
/// Preisverlauf als Treppe, denn zwischen zwei Blicken ist nichts bekannt.
private struct PriceTrace: View {
    @Environment(\.accent) private var accent
    var points: [Watcher.Point]
    var body: some View {
        let list = points.reversed().compactMap { p in p.cents.map { (p.date, Double($0)) } }
        Canvas { g, s in
            guard list.count > 1, let first = list.first, let low = list.map(\.1).min(), let high = list.map(\.1).max() else {
                g.fill(Path(CGRect(x: 0, y: s.height / 2, width: s.width, height: 1.5)), with: .color(.white.opacity(0.2))); return
            }
            let span = max(1, Date.now.timeIntervalSince(first.0)), range = max(1, high - low)
            func at(_ i: Int) -> CGPoint { CGPoint(x: s.width * list[i].0.timeIntervalSince(first.0) / span, y: 3 + (s.height - 6) * (1 - (list[i].1 - low) / range)) }
            var path = Path()
            path.move(to: at(0))
            for i in 1..<list.count { path.addLine(to: CGPoint(x: at(i).x, y: at(i - 1).y)); path.addLine(to: at(i)) }
            path.addLine(to: CGPoint(x: s.width, y: at(list.count - 1).y))
            g.stroke(path, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }.accessibilityHidden(true)
    }
}

private struct WatcherSheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    enum What: Hashable { case price, phrase, page }
    @State var watcher: Watcher
    var isNew: Bool
    @State private var what = What.price
    @State private var goal = ""
    @State private var phrase = ""
    @State private var trying = false
    @State private var result: String?
    @State private var problem: String?
    @State private var seen: (kind: WatchKind, sight: WatchSight)?      // aus der Probe, spart den zweiten Abruf
    private var w: Watchers { Autopilot.shared.watchers }
    /// Aktueller Stand aus der Liste, `watcher` ist nur der Entwurf
    private var live: Watcher? { w.list.first { $0.id == watcher.id } }

    var body: some View {
        SheetFrame(title: isNew ? "Seite beobachten" : watcher.title) {
            if !isNew, let live { status(live) }
            Field(prompt: "Adresse der Seite", text: $watcher.url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Panel(title: "Worauf achten?") {
                Tuner(options: [(What.price, "Preis"), (What.phrase, "Text"), (What.page, "Ganze Seite")], selection: $what)
                switch what {
                case .price:
                    Field(prompt: "Wunschpreis, zum Beispiel 899 €", text: $goal).keyboardType(.numbersAndPunctuation).padding(.top, 10)
                    Text(goal.trimmingCharacters(in: .whitespaces).isEmpty ? "Ohne Wunschpreis melde ich jede Änderung ab der Schwelle." : cents == nil ? "Das ist kein Preis." : "Ich melde mich, sobald er darunter liegt.").font(.small).foregroundStyle(cents == nil && !goal.isEmpty ? Ink.warn : Ink.secondary).padding(.top, 6)
                case .phrase:
                    Field(prompt: "Text auf der Seite, zum Beispiel ausverkauft", text: $phrase).padding(.top, 10)
                    Text("Ich melde mich, wenn er auftaucht oder verschwindet.").font(.small).foregroundStyle(Ink.secondary).padding(.top, 6)
                case .page: Text("Ich vergleiche den lesbaren Text. Uhrzeiten und Zähler lasse ich weg.").font(.small).foregroundStyle(Ink.secondary).padding(.top, 10)
                }
            }
            Panel(title: "Wie oft nachsehen?", note: "Wann genau, entscheidet iOS mit. Beim Öffnen hole ich Verpasstes nach.") {
                Tuner(options: WatchLogic.steps.map { ($0, $0 == 24 ? "Täglich" : "\($0) Std.") }, selection: $watcher.everyHours)
                if what == .page || (what == .price && cents == nil) {
                    Knob(title: "Schwelle", value: $watcher.percent, range: 0...20, steps: 20) { $0 < 0.5 ? "jede Änderung" : "ab \(Int($0.rounded())) %" }.padding(.top, 12)
                }
            }
            if let result { HStack(spacing: 12) { Lamp(on: true); Text(result).font(.read).foregroundStyle(Ink.primary) }.transition(.opacity) }
            if let problem { Text(problem).font(.read).foregroundStyle(Ink.warn) }
            HStack(spacing: 12) {
                if trying { ProgressView().frame(width: 48, height: 48) } else { ActionButton(title: "Probe") { probe() }.disabled(kind == nil || address.isEmpty) }
                Spacer()
                ActionButton(title: isNew ? "Beobachten" : "Speichern", filled: true) { save() }.disabled(kind == nil || address.isEmpty || trying)
            }
            if !isNew { DeleteButton(question: "Diesen Wächter und seinen Verlauf löschen?") { w.delete(watcher.id); dismiss() } }
        }
        .animation(.quick, value: what)
        .onAppear {
            switch watcher.kind {
            case .price(let below): what = .price; goal = below.map { PagePrice(cents: $0, sure: true).text } ?? ""
            case .phrase(let p): what = .phrase; phrase = p
            case .page: what = .page
            }
        }
        .onChange(of: watcher.url) { result = nil; problem = nil; seen = nil }
    }
    private var address: String { watcher.url.trimmingCharacters(in: .whitespaces) }
    private var cents: Int? { PriceFinder.cents(goal.replacingOccurrences(of: "€", with: "").trimmingCharacters(in: .whitespaces)) }
    private var kind: WatchKind? {
        switch what {
        case .price: goal.trimmingCharacters(in: .whitespaces).isEmpty ? WatchKind.price(below: nil) : cents.map { WatchKind.price(below: $0) }
        case .phrase: phrase.trimmingCharacters(in: .whitespaces).isEmpty ? nil : WatchKind.phrase(phrase.trimmingCharacters(in: .whitespaces))
        case .page: .page
        }
    }
    @ViewBuilder private func status(_ x: Watcher) -> some View {
        if let p = x.problem { Text(p).font(.read).foregroundStyle(Ink.warn) }
        Toggle("Beobachten", isOn: Binding(get: { !x.paused }, set: { on in var n = x; n.paused = !on; w.save(n); watcher.paused = !on }))
        HStack(spacing: 12) {
            if w.checking == x.id { ProgressView().frame(width: 48, height: 48) } else {
                ActionButton(title: "Jetzt nachsehen") { Task { await w.check(x.id) } }.disabled(!w.mayCheck(x) || !NetGate.shared.allowed).opacity(w.mayCheck(x) ? 1 : 0.5)
            }
            if let u = URL(string: x.url) { Link("Seite öffnen", destination: u).font(.ui(16, .medium)).frame(minHeight: 48) }
        }
        if !w.mayCheck(x) { Text("Höchstens einmal in der Stunde, damit die Seite mich nicht aussperrt.").font(.small).foregroundStyle(Ink.secondary) }
        if !x.points.isEmpty {
            Panel(title: "Verlauf") {
                if case .price = x.kind { PriceTrace(points: x.points).frame(height: 60).padding(.bottom, 8) }
                ForEach(Array(x.points.prefix(12).enumerated()), id: \.offset) { _, p in
                    HStack(alignment: .firstTextBaseline, spacing: 12) { Text(ago(p.date)).font(.small).monospacedDigit().foregroundStyle(Ink.secondary).frame(width: 118, alignment: .leading); Text(p.text).font(.small).foregroundStyle(Ink.primary).frame(maxWidth: .infinity, alignment: .leading) }.padding(.vertical, 5).accessibilityElement(children: .combine)
                }
            }
        }
    }
    private func probe() {
        guard let kind else { return }
        trying = true; result = nil; problem = nil
        Task {
            do {
                let r = try await w.preview(address, kind: kind)
                watcher.url = r.url
                if watcher.title.isEmpty { watcher.title = r.title }
                switch kind {
                case .price:
                    if let p = r.sight.price { show("Gefunden: \(p.text)" + (p.sure ? "" : ". Aus dem Seitentext gelesen, vergleich ihn bitte kurz."), r.sight) } else { show(nil, nil) }
                case .phrase: show(r.sight.found == true ? "Der Text steht gerade auf der Seite." : "Der Text steht gerade nicht auf der Seite.", r.sight)
                case .page: show("\(r.sight.lines?.count ?? 0) Zeilen im Blick.", r.sight)
                }
            } catch { problem = error.localizedDescription }
            trying = false
        }
    }
    /// Erst nach dem Wechsel der Adresse setzen, der räumt das Ergebnis weg.
    private func show(_ text: String?, _ sight: WatchSight?) {
        let asked = kind
        Task { @MainActor in
            withAnimation(.quick) { result = text; problem = text == nil ? "Ich finde dort keinen Preis. Nimm Text oder Ganze Seite." : nil }
            if let asked, let sight { seen = (asked, sight) }
        }
    }
    private func save() {
        guard let kind else { return }
        var n = watcher
        // Ist der Wächter inzwischen gelaufen, zählt sein Stand und nicht der vom Öffnen
        if let live { n = live; n.title = watcher.title; n.everyHours = watcher.everyHours; n.percent = watcher.percent; n.url = watcher.url }
        n.kind = kind
        guard let url = try? WebPage.checked(address.lowercased().hasPrefix("http") ? address : "https://" + address) else { problem = "Die Adresse stimmt nicht."; return }
        n.url = url.absoluteString
        if n.title.isEmpty { n.title = url.host ?? "Seite" }
        let first = isNew && seen?.kind == kind ? seen?.sight : nil
        w.save(n, first: first)
        c.sounds.play(.done); c.driver.pulse(0.5)
        dismiss()
        Task {
            if await !Notifier.allow() { c.say("Ohne Mitteilungen siehst du Änderungen nur hier.") }
            if isNew, first == nil { await w.check(n.id) }
        }
    }
}

// MARK: Dranbleiben

/// Auswahl der Hartnäckigkeit. Auch für das Kontextmenü einer Aufgabe im Tag.
struct NagPicker: View {
    @Environment(Conductor.self) private var c
    var choice: Nags.Choice
    private var n: Nags { Autopilot.shared.nags }
    var body: some View {
        ForEach(NagLevel.allCases, id: \.self) { l in
            Button { set(l) } label: { if n.level(of: choice.id) == l { Label(l.name, systemImage: "checkmark") } else { Text(l.name) } }
        }
        if n.level(of: choice.id) != nil { Button("Nicht mehr drängeln", role: .destructive) { set(nil) } }
    }
    private func set(_ l: NagLevel?) {
        Task {
            if l != nil, await !Notifier.allow() { c.say("Erlaube Mitteilungen in den iOS-Einstellungen unter Torque."); return }
            await n.set(l, for: choice)
            c.sounds.play(.done)
        }
    }
}
private struct NagList: View {
    @Environment(Conductor.self) private var c
    private var n: Nags { Autopilot.shared.nags }
    private func change(_ nag: Nag, _ level: NagLevel?) {
        let choice = Nags.Choice(id: nag.id, title: nag.title, due: nag.from)
        Task { await n.set(level, for: choice) }
    }
    var body: some View {
        let free = n.choices.filter { n.level(of: $0.id) == nil }
        if !n.isLoaded { Locked() } else {
            if n.list.isEmpty { WattSays(pose: .smirk, text: "Such eine Aufgabe aus, die du gern vergisst. Ich melde mich, bis du sie abhakst, und werde dabei nicht freundlicher.") }
            ForEach(Array(n.list.enumerated()), id: \.element.id) { i, nag in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Lamp(on: true)
                        Text(nag.title).font(.ui(17, .medium)).foregroundStyle(Ink.primary).frame(maxWidth: .infinity, alignment: .leading)
                        Button { Task { do { try await n.done(nag.id, title: nag.title); c.sounds.play(.done); c.driver.pulse(0.5) } catch { c.say(error.localizedDescription) } } } label: {
                            Image(systemName: "checkmark").font(.system(size: 18, weight: .semibold)).foregroundStyle(Ink.primary).frame(width: 46, height: 46).background(Ink.field, in: Circle())
                        }.buttonStyle(PressStyle()).accessibilityLabel("\(nag.title) erledigt")
                    }
                    if nag.from > .now { Text("Ab \(ago(nag.from))").font(.small).foregroundStyle(Ink.muted) } else if let s = nag.snoozed, s > .now { Text("Ruhe bis \(ago(s))").font(.small).foregroundStyle(Ink.muted) }
                    Tuner(options: NagLevel.allCases.map { ($0, $0.name) }, selection: Binding(get: { nag.level }, set: { change(nag, $0) }))
                    Button("Nicht mehr drängeln") { change(nag, nil) }.font(.ui(15)).foregroundStyle(Ink.secondary).frame(minHeight: 44)
                }.padding(16).plate().rise(i)
            }
            if !c.agenda.remindersAccess, !c.links.todoistOn {
                Text("Dafür brauche ich deine Erinnerungen oder Todoist.").font(.read).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, alignment: .leading)
                ActionButton(title: "Erinnerungen freigeben", filled: true) { Task { _ = await c.agenda.requestAccess(); if !c.agenda.remindersAccess { c.say("Erlaube es in den iOS-Einstellungen unter Torque.") } } }.frame(maxWidth: .infinity, alignment: .leading)
            } else if free.isEmpty {
                Text(n.list.isEmpty ? "Gerade ist keine Aufgabe offen." : "Sonst ist nichts offen.").font(.read).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Panel(title: "Offene Aufgaben", note: "Zwischen 22 und 8 Uhr ist Ruhe.") {
                    ForEach(free.prefix(40)) { t in
                        Menu { NagPicker(choice: t) } label: {
                            HStack(spacing: 12) { Text(t.title).font(.read).foregroundStyle(Ink.primary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading); Image(systemName: "bell").font(.system(size: 17)).foregroundStyle(Ink.secondary) }.frame(minHeight: 48).contentShape(Rectangle())
                        }.accessibilityHint("Hartnäckigkeit wählen")
                    }
                }
            }
        }
    }
}

// MARK: Orte

private struct PlaceList: View {
    @Environment(Conductor.self) private var c
    @Environment(\.openURL) private var openURL
    var open: (OrdersScreen.Sheet) -> Void
    private var p: Places { Autopilot.shared.places }
    var body: some View {
        if !p.isLoaded { Locked() } else {
            if p.isDenied || (p.isRough && !p.list.isEmpty) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(p.isDenied ? "Der Standort ist aus. So merke ich nicht, wo du bist." : "„Genauer Standort“ ist aus. So meldet iOS Orte spät oder gar nicht.").font(.read).foregroundStyle(Ink.warn)
                    ActionButton(title: "Einstellungen öffnen") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if p.list.isEmpty { WattSays(pose: .point, text: "Sag zum Beispiel: Erinner mich beim Edeka an Milch. Sobald du dort bist, sage ich Bescheid.") }
            ForEach(Array(p.list.enumerated()), id: \.element.id) { i, n in
                Button { open(.place(n)) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Lamp(on: n.active).padding(.top, 6)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(n.task).font(.ui(17, .medium)).foregroundStyle(Ink.primary).multilineTextAlignment(.leading)
                            Text((n.leaving ? "Beim Verlassen: " : "Beim Ankommen: ") + n.spot.name).font(.small).foregroundStyle(Ink.secondary).multilineTextAlignment(.leading)
                            if let f = n.fired { Text("Gemeldet \(ago(f))").font(.small).foregroundStyle(Ink.muted) } else if !n.active { Text("Pausiert").font(.small).foregroundStyle(Ink.muted) }
                        }
                        Spacer(minLength: 8)
                        if let d = p.distance(to: n.spot) { Text(d).font(.small).monospacedDigit().foregroundStyle(Ink.secondary) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(16).plate().contentShape(Rectangle()).accessibilityElement(children: .combine)
                }.buttonStyle(PressStyle()).rise(i)
            }
            ActionButton(title: "Ort anlegen", icon: "plus", filled: true) { open(.newPlace(nil)) }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
            if !p.list.isEmpty { Text("\(p.activeCount) von \(Places.most) Orten aktiv. iOS überwacht sie selbst, Torque erfährt deinen Weg nicht.").font(.small).foregroundStyle(Ink.muted).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }
}

private struct PlaceSheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var wish: PlaceWish?
    var note: PlaceNote?
    @State private var task = ""
    @State private var query = ""
    @State private var spots: [Spot] = []
    @State private var spot: Spot?
    @State private var leaving = false
    @State private var always = false
    @State private var radius = 150.0
    @State private var searching = false
    @State private var saving = false
    @State private var problem: String?
    @State private var ready = false
    private var p: Places { Autopilot.shared.places }

    init(wish: PlaceWish? = nil, note: PlaceNote? = nil) { self.wish = wish; self.note = note }

    var body: some View {
        SheetFrame(title: note == nil ? "Am Ort erinnern" : "Ort bearbeiten") {
            Field(prompt: "Woran erinnern?", text: $task, lines: 3)
            HStack(spacing: 8) {
                Field(prompt: "Laden, Adresse oder Ort", text: $query).submitLabel(.search).onSubmit(search)
                if searching { ProgressView().frame(width: 48, height: 48) } else { ActionButton(title: "Suchen", filled: spot == nil) { search() }.disabled(query.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
            if let problem { Text(problem).font(.read).foregroundStyle(Ink.warn) }
            ForEach(spots, id: \.self) { s in
                let on = spot == s
                Button { withAnimation(.quick) { spot = s } } label: {
                    HStack(spacing: 12) {
                        Lamp(on: on)
                        VStack(alignment: .leading, spacing: 1) { Text(s.name).font(.read).foregroundStyle(Ink.primary); if !s.address.isEmpty { Text(s.address).font(.small).foregroundStyle(Ink.secondary) } }.multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        if let d = p.distance(to: s) { Text(d).font(.small).monospacedDigit().foregroundStyle(Ink.secondary) }
                    }.frame(minHeight: 52).contentShape(Rectangle())
                }.buttonStyle(PressStyle()).accessibilityAddTraits(on ? .isSelected : [])
            }
            if spot != nil {
                Panel(title: "Wann?") {
                    Tuner(options: [(false, "Beim Ankommen"), (true, "Beim Verlassen")], selection: $leaving)
                    Toggle("Jedes Mal", isOn: $always).padding(.top, 8)
                    Knob(title: "Umkreis", value: $radius, range: 100...500, steps: 8) { "\(Int($0)) m" }.padding(.top, 8)
                    Text("Stehst du schon dort, melde ich mich erst beim nächsten Mal. iOS braucht für den Umkreis manchmal ein paar Minuten.").font(.small).foregroundStyle(Ink.secondary).padding(.top, 10)
                }
                ActionButton(title: note?.active == false ? "Wieder scharf stellen" : note == nil ? "Merken" : "Speichern", icon: "checkmark", filled: true) { save(active: true) }.disabled(saving || task.trimmingCharacters(in: .whitespaces).isEmpty)
                if note?.active == true { ActionButton(title: "Pausieren") { save(active: false) }.disabled(saving) }
            }
            if let note { DeleteButton(question: "Diese Erinnerung löschen?") { dismiss(); Task { await p.delete(note.id) } } }
        }
        .onAppear(perform: fill)
    }
    private func fill() {
        guard !ready else { return }
        ready = true
        if let n = note { task = n.task; query = n.spot.name; spot = n.spot; spots = [n.spot]; leaving = n.leaving; always = n.always; radius = n.radius }
        if let w = wish {
            task = w.task; query = w.place; leaving = w.leaving; always = w.always
            if let s = p.remembered(w.place) { spot = s; spots = [s] } else if w.place == "Zuhause" { query = ""; problem = "Wo ist Zuhause? Gib einmal deine Adresse ein, dann merke ich sie mir auf dem iPhone." } else { search() }
        }
    }
    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !searching else { return }
        searching = true; problem = nil
        Task {
            do { let found = try await p.search(q); withAnimation(.torque) { spots = found; spot = found.count == 1 ? found[0] : nil } } catch { problem = error.localizedDescription; spots = []; spot = nil }
            searching = false
        }
    }
    private func save(active: Bool) {
        guard let spot else { return }
        var n = note ?? PlaceNote(task: "", spot: spot)
        n.task = task.trimmingCharacters(in: .whitespacesAndNewlines); n.spot = spot; n.leaving = leaving; n.always = always; n.radius = radius; n.active = active
        if active { n.created = .now }
        saving = true; problem = nil
        let place = wish?.place
        Task {
            do { try await p.save(n, query: place); c.sounds.play(.done); c.driver.pulse(0.6); dismiss() } catch { problem = error.localizedDescription }
            saving = false
        }
    }
}
