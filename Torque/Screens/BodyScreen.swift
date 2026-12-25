import SwiftUI
import TorqueCore

/// Körper: Live-Puls, letzte Nacht, Werte gegen den eigenen Normalwert, Trainings.
struct BodyScreen: View {
    @Environment(Conductor.self) private var c
    @State private var setup = false
    @State private var starting = false
    @State private var open: Training?
    private var empty: Bool { !c.body.appleOn && !c.body.googleOn && c.band.name == nil && c.trainer.records.isEmpty }
    var body: some View {
        if c.trainer.isRunning { TrainingView() } else {
            VStack(spacing: 0) {
                ModuleHeader(module: .body, sub: sub, core: 128)
                ScrollView {
                    VStack(alignment: .leading, spacing: 30) {
                        if empty { first } else {
                            live
                            if let n = c.body.last { NightView(night: n) }
                            advice
                            values
                            if !c.trainer.records.isEmpty { trainings }
                        }
                        ActionButton(title: "Geräte und Quellen", icon: "slider.horizontal.3") { setup = true }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 36)
                }.defaultScrollAnchor(UserDefaults.standard.bool(forKey: "unten") ? .bottom : .top).scrollIndicators(.hidden).refreshable { await c.body.refresh(force: true) }
            }
            .sheet(isPresented: $setup) { BodySetup().environment(c).environment(\.accent, c.accent) }
            .sheet(isPresented: $starting) { TrainingStart().environment(c).environment(\.accent, c.accent).presentationDetents([.medium, .large]) }
            .sheet(item: $open) { t in TrainingSheet(training: t).environment(c).environment(\.accent, c.accent).presentationDetents([.medium, .large]) }
            .onAppear {
                #if DEBUG
                if UserDefaults.standard.bool(forKey: "setup") { setup = true }
                #endif
                if let t = c.trainer.fresh { open = t; c.trainer.fresh = nil }
            }
        }
    }
    private var sub: String {
        if empty { return "Noch nichts verbunden" }
        if let n = c.body.last { return "\(WattCoach.hours(n.asleep)) geschlafen" }
        return c.body.loading ? "Lese Werte" : c.body.appleOn || c.body.googleOn ? "Heute noch keine Nacht" : "Puls vom Band"
    }

