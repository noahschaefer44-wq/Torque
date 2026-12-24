import SwiftUI

/// Live-Gespräch. Der Kern füllt die Bühne und bewegt sich mit der echten Stimme.
struct TalkScreen: View {
    @Environment(Conductor.self) private var c
    @State private var held = false
    private var line: String {
        switch c.talk.phase {
        case .listening: c.listener.transcript.isEmpty ? "Ich höre zu" : c.listener.transcript
        case .thinking: c.step ?? "Moment"
        case .speaking: Blocks.visible(c.live.isEmpty ? c.chat.messages.last?.text ?? "" : c.live)
        case .idle: c.talk.problem ?? "Halt die Taste und red. Oder tipp den Kern an."
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(c.brain.lastModelName.isEmpty ? c.brain.activeModelName : c.brain.lastModelName).font(.small).foregroundStyle(Ink.secondary)
                Spacer()
                Button { c.back() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.primary).frame(width: 46, height: 46).glassEffect(.regular.interactive(), in: .circle) }.accessibilityLabel("Gespräch beenden")
            }.padding(.horizontal, 24).padding(.top, 10)
            CoreSlot(module: .voice, fill: 0.43).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle()).onTapGesture { c.talk.tap() }
                .accessibilityLabel("Unterbrechen oder weiterreden").accessibilityAddTraits(.isButton)
            ScrollView {
                Text(line).font(.wide(24, .medium)).lineSpacing(7).multilineTextAlignment(.center).foregroundStyle(c.talk.phase == .listening && c.listener.transcript.isEmpty ? Ink.secondary : Ink.primary)
                    .frame(maxWidth: .infinity).padding(.horizontal, 32).padding(.bottom, 22).contentTransition(.opacity).animation(.quick, value: line)
            }.scrollIndicators(.hidden).defaultScrollAnchor(.bottom).frame(height: 190)
            Text(held ? "Loslassen zum Senden" : "Halten zum Sprechen").font(.ui(17, .semibold)).foregroundStyle(Ink.onLight)
                .frame(maxWidth: .infinity, minHeight: 64).background(held ? c.accent : Ink.primary, in: Capsule()).scaleEffect(held ? 0.97 : 1)
                .contentShape(Capsule())
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !held { held = true; c.talk.press() } }.onEnded { _ in held = false; c.talk.release() })
                .sensoryFeedback(.impact(weight: .heavy), trigger: held).animation(.quick, value: held)
                .padding(.horizontal, 24).padding(.bottom, 20)
                .accessibilityElement().accessibilityLabel("Sprechen").accessibilityAddTraits(.isButton).accessibilityAction { c.talk.tap() }
        }
    }
}

/// Fokus: Die Feder läuft mit der echten Restzeit ab.
struct FocusScreen: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            ZStack {
                CoreSlot(module: .focus, fill: 0.46)
                if let end = c.focusEnd { FocusClock(end: end) }
            }.frame(height: 400)
            Spacer()
            if let next = c.agenda.events.first(where: { !$0.isAllDay && $0.start > Date() }), let end = c.focusEnd, next.start < end.addingTimeInterval(1800) {
                Text("Danach \(next.start.clock) \(next.title)").font(.read).foregroundStyle(Ink.secondary)
            }
            ActionButton(title: "Beenden") { c.stopFocus(done: false) }.padding(.vertical, 24)
        }
    }
}

struct HabitsScreen: View {
    @Environment(Conductor.self) private var c
    @State private var editing: Habit?
    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(module: .habits, sub: sub, core: 96)
            ScrollView {
                VStack(spacing: 12) {
                    if let h = c.links.health { health(h) }
                    ForEach(c.habits.habits) { h in HabitRow(habit: h) { editing = h } }
                    if c.habits.habits.isEmpty { Text("Leg fest, was du regelmäßig machen willst. Gezählt werden nur die Tage, die du auswählst, ein freier Tag reißt also keine Serie.").font(.read).lineSpacing(4).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8) }
                    ActionButton(title: "Serie anlegen", filled: c.habits.habits.isEmpty) { editing = Habit(title: "", symbol: "figure.run", kind: .training, weekdays: [1, 3, 5]) }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                }.padding(.horizontal, 20).padding(.bottom, 32)
            }.scrollIndicators(.hidden)
        }
        .sheet(item: $editing) { h in HabitEditor(habit: h).environment(c).environment(\.accent, c.accent) }
    }
    private var sub: String {
        let best = c.habits.habits.map { c.habits.streak($0, now: Date()) }.max() ?? 0
        return best > 0 ? "Längste laufende Serie: \(best)" : "Noch keine Serie"
    }
    private func health(_ h: HealthDay) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            number(h.steps.formatted(.number.locale(.de)), "Schritte")
            if let s = h.sleepHours { number(s.formatted(.number.locale(.de).precision(.fractionLength(1))), "Stunden Schlaf") }
            if let w = h.workouts.first { number("\(w.minutes)", "Minuten \(w.name)") }
            Spacer(minLength: 0)
        }.padding(16).plate()
    }
    private func number(_ v: String, _ n: String) -> some View { VStack(alignment: .leading, spacing: 2) { Text(v).font(.wide(26)).monospacedDigit().foregroundStyle(Ink.primary).lineLimit(1).minimumScaleFactor(0.7); Text(n).font(.small).foregroundStyle(Ink.secondary).lineLimit(1) }.accessibilityElement(children: .combine) }
}

