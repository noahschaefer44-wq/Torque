import SwiftUI
import TorqueCore

/// Geführte Routine: Slimely sinkt, während etwas trocknet. Ist er unten, geht es weiter.
struct RoutinePage: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var habit: Habit
    @State private var at = 0
    @State private var from = Date()
    @State private var until: Date?
    private let night = Color(hex: 0x0B1330), soft = Color(hex: 0xB9C6EA)
    private var steps: [RoutineStep] { Streaks.shared.plus(habit).steps.filter { $0.due(on: Date()) } }
    var body: some View {
        let steps = steps, step = steps.indices.contains(at) ? steps[at] : nil
        ZStack(alignment: .topLeading) {
            night.ignoresSafeArea()
            TimelineView(.animation(minimumInterval: 1 / 20)) { t in
                SinkingSlime(level: level(t.date), time: t.date.timeIntervalSinceReferenceDate)
            }.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    RoundKey(icon: "xmark", label: "Schließen", fill: .white.opacity(0.14), ink: .white) { stop(); dismiss() }
                    Spacer()
                    Text(step == nil ? "Fertig" : "Schritt \(at + 1) von \(steps.count)").font(.read).foregroundStyle(soft)
                }
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(step?.title ?? "Alles drauf").font(.ui(32, .semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                        Text(line(steps, step)).font(.read).foregroundStyle(soft).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    PictureView(picture: step.flatMap { PictureBook.match($0.title) } ?? Streaks.shared.plus(habit).picture ?? "tube", plain: false).frame(width: 84, height: 84)
                }.padding(.top, 22)
                // Oben auf dem Nachtblau, damit Slimelys Gesicht frei bleibt
                if let until { Text(timerInterval: from...max(until, from), countsDown: true).font(.ui(96, .medium)).monospacedDigit().foregroundStyle(.white).minimumScaleFactor(0.6).lineLimit(1).shadow(color: night.opacity(0.5), radius: 8).padding(.top, 4) }
                Spacer()
                buttons(steps, step)
            }.padding(20)
        }
        .environment(\.colorScheme, .dark).preferredColorScheme(.dark).statusBarHidden(false)
        .task(id: until) {
            guard let until else { return }
            let left = until.timeIntervalSinceNow
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            if !Task.isCancelled { c.sounds.play(.done); next() }
        }
        .onAppear { KeepAwake.set("routine", true); if UserDefaults.standard.string(forKey: "show") != nil, steps.count > 1 { from = Date().addingTimeInterval(-250); until = Date().addingTimeInterval(504); at = 1 } }
        .onDisappear { KeepAwake.set("routine", false) }
    }
    private func level(_ now: Date) -> Double {
        guard let until else { return 0.5 }
        let all = until.timeIntervalSince(from)
        return all > 0 ? min(1, max(0, until.timeIntervalSince(now) / all)) : 0
    }
    private func line(_ steps: [RoutineStep], _ step: RoutineStep?) -> String {
        guard let step else { return "Punkte sind drauf. Finger weg vom Gesicht." }
        let after = steps.indices.contains(at + 1) ? steps[at + 1].title : nil
        if until != nil { return "Trocknet gerade. Bin ich unten, geht's weiter" + (after.map { " mit \($0)." } ?? ".") }
        return step.wait > 0 ? "Danach warten wir \(step.wait) Minuten, ich stopp die Zeit." : after.map { "Danach \($0)." } ?? "Das ist der letzte Schritt."
    }
    @ViewBuilder private func buttons(_ steps: [RoutineStep], _ step: RoutineStep?) -> some View {
        VStack(spacing: 6) {
            if let step {
                WideKey(title: until != nil ? "Ist schon trocken" : step.wait > 0 ? "Drauf, Zeit läuft" : at + 1 < steps.count ? "Erledigt" : "Fertig", fill: .white, ink: Color(hex: 0x12265E)) { if until != nil || step.wait == 0 { next() } else { wait(step.wait) } }
                if until != nil { WordKey("Noch fünf Minuten", .white) { if let u = until { until = u.addingTimeInterval(300); note() } } }
                else if at > 0 { WordKey("Schritt zurück", .white) { at -= 1 } }
            } else { WideKey(title: "Schließen", fill: .white, ink: Color(hex: 0x12265E)) { dismiss() } }
        }
    }
    private func wait(_ minutes: Int) { from = Date(); withAnimation(.torque) { until = Date().addingTimeInterval(Double(minutes) * 60) }; Task { _ = await Notifier.allow(); note() } }
    private func note() {
        let next = steps.indices.contains(at + 1) ? steps[at + 1].title : nil, end = until
        Task { await Notifier.timer("routine", at: end, title: "Ist trocken", body: next.map { "Weiter mit \($0)." } ?? "Das war's schon.") }
    }
    private func stop() { until = nil; Task { await Notifier.timer("routine", at: nil, title: "", body: "") } }
    private func next() {
        stop()
        withAnimation(.torque) { at += 1 }
        if at >= steps.count, !Streaks.shared.isDone(habit, Date()) { Streaks.shared.tap(habit) }
    }
}
/// Slimely als Fläche über die ganze Breite, `level` 1 = oben, 0 = unten
private struct SinkingSlime: View {
    var level: Double
    var time: Double
    var body: some View {
        Canvas { g, size in
            let w = Double(size.width), h = Double(size.height), top = h * (0.67 - 0.21 * level)
            func wave(_ x: Double) -> Double { top + 13 * sin(x / 58 + time * 0.8) + 7 * sin(x / 27 - time * 0.5) }
            var body = Path(), edge = Path()
            body.move(to: CGPoint(x: -10, y: h + 10))
            for i in 0...60 { let x = -10 + (w + 20) * Double(i) / 60, p = CGPoint(x: x, y: wave(x)); body.addLine(to: p); if i == 0 { edge.move(to: p) } else { edge.addLine(to: p) } }
            body.addLine(to: CGPoint(x: w + 10, y: h + 10)); body.closeSubpath()
            g.fill(body, with: .color(Color(hex: 0x2F5BD0)))
            g.stroke(edge, with: .color(Color(hex: 0x0A1230)), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            let y = top + 62, mid = w / 2, ink = Color(hex: 0x0A1230), blink = time.truncatingRemainder(dividingBy: 4.3) < 0.15
            func dot(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ c: Color) { g.fill(Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)), with: .color(c)) }
            for (x, side) in [(mid - 56, -1.0), (mid + 56, 1.0)] {
                if blink { g.stroke(Path { $0.move(to: CGPoint(x: x - 13, y: y)); $0.addQuadCurve(to: CGPoint(x: x + 13, y: y), control: CGPoint(x: x, y: y + 8)) }, with: .color(ink), style: StrokeStyle(lineWidth: 5, lineCap: .round)) }
                else { dot(x, y, 14, 18, ink); dot(x - 4, y - 7, 5, 6, .white); dot(x + 5, y + 8, 2.6, 2.6, .white) }
                dot(x + side * 22, y + 24, 13, 7, Color(hex: 0x8A62B8))
            }
            g.stroke(Path { p in p.move(to: CGPoint(x: mid - 14, y: y + 14)); p.addQuadCurve(to: CGPoint(x: mid, y: y + 14), control: CGPoint(x: mid - 7, y: y + 26)); p.addQuadCurve(to: CGPoint(x: mid + 14, y: y + 14), control: CGPoint(x: mid + 7, y: y + 26)) }, with: .color(ink), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            g.stroke(Path { p in p.move(to: CGPoint(x: 34, y: wave(34) + 24)); p.addQuadCurve(to: CGPoint(x: 96, y: wave(96) + 22), control: CGPoint(x: 62, y: wave(62) + 12)) }, with: .color(.white), style: StrokeStyle(lineWidth: 7, lineCap: .round))
        }.accessibilityHidden(true)
    }
}