    private var first: some View {
        Text("Verbinde dein Band und sag Timely, wo deine Werte liegen. Danach siehst du hier Puls, Schlaf und Erholung.").font(.read).lineSpacing(3).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Puls

    @ViewBuilder private var live: some View {
        let bpm = c.band.bpm
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(bpm.map(String.init) ?? "–").font(.wide(64, .bold)).monospacedDigit().foregroundStyle(Ink.primary).contentTransition(.numericText())
                VStack(alignment: .leading, spacing: 0) {
                    Text(bpm.map { PulseZone.of($0, max: c.body.top).name } ?? "Kein Puls").font(.ui(17, .medium)).foregroundStyle(bpm == nil ? Ink.secondary : c.accent)
                    Text(band).font(.small).foregroundStyle(Ink.secondary)
                }
            }.accessibilityElement(children: .combine).accessibilityLabel(bpm.map { "Puls \($0), \(PulseZone.of($0, max: c.body.top).name)" } ?? "Kein Puls, \(band)")
            ZoneRuler(bpm: bpm, top: c.body.top)
            ActionButton(title: "Training starten", filled: true) { starting = true }.disabled(bpm == nil).opacity(bpm == nil ? 0.45 : 1)
        }.animation(.quick, value: bpm)
    }
    private var band: String {
        if c.band.loose { return "Das Band misst gerade nichts" }
        switch c.band.state {
        case .live: return c.band.name ?? "Verbunden"
        case .connecting, .searching: return c.band.name.map { "Suche \($0)" } ?? "Sucht"
        case .poweredOff: return "Bluetooth ist aus"
        case .blocked: return "Bluetooth ist für Timely gesperrt"
        case .off: return c.band.name == nil ? "Kein Band gewählt" : "Getrennt"
        }
    }

    // MARK: Erholung

    @ViewBuilder private var advice: some View {
        if let r = c.body.recovery {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    WattFigure(pose: r.level == .good ? .smirk : r.level == .fair ? .idle : .worry).frame(width: 70, height: 88)
                    Text(WattCoach.morning(r, bite: c.persona.bite)).font(.ui(18, .medium)).lineSpacing(3).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                }
                ForEach(c.body.ideas(c.agenda.events)) { idea in ideaRow(idea) }
            }
        }
    }
    private func ideaRow(_ idea: DayEase.Idea) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text(idea)).font(.read).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                ActionButton(title: verb(idea), filled: true) { apply(idea) }
                ActionButton(title: "Lass es so") { withAnimation(.torque) { c.body.settle(idea) } }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).plate(strong: true)
    }
    private func verb(_ idea: DayEase.Idea) -> String { if case .shift = idea { return "Verschieben" }; return "Eintragen" }
    private func text(_ idea: DayEase.Idea) -> String {
        switch idea {
        case .shift(_, let title, let to): "„\(title)“ auf \(to.formatted(.dateTime.locale(.de).weekday(.wide))), \(to.clock) verschieben?"
        case .pause(let at, let minutes): "Um \(at.clock) \(minutes) Minuten Pause eintragen?"
        }
    }
    private func apply(_ idea: DayEase.Idea) {
        Task {
            do {
                switch idea {
                case .shift(let id, _, let to):
                    guard let e = c.agenda.events.first(where: { $0.id == id }) else { return }
                    try await c.agenda.move(e, to: to)
                    c.say("Verschoben auf \(to.formatted(.dateTime.locale(.de).weekday(.wide))).")
                case .pause(let at, let minutes):
                    _ = try await c.agenda.addEvent(title: "Pause", start: at, end: at.addingTimeInterval(Double(minutes) * 60))
                    c.say("Pause um \(at.clock) steht.")
                }
                withAnimation(.torque) { c.body.settle(idea) }
                c.driver.pulse(0.6); c.sounds.play(.done); c.feedRing()
                await c.replan()
            } catch { c.fail(error) }
        }
    }

    // MARK: Werte

    private struct Value: Identifiable { var id: String; var now: String; var note: String; var series: [Double?] }
    private var list: [Value] {
        let b = c.body
        func make(_ name: String, _ unit: String, digits: Int = 0, _ get: @escaping (BodyDay) -> Double?) -> Value? {
            let s = b.series(get)
            // Der letzte Wert zählt nur, wenn er höchstens von gestern ist
            guard let v = s.suffix(2).compactMap({ $0 }).last else { return nil }
            func n(_ x: Double) -> String { x.formatted(.number.locale(.de).precision(.fractionLength(digits))) }
            let usual = Recovery.median(s.dropLast().compactMap { $0 })
            return Value(id: name, now: n(v) + (unit.isEmpty ? "" : " " + unit), note: usual.map { "sonst " + n($0) } ?? "", series: s)
        }
        var out: [Value] = []
        func add(_ v: Value?) { if let v { out.append(v) } }
        add(make("Ruhepuls", "") { $0.resting }); add(make("HRV", "ms") { $0.hrv }); add(make("Atemzüge pro Minute", "", digits: 1) { $0.breath }); add(make("Sauerstoff im Schlaf", "%") { $0.oxygen })
        add(make("Schritte", "") { d in d.steps.map { Double($0) } }); add(make("Aktive Kalorien", "") { d in d.energy.map { Double($0) } })
        if var w = make("Hauttemperatur", "Grad", digits: 1, { $0.warmth }) {
            if !w.now.hasPrefix("-"), !w.now.hasPrefix("0,0") { w.now = "+" + w.now }
            w.note = "zum Normalwert"; out.insert(w, at: min(4, out.count))
        }
        return out
    }
    @ViewBuilder private var values: some View {
        let list = list
        if !list.isEmpty || c.body.saved.vo2 != nil {
            VStack(alignment: .leading, spacing: 0) {
                if c.body.pulse.count > 5 { DayPulse(points: c.body.pulse).padding(.bottom, 18) }
                ForEach(list) { v in
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(v.id).font(.small).foregroundStyle(Ink.secondary)
                            HStack(alignment: .firstTextBaseline, spacing: 8) { Text(v.now).font(.wide(22)).monospacedDigit().foregroundStyle(Ink.primary); Text(v.note).font(.small).foregroundStyle(Ink.muted) }
                        }
                        Spacer(minLength: 8)
                        Spark(series: v.series).frame(width: 96, height: 30)
                    }.frame(minHeight: 66).accessibilityElement(children: .combine)
                    Rectangle().fill(Ink.line).frame(height: 1)
                }
                if let v = c.body.saved.vo2 {
                    VStack(alignment: .leading, spacing: 0) { Text("VO2 max, geschätzt").font(.small).foregroundStyle(Ink.secondary); Text(v.formatted(.number.locale(.de).precision(.fractionLength(1)))).font(.wide(22)).foregroundStyle(Ink.primary) }.frame(minHeight: 66).accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var trainings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Trainings").font(.wide(20)).foregroundStyle(Ink.primary)
            ForEach(c.trainer.records.prefix(10)) { t in
                Button { open = t } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { Text(t.sport).font(.ui(17, .medium)).foregroundStyle(Ink.primary); Spacer(); Text("\(t.start.formatted(.dateTime.locale(.de).day().month(.abbreviated))), \(t.minutes) Min.").font(.small).foregroundStyle(Ink.secondary) }
                        ZoneBar(seconds: t.seconds).frame(height: 8)
                    }.padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(PressStyle())
            }
        }
    }
}

