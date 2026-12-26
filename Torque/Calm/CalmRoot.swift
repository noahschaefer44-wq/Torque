import SwiftUI
import TorqueCore

enum CalmTab: String, CaseIterable, Identifiable {
    case today, calendar, streak, body, slimely
    var id: String { rawValue }
    var name: String { switch self { case .today: "Heute"; case .calendar: "Kalender"; case .streak: "Streak"; case .body: "Körper"; case .slimely: "Slimely" } }
    var icon: String { switch self { case .today: "checkmark.circle.fill"; case .calendar: "calendar"; case .streak: "xmark"; case .body: "heart.fill"; case .slimely: "drop.fill" } }
    var color: Color { switch self { case .today, .streak: Ink.primary; case .calendar: Tint.blue; case .body: Tint.red; case .slimely: Tint.orange } }
}
/// Was von unten aufgeht. Immer nur eins.
enum CalmPop: Identifiable, Equatable {
    case settings, brief, speak, log, gym, move, wardrobe, videos, alarm, newItem(Date), item(String), streak(UUID), routine(UUID), pack(UUID)
    var id: String {
        switch self {
        case .settings: "settings"; case .brief: "brief"; case .speak: "speak"; case .log: "log"; case .gym: "gym"; case .move: "move"; case .wardrobe: "wardrobe"; case .videos: "videos"; case .alarm: "alarm"
        case .newItem(let d): "new\(d.timeIntervalSince1970)"; case .item(let s): "item" + s; case .streak(let u): "streak\(u)"; case .routine(let u): "routine\(u)"; case .pack(let u): "pack\(u)"
        }
    }
    var full: Bool { switch self { case .gym, .routine, .brief, .log: true; default: false } }
}

extension Conductor {
    /// Bereiche mit eigenem Tab oder Fenster. false: legt sich über die Tabs.
    func openCalm(_ m: Module) -> Bool {
        func go(_ t: CalmTab) { sounds.play(.shift); withAnimation(.torque) { deep = nil; pop = nil; tab = t } }
        switch m {
        case .home: go(.today)
        case .day: go(.calendar)
        case .habits: go(.streak)
        case .body: go(.body); Task { await body.refresh(force: false) }
        case .chat: go(.slimely)
        case .journal: withAnimation(.torque) { deep = nil }; pop = .log
        case .system: pop = .settings
        default: pop = nil; return false
        }
        return true
    }
    /// Startet, was zu einem Streak gehört: geführte Schritte, Training oder einfach die Übersicht.
    func start(_ h: Habit) {
        let p = Streaks.shared.plus(h)
        withAnimation(.torque) { deep = nil }
        if !p.steps.isEmpty { pop = .routine(h.id) } else if p.area == .gym, !GymBook.shared.plans.isEmpty { pop = .gym } else { tab = .streak; pop = .streak(h.id) }
    }
    /// Bereich sichtbar? Ausgeblendetes verschwindet überall, gelöscht wird nichts.
    func shows(_ m: Module) -> Bool { !hidden.contains(m.rawValue) }
}

