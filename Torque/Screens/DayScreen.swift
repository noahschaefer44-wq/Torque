import SwiftUI
import TorqueCore

/// Der Tag als Ring. Ein Termin lässt sich greifen und auf eine andere Uhrzeit ziehen.
struct DayScreen: View {
    @Environment(Conductor.self) private var c
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var held: DayEvent?
    @State private var from = 0.0             // Stunden zwischen Finger und Beginn
    @State private var target: Date?
    @State private var area = CGSize.zero

    private var events: [DayEvent] { c.agenda.events(on: day) }
    private var timed: [DayEvent] { events.filter { !$0.isAllDay } }
    private var ring: CGFloat { min(area.width, area.height) * 0.46 * 0.92 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Emerge(title, font: .wide(34, .bold)).foregroundStyle(Ink.primary)
                    Text(summary).font(.read).foregroundStyle(Ink.secondary)
                }
                Spacer()
                HStack(spacing: 0) { arrow("chevron.left", "Voriger Tag", -1); arrow("chevron.right", "Nächster Tag", 1) }.glassEffect(.regular, in: .capsule)
            }.padding(.horizontal, 24).padding(.top, 10)
            dial.frame(maxWidth: .infinity).frame(height: 300).padding(.top, 8)
            ScrollView { rows.padding(.horizontal, 24).padding(.bottom, 24) }
                .scrollIndicators(.hidden)
                .refreshable { await c.agenda.refresh(); await c.links.refresh(); c.feedRing(day: day) }
                .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05)], startPoint: .top, endPoint: .bottom) }
        }
        .onChange(of: day) { c.feedRing(day: day) }
        .onChange(of: c.agenda.events) { c.feedRing(day: day) }
        .sensoryFeedback(.selection, trigger: target)
        .sensoryFeedback(.impact(weight: .medium), trigger: held?.id)
    }
    private var title: String {
        let cal = Calendar.current
        return cal.isDateInToday(day) ? "Heute" : cal.isDateInTomorrow(day) ? "Morgen" : day.formatted(.dateTime.locale(.de).weekday(.wide))
    }
    private var summary: String {
        let d = day.formatted(.dateTime.locale(.de).day().month(.wide))
        return timed.isEmpty ? "\(d), frei" : "\(d), \(timed.count) \(timed.count == 1 ? "Termin" : "Termine")"
    }
    private func arrow(_ icon: String, _ label: String, _ step: Int) -> some View {
        let first = Calendar.current.startOfDay(for: Date()), next = Calendar.current.date(byAdding: .day, value: step, to: day) ?? day
        let off = next < first || next.timeIntervalSince(first) > 13.5 * 86_400
        return Button { withAnimation(.torque) { day = next }; c.driver.pulse(0.25) } label: { Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(Ink.primary.opacity(off ? 0.3 : 1)).frame(width: 46, height: 46) }.disabled(off).accessibilityLabel(label)
    }

    private var dial: some View {
        ZStack {
            CoreSlot(module: .day, fill: 0.46)
            GeometryReader { g in
                ForEach([0, 6, 12, 18], id: \.self) { h in
                    let a = Double(h) / 24 * 2 * .pi, r = ring * 0.82
                    Text("\(h)").font(.ui(14)).monospacedDigit().foregroundStyle(Ink.muted).position(x: g.size.width / 2 + sin(a) * r, y: g.size.height / 2 - cos(a) * r)
                }
            }.accessibilityHidden(true)
            center
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { area = $0 }
        .contentShape(Rectangle())
        .gesture(Grab(inside: { event(at: $0) != nil }) { change in
            switch change {
            case .began(let p):
                guard let e = event(at: p) else { return }
                withAnimation(.quick) { held = e }
                from = hours(p) - hour(of: e.start); target = e.start
            case .moved(let p, _): drag(p)
            case .ended: drop()
            }
        })
    }
    @ViewBuilder private var center: some View {
        let now = Date(), show = held ?? timed.first { $0.end > now } ?? timed.last
        VStack(spacing: 2) {
            if !c.agenda.access {
                Text("Kein Zugriff").font(.wide(22)); Text("auf den Kalender").font(.read).foregroundStyle(Ink.secondary)
            } else if let e = show {
                Text((held == nil ? e.start : target ?? e.start).clock).font(.wide(46)).monospacedDigit().contentTransition(.numericText()).foregroundStyle(held == nil ? Ink.primary : c.accent)
                Text(e.title).font(.read).foregroundStyle(Ink.secondary).lineLimit(1).frame(maxWidth: ring * 1.35)
            } else { Text("Frei").font(.wide(40)); Text("kein Termin").font(.read).foregroundStyle(Ink.secondary) }
        }.foregroundStyle(Ink.primary).allowsHitTesting(false)
    }

    // MARK: Ziehen

    private func hours(_ p: CGPoint) -> Double { (atan2(p.x - area.width / 2, area.height / 2 - p.y) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1) * 24 }
    private func hour(of d: Date) -> Double { d.timeIntervalSince(day) / 3600 }
    private func event(at p: CGPoint) -> DayEvent? {
        let r = hypot(p.x - area.width / 2, p.y - area.height / 2), h = hours(p)
        guard ring > 0, abs(r - ring) < 36 else { return nil }
        return timed.filter { h > hour(of: $0.start) - 0.6 && h < hour(of: $0.end) + 0.6 }.min { abs(hour(of: $0.start) - h) < abs(hour(of: $1.start) - h) }
    }
    private func drag(_ p: CGPoint) {
        guard let e = held else { return }
        let length = e.end.timeIntervalSince(e.start) / 3600
        let h = min(24 - length, max(0, ((hours(p) - from) * 4).rounded() / 4)), new = day.addingTimeInterval(h * 3600)
        guard new != target else { return }
        withAnimation(.quick) { target = new }
        // Der Bogen folgt dem Finger, gespeichert wird erst beim Loslassen
        c.driver.events = timed.map { x in
            let s = x.id == e.id ? new : x.start, a = Float(max(0, s.timeIntervalSince(day) / 86_400)), b = Float(min(1, s.addingTimeInterval(x.end.timeIntervalSince(x.start)).timeIntervalSince(day) / 86_400))
            return SIMD4(a, max(b, a + 0.012), x.id == e.id ? 1 : 0, 0)
        }
    }
    private func drop() {
        guard let e = held, let t = target else { held = nil; return }
        withAnimation(.torque) { held = nil; target = nil }
        guard t != e.start else { c.feedRing(day: day); return }
        Task {
            do { try await c.agenda.move(e, to: t); c.sounds.play(.done); c.say("\(e.title) beginnt jetzt \(t.clock).") } catch { c.fail(error) }
            c.feedRing(day: day); await c.replan()
        }
    }

    // MARK: Liste

    private struct Task1: Identifiable { var id: String; var title: String; var time: String; var late: Bool; var done: Bool; var act: () async throws -> Void }
    private var tasks: [Task1] {
        let cal = Calendar.current, today = cal.isDateInToday(day), now = Date()
        func fits(_ d: Date?) -> Bool { d.map { cal.isDate($0, inSameDayAs: day) || (today && $0 < day) } ?? false }
        let mine = c.agenda.reminders.filter { fits($0.due) || ($0.due == nil && today) }.map { r in
            Task1(id: r.id, title: r.title, time: r.hasTime ? r.due?.clock ?? "" : "", late: !r.done && (r.due ?? .distantFuture) < (r.hasTime ? now : day), done: r.done) { try await c.agenda.toggle(r) }
        }
        let todoist = c.links.todos.filter { fits($0.due) }.map { t in
            Task1(id: t.id, title: t.title, time: t.hasTime ? t.due?.clock ?? "" : "", late: (t.due ?? .distantFuture) < (t.hasTime ? now : day), done: false) { try await c.links.complete(t) }
        }
        return mine + todoist
    }
    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(events) { e in
                let on = held?.id == e.id, past = e.end < Date()
                HStack(spacing: 12) {
                    Text(e.isAllDay ? "ganztägig" : "\((on ? target ?? e.start : e.start).clock) bis \((on ? (target ?? e.start).addingTimeInterval(e.end.timeIntervalSince(e.start)) : e.end).clock)")
                        .foregroundStyle(on ? c.accent : Ink.secondary).monospacedDigit().frame(width: 128, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
                    Text(e.title).font(.ui(17, .medium)).foregroundStyle(on ? c.accent : Ink.primary).lineLimit(2)
                    Spacer(minLength: 0)
                }.font(.read).frame(minHeight: 46).opacity(past && !on ? 0.5 : 1).accessibilityElement(children: .combine)
            }
            let list = tasks
            if !list.isEmpty {
                Text("Aufgaben").font(.wide(19)).foregroundStyle(Ink.primary).padding(.top, events.isEmpty ? 0 : 22).padding(.bottom, 4)
                ForEach(list) { t in
                    Button { Task { do { try await t.act(); c.driver.pulse(0.3); c.sounds.play(.done) } catch { c.say(error.localizedDescription) } } } label: {
                        HStack(spacing: 14) {
                            Image(systemName: t.done ? "checkmark.circle.fill" : "circle").font(.system(size: 21)).foregroundStyle(t.done ? c.accent : t.late ? Ink.warn : Ink.muted)
                            Text(t.title).strikethrough(t.done).foregroundStyle(t.done ? Ink.muted : Ink.primary).multilineTextAlignment(.leading)
                            Spacer()
                            Text(t.time).font(.small).monospacedDigit().foregroundStyle(t.late ? Ink.warn : Ink.secondary)
                        }.font(.read).frame(minHeight: 46).contentShape(Rectangle())
                    }.buttonStyle(PressStyle()).accessibilityHint(t.done ? "Wieder öffnen" : "Abhaken")
                    .contextMenu { if let x = Autopilot.shared.nags.choices.first(where: { $0.id == t.id || $0.id == "todoist." + t.id }) { NagPicker(choice: x) } }
                }
            }
            if events.isEmpty, list.isEmpty, c.agenda.access { Text("Sag unten zum Beispiel „Donnerstag 18 Uhr Klettern“, dann steht es hier.").font(.read).lineSpacing(3).foregroundStyle(Ink.secondary).padding(.top, 8) }
        }
    }
}
