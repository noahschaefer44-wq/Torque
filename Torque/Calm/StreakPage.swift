import SwiftUI
import TorqueCore

struct StreakPage: View {
    @Environment(Conductor.self) private var c
    @State private var week = 0          // 0 = diese Woche
    @State private var goal = false
    private let cal = Calendar.current
    private var s: Streaks { .shared }
    private var monday: Date { let now = cal.startOfDay(for: Date()); return cal.date(byAdding: .day, value: 1 - HabitLogic.weekday(now) + week * 7, to: now) ?? now }
    var body: some View {
        let good = s.goodDays.count, left = s.toReward, level = s.level, jokers = s.jokersLeft()
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title(left)).font(.ui(32, .semibold)).lineSpacing(-2).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        Text("\(s.points.formatted(.number.locale(.de))) Punkte, Level \(level.level), \(jokers == 0 ? "kein Joker" : jokers == 1 ? "ein Joker" : jokers == 2 ? "zwei Joker" : "drei Joker") übrig").font(.read).foregroundStyle(Ink.secondary)
                    }
                    Spacer(minLength: 8)
                    RoundKey(icon: "plus", label: "Neuer Streak") { c.pop = .speak }
                }
                Button { goal = true } label: { RewardWay(done: min(good, s.reward.days), total: s.reward.days, picture: s.reward.picture).frame(height: 172).padding(.vertical, 8).contentShape(Rectangle()) }
                    .buttonStyle(PressStyle()).accessibilityLabel("\(good) von \(s.reward.days) guten Tagen bis \(s.reward.name)").accessibilityHint("Belohnung ändern")
                if c.habits.habits.isEmpty { Text("Sag, was du durchhalten willst: Ich will Dienstag und Freitag ins Gym, erinner mich um halb fünf.").font(.read).foregroundStyle(Ink.secondary).padding(.vertical, 12); WideKey(title: "Einsprechen") { c.pop = .speak } } else { table }
            }.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 40)
        }
        .scrollIndicators(.hidden).background(Ink.ground)
        .sheet(isPresented: $goal) { RewardPage().environment(c) }
    }
    private func title(_ left: Int) -> String {
        let name = s.reward.name
        if left == 0 { return "\(name) verdient" }
        let words = ["", "einen guten Tag", "zwei gute Tage", "drei gute Tage", "vier gute Tage", "fünf gute Tage", "sechs gute Tage", "sieben gute Tage"]
        return "Noch \(left < words.count ? words[left] : "\(left) gute Tage") bis: \(name)"
    }
    private var table: some View {
        let first = monday, days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: first) }
        return VStack(spacing: 0) {
            HStack {
                RoundKey(icon: "chevron.left", label: "Vorige Woche", fill: .clear, ink: Ink.secondary) { withAnimation(.quick) { week -= 1 } }
                Spacer()
                Text(week == 0 ? "Diese Woche" : "\(first.formatted(.dateTime.locale(.de).day().month(.abbreviated))) bis \(days.last?.formatted(.dateTime.locale(.de).day().month(.abbreviated)) ?? "")").font(.small).foregroundStyle(Ink.secondary)
                Spacer()
                RoundKey(icon: "chevron.right", label: "Nächste Woche", fill: .clear, ink: week == 0 ? Ink.line : Ink.secondary) { withAnimation(.quick) { week += 1 } }.disabled(week == 0)
            }.padding(.horizontal, -10)
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    Color.clear.frame(width: 112, height: 28)
                    ForEach(days, id: \.self) { d in
                        let today = cal.isDateInToday(d)
                        Text(DayPicker.short[HabitLogic.weekday(d) - 1]).font(.ui(14, today ? .semibold : .regular)).foregroundStyle(today ? Ink.primary : Ink.secondary).frame(maxWidth: .infinity, minHeight: 28).background(today ? Tint.today : .clear)
                    }
                }
                ForEach(c.habits.habits) { h in
                    GridRow {
                        Button { c.pop = .streak(h.id) } label: { Text(h.title).font(.ui(16)).foregroundStyle(Ink.primary).lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading).frame(width: 112, alignment: .leading).frame(minHeight: 48).contentShape(Rectangle()) }.buttonStyle(PressStyle())
                        ForEach(days, id: \.self) { d in cell(h, d) }
                    }
                }
            }
        }
    }
    private func cell(_ h: Habit, _ d: Date) -> some View {
        let done = s.isDone(h, d), joker = s.hasJoker(h, d), planned = c.habits.isPlanned(h, on: d), today = cal.isDateInToday(d), ahead = cal.startOfDay(for: d) > cal.startOfDay(for: Date())
        let seed = Int(d.timeIntervalSinceReferenceDate / 86_400) + h.title.count * 7
        return Button { withAnimation(.quick) { s.tap(h, on: d) } } label: {
            ZStack {
                if done { PenMark(kind: .cross, color: Tint.of(s.plus(h).area), seed: seed).frame(width: 32, height: 32) }
                else if joker { PenMark(kind: .loop, color: Tint.pencil, seed: seed).frame(width: 32, height: 32) }
                else if planned { Circle().fill(Ink.muted.opacity(ahead || today ? 0.5 : 0.35)).frame(width: 5, height: 5) }
            }.frame(maxWidth: .infinity, minHeight: 48).background(today ? Tint.today : .clear).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(ahead).sensoryFeedback(.impact(flexibility: .solid), trigger: done)
        .accessibilityLabel("\(h.title), \(d.longDay), \(done ? "erledigt" : joker ? "Joker" : planned ? "offen" : "nicht geplant")")
    }
}