// MARK: Zeichnungen

/// Fünf Zonen als wachsende Balken, der Zeiger steht beim Puls.
struct ZoneRuler: View {
    @Environment(\.accent) private var accent
    var bpm: Int?
    var top: Int
    var target: PulseZone?
    var body: some View {
        let share = bpm.map { min(1.04, max(0.4, Double($0) / Double(max(1, top)))) } ?? 0.4
        VStack(spacing: 4) {
            ZStack(alignment: .bottomLeading) {
                Canvas { g, s in
                    let step: CGFloat = 5, n = Int(s.width / step), now = bpm.map { PulseZone.of($0, max: top) }
                    for i in 0..<n {
                        let at = 0.4 + 0.64 * Double(i) / Double(n), z = PulseZone.allCases.last { at >= $0.floor } ?? .rest
                        let h = s.height * CGFloat(0.16 + 0.15 * Double(z.rawValue)), lit = z == now
                        g.fill(Path(CGRect(x: CGFloat(i) * step, y: s.height - h, width: 2.5, height: h)), with: .color(lit ? accent : z == target ? accent.opacity(0.42) : Ink.primary.opacity(0.2)))
                    }
                }
                GeometryReader { geo in
                    Rectangle().fill(Ink.primary).frame(width: 3, height: geo.size.height).offset(x: min(geo.size.width - 3, geo.size.width * CGFloat((share - 0.4) / 0.64)))
                }.opacity(bpm == nil ? 0 : 1).animation(.quick, value: share)
            }.frame(height: 52)
            GeometryReader { geo in
                ForEach(PulseZone.allCases.dropFirst(), id: \.self) { z in
                    Text("\(z.range(max: top).lowerBound)").font(.ui(13)).monospacedDigit().foregroundStyle(Ink.muted).fixedSize().offset(x: geo.size.width * CGFloat((z.floor - 0.4) / 0.64))
                }
            }.frame(height: 18)
        }.accessibilityHidden(true)
    }
}

