import SwiftUI
import TorqueCore

enum DayKey { static func of(_ d: Date) -> String { HabitLogic.key(d) } }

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