/// Slimely kriecht den Monat entlang zur Belohnung. Jeder gute Tag ist ein Kreuz.
private struct RewardWay: View {
    var done: Int, total: Int, picture: String
    /// Ein S aus zwei Reihen, passt sich jeder Anzahl an
    private static func spot(_ i: Int, _ n: Int, _ w: Double) -> CGPoint {
        let half = max(1, (n - 2 + 1) / 2), x0 = 18.0, x1 = w - 34, step = (x1 - x0) / Double(max(1, half - 1))
        if i < half { return CGPoint(x: x0 + Double(i) * step, y: 148) }
        if i < half + 2, n > 6 { return CGPoint(x: w - 16, y: i == half ? 124 : 98) }
        let k = Double(i - half - (n > 6 ? 2 : 0)), back = Double(max(1, n - half - (n > 6 ? 2 : 0))), left = 118.0
        return CGPoint(x: x1 - k * (x1 - left) / max(1, back - 1), y: 76)
    }
    var body: some View {
        GeometryReader { g in
            let w = Double(g.size.width), spots = (0..<max(1, total)).map { Self.spot($0, total, w) }
            Canvas { ctx, _ in
                let walked = spots.prefix(max(1, done)).map { InkPoint($0.x, $0.y) }
                if done > 1 { let trail = InkEngine.stroke(walked, width: 21, seed: 3); ctx.fill(Path { p in p.addLines(trail.map { CGPoint(x: $0.x, y: $0.y) }); p.closeSubpath() }, with: .color(AppDesign.pair(0xCFDDFB, 0x1D2C52))) }
                for (i, s) in spots.enumerated() where i >= done { ctx.fill(Path(ellipseIn: CGRect(x: s.x - 3.5, y: s.y - 3.5, width: 7, height: 7)), with: .color(Ink.muted.opacity(0.55))) }
            }
            ForEach(0..<max(0, done - 1), id: \.self) { i in PenMark(kind: .cross, color: Tint.blue, seed: i * 5 + 1).frame(width: 17, height: 17).position(spots[i]) }
            PictureView(picture: picture).frame(width: 104, height: 104).position(x: 54, y: 60)
            let at = done > 0 ? spots[min(done, total) - 1] : CGPoint(x: 18, y: 148)
            SlimeView(mood: done >= total ? .happy : .calm).frame(width: 66, height: 72).position(x: done >= total ? 112 : at.x, y: at.y - 18)
        }
    }
}

