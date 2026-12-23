import SwiftUI
import TorqueCore

struct HomeScreen: View {
    @Environment(Conductor.self) private var c
    @State private var spun = CGSize.zero
    @State private var area = CGSize.zero

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            core
            if c.plan != nil { PlanPanel() } else { TimelineView(.everyMinute) { t in Outlook(now: t.date) }.padding(.horizontal, 24).padding(.bottom, 20) }
        }
        .animation(.torque, value: c.plan == nil)
    }

    private var top: some View {
        HStack(alignment: .top) {
            TimelineView(.everyMinute) { t in
                VStack(alignment: .leading, spacing: 2) {
                    Emerge(t.date.formatted(.dateTime.locale(.de).weekday(.wide)), font: .wide(34, .bold)).foregroundStyle(Ink.primary)
                    Text(line(t.date)).font(.read).foregroundStyle(Ink.secondary)
                }
            }
            Spacer()
            Button { c.open(.system) } label: {
                Image(systemName: "dial.medium").font(.system(size: 20, weight: .medium)).foregroundStyle(Ink.primary).frame(width: 46, height: 46).glassEffect(.regular.interactive(), in: .circle)
            }.accessibilityLabel("Pult mit allen Bereichen und Einstellungen")
        }.padding(.horizontal, 24).padding(.top, 10)
    }
    private func line(_ d: Date) -> String {
        var s = d.formatted(.dateTime.locale(.de).day().month(.wide))
        if NetGate.shared.offlineMode { s += ", offline" }
        else if c.rig.weather, let w = c.system.weather { s += ", \(Int(w.temperature.rounded()))°" + (w.rain == nil ? " " + w.text.lowercased() : "") }
        return s
    }

    /// Ziehen dreht den Kern, Tippen spricht, Halten öffnet das Gespräch.
    private var core: some View {
        CoreSlot(module: .home, fill: 0.41)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { area = $0 }
            .contentShape(Circle())
            .gesture(Grab(inside: { p in hypot(p.x - area.width / 2, p.y - area.height / 2) < min(area.width, area.height) * 0.36 }) { change in
                switch change {
                case .began: spun = .zero
                case .moved(_, let t): c.driver.drag(t.width - spun.width, t.height - spun.height); spun = t
                case .ended: c.driver.release()
                }
            })
            .onTapGesture { if c.state == .speaking || c.state == .thinking { c.stopAll() } else { c.toggleListening() } }
            .onLongPressGesture(minimumDuration: 0.45) { c.startTalk() }
            .accessibilityElement().accessibilityLabel("Torque").accessibilityAddTraits(.isButton).accessibilityHint("Tippen, um zu sprechen")
            .accessibilityAction(named: "Gespräch beginnen") { c.startTalk() }
    }
}

/// Was gerade zählt. Voller Tag, mehr Zeilen; leerer Tag, Ruhe.
struct Outlook: View {
    @Environment(Conductor.self) private var c
    @Environment(\.openURL) private var openURL
    var now: Date
    struct Hint: Identifiable { var id: String; var text: String; var strong = false; var action: () -> Void }

