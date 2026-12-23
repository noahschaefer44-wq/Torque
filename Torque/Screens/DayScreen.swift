import SwiftUI

struct DayScreen: View {
    @Environment(Conductor.self) private var c
    @State private var day = Calendar.current.startOfDay(for: Date())
    private let hour: CGFloat = 56

    private var events: [DayEvent] { c.agenda.events(on: day) }
    private var timed: [DayEvent] { events.filter { !$0.isAllDay } }
    private var days: [Date] { (0..<14).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: Calendar.current.startOfDay(for: Date())) } }

    var body: some View {
        VStack(spacing: 16) {
            ModuleHeader(module: .day, sub: summary)
            strip
            if !c.agenda.access {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Torque darf deinen Kalender noch nicht lesen.").font(.read)
                    ActionButton(title: "iOS-Einstellungen öffnen", icon: "gear") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading).plate().padding(.horizontal, 16)
                Spacer()
            } else { timeline }
        }
    }
    private var summary: String {
        let d = day.formatted(.dateTime.locale(.de).weekday(.wide).day().month(.wide))
        return events.isEmpty ? "\(d), frei" : "\(d), \(events.count) \(events.count == 1 ? "Termin" : "Termine")"
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(days, id: \.self) { d in
                    let on = d == day
                    let load = c.agenda.events(on: d).filter { !$0.isAllDay }.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } / 3600
                    Button { withAnimation(.torque) { day = d } } label: {
                        VStack(spacing: 4) {
                            Text(d.formatted(.dateTime.locale(.de).weekday(.short))).font(.ui(13)).foregroundStyle(on ? .black : Ink.secondary)
                            Text(d.formatted(.dateTime.day())).font(.wide(18, .semibold)).foregroundStyle(on ? .black : Ink.primary)
                            // Balken: verplante Stunden, voll bei zehn
                            Capsule().fill(on ? Color.black.opacity(0.6) : c.accent).frame(width: 28 * min(1, load / 10), height: 3).frame(width: 28, height: 3, alignment: .leading)
                        }
                        .frame(width: 48, height: 68)
                        .background { if on { Plate(cut: 10).fill(c.accent) } }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(d.formatted(.dateTime.locale(.de).weekday(.wide).day().month(.wide)))
                }
            }.padding(.horizontal, 16)
        }.scrollIndicators(.hidden)
    }

    private var timeline: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(events.filter(\.isAllDay)) { e in
                        HStack(spacing: 8) { Rectangle().fill(Color(hex: e.colorHex)).frame(width: 3, height: 16); Text(e.title).font(.small); Text("ganztägig").font(.small).foregroundStyle(Ink.muted) }
                            .padding(.horizontal, 20)
                    }
                    todos
                    ZStack(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { h in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(String(format: "%02d", h)).font(.ui(12).monospacedDigit()).foregroundStyle(Ink.muted).frame(width: 24, alignment: .trailing).offset(y: -8)
                                    Rectangle().fill(Ink.line).frame(height: 1)
                                }.frame(height: hour, alignment: .top).id(h)
                            }
                        }
                        GeometryReader { geo in
                            ForEach(Array(lanes(timed).enumerated()), id: \.element.event.id) { i, l in
                                block(l, width: geo.size.width - 40)
                            }
                            if Calendar.current.isDateInToday(day) {
                                TimelineView(.everyMinute) { t in
                                    HStack(spacing: 0) { Rectangle().fill(.white).frame(width: 7, height: 7).rotationEffect(.degrees(45)); Rectangle().fill(.white).frame(height: 1.5) }
                                        .offset(x: 33, y: y(t.date) - 3.5).padding(.trailing, 33)
                                }.allowsHitTesting(false)
                            }
                        }
                    }
                    .frame(height: hour * 24)
                    .padding(.horizontal, 12).padding(.top, 8)
                    .id(day)
                    .transition(.opacity)
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .refreshable { await c.agenda.refresh() }
            .onAppear { proxy.scrollTo(focusHour, anchor: .top) }
            .onChange(of: day) { withAnimation(.torque) { proxy.scrollTo(focusHour, anchor: .top) } }
        }
    }
    private var focusHour: Int {
        if Calendar.current.isDateInToday(day) { return max(0, Calendar.current.component(.hour, from: Date()) - 1) }
        return max(0, (timed.first.map { Calendar.current.component(.hour, from: $0.start) } ?? 8) - 1)
    }

    @ViewBuilder private var todos: some View {
        let list = c.agenda.reminders.filter { r in
            guard let d = r.due else { return Calendar.current.isDateInToday(day) }
            return Calendar.current.isDate(d, inSameDayAs: day) || (Calendar.current.isDateInToday(day) && d < day)
        }
        if !list.isEmpty {
            VStack(spacing: 0) {
                ForEach(list) { r in
                    Button { Task { do { try await c.agenda.toggle(r); c.driver.pulse(0.2) } catch { c.say(error.localizedDescription) } } } label: {
                        HStack(spacing: 12) {
                            Image(systemName: r.done ? "checkmark.square.fill" : "square").foregroundStyle(r.done ? c.accent : Ink.muted)
                            Text(r.title).strikethrough(r.done).foregroundStyle(r.done ? Ink.muted : Ink.primary)
                            Spacer()
                            if let d = r.due, r.hasTime { Text(d.clock).font(.small.monospacedDigit()).foregroundStyle(Ink.secondary) }
                        }.font(.read).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(PressStyle())
                }
            }.padding(.horizontal, 20)
        }
    }

    private func y(_ d: Date) -> CGFloat {
        let f = Calendar.current.dateComponents([.hour, .minute], from: d)
        return (CGFloat(f.hour ?? 0) + CGFloat(f.minute ?? 0) / 60) * hour
    }
    private struct Lane { var event: DayEvent; var column: Int; var columns: Int }
    /// Überschneidungen nebeneinander legen.
    private func lanes(_ list: [DayEvent]) -> [Lane] {
        var out: [Lane] = [], group: [Lane] = [], ends: [Date] = []
        func close() { out += group.map { Lane(event: $0.event, column: $0.column, columns: ends.count) }; group = []; ends = [] }
        for e in list.sorted(by: { $0.start < $1.start }) {
            if let last = ends.max(), e.start >= last { close() }
            if let i = ends.firstIndex(where: { $0 <= e.start }) { ends[i] = e.end; group.append(Lane(event: e, column: i, columns: 1)) }
            else { ends.append(e.end); group.append(Lane(event: e, column: ends.count - 1, columns: 1)) }
        }
        close()
        return out
    }
    private func block(_ l: Lane, width: CGFloat) -> some View {
        let next = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day
        let top = l.event.start < day ? 0 : y(l.event.start)
        let bottom = l.event.end >= next ? hour * 24 : y(l.event.end)
        let h = max(26, bottom - top - 2), w = width / CGFloat(l.columns)
        let past = l.event.end < Date()
        return HStack(alignment: .top, spacing: 8) {
            Rectangle().fill(Color(hex: l.event.colorHex)).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(l.event.title).font(.ui(15, .medium)).foregroundStyle(Ink.primary).lineLimit(h < 44 ? 1 : 3)
                if h >= 44 { Text("\(l.event.start.clock) bis \(l.event.end.clock)\(l.event.location.isEmpty ? "" : ", \(l.event.location)")").font(.ui(13).monospacedDigit()).foregroundStyle(Ink.secondary).lineLimit(1) }
            }.padding(.vertical, h < 32 ? 3 : 6)
            Spacer(minLength: 0)
        }
        .frame(width: max(40, w - 4), height: h, alignment: .topLeading)
        .background { Plate(cut: 8).fill(Color(white: 0.11).opacity(0.94)) }
        .clipShape(Plate(cut: 8))
        .opacity(past ? 0.55 : 1)
        .offset(x: 36 + CGFloat(l.column) * w, y: top + 1)
        .accessibilityElement(children: .combine)
    }
}