private struct RewardPage: View {
    @Environment(\.dismiss) private var dismiss
    @State private var reward = Streaks.shared.reward
    @State private var choosing = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    Button { choosing = true } label: { PictureView(picture: reward.picture).frame(width: 92, height: 92) }.buttonStyle(PressStyle()).accessibilityLabel("Bild tauschen")
                    TextField("", text: $reward.name, prompt: Text("Döner").foregroundStyle(Ink.muted)).font(.ui(28, .semibold)).foregroundStyle(Ink.primary)
                }.padding(.top, 12)
                Group2(foot: "Ein guter Tag heißt: mindestens zwei Drittel von dem, was geplant war. Ein Joker zählt wie geschafft, davon gibt es drei im Monat. Am Ersten geht es von vorn los.") {
                    Stepper("\(reward.days) gute Tage im Monat", value: $reward.days, in: 5...28).font(.read).frame(minHeight: 50)
                }
                WideKey(title: "Fertig") { if reward.name.trimmingCharacters(in: .whitespaces).isEmpty { reward.name = "Döner" }; Streaks.shared.reward = reward; dismiss() }
            }.padding(20)
        }
        .presentationDetents([.medium, .large]).presentationBackground(Ink.sheet).presentationDragIndicator(.visible)
        .sheet(isPresented: $choosing) { PicturePicker(title: reward.name) { p, _ in if let p { reward.picture = p } } }
    }
}

/// Ein Streak im Monat, wie ein Kalenderblatt an der Wand
struct MonthPage: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var habit: Habit
    @State private var editing = false
    @State private var back = 0
    @State private var picked: Date?
    private let cal = Calendar.current
    private var s: Streaks { .shared }
    private func first(_ back: Int) -> Date { cal.date(byAdding: .month, value: -back, to: cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()) ?? Date() }
    private func tally(_ first: Date) -> (done: Int, planned: Int) {
        let n = cal.range(of: .day, in: .month, for: first)?.count ?? 30, today = cal.startOfDay(for: Date())
        let days = (0..<n).compactMap { cal.date(byAdding: .day, value: $0, to: first) }.filter { $0 <= today && HabitLogic.key($0) >= HabitLogic.key(habit.created) }
        let done = days.filter { s.isDone(habit, $0) }.count
        return (done, max(done, days.filter { c.habits.isPlanned(habit, on: $0) && !s.hasJoker(habit, $0) && !(cal.isDateInToday($0) && !s.isDone(habit, $0)) }.count))
    }
    var body: some View {
        let p = s.plus(habit), color = Tint.of(p.area), start = first(back), t = tally(start), today = Date()
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack { RoundKey(icon: "xmark", label: "Schließen") { dismiss() }; Spacer(); WordKey("Bearbeiten", color) { editing = true } }
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(habit.title).font(.ui(32, .semibold)).foregroundStyle(color)
                        Text("\(t.done) von \(t.planned) im \(start.formatted(.dateTime.locale(.de).month(.wide))), \(s.run(habit)) in Folge").font(.read).foregroundStyle(Ink.secondary)
                    }
                    Spacer()
                    PictureView(picture: p.picture).frame(width: 70, height: 70)
                }.padding(.top, 10).padding(.bottom, 12)
                grid(start, color)
                Text(picked.map { "\($0.longDay): \(s.isDone(habit, $0) ? "erledigt" : s.hasJoker(habit, $0) ? "Joker genommen" : "offen")" } ?? "Tipp auf einen Tag, um ihn nachzutragen oder einen Joker zu nehmen.").font(.read).foregroundStyle(Ink.secondary).padding(.vertical, 12)
                if let d = picked, !s.isDone(habit, d) {
                    HStack(spacing: 24) {
                        WordKey("Nachtragen", color) { withAnimation(.quick) { s.tap(habit, on: d) } }
                        WordKey(s.hasJoker(habit, d) ? "Joker zurücknehmen" : "Joker nehmen, noch \(s.jokersLeft(d))", Tint.pencil) { withAnimation(.quick) { s.toggleJoker(habit, on: d) } }
                    }
                } else if let d = picked { WordKey("Kreuz wegnehmen", Tint.red) { withAnimation(.quick) { s.tap(habit, on: d) } } }
                Line().padding(.top, 8)
                ForEach(1..<4, id: \.self) { n in
                    let f = first(back + n), r = tally(f)
                    if r.planned > 0 { ValueRow(title: f.formatted(.dateTime.locale(.de).month(.wide)), value: "\(r.done) von \(r.planned)") { withAnimation(.quick) { back += n; picked = nil } } }
                }
                if back > 0 { WordKey("Zurück zu diesem Monat", color) { withAnimation(.quick) { back = 0; picked = nil } } }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
        .safeAreaInset(edge: .bottom) {
            if c.habits.isPlanned(habit, on: today), !s.isDone(habit, today) {
                HStack(spacing: 10) {
                    if !p.steps.isEmpty { WideKey(title: "Schritt für Schritt", fill: color) { c.pop = .routine(habit.id) } }
                    WideKey(title: p.steps.isEmpty ? "Heute abhaken" : "Abhaken", fill: p.steps.isEmpty ? color : Ink.plate, ink: p.steps.isEmpty ? Ink.ground : Ink.primary) { withAnimation(.quick) { s.tap(habit) } }
                }.padding(.horizontal, 20).padding(.vertical, 10).background(Ink.ground)
            }
        }
        .sheet(isPresented: $editing) { StreakEditor(habit: habit, plus: p) { dismiss() }.environment(c) }
    }
    private func grid(_ start: Date, _ color: Color) -> some View {
        let lead = HabitLogic.weekday(start) - 1, count = cal.range(of: .day, in: .month, for: start)?.count ?? 30
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
            ForEach(DayPicker.short, id: \.self) { Text($0).font(.ui(14)).foregroundStyle(Ink.secondary) }
            ForEach(0..<(lead + count), id: \.self) { n in
                if n < lead { Color.clear.frame(height: 52) } else if let d = cal.date(byAdding: .day, value: n - lead, to: start) { cell(d, color) }
            }
        }
    }
    private func cell(_ d: Date, _ color: Color) -> some View {
        let done = s.isDone(habit, d), joker = s.hasJoker(habit, d), planned = c.habits.isPlanned(habit, on: d), today = cal.isDateInToday(d), ahead = d > Date(), on = picked.map { cal.isDate($0, inSameDayAs: d) } ?? false
        return Button { picked = d } label: {
            ZStack {
                if on { Circle().fill(Ink.plate).frame(width: 46, height: 46) }
                if today { Circle().fill(Ink.primary).frame(width: 36, height: 36) }
                if done { PenMark(kind: .cross, color: color.opacity(0.55), seed: cal.component(.day, from: d)).frame(width: 44, height: 44) }
                if joker { PenMark(kind: .loop, color: Tint.pencil, seed: cal.component(.day, from: d)).frame(width: 46, height: 46) }
                Text("\(cal.component(.day, from: d))").font(.ui(19, today ? .semibold : .regular)).foregroundStyle(today ? Ink.ground : planned || done ? Ink.primary : Ink.muted)
            }.frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(ahead).accessibilityLabel("\(d.longDay), \(done ? "erledigt" : joker ? "Joker" : planned ? "geplant" : "frei")")
    }
}