struct RootView: View {
    @Environment(Conductor.self) private var c
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var sheet: CalmPop?
    @State private var cover: CalmPop?
    @State private var swapping = false
    var body: some View {
        @Bindable var c = c
        ZStack {
            Ink.ground.ignoresSafeArea()
            if !c.welcomed { WelcomeScreen().modifier(Stage()).opacity(c.booted ? 1 : 0) } else {
                TabView(selection: $c.tab) {
                    ForEach(CalmTab.allCases) { t in Tab(t.name, systemImage: t.icon, value: t) { page(t) } }
                }
                .tint(c.tab.color)
                .allowsHitTesting(c.deep == nil).accessibilityHidden(c.deep != nil)
                if let m = c.deep { DeepView(module: m).id(m).background(Ink.ground.ignoresSafeArea()).transition(still ? .opacity : .move(edge: .trailing)) }
                if c.touring { Tour().transition(.move(edge: .bottom).combined(with: .opacity)) }
                VStack(spacing: 6) { RecordingBadge(); WorkBadge(); Spacer() }.padding(.top, 4).animation(.torque, value: c.state)
                if c.needsKey(.home) { LockView().background(Ink.ground.ignoresSafeArea()).transition(.opacity) }
            }
        }
        .buttonStyle(PressStyle())
        .modifier(Notices()).modifier(ConsentDialog())
        .sheet(item: $sheet) { p in PopView(pop: p).environment(c).environment(\.accent, c.accent) }
        .fullScreenCover(item: $cover) { p in PopView(pop: p).environment(c).environment(\.accent, c.accent) }
        .onChange(of: c.pop, initial: true) { _, new in swap(new) }
        .onChange(of: sheet) { _, new in if new == nil, cover == nil, !swapping { c.pop = nil } }
        .onChange(of: cover) { _, new in if new == nil, sheet == nil, !swapping { c.pop = nil } }
        .background {
            // Eigene Ansicht, weil eine Seite in SwiftUI nur ein Fenster zugleich tragen soll
            Color.clear.sheet(isPresented: Binding(get: { c.plan != nil && c.pop == nil && c.deep == nil }, set: { if !$0 { c.plan = nil } })) {
                PlanPanel().padding(.top, 20).environment(c).environment(\.accent, c.accent).presentationDetents([.medium, .large]).presentationBackground(Ink.sheet).presentationDragIndicator(.visible)
            }
            Color.clear.sheet(isPresented: Binding(get: { c.outgoing != nil }, set: { if !$0 { c.outgoing = nil } })) { if let d = c.outgoing { SendSheet(draft: d).environment(c).environment(\.accent, c.accent) } }
            Color.clear.fullScreenCover(isPresented: Binding(get: { c.meeting }, set: { c.meeting = $0 })) { MeetScreen().environment(c).environment(\.accent, c.accent) }
        }
        .environment(\.accent, c.accent).tint(c.accent)
        .onChange(of: c.pop) { _, new in if new == nil { c.look.apply() } }
        .onChange(of: phase) { _, new in if new == .active { Task { await c.becameActive() } } else if new == .background { c.becameInactive() } }
        .task {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "voicetest") { await VoiceEngine.selfTest(); return }
            #endif
            if !c.booted { await c.boot() }
        }
        .onOpenURL { if $0.scheme == "torque", $0.host() == "auth" { c.mailLink = $0.absoluteString } else { Outside.shared.handle($0) } }
        .modifier(OutsideDoor()).modifier(VoiceDoor())
    }
    private func swap(_ new: CalmPop?) {
        let old = sheet ?? cover
        guard new != old else { return }
        guard old != nil, new != nil else { show(new); return }
        // Erst zu, dann auf: Zwei Fenster zugleich nimmt iOS nicht an
        swapping = true; show(nil)
        Task { try? await Task.sleep(for: .milliseconds(520)); swapping = false; show(c.pop) }
    }
    private func show(_ p: CalmPop?) { sheet = p?.full == false ? p : nil; cover = p?.full == true ? p : nil }
    @ViewBuilder private func page(_ t: CalmTab) -> some View {
        switch t {
        case .today: TodayPage()
        case .calendar: CalendarPage()
        case .streak: StreakPage()
        case .body: CalmBody()
        case .slimely: CalmChat()
        }
    }
}

struct PopView: View {
    @Environment(Conductor.self) private var c
    var pop: CalmPop
    var body: some View {
        content
            .buttonStyle(PressStyle())
            .modifier(Notices())
            .background(Ink.ground.ignoresSafeArea())
            .presentationBackground(Ink.sheet).presentationDragIndicator(.visible).presentationCornerRadius(34)
    }
    @ViewBuilder private var content: some View {
        switch pop {
        case .settings: CalmSettings()
        case .brief: BriefPage()
        case .speak: SpeakPage()
        case .log: if c.needsKey(.journal) { LockView() } else { LogPage() }
        case .gym: GymPage()
        case .move: MovePage()
        case .wardrobe: WardrobePage()
        case .videos: VideoPage()
        case .alarm: AlarmPage()
        case .newItem(let day): PlanEditor(day: day)
        case .item(let id): PlanEditor(hit: id)
        case .streak(let id): if let h = habit(id) { MonthPage(habit: h) }
        case .routine(let id): if let h = habit(id) { RoutinePage(habit: h) }
        case .pack(let id): PackPage(id: id)
        }
    }
    private func habit(_ id: UUID) -> Habit? { c.habits.habits.first { $0.id == id } }
}

// MARK: Bausteine