/// Die Nacht als Treppe: oben wach, unten Tiefschlaf.
struct NightView: View {
    @Environment(\.accent) private var accent
    var night: Night
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Letzte Nacht").font(.wide(20)).foregroundStyle(Ink.primary)
            if night.staged {
                Canvas { g, s in
                    let all = max(1, night.end.timeIntervalSince(night.start)), row = s.height / 4
                    var before: CGPoint?
                    for p in night.parts {
                        let a = CGFloat(p.start.timeIntervalSince(night.start) / all) * s.width, b = CGFloat(p.end.timeIntervalSince(night.start) / all) * s.width, y = row * (CGFloat(p.stage.rawValue) + 0.5)
                        if let before, before.y != y { var l = Path(); l.move(to: before); l.addLine(to: CGPoint(x: a, y: y)); g.stroke(l, with: .color(Ink.primary.opacity(0.22)), lineWidth: 1) }
                        g.fill(Path(roundedRect: CGRect(x: a, y: y - 5, width: max(2, b - a), height: 10), cornerRadius: 3), with: .color(color(p.stage)))
                        before = CGPoint(x: b, y: y)
                    }
                }.frame(height: 104).accessibilityHidden(true)
            }
            HStack { Text(night.start.clock); Spacer(); Text(night.end.clock) }.font(.small).monospacedDigit().foregroundStyle(Ink.secondary)
            if night.staged {
                HStack(alignment: .top, spacing: 0) {
                    ForEach([SleepStage.deep, .rem, .light, .awake], id: \.self) { s in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) { RoundedRectangle(cornerRadius: 2).fill(color(s)).frame(width: 9, height: 9); Text(s.name).font(.small).foregroundStyle(Ink.secondary) }
                            Text(short(night.hours(s))).font(.ui(17, .medium)).monospacedDigit().foregroundStyle(Ink.primary)
                        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
    private func short(_ h: Double) -> String { let m = Int((h * 60).rounded()); return "\(m / 60):\(m % 60 < 10 ? "0" : "")\(m % 60)" }
    private func color(_ s: SleepStage) -> Color { switch s { case .deep: accent; case .rem: accent.opacity(0.7); case .light: accent.opacity(0.4); case .awake: Ink.primary } }
}

/// Puls von heute über 24 Stunden
struct DayPulse: View {
    @Environment(\.accent) private var accent
    var points: [(at: Date, bpm: Int)]
    var body: some View {
        let low = points.map(\.bpm).min() ?? 40, high = points.map(\.bpm).max() ?? 100
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text("Puls heute").font(.wide(20)).foregroundStyle(Ink.primary); Spacer(); Text("\(low) bis \(high)").font(.small).monospacedDigit().foregroundStyle(Ink.secondary) }
            Canvas { g, s in
                let start = Calendar.current.startOfDay(for: points.first?.at ?? Date()), span = Double(max(20, high - low))
                func place(_ p: (at: Date, bpm: Int)) -> CGPoint { CGPoint(x: CGFloat(p.at.timeIntervalSince(start) / 86_400) * s.width, y: s.height - 3 - CGFloat(Double(p.bpm - low) / span) * (s.height - 6)) }
                var path = Path(), last: Date?
                for p in points {
                    // Ohne Messung keine erfundene Linie
                    if let last, p.at.timeIntervalSince(last) < 2400 { path.addLine(to: place(p)) } else { path.move(to: place(p)) }
                    last = p.at
                }
                g.stroke(path, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                for h in [6.0, 12, 18] { g.fill(Path(CGRect(x: s.width * h / 24, y: 0, width: 1, height: s.height)), with: .color(Ink.primary.opacity(0.1))) }
            }.frame(height: 84)
            GeometryReader { geo in ForEach([6, 12, 18], id: \.self) { h in Text("\(h) Uhr").font(.ui(13)).foregroundStyle(Ink.muted).fixedSize().offset(x: geo.size.width * CGFloat(h) / 24 + 4) } }.frame(height: 18)
        }.accessibilityElement(children: .ignore).accessibilityLabel("Puls heute zwischen \(low) und \(high)")
    }
}
private struct Spark: View {
    @Environment(\.accent) private var accent
    var series: [Double?]
    var body: some View {
        Canvas { g, s in
            let known = series.compactMap { $0 }
            guard let low = known.min(), let high = known.max(), known.count > 1 else { return }
            let span = max(high - low, abs(high) * 0.02, 0.1), step = s.width / CGFloat(series.count)
            for (i, v) in series.enumerated() {
                guard let v else { continue }
                let y = s.height - 3 - CGFloat((v - low) / span) * (s.height - 6), last = i == series.count - 1
                g.fill(Path(ellipseIn: CGRect(x: CGFloat(i) * step + step / 2 - (last ? 3 : 1.5), y: y - (last ? 3 : 1.5), width: last ? 6 : 3, height: last ? 6 : 3)), with: .color(last ? accent : Ink.primary.opacity(0.42)))
            }
        }.accessibilityHidden(true)
    }
}
struct ZoneBar: View {
    @Environment(\.accent) private var accent
    var seconds: [Int]
    var body: some View {
        GeometryReader { geo in
            let all = max(1, seconds.reduce(0, +))
            HStack(spacing: 2) {
                ForEach(Array(seconds.enumerated()), id: \.offset) { i, s in
                    if s * 50 > all { RoundedRectangle(cornerRadius: 2).fill(i == 0 ? Ink.primary.opacity(0.2) : accent.opacity(0.2 + 0.16 * Double(i))).frame(width: max(2, (geo.size.width - 12) * CGFloat(s) / CGFloat(all))) }
                }
            }
        }.accessibilityHidden(true)
    }
}

// MARK: Training

struct TrainingStart: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @AppStorage("trainer.sport") private var sport = "Laufen"
    @AppStorage("trainer.target") private var target = 0
    private let goals: [(value: Int, name: String)] = [(0, "Frei"), (2, "Locker"), (3, "Zügig"), (4, "Hart")]
    var body: some View {
        @Bindable var trainer = c.trainer
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Was machst du?").font(.wide(24)).foregroundStyle(Ink.primary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(Trainer.sports, id: \.self) { s in
                        Button { sport = s } label: {
                            Text(s).font(.ui(16, .medium)).foregroundStyle(sport == s ? Ink.onLight : Ink.primary).frame(maxWidth: .infinity, minHeight: 50)
                                .background(sport == s ? AnyShapeStyle(Ink.primary) : AnyShapeStyle(Ink.field), in: .rect(cornerRadius: 12)).contentShape(Rectangle())
                        }.buttonStyle(PressStyle()).accessibilityAddTraits(sport == s ? .isSelected : [])
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Tuner(options: goals, selection: $target)
                    Text(goal).font(.small).foregroundStyle(Ink.secondary)
                }
                Toggle("Slimely sagt Zonen an und treibt dich", isOn: $trainer.talks).font(.read).foregroundStyle(Ink.primary).toggleStyle(.flip)
                ActionButton(title: "Los", filled: true) { c.trainer.start(sport, target: PulseZone(rawValue: target).flatMap { $0 == .rest ? nil : $0 }, top: c.body.top); dismiss() }
            }.padding(24)
        }.background(Color(red: 0.035, green: 0.03, blue: 0.024)).preferredColorScheme(AppDesign.calm ? nil : .dark)
    }
    private var goal: String {
        guard let z = PulseZone(rawValue: target), z != .rest else { return "Ohne Zielzone. Slimely sagt nur an, wo du bist." }
        let r = z.range(max: c.body.top)
        return "Zone \(z.rawValue), Puls \(r.lowerBound) bis \(r.upperBound)"
    }
}