/// Alles, was man an einem Streak einstellen kann
struct StreakEditor: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State var habit: Habit
    @State var plus: StreakPlus
    var gone: () -> Void = {}
    @State private var choosing = false
    @State private var asking = false
    @State private var step = ""
    var body: some View {
        let color = Tint.of(plus.area)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    RoundKey(icon: "xmark", label: "Abbrechen") { dismiss() }; Spacer(); Text("Streak").font(.ui(17, .semibold)).foregroundStyle(Ink.primary); Spacer()
                    RoundKey(icon: "checkmark", label: "Sichern", fill: color, ink: Ink.ground) { save() }.disabled(habit.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                HStack(spacing: 14) {
                    Button { choosing = true } label: { PictureView(picture: plus.picture).frame(width: 74, height: 74) }.buttonStyle(PressStyle()).accessibilityLabel("Bild tauschen")
                    TextField("", text: $habit.title, prompt: Text("Gym").foregroundStyle(Ink.muted)).font(.ui(26, .medium)).foregroundStyle(Ink.primary)
                }
                DayPicker(days: $habit.weekdays, color: color)
                Group2(foot: plus.push == .until ? "Nachgehakt wird bis zu acht Mal am Tag und nie, während du schläfst oder Ruhe eingestellt ist." : nil) {
                    Toggle("Uhrzeit", isOn: Binding(get: { plus.minute != nil }, set: { plus.minute = $0 ? plus.minute ?? 1020 : nil })).font(.read).tint(Tint.green).frame(minHeight: 50)
                    if let m = plus.minute {
                        Line(); ClockPicker(title: "Los geht's", minute: Binding(get: { m }, set: { plus.minute = $0 })); Line()
                        PickRow(title: "Erinnern", value: $plus.push, options: StreakPlus.Push.allCases.map { ($0, $0.name) })
                    }
                    Line(); Stepper("\(plus.points) Punkte", value: $plus.points, in: 5...50, step: 5).font(.read).frame(minHeight: 50); Line()
                    PickRow(title: "Bereich", value: $plus.area, options: PlanArea.allCases.map { ($0, $0.name) })
                }
                steps
                if c.habits.habits.contains(where: { $0.id == habit.id }) {
                    Button("Streak löschen", role: .destructive) { asking = true }.font(.read).foregroundStyle(Tint.red).frame(maxWidth: .infinity, minHeight: 48)
                        .confirmationDialog("„\(habit.title)“ mit allen Kreuzen löschen?", isPresented: $asking, titleVisibility: .visible) { Button("Löschen", role: .destructive) { c.habits.delete(habit.id); Streaks.shared.forget(habit.id); dismiss(); gone() } }
                }
            }.padding(20)
        }
        .scrollDismissesKeyboard(.interactively).presentationBackground(Ink.sheet).presentationDragIndicator(.visible).presentationCornerRadius(34)
        .sheet(isPresented: $choosing) { PicturePicker(title: habit.title) { p, _ in plus.picture = p; plus.area = PlanArea.of(picture: p) } }
    }
    /// Geführte Schritte mit Wartezeit, etwa für Skincare
    private var steps: some View {
        Group2("Schritte", foot: "Slimely führt dich durch und stoppt die Wartezeit. „Jeden zweiten Tag“ zählt ab heute.") {
            ForEach($plus.steps) { $s in
                VStack(alignment: .leading, spacing: 0) {
                    HStack { TextField("", text: $s.title).font(.read).foregroundStyle(Ink.primary); Button { let id = s.id; afterTyping { plus.steps.removeAll { $0.id == id } } } label: { Image(systemName: "minus.circle").foregroundStyle(Tint.red).frame(width: 44, height: 44) }.accessibilityLabel("\(s.title) streichen") }
                    Stepper(s.wait == 0 ? "Danach nicht warten" : "Danach \(s.wait) Minuten warten", value: $s.wait, in: 0...45, step: 1).font(.small).foregroundStyle(Ink.secondary).frame(minHeight: 44)
                    Toggle("Jeden zweiten Tag", isOn: Binding(get: { s.every == 2 }, set: { s.every = $0 ? 2 : 1; s.anchor = $0 ? HabitLogic.key(Date()) : nil; s.daily = nil })).font(.small).foregroundStyle(Ink.secondary).tint(Tint.green).frame(minHeight: 44)
                    if s.every == 2 {
                        Toggle("Später täglich", isOn: Binding(get: { s.daily != nil }, set: { s.daily = $0 ? HabitLogic.key(Date().addingTimeInterval(14 * 86_400)) : nil })).font(.small).foregroundStyle(Ink.secondary).tint(Tint.green).frame(minHeight: 44)
                        if s.daily != nil { DatePicker("Täglich ab", selection: Binding(get: { s.daily.flatMap { StreakLogic.date($0) } ?? Date() }, set: { s.daily = HabitLogic.key($0) }), displayedComponents: .date).font(.small).environment(\.locale, .de).frame(minHeight: 44) }
                    }
                }.padding(.vertical, 6)
                Line()
            }
            TextField("", text: $step, prompt: Text("Schritt dazu").foregroundStyle(Ink.muted)).font(.read).frame(minHeight: 50).onSubmit(add)
        }
    }
    private func add() { let t = step.trimmingCharacters(in: .whitespaces); if !t.isEmpty { plus.steps.append(RoutineStep(t)) }; step = "" }
    private func save() {
        add()
        habit.title = habit.title.trimmingCharacters(in: .whitespacesAndNewlines)
        // Haken können sich seit dem Öffnen geändert haben
        if let now = c.habits.habits.first(where: { $0.id == habit.id }) { habit.done = now.done }
        c.habits.save(habit); Streaks.shared.set(plus, for: habit.id)
        if plus.picture == nil { let h = habit; Task { await Pictures.shared.find(for: h) } }
        if plus.push != .off, plus.minute != nil { Task { if await Notifier.allow() { await c.replan() } } }
        c.sounds.play(.done); dismiss()
    }
}