private struct HabitRow: View {
    @Environment(Conductor.self) private var c
    var habit: Habit
    var edit: () -> Void
    private var week: [Date] {
        let cal = Calendar.current, today = cal.startOfDay(for: Date()), back = (cal.component(.weekday, from: today) + 5) % 7
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0 - back, to: today) }
    }
    var body: some View {
        let now = Date(), streak = c.habits.streak(habit, now: now), today = habit.done.contains(DayKey.of(now))
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Text("\(streak)").font(.wide(40)).monospacedDigit().foregroundStyle(streak > 0 ? c.accent : Ink.muted).contentTransition(.numericText()).frame(minWidth: 52, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) { Text(habit.title).font(.ui(18, .medium)).foregroundStyle(Ink.primary); Text(streak == 0 ? "Noch keine Serie" : streak == 1 ? "Mal in Folge" : "Male in Folge").font(.small).foregroundStyle(Ink.secondary) }
                Spacer()
                Button { withAnimation(.torque) { c.habits.toggle(habit.id, on: now) }; if !today { c.driver.pulse(1); c.sounds.play(.done) } } label: {
                    Image(systemName: today ? "checkmark" : habit.symbol).font(.system(size: 20, weight: .semibold)).contentTransition(.symbolEffect(.replace)).foregroundStyle(today ? Ink.onLight : Ink.primary)
                        .frame(width: 54, height: 54).background(today ? AnyShapeStyle(c.accent) : AnyShapeStyle(Ink.field), in: Circle())
                }.buttonStyle(PressStyle()).accessibilityLabel(today ? "Heute erledigt, zurücknehmen" : "Heute erledigt")
            }
            HStack(spacing: 0) {
                ForEach(week, id: \.self) { d in
                    let n = (Calendar.current.component(.weekday, from: d) + 5) % 7 + 1, plan = habit.weekdays.contains(n), done = habit.done.contains(DayKey.of(d))
                    VStack(spacing: 6) {
                        Circle().fill(done ? AnyShapeStyle(c.accent) : AnyShapeStyle(Color.clear)).overlay { Circle().strokeBorder(plan ? (done ? .clear : Ink.muted) : Ink.line, lineWidth: plan ? 1.5 : 1) }.frame(width: 16, height: 16)
                        Text(d.formatted(.dateTime.locale(.de).weekday(.narrow))).font(.ui(13)).foregroundStyle(plan ? Ink.secondary : Ink.muted)
                    }.frame(maxWidth: .infinity)
                }
            }.accessibilityHidden(true)
        }
        .padding(16).plate().contentShape(Rectangle()).onTapGesture(perform: edit).accessibilityAction(named: "Bearbeiten", edit)
    }
}
private struct HabitEditor: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State var habit: Habit
    private let symbols = ["figure.run", "dumbbell", "figure.climbing", "bicycle", "figure.pool.swim", "book", "brain", "bed.double", "drop", "fork.knife", "pencil", "guitars"]
    private let names = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                TextField("", text: $habit.title, prompt: Text("Was willst du halten?").foregroundStyle(Ink.muted)).font(.wide(24)).foregroundStyle(Ink.primary)
                Tuner(options: [(Habit.Kind.training, "Training"), (Habit.Kind.routine, "Routine")], selection: $habit.kind)
                HStack(spacing: 6) {
                    ForEach(1...7, id: \.self) { d in
                        let on = habit.weekdays.contains(d)
                        Button { if on { habit.weekdays.remove(d) } else { habit.weekdays.insert(d) } } label: { Text(names[d - 1]).font(.ui(15, .medium)).foregroundStyle(on ? Ink.onLight : Ink.secondary).frame(maxWidth: .infinity, minHeight: 46).background(on ? AnyShapeStyle(c.accent) : AnyShapeStyle(Ink.field), in: .rect(cornerRadius: 12)) }.buttonStyle(PressStyle()).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                    ForEach(symbols, id: \.self) { s in Button { habit.symbol = s } label: { Image(systemName: s).font(.system(size: 20)).foregroundStyle(habit.symbol == s ? c.accent : Ink.secondary).frame(maxWidth: .infinity, minHeight: 48) }.accessibilityAddTraits(habit.symbol == s ? .isSelected : []) }
                }
                if habit.kind == .training { Toggle("Trainings aus Apple Health zählen mit", isOn: $habit.healthLinked).toggleStyle(.flip).onChange(of: habit.healthLinked) { _, on in if on { Task { await c.links.connectHealth(); if let p = c.links.healthProblem { c.say(p); habit.healthLinked = false } } } } }
                HStack {
                    if c.habits.habits.contains(where: { $0.id == habit.id }) { Button("Löschen", role: .destructive) { c.habits.delete(habit.id); dismiss() }.font(.ui(16)).frame(minHeight: 48) }
                    Spacer()
                    ActionButton(title: "Speichern", filled: true) { habit.title = habit.title.trimmingCharacters(in: .whitespaces); c.habits.save(habit); dismiss() }.disabled(habit.title.trimmingCharacters(in: .whitespaces).isEmpty || habit.weekdays.isEmpty)
                }
            }.padding(24).padding(.top, 16)
        }.modifier(Notices()).presentationDetents([.large]).presentationDragIndicator(.visible).presentationBackground(Color(red: 0.05, green: 0.043, blue: 0.035))
    }
}