/// Läuft das Training, gibt es nur noch das Wichtigste, groß genug für einen Blick beim Laufen.
struct TrainingView: View {
    @Environment(Conductor.self) private var c
    @State private var asking = false
    var body: some View {
        if let coach = c.trainer.coach {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 0) { Text(c.trainer.sport).font(.wide(26)).foregroundStyle(Ink.primary); Text(coach.target.map { "Ziel: \($0.name)" } ?? "Ohne Ziel").font(.read).foregroundStyle(Ink.secondary) }
                    Spacer()
                    Text(timerInterval: coach.start...coach.start.addingTimeInterval(86_400), countsDown: false).font(.wide(26)).monospacedDigit().multilineTextAlignment(.trailing).foregroundStyle(Ink.primary).frame(maxWidth: 130, alignment: .trailing)
                }.padding(.horizontal, 20).padding(.top, 12)
                CoreSlot(module: .body, fill: 0.4).frame(maxHeight: .infinity)
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(c.band.bpm.map(String.init) ?? "–").font(.wide(104, .bold)).monospacedDigit().foregroundStyle(Ink.primary).contentTransition(.numericText()).minimumScaleFactor(0.6).lineLimit(1)
                        Text(c.band.bpm.map { PulseZone.of($0, max: coach.top).name } ?? "Kein Signal").font(.wide(22)).foregroundStyle(c.accent)
                    }.accessibilityElement(children: .combine).accessibilityLabel("Puls \(c.band.bpm.map(String.init) ?? "unbekannt"), \(coach.zone.name)")
                    ZoneRuler(bpm: c.band.bpm, top: coach.top, target: coach.target)
                    HStack(spacing: 28) { figure("\(coach.average)", "Schnitt"); figure("\(coach.peak)", "Höchster"); Spacer() }
                    if !c.trainer.line.isEmpty { Text(c.trainer.line).font(.read).foregroundStyle(Ink.secondary).lineLimit(3, reservesSpace: true).id(c.trainer.line).transition(.opacity) }
                    Button { asking = true } label: { Text("Beenden").font(.ui(18, .semibold)).foregroundStyle(Ink.onLight).frame(maxWidth: .infinity, minHeight: 60).background(Ink.primary, in: Capsule()) }.buttonStyle(PressStyle())
                }.padding(.horizontal, 20).padding(.bottom, 16)
            }
            .animation(.quick, value: c.band.bpm)
            .confirmationDialog("Training beenden?", isPresented: $asking, titleVisibility: .visible) { Button("Beenden") { withAnimation(.torque) { c.trainer.stop() } }; Button("Weiter", role: .cancel) {} }
        }
    }
    private func figure(_ v: String, _ n: String) -> some View { VStack(alignment: .leading, spacing: 0) { Text(v).font(.wide(26)).monospacedDigit().foregroundStyle(Ink.primary); Text(n).font(.small).foregroundStyle(Ink.secondary) }.accessibilityElement(children: .combine) }
}