// MARK: Gym

struct GymPage: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    private var g: GymBook { .shared }
    @State private var open: UUID?
    @State private var editing: GymPlan?
    @State private var record: String?
    @State private var asking = false
    var body: some View {
        Group { if let day = g.open { running(day) } else { start } }
            .background(Ink.ground)
            .sheet(item: $editing) { p in GymEditor(plan: p).environment(c) }
    }
    private var start: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack { RoundKey(icon: "xmark", label: "Schließen") { dismiss() }; Spacer(); WordKey("Neuer Plan", Tint.green) { editing = GymPlan(name: "", weekdays: [], exercises: []) } }
                HStack(alignment: .top) { Text(g.today.map { "Heute: \($0.name)" } ?? "Bau dir einen Plan").font(.ui(32, .semibold)).foregroundStyle(Ink.primary); Spacer(); PictureView(picture: "hantel").frame(width: 84, height: 84) }
                if let p = g.today {
                    Text(p.exercises.joined(separator: ", ")).font(.read).foregroundStyle(Ink.secondary)
                    WideKey(title: "Training starten", fill: Tint.green) { withAnimation(.torque) { g.start(p) } }
                } else {
                    Text("Sag, welche Übungen zu welchem Tag gehören. Danach weiß Slimely bei jedem Satz, was du letztes Mal geschafft hast.").font(.read).foregroundStyle(Ink.secondary)
                    WideKey(title: "Plan anlegen", fill: Tint.green) { editing = GymPlan(name: "", weekdays: [], exercises: []) }
                }
                ForEach(g.plans) { p in
                    HStack { Button { withAnimation(.torque) { g.start(p) } } label: { VStack(alignment: .leading, spacing: 0) { Text(p.name).font(.read).foregroundStyle(Ink.primary); Text(p.weekdays.map { DayPicker.short[$0 - 1] }.joined(separator: ", ")).font(.small).foregroundStyle(Ink.secondary) }.frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(PressStyle()); WordKey("Ändern", Tint.green) { editing = p } }
                    Line()
                }
                if !g.saved.days.isEmpty { Text("Zuletzt").font(.ui(15, .semibold)).foregroundStyle(Ink.secondary).padding(.top, 8) }
                ForEach(g.saved.days.suffix(8).reversed()) { d in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(d.plan), \(d.start.formatted(.dateTime.locale(.de).weekday(.wide).day().month()))").font(.read).foregroundStyle(Ink.primary)
                        Text(d.entries.compactMap { e in e.sets.max { GymLogic.strength($0) < GymLogic.strength($1) }.map { "\(e.name) \(GymLogic.text($0.kilo)) × \($0.reps)" } }.joined(separator: ", ")).font(.small).foregroundStyle(Ink.secondary)
                    }.padding(.vertical, 4)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
    }
    private func running(_ day: GymDay) -> some View {
        let now = day.entries.first { $0.id == open } ?? day.entries.first { $0.sets.contains { !$0.done } } ?? day.entries.first
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack { RoundKey(icon: "chevron.down", label: "Zur App, Training läuft weiter") { dismiss() }; Spacer(); WordKey("Beenden", Tint.green) { asking = true } }
                    .confirmationDialog("Training beenden?", isPresented: $asking, titleVisibility: .visible) { Button("Speichern und beenden") { g.finish(); dismiss() }; Button("Verwerfen", role: .destructive) { g.discard() } } message: { Text("Gespeichert werden nur abgehakte Sätze.") }
                if let e = now { table(e) }
                Text("Heute noch").font(.ui(15, .semibold)).foregroundStyle(Ink.secondary).padding(.top, 18).padding(.bottom, 2)
                ForEach(day.entries.filter { $0.id != now?.id }) { e in
                    let done = !e.sets.isEmpty && e.sets.allSatisfy(\.done)
                    Button { withAnimation(.torque) { open = e.id } } label: {
                        HStack { Text(e.name).font(.read).foregroundStyle(done ? Ink.secondary : Ink.primary).overlay { if done { PenMark(kind: .line, color: Tint.green, seed: e.name.count).frame(height: 7) } }; Spacer(); Text(e.sets.first.map { "\(GymLogic.text($0.kilo)) kg" } ?? "").font(.ui(16)).foregroundStyle(Ink.secondary) }.frame(minHeight: 50).contentShape(Rectangle())
                    }.buttonStyle(PressStyle())
                    Line()
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20).padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { if let end = g.restEnd, end > Date() { rest(end) } }
        .onAppear { KeepAwake.set("gym", true) }.onDisappear { KeepAwake.set("gym", false) }
    }
    private func table(_ e: GymEntry) -> some View {
        let old = g.before(e.name)
        return VStack(alignment: .leading, spacing: 0) {
            Text(e.name).font(.ui(32, .semibold)).foregroundStyle(Ink.primary).padding(.top, 12).padding(.bottom, 6)
            HStack(spacing: 0) { Text("").frame(width: 26); Text("Letztes Mal").frame(width: 96, alignment: .leading); Text("Kilo").frame(maxWidth: .infinity, alignment: .trailing); Text("Wdh.").frame(maxWidth: .infinity, alignment: .trailing); Text("").frame(width: 56) }.font(.ui(14)).foregroundStyle(Ink.secondary)
            ForEach(e.sets.indices, id: \.self) { i in
                HStack(spacing: 0) {
                    Text("\(i + 1)").frame(width: 26, alignment: .leading).foregroundStyle(Ink.secondary)
                    Text(old.indices.contains(i) ? "\(GymLogic.text(old[i].kilo)) × \(old[i].reps)" : "neu").font(.ui(16)).frame(width: 96, alignment: .leading).foregroundStyle(Ink.secondary)
                    NumberField(value: Binding(get: { e.sets[i].kilo }, set: { v in change(e.id, i) { $0.kilo = v } }), label: "Kilo, Satz \(i + 1)", strong: e.sets[i].done)
                    NumberField(value: Binding(get: { Double(e.sets[i].reps) }, set: { v in change(e.id, i) { $0.reps = Int(v) } }), label: "Wiederholungen, Satz \(i + 1)", strong: e.sets[i].done)
                    CheckRing(title: "Satz \(i + 1)", color: Tint.green, done: e.sets[i].done) {
                        let hit = g.tick(e.id, i)
                        withAnimation(.quick) { record = hit ? "\(GymLogic.text(e.sets[i].kilo)) Kilo, neuer Rekord" : nil }
                    }.frame(width: 56, alignment: .trailing)
                }.font(.read).frame(minHeight: 54)
                Line()
            }
            WordKey("Satz dazu", Tint.green) { g.edit { d in if let n = d.entries.firstIndex(where: { $0.id == e.id }) { var s = d.entries[n].sets.last ?? GymSet(kilo: 20, reps: 10); s.done = false; d.entries[n].sets.append(s) } } }
        }
    }
    private func change(_ id: UUID, _ i: Int, _ edit: @escaping (inout GymSet) -> Void) { g.edit { d in if let n = d.entries.firstIndex(where: { $0.id == id }), d.entries[n].sets.indices.contains(i) { edit(&d.entries[n].sets[i]) } } }
    private func rest(_ end: Date) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(timerInterval: Date()...max(end, Date()), countsDown: true).font(.ui(32, .semibold)).monospacedDigit()
                Text(record ?? "Pause").font(.small)
            }.foregroundStyle(.white)
            Spacer()
            SlimeView(mood: record == nil ? .calm : .happy, look: SlimeLook(color: 0x7CD3A2, gear: SlimeWardrobe.shared.look.gear), inside: PictureBook.code("hantel")).frame(width: 84, height: 88).offset(y: -20)
            Button { withAnimation(.quick) { g.skipRest() } } label: { Text("Weiter").font(.ui(17, .semibold)).foregroundStyle(Color(hex: 0x11502F)).padding(.horizontal, 20).frame(height: 48).background(.white, in: Capsule()) }.buttonStyle(PressStyle())
        }.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 8).background(Color(hex: 0x1B7F4B).ignoresSafeArea())
        .task(id: end) { let left = end.timeIntervalSinceNow; if left > 0 { try? await Task.sleep(for: .seconds(left)) }; if !Task.isCancelled { withAnimation(.quick) { g.skipRest() } } }
    }
}
/// Zahl mit Komma, tippbar
private struct NumberField: View {
    @Binding var value: Double
    var label: String
    var strong: Bool
    @State private var text = ""
    @FocusState private var on: Bool
    var body: some View {
        TextField("", text: $text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).font(.ui(22, .medium)).foregroundStyle(strong || on ? Ink.primary : Ink.secondary).focused($on).frame(maxWidth: .infinity, minHeight: 48)
            .onAppear { text = GymLogic.text(value) }.onChange(of: value) { _, v in if !on { text = GymLogic.text(v) } }
            .onChange(of: text) { _, t in if on, let v = Double(t.replacingOccurrences(of: ",", with: ".")), v >= 0, v < 1000 { value = v } }
            .onChange(of: on) { _, f in if !f { text = GymLogic.text(value) } }
            .accessibilityLabel(label)
    }
}
private struct GymEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var plan: GymPlan
    @State private var exercise = ""
    @State private var days: Set<Int> = []
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack { RoundKey(icon: "xmark", label: "Abbrechen") { dismiss() }; Spacer(); RoundKey(icon: "checkmark", label: "Sichern", fill: Tint.green, ink: Ink.ground) { add(); plan.weekdays = days.sorted(); GymBook.shared.save(plan); dismiss() }.disabled(plan.name.trimmingCharacters(in: .whitespaces).isEmpty) }
                TextField("", text: $plan.name, prompt: Text("Torso").foregroundStyle(Ink.muted)).font(.ui(30, .semibold)).foregroundStyle(Ink.primary)
                DayPicker(days: $days, color: Tint.green)
                Group2("Übungen", foot: "Gewichte trägst du beim Training ein. Ab dem zweiten Mal steht das letzte daneben.") {
                    ForEach(plan.exercises, id: \.self) { e in HStack { Text(e).font(.read).foregroundStyle(Ink.primary); Spacer(); Button { plan.exercises.removeAll { $0 == e } } label: { Image(systemName: "minus.circle").foregroundStyle(Tint.red).frame(width: 44, height: 44) }.accessibilityLabel("\(e) streichen") }; Line() }
                    TextField("", text: $exercise, prompt: Text("Latzug").foregroundStyle(Ink.muted)).font(.read).frame(minHeight: 50).onSubmit(add)
                }
                if GymBook.shared.plans.contains(where: { $0.id == plan.id }) { Button("Plan löschen", role: .destructive) { GymBook.shared.delete(plan); dismiss() }.font(.read).foregroundStyle(Tint.red).frame(maxWidth: .infinity, minHeight: 48) }
            }.padding(20)
        }.presentationBackground(Ink.sheet).presentationDragIndicator(.visible).onAppear { days = Set(plan.weekdays) }
    }
    private func add() { for e in exercise.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !e.isEmpty && !plan.exercises.contains(e) { plan.exercises.append(e) }; exercise = "" }
}