/// Einsprechen: Was erkannt wurde, steht farbig im Satz.
struct SpeakPage: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var typing = false
    @State private var hearing = false
    @State private var habit: Habit?
    @State private var plus = StreakPlus(title: "")
    @State private var marks: [String] = []
    @State private var busy = false
    @FocusState private var focus: Bool
    private var wantsStreak: Bool { text.range(of: #"streak|jeden|jede woche|täglich|immer|regelmäßig|serie|routine|mal die woche"#, options: [.regularExpression, .caseInsensitive]) != nil }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                RoundKey(icon: "xmark", label: "Abbrechen") { c.listener.cancel(); dismiss() }; Spacer()
                Text(habit != nil ? "Neuer Streak" : "Sag, was ansteht").font(.ui(17, .semibold)).foregroundStyle(Ink.primary); Spacer()
                RoundKey(icon: "checkmark", label: "Passt", fill: text.isEmpty ? Ink.plate : habit != nil ? Tint.of(plus.area) : Ink.primary, ink: text.isEmpty ? Ink.muted : Ink.ground) { save() }.disabled(text.isEmpty || busy)
            }.padding(.bottom, 26)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if typing { TextField("", text: $text, prompt: Text("Montag halb eins zur Post").foregroundStyle(Ink.muted), axis: .vertical).font(.ui(25)).foregroundStyle(Ink.primary).focused($focus).onChange(of: text) { _, _ in read() } }
                    else { Text(shown).font(.ui(27)).lineSpacing(5).foregroundStyle(Ink.primary).frame(maxWidth: .infinity, alignment: .leading).onTapGesture { typing = true; focus = true } }
                    if let h = habit { streak(h) } else if !text.isEmpty { single }
                }
            }.scrollDismissesKeyboard(.interactively)
            HStack(spacing: 14) {
                Text(hearing ? "Ich höre zu." : text.isEmpty ? "Tipp auf mich und red. Auch „Mach den Dark Mode an“ versteh ich." : "Stimmt was nicht? Tipp auf den Satz oder sag es noch mal.").font(.read).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, alignment: .leading)
                Button { listen() } label: {
                    SlimeView(mood: .calm, level: { c.listener.level }, talking: hearing).frame(width: 92, height: 98)
                        .overlay(alignment: .bottomTrailing) { Image(systemName: hearing ? "stop.fill" : "mic.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.ground).frame(width: 42, height: 42).background(Ink.primary, in: Circle()).overlay { Circle().strokeBorder(Ink.ground, lineWidth: 3) } }
                }.buttonStyle(SquishStyle()).accessibilityLabel(hearing ? "Fertig" : "Sprechen")
            }.padding(.top, 10)
        }
        .padding(20)
        .onAppear { if UserDefaults.standard.string(forKey: "show") == nil { listen() } else { text = "Ich will Dienstag, Mittwoch, Freitag und Samstag ins Gym, erinner mich um halb fünf und lass nicht locker"; read() } }
        .onDisappear { if hearing { c.listener.cancel(); c.state = .idle } }
    }
    private var shown: AttributedString {
        let raw = hearing ? c.listener.transcript : text
        var a = AttributedString(raw.isEmpty ? (hearing ? "Red einfach los" : "Montag halb eins zur Post. Oder: jeden Dienstag ins Gym.") : raw)
        if raw.isEmpty { a.foregroundColor = Ink.muted; return a }
        for m in marks { if let r = a.range(of: m, options: .caseInsensitive) { a[r].foregroundColor = Tint.of(plus.area) } }
        if let h = habit, let r = a.range(of: h.title, options: .caseInsensitive) { a[r].foregroundColor = Tint.of(plus.area) }
        return a
    }
    private func streak(_ h: Habit) -> some View {
        VStack(spacing: 0) {
            Line(); DayPicker(days: Binding(get: { habit?.weekdays ?? [] }, set: { habit?.weekdays = $0 }), color: Tint.of(plus.area)); Line()
            if let m = plus.minute { ClockPicker(title: "Erinnerung", minute: Binding(get: { m }, set: { plus.minute = $0 })) } else { ValueRow(title: "Erinnerung", value: "Uhrzeit wählen", last: true) { plus.minute = 1020 } }
            Line()
            PickRow(title: "Nachhaken", value: $plus.push, options: StreakPlus.Push.allCases.map { ($0, $0.name) })
            Line()
            Stepper("\(plus.points) Punkte", value: $plus.points, in: 5...50, step: 5).font(.read).frame(minHeight: 50); Line()
            HStack { Text("Bild").font(.read).foregroundStyle(Ink.primary); Spacer(); PictureView(picture: plus.picture).frame(width: 40, height: 40) }.frame(minHeight: 50)
            WordKey("Kein Streak, nur einmal", Ink.secondary) { withAnimation(.quick) { habit = nil } }
        }
    }
    private var single: some View {
        let v = QuickSort.sort(text, now: Date()), art = Pictures.shared.code(v.title)
        return VStack(alignment: .leading, spacing: 0) {
            Line()
            HStack(spacing: 12) {
                PictureView(picture: art.picture, drawing: art.drawing).frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 1) { Text(v.title).font(.ui(17, .medium)).foregroundStyle(Ink.primary); Text([v.kind.name, v.when.map { $0.hasTime ? "\($0.start.longDay), \($0.start.clock)" : $0.start.longDay } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")).font(.small).foregroundStyle(Ink.secondary) }
            }.frame(minHeight: 64)
            Line()
            WordKey("Daraus einen Streak machen", Tint.blue) { withAnimation(.quick) { streakify() } }
        }
    }
    private func listen() {
        if hearing { c.listener.stop(); return }
        c.stopAll(); typing = false
        Task {
            do {
                hearing = true; c.state = .listening; c.sounds.play(.open)
                try await c.listener.start(autoStop: true) { t in hearing = false; c.state = .idle; if !t.isEmpty, !handOver(t) { text = t; withAnimation(.quick) { read() }; Task { _ = await guess(t) } } }
            } catch { hearing = false; c.state = .idle; typing = true; c.say(error.localizedDescription) }
        }
    }
    /// Befehle an die App und Fragen sind keine Aufgabe. true: hier gibt es nichts mehr abzulegen.
    private func handOver(_ t: String) -> Bool {
        let order = AppCommand.parse(t, now: Date()) != nil
        guard order || Speech.isQuestion(t) && Router.intent(for: t) != .plan else { return false }
        c.pop = nil
        // Antworten stehen im Gespräch, ein Befehl läuft da, wo man gerade ist
        if !order { c.open(.chat) }
        c.submit(t)
        return true
    }
    /// Klingt nach der App, die Regeln kennen den Satz aber nicht: kurz die KI fragen
    private func guess(_ t: String) async -> Bool {
        guard AppCommand.mayMean(t), c.brain.canAnswer, let hit = await c.guess(t), text == t else { return false }
        c.pop = nil; c.announce(t, c.carryOut(hit))
        return true
    }
    private func read() { let s = StreakLogic.parse(text, now: Date()); marks = s?.marks ?? []
        // Mehrere Tage oder „lass nicht locker“ heißt: regelmäßig
        if (s?.marks.count ?? 0) > 1 || s?.push == .until || wantsStreak { streakify() } else { habit = nil } }
    private func streakify() {
        guard let s = StreakLogic.parse(text, now: Date()) else { return }
        plus = StreakPlus(title: s.title, minute: s.minute, push: s.minute == nil ? .off : s.push); marks = s.marks
        habit = Habit(id: habit?.id ?? UUID(), title: s.title, symbol: "circle", kind: plus.area == .gym ? .training : .routine, weekdays: s.weekdays)
    }
    private func save() {
        if hearing { c.listener.stop(); return }
        if let h = habit {
            c.habits.save(h); Streaks.shared.set(plus, for: h.id); c.sounds.play(.done)
            Task { if plus.minute != nil { _ = await Notifier.allow() }; await Pictures.shared.find(for: h); await c.replan() }
            c.tab = .streak; dismiss(); return
        }
        if handOver(text) { return }
        busy = true
        Task {
            defer { busy = false }
            if await guess(text) { return }
            do { let f = try await QuickNote.shared.file(text); _ = await Notifier.allow(); c.sounds.play(.done); dismiss(); c.say(f.spoken) } catch { c.say(error.localizedDescription) }
        }
    }
}