    var body: some View {
        let next = c.agenda.events.first { !$0.isAllDay && $0.end > now }
        VStack(alignment: .leading, spacing: 0) {
            if !c.agenda.access {
                Text("Kalender").font(.wide(19, .medium)).foregroundStyle(c.accent)
                Text("Noch nicht freigegeben").font(.wide(27)).foregroundStyle(Ink.primary)
                HStack(spacing: 10) { ActionButton(title: "Einstellungen öffnen", filled: true) { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } } }.padding(.top, 18)
            } else if let e = next {
                Text(when(e)).font(.wide(19, .medium)).foregroundStyle(c.accent).monospacedDigit().contentTransition(.numericText())
                Text(e.title).font(.wide(27)).foregroundStyle(Ink.primary).lineLimit(2).minimumScaleFactor(0.8)
                HStack(spacing: 10) {
                    if !e.location.isEmpty { ActionButton(title: "Route öffnen", filled: true) { route(e.location) } }
                    ActionButton(title: evening ? "Abendbericht" : "Lagebericht", filled: e.location.isEmpty) { c.briefing() }
                    FocusMenu()
                }.padding(.top, 18)
            } else {
                Text("Zwei Wochen lang").font(.wide(19, .medium)).foregroundStyle(c.accent)
                Text("Nichts im Kalender").font(.wide(27)).foregroundStyle(Ink.primary)
                HStack(spacing: 10) { ActionButton(title: "Lagebericht", filled: true) { c.briefing() }; FocusMenu() }.padding(.top, 18)
            }
            let list = Array(hints.prefix(c.rig.lines))
            if !list.isEmpty {
                VStack(spacing: 0) {
                    ForEach(list) { h in
                        Button(action: h.action) {
                            HStack(spacing: 12) { Lamp(on: h.strong); Text(h.text).font(.ui(16)).foregroundStyle(h.strong ? Ink.primary : Ink.secondary).lineLimit(1); Spacer() }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(PressStyle())
                    }
                }.padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var evening: Bool { Calendar.current.component(.hour, from: now) >= 18 }
    private func when(_ e: DayEvent) -> String {
        if e.start <= now { return "Läuft bis \(e.end.clock)" }
        let m = Int((e.start.timeIntervalSince(now) / 60).rounded(.up))
        if m < 90 { return "In \(m) \(m == 1 ? "Minute" : "Minuten")" }
        let cal = Calendar.current
        let day = cal.isDateInToday(e.start) ? "Heute" : cal.isDateInTomorrow(e.start) ? "Morgen" : e.start.formatted(.dateTime.locale(.de).weekday(.wide))
        return "\(day), \(e.start.clock)"
    }
    private func route(_ place: String) {
        var u = URLComponents(string: "https://maps.apple.com/")
        u?.queryItems = [URLQueryItem(name: "daddr", value: place)]
        if let url = u?.url { openURL(url) }
    }
    private var hints: [Hint] {
        var out: [Hint] = []
        if c.rig.weather, let rain = c.system.weather?.rain { out.append(Hint(id: "rain", text: rain, strong: true) { c.submit("Wie wird das Wetter heute?") }) }
        let late = c.agenda.reminders.filter { !$0.done && ($0.due ?? .distantFuture) < now }.count + c.links.todos.filter { ($0.due ?? .distantFuture) < now }.count
        if late > 0 { out.append(Hint(id: "late", text: late == 1 ? "1 Aufgabe überfällig" : "\(late) Aufgaben überfällig", strong: true) { c.open(.day) }) }
        if let h = c.habits.habits.first(where: { isOpen($0) && c.habits.streak($0, now: now) > 1 }), evening {
            out.append(Hint(id: "habit", text: "\(h.title): \(c.habits.streak(h, now: now)) in Folge, heute fehlt noch", strong: true) { c.open(.habits) })
        }
        if let b = c.links.birthdays.first, Calendar.current.isDate(b.next, inSameDayAs: now) { out.append(Hint(id: "birthday", text: "\(b.name) hat Geburtstag", strong: true) { c.submit("\(b.name) hat heute Geburtstag. Schreib mir einen kurzen Glückwunsch.") }) }
        let unread = c.mail.threads.filter(\.unread).count
        if unread > 0 { out.append(Hint(id: "mail", text: unread == 1 ? "1 neue Mail" : "\(unread) neue Mails") { c.open(.mail) }) }
        if let f = nextDeadline { out.append(Hint(id: "doc", text: f.0) { c.open(.documents) }) }
        if evening, !c.journal.entries.contains(where: { Calendar.current.isDate($0.date, inSameDayAs: now) }) { out.append(Hint(id: "journal", text: "Tagebuch für heute ist leer") { c.open(.journal) }) }
        let o = Autopilot.shared.orders
        if let x = o.list.first(where: { o.unseen.contains($0.id) }) { out.insert(Hint(id: "order", text: "\(x.title) ist fertig", strong: true) { Autopilot.shared.tab = .orders; Autopilot.shared.focus = x.id; c.open(.orders) }, at: 0) }
        return out
    }
    private func isOpen(_ h: Habit) -> Bool {
        let day = (Calendar.current.component(.weekday, from: now) + 5) % 7 + 1
        return h.weekdays.contains(day) && !h.done.contains(DayKey.of(now))
    }
    private var nextDeadline: (String, Date)? {
        var best: (String, Date)?
        for d in c.documents.documents {
            for f in d.findings {
                guard let date = f.date, date > now, date.timeIntervalSince(now) < 14 * 86_400 else { continue }
                if let b = best, b.1 <= date { continue }
                let day = date.formatted(.dateTime.locale(.de).day().month(.wide))
                best = ("\(d.title): Frist \(day)", date)
            }
        }
        return best
    }
}
enum DayKey { static func of(_ d: Date) -> String { HabitLogic.key(d) } }

struct FocusMenu: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        Menu {
            ForEach([15, 25, 50, 90], id: \.self) { m in Button("\(m) Minuten") { c.startFocus(minutes: m) } }
        } label: { Text("Fokus").font(.ui(15, .semibold)).foregroundStyle(Ink.primary).padding(.horizontal, 20).frame(minHeight: 48).modifier(ButtonFace(filled: false)) }
    }
}

/// Ziehgeste, die nur in einem bestimmten Bereich greift und dort Vorrang vor dem Seitenwischen hat.
struct Grab: UIGestureRecognizerRepresentable {
    enum Change { case began(CGPoint), moved(CGPoint, CGSize), ended }
    var inside: (CGPoint) -> Bool
    var act: (Change) -> Void

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var inside: (CGPoint) -> Bool = { _ in false }
        let converter: CoordinateSpaceConverter
        init(_ c: CoordinateSpaceConverter) { converter = c }
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            // Die Geste hängt an der ganzen Fläche der App, deshalb in den eigenen Raum umrechnen
            let p = converter.localLocation, t = converter.localTranslation ?? .zero
            return inside(CGPoint(x: p.x - t.x, y: p.y - t.y))
        }
        // Das Seitenwischen wartet, bis klar ist, dass hier nichts gegriffen wurde
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(converter) }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer(); g.maximumNumberOfTouches = 1; g.delegate = context.coordinator; context.coordinator.inside = inside
        return g
    }
    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) { context.coordinator.inside = inside }
    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let p = context.converter.localLocation, t = context.converter.localTranslation ?? .zero
        switch g.state {
        case .began: act(.began(CGPoint(x: p.x - t.x, y: p.y - t.y))); act(.moved(p, CGSize(width: t.x, height: t.y)))
        case .changed: act(.moved(p, CGSize(width: t.x, height: t.y)))
        case .ended, .cancelled, .failed: act(.ended)
        default: break
        }
    }
}