struct TrainingSheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.accent) private var accent
    @Environment(\.dismiss) private var dismiss
    @State private var asking = false
    var training: Training
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(training.sport).font(.wide(28)).foregroundStyle(Ink.primary)
                    Text(training.start.formatted(.dateTime.locale(.de).weekday(.wide).day().month(.wide).hour().minute())).font(.read).foregroundStyle(Ink.secondary)
                }
                Text(WattCoach.verdict(training, bite: c.persona.bite)).font(.ui(18, .medium)).lineSpacing(3).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true)
                if training.curve.count > 2 {
                    Canvas { g, s in
                        let low = Double(training.curve.min() ?? 0), span = max(20, Double(training.top) - low)
                        var p = Path()
                        for (i, v) in training.curve.enumerated() {
                            let at = CGPoint(x: s.width * CGFloat(i) / CGFloat(training.curve.count - 1), y: s.height - 2 - CGFloat((Double(v) - low) / span) * (s.height - 4))
                            if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
                        }
                        g.stroke(p, with: .color(accent), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    }.frame(height: 110).accessibilityHidden(true)
                }
                VStack(spacing: 10) {
                    ForEach(PulseZone.allCases.reversed(), id: \.self) { z in
                        let s = training.seconds[z.rawValue]
                        if s >= 30 {
                            HStack { Text(z.name).foregroundStyle(z == training.target ? accent : Ink.primary); Spacer(); Text("\(Int((Double(s) / 60).rounded())) Min.").monospacedDigit().foregroundStyle(Ink.secondary) }.font(.read)
                        }
                    }
                }
                ActionButton(title: "Löschen", icon: "trash") { asking = true }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
        }
        .background(Color(red: 0.035, green: 0.03, blue: 0.024)).preferredColorScheme(AppDesign.calm ? nil : .dark)
        .confirmationDialog("Dieses Training in Timely löschen?", isPresented: $asking, titleVisibility: .visible) { Button("Löschen", role: .destructive) { c.trainer.delete(training.id); dismiss() } }
    }
}

