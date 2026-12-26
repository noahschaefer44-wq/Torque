import SwiftUI
import TorqueCore

/// Körper im ruhigen Design: Nacht, Puls, ein paar Werte. Alles Weitere liegt hinter „Mehr“.
struct CalmBody: View {
    @Environment(Conductor.self) private var c
    @State private var setup = false
    private var night: Night? { c.body.last }
    private var empty: Bool { !c.body.appleOn && !c.body.googleOn && c.band.name == nil }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(title: title, note: note, slime: false).padding(.bottom, 14)
                if empty { WideKey(title: "Band und Werte verbinden", fill: Tint.red) { setup = true } }
                if let n = night, n.staged { NightLanes(night: n).padding(.bottom, 18) }
                if let r = c.body.recovery, r.level != .good { Text(WattCoach.morning(r, bite: 0)).font(.read).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 16) }
                if c.body.pulse.count > 5 { Line(); PulseSpans(points: c.body.pulse).padding(.top, 14).padding(.bottom, 8) }
                if let b = c.band.bpm { row("Puls gerade", "\(b)", PulseZone.of(b, max: c.body.top).name) }
                value("Ruhepuls") { $0.resting }
                value("Schritte") { d in d.steps.map { Double($0) } }
                value("Atemzüge", digits: 1) { $0.breath }
                if !empty {
                    HStack(spacing: 24) {
                        WordKey(GymBook.shared.open != nil ? "Training läuft" : GymBook.shared.today.map { "Training starten: \($0.name)" } ?? "Gym-Plan anlegen", Tint.green) { c.pop = .gym }
                        Spacer(); WordKey("Mehr", Tint.red) { withAnimation(.torque) { c.deep = .body } }
                    }.padding(.top, 6)
                } else { WordKey(GymBook.shared.today.map { "Training starten: \($0.name)" } ?? "Gym-Plan anlegen", Tint.green) { c.pop = .gym }.padding(.top, 10) }
                WordKey(Waker.shared.next().map { "Wecker \($0.formatted(.dateTime.locale(.de).weekday(.wide))) \($0.clock)" } ?? "Wecker stellen", Tint.night) { c.pop = .alarm }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 40)
        }
        .scrollIndicators(.hidden).background(Ink.ground)
        .refreshable { await c.body.refresh(force: true) }
        .sheet(isPresented: $setup) { BodySetup().environment(c).environment(\.accent, c.accent) }
    }
    private var title: String {
        guard let n = night else { return empty ? "Noch kein Band verbunden" : "Heute noch keine Nacht" }
        let h = Int(n.asleep.rounded(.down)), m = Int((n.asleep * 60).rounded()) % 60
        let words = ["null", "eine", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "elf", "zwölf"], name = h < words.count ? words[h] : "\(h)"
        let half = m >= 15 && m < 45, round = m >= 45 ? min(h + 1, words.count - 1) : h
        let text = half ? "\(name)einhalb Stunden geschlafen" : "\(words[min(round, words.count - 1)]) \(round == 1 ? "Stunde" : "Stunden") geschlafen"
        return text.prefix(1).uppercased() + text.dropFirst()
    }
    private var note: String {
        guard let n = night else { return empty ? "Fitbit Air, Brustgurt oder Apple Health: Danach steht hier, wie du geschlafen hast und was dein Puls macht." : "Fitbit meldet die Nacht meist erst, wenn du aufgestanden bist." }
        let wakes = n.parts.filter { $0.stage == .awake && $0.end.timeIntervalSince($0.start) >= 180 && $0.start > n.start && $0.end < n.end }
        let calm = wakes.isEmpty ? "Durchgeschlafen." : wakes.count == 1 ? "Einmal wach um \(wakes[0].start.clock), sonst ruhig." : "\(wakes.count) Mal wach."
        return "Von \(n.start.clock) bis \(n.end.clock). \(calm)"
    }
    @ViewBuilder private func value(_ name: String, digits: Int = 0, _ get: @escaping (BodyDay) -> Double?) -> some View {
        let s = c.body.series(get)
        if let v = s.suffix(2).compactMap({ $0 }).last { row(name, text(v, digits), Recovery.median(s.dropLast().compactMap { $0 }).map { "sonst " + text($0, digits) } ?? "") }
    }
    private func text(_ v: Double, _ d: Int) -> String { v.formatted(.number.locale(.de).precision(.fractionLength(d))) }
    private func row(_ name: String, _ value: String, _ usual: String) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) { Text(name).font(.read).foregroundStyle(Ink.primary); Spacer(); Text(usual).font(.small).foregroundStyle(Ink.secondary); Text(value).font(.ui(17, .semibold)).monospacedDigit().foregroundStyle(Ink.primary).contentTransition(.numericText()).padding(.leading, 8) }.frame(minHeight: 48)
            Line()
        }.accessibilityElement(children: .combine)
    }
}
/// Vier Spuren, eine je Phase
private struct NightLanes: View {
    var night: Night
    private static let lanes: [SleepStage] = [.awake, .rem, .light, .deep]
    private static func color(_ s: SleepStage) -> Color { switch s { case .awake: Color(hex: 0xE07A3C); case .rem: Color(hex: 0x7DB4F2); case .light: Color(hex: 0x3F74DB); case .deep: AppDesign.pair(0x1C3A85, 0x5570C4) } }
    private func span(_ s: SleepStage) -> String { let m = Int((night.hours(s) * 60).rounded()); return m < 60 ? "\(s.name), \(m) Min." : "\(s.name), \(m / 60):\(String(format: "%02d", m % 60))" }
    var body: some View {
        let all = max(1, night.end.timeIntervalSince(night.start))
        VStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Self.lanes, id: \.self) { s in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(span(s)).font(.ui(14)).foregroundStyle(Ink.secondary)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 4).fill(Ink.plate)
                                ForEach(Array(night.parts.enumerated()).filter { $0.element.stage == s }, id: \.offset) { _, p in
                                    let x = p.start.timeIntervalSince(night.start) / all, w = p.end.timeIntervalSince(p.start) / all
                                    RoundedRectangle(cornerRadius: 4).fill(Self.color(s)).frame(width: max(4, g.size.width * w)).offset(x: g.size.width * x)
                                }
                            }
                        }.frame(height: 14)
                    }
                }
            }
            HStack { Text(night.start.clock); Spacer(); Text(night.end.clock) }.font(.ui(14)).foregroundStyle(Ink.secondary).padding(.top, 2)
        }.accessibilityElement(children: .ignore).accessibilityLabel(Self.lanes.map(span).joined(separator: ", "))
    }
}
/// Spanne des Pulses je Stunde
private struct PulseSpans: View {
    var points: [(at: Date, bpm: Int)]
    var body: some View {
        let low = points.map(\.bpm).min() ?? 40, high = points.map(\.bpm).max() ?? 100, hours = Dictionary(grouping: points) { Calendar.current.component(.hour, from: $0.at) }
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) { Text("Puls").font(.ui(22, .semibold)).foregroundStyle(Tint.red); Spacer(); Text("heute, \(low) bis \(high)").font(.small).foregroundStyle(Ink.secondary) }
            Canvas { g, s in
                let step = s.width / 24, range = Double(max(20, high - low))
                for (h, list) in hours {
                    let a = Double((list.map(\.bpm).min() ?? low) - low) / range, b = Double((list.map(\.bpm).max() ?? low) - low) / range
                    let top = s.height * (1 - b), tall = max(7, s.height * (b - a))
                    g.fill(Path(roundedRect: CGRect(x: CGFloat(h) * step + 2, y: min(top, s.height - tall), width: 7, height: tall), cornerRadius: 3.5), with: .color(Tint.red))
                }
            }.frame(height: 96)
            HStack { ForEach(["0 Uhr", "6", "12", "18", "24"], id: \.self) { t in Text(t); if t != "24" { Spacer() } } }.font(.ui(14)).foregroundStyle(Ink.secondary)
        }.accessibilityElement(children: .ignore).accessibilityLabel("Puls heute zwischen \(low) und \(high)")
    }
}