/// Runder Knopf oben an einer Seite
struct RoundKey: View {
    var icon: String, label: String
    var fill: Color = Ink.plate
    var ink: Color = Ink.primary
    var size: CGFloat = 44
    var action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(ink).frame(width: size, height: size).background(fill, in: Circle()).contentShape(Circle()) }
            .buttonStyle(PressStyle()).accessibilityLabel(label)
    }
}
/// Schrift als Knopf, ohne Fläche
struct WordKey: View {
    var title: String
    var color: Color
    var action: () -> Void
    init(_ title: String, _ color: Color, action: @escaping () -> Void) { self.title = title; self.color = color; self.action = action }
    var body: some View { Button(action: action) { Text(title).font(.ui(17, .medium)).foregroundStyle(color).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(PressStyle()) }
}
/// Ring zum Abhaken
struct CheckRing: View {
    var title: String
    var color: Color
    var done: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(color, lineWidth: 1.6)
                if done { Circle().fill(color); Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.ground) }
            }.frame(width: 24, height: 24).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).sensoryFeedback(.success, trigger: done) { _, on in on }
        .accessibilityLabel(done ? "\(title), erledigt" : title).accessibilityHint(done ? "Haken wegnehmen" : "Abhaken").accessibilityAddTraits(done ? .isSelected : [])
    }
}
/// Stiftstrich, Kreuz, Kringel. Der Fingerabdruck kommt vom Datum, so sieht jeder Tag etwas anders aus und bleibt doch gleich.
struct PenMark: View {
    enum Kind { case cross, loop, line }
    var kind: Kind
    var color: Color
    var seed: Int
    var body: some View {
        let shapes = Self.shapes(kind, seed)
        Canvas { g, size in
            let k = min(size.width, size.height) / 46
            if kind == .line { g.scaleBy(x: size.width / 100, y: size.height / 8) } else { g.translateBy(x: (size.width - 46 * k) / 2, y: (size.height - 46 * k) / 2); g.scaleBy(x: k, y: k) }
            for s in shapes { g.fill(Path { p in p.addLines(s.map { CGPoint(x: $0.x, y: $0.y) }); p.closeSubpath() }, with: .color(color)) }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
    private static var made: [String: [[InkPoint]]] = [:]
    @MainActor private static func shapes(_ kind: Kind, _ seed: Int) -> [[InkPoint]] {
        let key = "\(kind)\(seed % 24)"
        if let hit = made[key] { return hit }
        let n = Double(seed % 24)
        func u(_ a: Double, _ turn: Double) -> Double { a + 2.6 * sin(n * 1.7 + turn) }
        let out: [[InkPoint]]
        switch kind {
        case .cross:
            out = [InkEngine.stroke([InkPoint(u(11, 0), u(11, 1)), InkPoint(u(23, 2), u(22, 3)), InkPoint(u(36, 4), u(36, 5))], width: 3.8, seed: seed % 24 + 1),
                   InkEngine.stroke([InkPoint(u(36, 6), u(10, 7)), InkPoint(u(24, 8), u(24, 9)), InkPoint(u(10, 10), u(35, 11))], width: 3.6, seed: seed % 24 + 40)]
        case .loop:
            let ring: [(Double, Double)] = [(30, 5), (14, 6), (4, 21), (11, 38), (27, 41), (41, 29), (38, 11), (24, 3), (15, 7)]
            out = [InkEngine.stroke(ring.map { InkPoint($0.0, $0.1) }, width: 3, seed: seed % 24 + 1)]
        case .line: out = [InkEngine.stroke([InkPoint(1, 5), InkPoint(30, 3), InkPoint(65, 5), InkPoint(99, 3)], width: 3, seed: seed % 24 + 1)]
        }
        made[key] = out
        return out
    }
}
/// Titel einer Seite, darunter ein Satz, rechts Slimely zum Drücken
struct PageTitle: View {
    @Environment(Conductor.self) private var c
    var title: String
    var note: String
    var slime = true
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.ui(32, .semibold)).lineSpacing(-2).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 14) {
                Text(note).font(.read).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                if slime { SlimeKey(size: 70) }
            }
        }
    }
}
/// Slimely zum Anfassen. Ein Druck wabbelt, langes Halten öffnet den Schrank.
struct SlimeKey: View {
    @Environment(Conductor.self) private var c
    var size: CGFloat
    var mood: SlimeMood?
    @State private var pokes = 0
    @State private var word: String?
    var body: some View {
        Button { poke() } label: { SlimeView(mood: pokes > 6 ? .sulky : mood ?? Streaks.shared.mood).frame(width: size, height: size * 1.05) }
            .buttonStyle(SquishStyle())
            .overlay(alignment: .top) { if let word { Text(word).font(.ui(13, .medium)).foregroundStyle(Ink.primary).padding(.horizontal, 9).padding(.vertical, 4).background(Ink.plate, in: Capsule()).fixedSize().offset(y: -20).transition(.opacity) } }
            .contextMenu { Button("Slimely anziehen", systemImage: "tshirt") { c.pop = .wardrobe }; Button("Mit Slimely reden", systemImage: "bubble.left") { c.open(.chat) } }
            .accessibilityLabel("Slimely").accessibilityHint("Drücken")
    }
    private func poke() {
        pokes += 1
        c.sounds.play(.squish)
        let lines = ["Blubb.", "Hey.", "Kitzelt.", "Noch mal.", "Weich, oder?", "Reicht jetzt.", "Ich bin kein Knopf."]
        withAnimation(.quick) { word = lines[min(pokes - 1, lines.count - 1)] }
        let mine = pokes
        Task { try? await Task.sleep(for: .seconds(1.6)); guard mine == pokes else { return }; withAnimation(.quick) { word = nil }; try? await Task.sleep(for: .seconds(6)); if mine == pokes { pokes = 0 } }
    }
}
/// Gruppe wie in den iOS-Einstellungen
struct Group2<V: View>: View {
    var title: String?
    var foot: String?
    @ViewBuilder var content: V
    init(_ title: String? = nil, foot: String? = nil, @ViewBuilder content: () -> V) { self.title = title; self.foot = foot; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title { Text(title).font(.small).foregroundStyle(Ink.secondary).padding(.horizontal, 16) }
            VStack(alignment: .leading, spacing: 0) { content }.padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading).background(Ink.plate, in: .rect(cornerRadius: 24, style: .continuous))
            if let foot { Text(foot).font(.small).foregroundStyle(Ink.secondary).padding(.horizontal, 16) }
        }
    }
}
/// Auswahl mit Beschriftung links. Außerhalb von Listen zeigt iOS sonst nur den Wert.
struct PickRow<T: Hashable>: View {
    var title: String
    @Binding var value: T
    var options: [(T, String)]
    var body: some View {
        HStack {
            Text(title).font(.read).foregroundStyle(Ink.primary); Spacer(minLength: 8)
            Picker(title, selection: $value) { ForEach(options.indices, id: \.self) { Text(options[$0].1).tag(options[$0].0) } }.labelsHidden().tint(Ink.secondary).padding(.trailing, -10)
        }.frame(minHeight: 50)
    }
}
/// Tastatur zu, bevor eine Zeile verschwindet. Ein aktives Feld greift sonst noch auf die gelöschte zu.
@MainActor func afterTyping(_ work: @escaping @MainActor () -> Void) {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    Task { try? await Task.sleep(for: .milliseconds(60)); work() }
}
struct Line: View { var body: some View { Rectangle().fill(Ink.line).frame(height: 1) } }
/// Zeile mit Wert, tippbar oder nicht
struct ValueRow: View {
    var title: String
    var value = ""
    var last = false
    var action: (() -> Void)?
    var body: some View {
        VStack(spacing: 0) {
            if let action { Button(action: action) { row }.buttonStyle(PressStyle()) } else { row }
            if !last { Line() }
        }
    }
    private var row: some View {
        HStack(spacing: 10) {
            Text(title).font(.read).foregroundStyle(Ink.primary); Spacer(minLength: 8)
            Text(value).font(.read).foregroundStyle(Ink.secondary).multilineTextAlignment(.trailing)
            if action != nil { Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.muted) }
        }.frame(minHeight: 50).contentShape(Rectangle())
    }
}
/// Uhrzeit in Minuten ab Mitternacht
struct ClockPicker: View {
    var title: String
    @Binding var minute: Int
    var body: some View {
        DatePicker(title, selection: Binding(get: { Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date() },
                                             set: { let p = Calendar.current.dateComponents([.hour, .minute], from: $0); minute = (p.hour ?? 0) * 60 + (p.minute ?? 0) }), displayedComponents: .hourAndMinute)
            .font(.read).environment(\.locale, .de).frame(minHeight: 50)
    }
}
func clockText(_ minute: Int) -> String { String(format: "%d:%02d", minute / 60, minute % 60) }
/// Sieben Buchstaben zum An- und Ausschalten
struct DayPicker: View {
    @Binding var days: Set<Int>
    var color: Color
    static let short = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]
    var body: some View {
        HStack(spacing: 0) {
            ForEach(1..<8, id: \.self) { d in
                let on = days.contains(d)
                Button { if on { if days.count > 1 { days.remove(d) } } else { days.insert(d) } } label: {
                    Text(Self.short[d - 1]).font(.ui(17, on ? .semibold : .regular)).foregroundStyle(on ? color : Ink.muted).frame(maxWidth: .infinity, minHeight: 48)
                        .overlay(alignment: .bottom) { if on { PenMark(kind: .line, color: color, seed: d).frame(width: 26, height: 5).offset(y: -7) } }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.sensoryFeedback(.selection, trigger: days)
    }
}
/// Breiter Knopf unten
struct WideKey: View {
    var title: String
    var fill: Color = Ink.primary
    var ink: Color = Ink.ground
    var action: () -> Void
    var body: some View {
        Button(action: action) { Text(title).font(.ui(17, .semibold)).foregroundStyle(ink).frame(maxWidth: .infinity, minHeight: 54).background(fill, in: .rect(cornerRadius: 16, style: .continuous)).contentShape(Rectangle()) }.buttonStyle(PressStyle())
    }
}
extension Date {
    var longDay: String { formatted(.dateTime.locale(.de).weekday(.wide).day().month(.wide)) }
}

#if targetEnvironment(simulator)
extension Conductor {
    /// Beispieltag für Bildschirmfotos. „-pop gym“ öffnet zusätzlich ein Fenster.
    func stageCalm() {
        let cal = Calendar.current, now = Date(), day = cal.startOfDay(for: now), all = Set(1...7)
        func at(_ d: Int, _ h: Double) -> Date { day.addingTimeInterval((Double(d) * 24 + h) * 3600) }
        if habits.habits.isEmpty {
            func add(_ t: String, _ days: Set<Int>, _ minute: Int, _ pattern: [Int], steps: [RoutineStep] = [], picture: String? = nil) {
                let h = Habit(title: t, symbol: "circle", kind: .routine, weekdays: days, created: at(-40, 0), done: Set(pattern.map { HabitLogic.key(at(-$0, 12)) }))
                habits.save(h)
                var p = StreakPlus(title: t, picture: picture, minute: minute); p.steps = steps; if t == "Gym" { p.jokers = [HabitLogic.key(at(-9, 12))] }
                Streaks.shared.set(p, for: h.id)
            }
            let long = Array(0...22)
            add("Skincare früh", all, 435, long.filter { $0 != 7 }, picture: "tube")
            add("Gym", [2, 3, 5, 6], 1020, long.filter { $0 > 0 && $0 != 9 })
            add("Skincare spät", all, 1185, long.filter { $0 > 0 && $0 % 6 != 0 }, steps: [RoutineStep("Gesicht waschen"), RoutineStep("Moisturizer", wait: 13), RoutineStep("Tretinoin", wait: 10), RoutineStep("Noch mal Moisturizer")], picture: "tube")
            add("Logbuch", all, 1215, long.filter { $0 > 0 })
        }
        Planbook.shared.preview([
            PlanItem(title: "Zimmer aufräumen", kind: .task, start: at(0, 14), minutes: 0), PlanItem(title: "Zur Post", kind: .task, start: at(2, 12.5), minutes: 0), PlanItem(title: "Zahnarzt", kind: .event, start: at(3, 9), minutes: 60, place: "Königsplatz"),
            { var i = PlanItem(title: "Bei Oma", kind: .away, start: at(1, 0), minutes: 2880, hasTime: false, allDay: true); i.pack = ["Ladekabel", "Zahnbürste"]; return i }(),
            PlanItem(title: "Arbeit", kind: .event, start: at(-7, 7.5), minutes: 540, rule: PlanRule(weekdays: [1, 2, 3, 4, 5])), PlanItem(title: "Kino mit Jonas", kind: .event, start: at(1, 20), minutes: 150)])
        body.preview(); band.preview(64); Logbook.shared.preview(); BriefDesk.shared.preview(); GymBook.shared.preview()
        Task {
            await agenda.refresh()
            switch UserDefaults.standard.string(forKey: "pop") ?? "" {
            case "gym": pop = .gym; case "brief": pop = .brief; case "speak": pop = .speak; case "log": pop = .log; case "settings": pop = .settings; case "wardrobe": pop = .wardrobe; case "alarm": pop = .alarm; case "move": pop = .move; case "new": pop = .newItem(now)
            case "month": if let h = habits.habits.first(where: { $0.title == "Gym" }) { pop = .streak(h.id) }
            case "routine": if let h = habits.habits.first(where: { !Streaks.shared.plus($0).steps.isEmpty }) { pop = .routine(h.id) }
            default: break
            }
        }
    }
}
#endif