// MARK: Einrichten

struct BodySetup: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State private var client = ""
    @State private var working = false
    @State private var problem: String?
    @State private var erasing = false
    var body: some View {
        @Bindable var log = c.body
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    bandPanel
                    Panel(title: "Apple Health", note: c.links.healthProblem ?? "Schlaf, Ruhepuls, Atmung, Sauerstoff, Schritte. Schalte dafür in Google Health die Freigabe an Apple Health ein.") {
                        ActionButton(title: log.appleOn ? "Neu einlesen" : "Verbinden", filled: !log.appleOn) { run { if !log.appleOn { await c.links.connectHealth() }; await log.refresh(force: true) } }
                    }
                    googlePanel
                    Panel(title: "Schlaf und Puls") {
                        Toggle("Abends ans Bett erinnern", isOn: $log.bedOn).font(.read).frame(minHeight: 48).onChange(of: log.bedOn) { _, on in Task { if on { _ = await Notifier.allow() }; await log.planBed(events: c.agenda.events, bite: c.persona.bite) } }
                        Stepper("Ziel: \(WattCoach.hours(log.target)) Schlaf", value: $log.target, in: 6...10, step: 0.25).font(.read).frame(minHeight: 48)
                        Stepper("Alter: \(log.age)", value: $log.age, in: 10...100).font(.read).frame(minHeight: 48)
                        Stepper("Höchstpuls: \(log.top)", value: Binding(get: { log.top }, set: { log.ownTop = $0 }), in: 120...230).font(.read).frame(minHeight: 48)
                        if log.ownTop > 0 { ActionButton(title: "Aus dem Alter schätzen") { log.ownTop = 0 } }
                    }
                    Panel(title: "Privat", note: "Deine Körperwerte bleiben auf diesem iPhone. Sie gehen in keinen Abgleich, kein Backup und an keine KI im Netz. Slimely vergleicht nur Zahlen, er stellt keine Diagnosen.") {
                        ActionButton(title: "Gelesene Werte löschen") { erasing = true }
                    }
                    if working { ProgressView() }
                }.padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(red: 0.035, green: 0.03, blue: 0.024))
            .navigationTitle("Geräte und Quellen").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .toggleStyle(.flip).foregroundStyle(Ink.primary).preferredColorScheme(AppDesign.calm ? nil : .dark)
        .onAppear { client = c.mail.clientID }
        .confirmationDialog("Alle gelesenen Werte in Timely löschen? In Apple Health und bei Google bleiben sie.", isPresented: $erasing, titleVisibility: .visible) { Button("Löschen", role: .destructive) { log.erase() } }
    }

    private var bandPanel: some View {
        Panel(title: "Fitbit Air", note: note) {
            switch c.band.state {
            case .blocked: ActionButton(title: "iOS-Einstellungen öffnen", filled: true) { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
            case .live: HStack { Text(c.band.bpm.map { "Puls \($0)" } ?? "Warte auf Puls").font(.read).monospacedDigit().foregroundStyle(c.accent); Spacer(); ActionButton(title: "Entfernen") { c.band.forget() } }
            default:
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(c.band.found) { f in Button { c.band.choose(f) } label: { HStack { Text(f.name).font(.read).foregroundStyle(Ink.primary); Spacer(); Text("Verbinden").font(.small).foregroundStyle(c.accent) }.frame(minHeight: 48).contentShape(Rectangle()) }.buttonStyle(PressStyle()) }
                    if c.band.name != nil { ActionButton(title: "Anderes Band wählen") { c.band.forget(); c.band.search() } }
                    else { ActionButton(title: c.band.state == .searching ? "Neu suchen" : "Band suchen", filled: c.band.found.isEmpty) { c.band.search() } }
                }
            }
        }
    }
    private var note: String {
        switch c.band.state {
        case .live: (c.band.name ?? "Verbunden") + (c.band.battery.map { ", Akku \($0) %" } ?? "")
        case .blocked: "Timely darf Bluetooth nicht benutzen."
        case .poweredOff: "Schalte Bluetooth ein."
        case .connecting: "Verbinde mit \(c.band.name ?? "dem Band")."
        case .searching where c.band.found.isEmpty: "Suche läuft. In Google Health unter Connections, Fitbit Air, Share heart rate muss „Always visible“ an sein."
        default: "Schalte in Google Health unter Connections, Fitbit Air, Share heart rate den Punkt „Always visible“ ein. Dann such hier."
        }
    }

    private var googlePanel: some View {
        Panel(title: "Google Health", note: problem ?? c.body.googleProblem ?? (c.body.googleOn ? "Verbunden, nur Lesen." : "Bringt HRV, Hauttemperatur und VO2 max. Einmal einrichten, am besten am PC.")) {
            if c.body.googleOn {
                HStack(spacing: 10) {
                    ActionButton(title: "Neu einlesen") { run { await c.body.refresh(force: true) } }
                    ActionButton(title: "Abmelden") { c.body.leaveGoogle() }
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    step(1, "Projekt anlegen und „Google Health API“ einschalten.", "Google Cloud öffnen", "https://console.cloud.google.com/apis/library/health.googleapis.com")
                    step(2, "Unter Audience „External“ wählen. Stell danach auf „Publish app“, sonst musst du dich alle 7 Tage neu anmelden.", "Audience öffnen", "https://console.cloud.google.com/auth/audience")
                    step(3, "Client vom Typ iOS anlegen, Bundle-ID app.torque.assistant. Die Client-ID hier einsetzen.", "Clients öffnen", "https://console.cloud.google.com/auth/clients")
                    TextField("", text: $client, prompt: Text("Client-ID").foregroundStyle(Ink.muted)).font(.read).foregroundStyle(Ink.primary).textInputAutocapitalization(.never).autocorrectionDisabled().padding(.horizontal, 14).frame(minHeight: 48).background(Ink.field, in: .rect(cornerRadius: 12))
                    ActionButton(title: "Mit Google anmelden", filled: true) {
                        let id = client.trimmingCharacters(in: .whitespacesAndNewlines)
                        run { problem = nil; try await c.body.connectGoogle(client: id) }
                    }.disabled(client.isEmpty || working)
                    Text("Google warnt vor einer nicht überprüften App. Das ist dein eigenes Projekt: Tippe auf Erweitert und dann weiter.").font(.small).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
    private func step(_ n: Int, _ text: String, _ link: String, _ url: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.wide(20)).foregroundStyle(c.accent).frame(width: 20, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(.read).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true)
                if let u = URL(string: url) { Link(link, destination: u).font(.ui(16, .medium)).foregroundStyle(c.accent).frame(minHeight: 44) }
            }
        }
    }
    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        working = true
        Task { @MainActor in
            do { try await work() } catch { problem = error.localizedDescription }
            working = false
        }
    }
}