/// Wecker auf dem iPhone, sanft nach dem Puls am Band
struct AlarmPage: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    private var w: Waker { .shared }
    private let names = ["Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag"]
    private var pack: Bool { Planbook.shared.items.contains { $0.kind == .away } }
    var body: some View {
        @Bindable var w = w
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack { VStack(alignment: .leading, spacing: 4) { Text(w.next().map { $0.clock } ?? "Kein Wecker").font(.ui(44, .semibold)).foregroundStyle(Ink.primary); Text(w.next()?.longDay ?? "Schalt ihn ein, dann klingelt es auch lautlos und bei Nicht stören.").font(.read).foregroundStyle(Ink.secondary) }; Spacer(); SlimeView(mood: w.next() == nil ? .calm : .asleep).frame(width: 84, height: 90) }.padding(.top, 14)
                if let p = w.problem { Text(p).font(.read).foregroundStyle(Tint.red) }
                Group2 { Toggle("Wecker", isOn: Binding(get: { w.saved.on }, set: { on in Task { if on, await !w.allow() { return }; w.saved.on = on } })).font(.read).tint(Tint.green).frame(minHeight: 50) }
                if let once = w.saved.once, once > Date() { Group2 { HStack { Text("Einmal \(once.longDay), \(once.clock)").font(.read).foregroundStyle(Ink.primary); Spacer(); Button { w.saved.once = nil } label: { Image(systemName: "minus.circle").foregroundStyle(Tint.red).frame(width: 44, height: 44) }.accessibilityLabel("Einmaligen Wecker löschen") }.frame(minHeight: 50) } }
                if w.saved.on {
                    Group2("Wochentage") {
                        ForEach(1..<8, id: \.self) { d in
                            HStack {
                                Toggle(names[d - 1], isOn: Binding(get: { w.saved.times[d] != nil }, set: { w.saved.times[d] = $0 ? 420 : nil })).font(.read).tint(Tint.green)
                                if let m = w.saved.times[d] { ClockPicker(title: "", minute: Binding(get: { m }, set: { w.saved.times[d] = $0 })).labelsHidden() }
                            }.frame(minHeight: 52)
                            if d < 7 { Line() }
                        }
                    }
                    if pack {
                        Group2(foot: "Gilt an Tagen, die im Kalender als „Woanders“ stehen.") {
                            Toggle("Woanders andere Zeit", isOn: Binding(get: { w.saved.away != nil }, set: { w.saved.away = $0 ? 420 : nil })).font(.read).tint(Tint.green).frame(minHeight: 50)
                            if let m = w.saved.away { Line(); ClockPicker(title: "Weckzeit dort", minute: Binding(get: { m }, set: { w.saved.away = $0 })) }
                        }
                    }
                    Group2("Sanft wecken", foot: c.band.name == nil ? "Dafür braucht es ein verbundenes Band mit geteilter Herzfrequenz." : "Zieht dein Puls in dieser Zeit an, schläfst du leicht, und es klingelt früher. Spätestens klingelt es zur eingestellten Zeit.") {
                        Toggle("Am Puls orientieren", isOn: $w.saved.smart).font(.read).tint(Tint.green).frame(minHeight: 50)
                        if w.saved.smart { Line(); Stepper("Bis zu \(w.saved.window) Minuten früher", value: $w.saved.window, in: 10...45, step: 5).font(.read).frame(minHeight: 50) }
                    }
                }
                Group2("Am Handgelenk", foot: "Google lässt keine andere App an den Wecker der Fitbit. Stell ihn einmal in Google Health unter Verbindungen, Fitbit Air, Alarme. Er vibriert dann zusätzlich, auch ohne iPhone.") {
                    ValueRow(title: "Google Health öffnen", last: true) { if let u = URL(string: "https://apps.apple.com/app/id462638897") { UIApplication.shared.open(u) } }
                }
                WideKey(title: "Fertig") { dismiss() }
            }.padding(20)
        }
    }
}