/// Vorschlag der KI. Nichts landet im Kalender, bevor hier bestätigt wurde.
struct PlanPanel: View {
    @Environment(Conductor.self) private var c
    @State private var items: [PlacedItem] = []

    private var count: Int { items.filter(\.include).count }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Emerge("Vorschlag", font: .wide(22, .semibold)).padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 8)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach($items) { $item in row($item).rise(items.firstIndex { $0.id == item.id } ?? 0) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 12) {
                ActionButton(title: "Verwerfen") { withAnimation(.torque) { c.plan = nil } }
                Spacer()
                ActionButton(title: count == 1 ? "1 eintragen" : "\(count) eintragen", icon: "checkmark", filled: true) { c.commitPlan(items) }
                    .disabled(count == 0).opacity(count == 0 ? 0.4 : 1)
            }
            .padding(16)
        }
        .plate(strong: true)
        .padding(.horizontal, 16).padding(.bottom, 12)
        .onAppear { items = c.plan ?? [] }
        .onChange(of: c.plan) { _, new in if let new { items = new } }
        .transition(.opacity)
    }
    private func row(_ item: Binding<PlacedItem>) -> some View {
        let v = item.wrappedValue
        return HStack(alignment: .top, spacing: 12) {
            Button { withAnimation(.quick) { item.wrappedValue.include.toggle() } } label: {
                Image(systemName: v.include ? "checkmark.square.fill" : "square").font(.ui(20))
                    .foregroundStyle(v.include ? c.accent : Ink.muted).frame(width: 44, height: 44)
            }
            .accessibilityLabel(v.include ? "\(v.title) wird eingetragen" : "\(v.title) wird ausgelassen")
            VStack(alignment: .leading, spacing: 4) {
                TextField("Titel", text: item.title).font(.ui(17, .medium)).foregroundStyle(Ink.primary)
                DatePicker("Beginn", selection: Binding(get: { item.wrappedValue.start }, set: { new in
                    let length = item.wrappedValue.end.timeIntervalSince(item.wrappedValue.start)
                    item.wrappedValue.start = new; item.wrappedValue.end = new.addingTimeInterval(length)
                    item.wrappedValue.conflict = c.agenda.events.first { !$0.isAllDay && $0.start < new.addingTimeInterval(length) && $0.end > new }?.title
                }))
                .labelsHidden().environment(\.locale, .de)
                Text(detail(v)).font(.small).foregroundStyle(v.conflict == nil ? Ink.secondary : Color(hex: 0xFFB35C))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 8)
        .opacity(v.include ? 1 : 0.45)
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1).padding(.leading, 64) }
    }
    private func detail(_ v: PlacedItem) -> String {
        if let x = v.conflict {
            switch x {
            case "Tagesende": return "Passt nicht mehr in diesen Tag"
            case "Vergangenes Datum": return "Liegt in der Vergangenheit"
            default: return "Überschneidet sich oder liegt knapp an: \(x)"
            }
        }
        if v.kind == .reminder { return "Erinnerung" }
        let min = Int(v.end.timeIntervalSince(v.start) / 60)
        return v.fixed ? "\(min) Minuten" : "\(min) Minuten, in eine Lücke gelegt"
    }
}
