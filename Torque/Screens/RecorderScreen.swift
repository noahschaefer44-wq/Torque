import SwiftUI
import TorqueCore

/// Aufnahmen: Liste, laufendes Band und eine Seite je Aufnahme.
struct RecorderScreen: View {
    @Environment(Conductor.self) private var c
    @State private var asking = false
    @State private var query = ""
    @State private var open: Opened?
    struct Opened: Identifiable { var id: UUID; var at: Double? }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(module: .recorder, sub: sub, core: c.recorder.isOn ? 24 : 84)
            if c.recorder.isOn { TapeDeck { finish() }.transition(.opacity) } else { list.transition(.opacity) }
        }
        .animation(.torque, value: c.recorder.isOn)
        .alert("Sind alle einverstanden?", isPresented: $asking) {
            Button("Ja, alle") { begin(EveryoneAgreed()) }
            Button("Nein", role: .cancel) {}
        } message: { Text("Heimlich aufzunehmen ist strafbar. Frag alle, die zu hören sein werden, auch die Lehrkraft.") }
        .sheet(item: $open) { o in RecordingDetail(id: o.id, start: o.at).environment(c).environment(\.accent, c.accent) }
        .task { await c.recorder.refreshModel() }
    }

    private var sub: String {
        switch c.recorder.phase {
        case .idle: let n = c.recorder.recordings.count; return n == 0 ? "Noch leer" : n == 1 ? "1 Aufnahme" : "\(n) Aufnahmen"
        case .starting: return "Mikrofon geht an"
        case .running: return "Aufnahme läuft"
        case .held(let byUser): return byUser ? "Angehalten" : "Unterbrochen"
        case .closing: return "Wird gesichert"
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            if !c.recorder.recordings.isEmpty {
                TextField("", text: $query, prompt: Text("In allen Mitschriften suchen").foregroundStyle(Ink.muted)).font(.read).foregroundStyle(Ink.primary)
                    .padding(.horizontal, 16).frame(minHeight: 48).background(Ink.field, in: .rect(cornerRadius: 14)).padding(.horizontal, 20)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !c.recorder.canWrite { model.padding(.vertical, 12) }
                    if query.count > 2 {
                        let hits = c.recorder.search(query)
                        if hits.isEmpty { Text("Kein Treffer").font(.read).foregroundStyle(Ink.secondary).padding(.vertical, 20) }
                        ForEach(hits, id: \.recording.id) { h in
                            Button { open = Opened(id: h.recording.id, at: h.at) } label: { row(h.recording.title, h.at.map { "\(SpokenText.clock($0))  \(h.snippet)" } ?? h.snippet, lamp: false) }.buttonStyle(PressStyle())
                        }
                    } else {
                        ForEach(c.recorder.recordings) { r in Button { open = Opened(id: r.id) } label: { row(r.title, note(r), lamp: r.sound == .open) }.buttonStyle(PressStyle()) }
                        if c.recorder.recordings.isEmpty { empty }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 24)
            }.scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
            Button { asking = true } label: {
                HStack(spacing: 12) { Image(systemName: "mic.fill"); Text("Aufnehmen") }.font(.ui(17, .semibold)).foregroundStyle(Ink.onLight).frame(maxWidth: .infinity, minHeight: 56).background(Ink.primary, in: Capsule())
            }.buttonStyle(PressStyle()).padding(.horizontal, 16).padding(.bottom, 12)
        }
    }
    private var empty: some View {
        VStack(alignment: .leading, spacing: 16) {
            WattFigure(pose: .suitUp).frame(height: 210).frame(maxWidth: .infinity)
            Text("Leg das iPhone in die Mitte und nimm Unterricht oder ein Gespräch auf, bis zu zwei Stunden. Watt schreibt mit, fasst zusammen und sucht Aufgaben heraus. Alles bleibt auf dem iPhone, solange du keine Cloud freigibst.").font(.read).lineSpacing(4).foregroundStyle(Ink.secondary)
        }.padding(.vertical, 12)
    }
    private var model: some View {
        Panel(title: "Sprachmodell fehlt", note: "Zum Mitschreiben braucht das iPhone einmal das deutsche Sprachmodell von Apple. Aufnehmen geht auch so, die Mitschrift kommt dann nach.") {
            if let f = c.recorder.installing { Meter(fraction: f).accessibilityElement().accessibilityLabel("Lädt").accessibilityValue("\(Int(f * 100)) Prozent") }
            else { ActionButton(title: "Laden", icon: "arrow.down") { Task { await c.recorder.install() } } }
        }
    }
    private func note(_ r: Recording) -> String {
        let when = r.started.formatted(.dateTime.locale(.de).weekday(.abbreviated).day().month(.wide)), length = SpokenText.clock(r.seconds)
        if let w = c.recorder.work[r.id] { return "\(when), \(RecordingDetail.label(w))" }
        if r.sound == .open, r.isWritten { return "\(when), \(length). Was passiert mit dem Ton?" }
        return "\(when), \(length)" + (r.isWritten ? "" : ", Mitschrift fehlt noch")
    }
    private func row(_ title: String, _ note: String, lamp: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) { Text(title).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(2); Text(note).font(.small).foregroundStyle(Ink.secondary).lineLimit(3).monospacedDigit() }
            Spacer(minLength: 0)
            if lamp { Lamp(on: true) }
        }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14).contentShape(Rectangle()).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }

    private func begin(_ agreement: EveryoneAgreed) {
        c.stopAll()
        let now = Date(), running = c.agenda.events(on: now).first { !$0.isAllDay && $0.start <= now && $0.end > now }
        c.recorder.vocabulary = Array(Set(c.agenda.events.map(\.title))).filter { $0.count < 40 }
        Task {
            do { try await c.recorder.start(agreement, title: running?.title); c.sounds.play(.open); c.driver.pulse(0.6) }
            catch { c.fail(error) }
        }
    }
    private func finish() {
        let id = c.recorder.current
        Task {
            await c.recorder.stop()
            c.sounds.play(.done)
            if let id, c.recorder.recording(id) != nil { open = Opened(id: id) }
        }
    }
}

// MARK: - Laufende Aufnahme

/// Zwei Spulen: Links liegt das Band für die restliche Zeit, rechts das bespielte.
private struct TapeDeck: View {
    @Environment(Conductor.self) private var c
    @Environment(\.accessibilityReduceMotion) private var calm
    var finish: () -> Void
    private var turning: Bool { c.recorder.phase == .running }
    private var held: Bool { if case .held = c.recorder.phase { true } else { false } }

    var body: some View {
        VStack(spacing: 0) {
            TimelineView(.animation(minimumInterval: calm ? 0.5 : 1 / 30, paused: !turning)) { t in
                VStack(spacing: 8) {
                    Reels(done: c.recorder.elapsed / TapeRules.limit, angle: calm ? 0 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600), level: Double(c.recorder.level), accent: c.accent)
                        .frame(height: 210).accessibilityHidden(true)
                    HStack(spacing: 12) {
                        Lamp(on: turning, color: Ink.warn)
                        Text(SpokenText.clock(c.recorder.elapsed)).font(.wide(48, .semibold)).monospacedDigit().foregroundStyle(Ink.primary)
                    }.accessibilityElement(children: .ignore).accessibilityLabel(turning ? "Aufnahme läuft" : "Aufnahme steht").accessibilityValue(SpokenText.spokenClock(c.recorder.elapsed))
                }
            }
            script
            controls
        }
    }

    private var script: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let note { Text(note).font(.read).lineSpacing(4).foregroundStyle(Ink.secondary) }
                ForEach(Array(SpokenText.paragraphs(Array((c.recorder.running?.lines ?? []).suffix(24))).enumerated()), id: \.element.start) { _, p in Text(p.text).font(.ui(18)).lineSpacing(5).foregroundStyle(Ink.primary) }
                if !c.recorder.tail.isEmpty { Text(c.recorder.tail).font(.ui(18)).lineSpacing(5).foregroundStyle(Ink.muted) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
        }.defaultScrollAnchor(.bottom).scrollIndicators(.hidden)
    }
    private var note: String? {
        switch c.recorder.phase {
        case .held(byUser: false): "Unterbrochen, etwa durch einen Anruf. Bis 15 Minuten danach geht es von selbst weiter, später tippst du auf Weiter."
        case .held: "Angehalten. Kamen neue Leute dazu? Dann frag sie, bevor du weitermachst."
        case .running where !c.recorder.canWrite: "Der Ton wird gesichert. Die Mitschrift kommt danach."
        case .running where c.recorder.running?.lines.isEmpty == true && c.recorder.tail.isEmpty: "Läuft auch bei gesperrtem Bildschirm weiter."
        default: nil
        }
    }

    private var controls: some View {
        HStack(alignment: .bottom, spacing: 12) {
            WattFigure(pose: held ? .sip : .listen).frame(width: 84, height: 104).accessibilityHidden(true)
            Spacer()
            if held { ActionButton(title: "Weiter", icon: "mic.fill") { Task { do { try await c.recorder.resume() } catch { c.say(error.localizedDescription) } } } }
            else { ActionButton(title: "Pause", icon: "pause.fill") { c.recorder.pause() }.disabled(!turning).opacity(turning ? 1 : 0.5) }
            ActionButton(title: "Fertig", icon: "checkmark", filled: true, action: finish).disabled(!turning && !held).opacity(turning || held ? 1 : 0.5)
        }.padding(.horizontal, 20).padding(.bottom, 16)
    }
}

private struct Reels: View {
    var done, angle, level: Double
    var accent: Color
    var body: some View {
        Canvas { g, s in
            let f = min(1, max(0, done)), big = min(s.width * 0.23, s.height * 0.40), hub = big * 0.34
            func size(_ part: Double) -> Double { (hub * hub + part * (big * big - hub * hub)).squareRoot() }
            let left = CGPoint(x: s.width * 0.26, y: big + 6), right = CGPoint(x: s.width * 0.74, y: big + 6), head = CGPoint(x: s.width / 2, y: s.height - 16)
            let brown = Color(red: 0.23, green: 0.13, blue: 0.08), metal = Color(white: 0.62)
            // Das Band läuft außen von Spule zu Spule, unten am Tonkopf vorbei
            var band = Path()
            band.move(to: CGPoint(x: left.x - size(1 - f), y: left.y)); band.addLine(to: CGPoint(x: left.x - 4, y: head.y)); band.addLine(to: CGPoint(x: right.x + 4, y: head.y)); band.addLine(to: CGPoint(x: right.x + size(f), y: right.y))
            g.stroke(band, with: .color(brown.mix(with: .white, by: 0.22)), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            for (mid, r, way) in [(left, size(1 - f), 1.0), (right, size(f), 1.0)] {
                func ring(_ radius: Double) -> Path { Path(ellipseIn: CGRect(x: mid.x - radius, y: mid.y - radius, width: radius * 2, height: radius * 2)) }
                g.stroke(ring(big + 4), with: .color(metal.opacity(0.35)), lineWidth: 1.5)
                g.fill(ring(r), with: .color(brown))
                for k in stride(from: hub + 5, to: r, by: 5) { g.stroke(ring(k), with: .color(.black.opacity(0.28)), lineWidth: 1) }
                g.fill(ring(hub), with: .color(metal))
                var h = g
                // Eine volle Spule dreht langsamer als eine leere
                h.translateBy(x: mid.x, y: mid.y); h.rotate(by: .radians(angle * way * 46 / max(r, 1)))
                for k in 0..<3 {
                    var arm = h; arm.rotate(by: .degrees(Double(k) * 120))
                    arm.fill(Path(roundedRect: CGRect(x: -hub * 0.13, y: -hub * 0.84, width: hub * 0.26, height: hub * 0.46), cornerRadius: 2), with: .color(.black.opacity(0.8)))
                }
                h.fill(Path(ellipseIn: CGRect(x: -hub * 0.18, y: -hub * 0.18, width: hub * 0.36, height: hub * 0.36)), with: .color(.black.opacity(0.8)))
            }
            // Tonkopf, sein Licht folgt dem Pegel
            g.fill(Path(roundedRect: CGRect(x: head.x - 26, y: head.y - 15, width: 52, height: 24), cornerRadius: 5), with: .color(Color(white: 0.24)))
            for k in 0..<7 {
                let on = level * 7.6 > Double(k)
                g.fill(Path(CGRect(x: head.x - 19 + Double(k) * 5.6, y: head.y - 9, width: 3.6, height: 12)), with: .color(on ? accent : .white.opacity(0.14)))
            }
        }
    }
}

/// Bleibt auf allen anderen Seiten sichtbar, solange das Mikrofon mitläuft.
struct RecordingBadge: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        if c.recorder.isOn, c.module != .recorder {
            Button { c.open(.recorder) } label: {
                HStack(spacing: 8) {
                    Lamp(on: c.recorder.phase == .running, color: Ink.warn)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in Text(c.recorder.phase == .running ? "Aufnahme \(SpokenText.clock(c.recorder.elapsed))" : "Aufnahme steht").font(.ui(15, .medium)).monospacedDigit().foregroundStyle(Ink.primary) }
                }.padding(.horizontal, 16).frame(minHeight: 44).glassEffect(.regular.interactive(), in: .capsule)
            }.buttonStyle(PressStyle()).transition(.move(edge: .top).combined(with: .opacity)).accessibilityHint("Öffnet die laufende Aufnahme")
        }
    }
}

// MARK: - Eine Aufnahme

struct RecordingDetail: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var id: UUID
    var start: Double?
    @State private var player = TapePlayer()
    @State private var title = ""
    @State private var query = ""
    @State private var blocks: [SpokenLine] = []
    @State private var deleting = false
    @State private var erasing = false
    @State private var file: SharedTape?
    @State private var exporting = false
    private struct SharedTape: Identifiable { let id = UUID(); var url: URL }

    var body: some View {
        if let r = c.recorder.recording(id) { page(r) } else { Color.clear.onAppear { dismiss() } }
    }
    private func page(_ r: Recording) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    top(r)
                    if let w = c.recorder.work[id] { working(w) } else if let p = c.recorder.problems[id] { trouble(p, r) }
                    if r.sound == .open, r.finished, c.recorder.work[id] == nil { fate(r) }
                    if let n = r.notes { notes(n, r) }
                    else if r.isWritten, r.isWorthReading, c.recorder.work[id] == nil, c.recorder.problems[id] == nil { ActionButton(title: "Zusammenfassen") { c.recorder.process(id) } }
                    if !r.lines.isEmpty { script(reader) }
                    else if r.isWritten { Text("Darin war keine Sprache zu verstehen.").font(.read).foregroundStyle(Ink.secondary) }
                    bottom(r)
                }.padding(24).padding(.top, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { if r.sound != .gone, !r.parts.isEmpty { TapeBar(id: id, seconds: r.seconds, player: player) } }
            .onChange(of: r.lines.count, initial: true) { blocks = SpokenText.paragraphs(r.lines) }
            .task {
                title = r.title
                let blocks = SpokenText.paragraphs(r.lines)
                guard let start, let hit = SpokenText.index(at: start, in: blocks) else { return }
                try? await Task.sleep(for: .milliseconds(350))
                player.cue(start)
                withAnimation(.torque) { reader.scrollTo(blocks[hit].start, anchor: .center) }
            }
        }
        .onChange(of: r.title) { _, new in title = new }
        .onDisappear { c.recorder.rename(id, to: title); player.close() }
        .modifier(Notices()).presentationDragIndicator(.visible).presentationBackground(Color(red: 0.05, green: 0.043, blue: 0.035))
        .confirmationDialog("Aufnahme mit Mitschrift und Zusammenfassung löschen?", isPresented: $deleting, titleVisibility: .visible) { Button("Löschen", role: .destructive) { player.close(); c.recorder.delete(id); dismiss() } }
        .confirmationDialog("Die Mitschrift ist noch nicht fertig. Ohne Ton lässt sie sich nicht mehr schreiben.", isPresented: $erasing, titleVisibility: .visible) { Button("Ton trotzdem löschen", role: .destructive) { player.close(); c.recorder.decide(.gone, for: id) } }
        .sheet(item: $file) { ShareSheet(url: $0.url) }
    }

    private func top(_ r: Recording) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Titel", text: $title, axis: .vertical).font(.wide(26)).foregroundStyle(Ink.primary).submitLabel(.done).onSubmit { c.recorder.rename(id, to: title) }
            Text("\(r.started.formatted(.dateTime.locale(.de).weekday(.wide).day().month(.wide).hour().minute())), \(SpokenText.clock(r.seconds))").font(.small).foregroundStyle(Ink.secondary)
            if r.rescued { Text("Torque wurde während der Aufnahme beendet. Höchstens die letzten 30 Sekunden fehlen.").font(.small).foregroundStyle(Ink.secondary) }
        }
    }

    static func label(_ w: Recorder.Work) -> String {
        switch w {
        case .writing(let f): "schreibt mit, \(Int(f * 100)) %"
        case .thinking(let i, let n): i < n ? (n == 1 ? "fasst zusammen" : "liest Abschnitt \(i + 1) von \(n)") : "fasst alles zusammen"
        }
    }
    private func working(_ w: Recorder.Work) -> some View {
        let f: Double = switch w { case .writing(let f): f; case .thinking(let i, let n): Double(i) / Double(max(1, n + 1)) }
        let pose: WattPose = switch w { case .writing: .listen; case .thinking: .think }
        return HStack(spacing: 16) {
            WattFigure(pose: pose).frame(width: 84, height: 100).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                Text("Watt \(Self.label(w))").font(.read).foregroundStyle(Ink.primary).contentTransition(.numericText())
                Meter(fraction: f).accessibilityHidden(true)
                Button("Anhalten") { c.recorder.cancel(id) }.font(.small).foregroundStyle(Ink.secondary).frame(minHeight: 44)
            }
        }
    }
    @ViewBuilder private func trouble(_ text: String, _ r: Recording) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text).font(.read).lineSpacing(4).foregroundStyle(Ink.secondary)
            if let f = c.recorder.installing { Meter(fraction: f) }
            else if !c.recorder.canWrite, !r.isWritten { ActionButton(title: "Sprachmodell laden", icon: "arrow.down") { Task { await c.recorder.install() } } }
            else { ActionButton(title: "Weitermachen") { c.recorder.process(id) } }
        }
    }

    private func fate(_ r: Recording) -> some View {
        Panel(title: "Was passiert mit dem Ton?", note: r.isWritten ? "Die Mitschrift bleibt in jedem Fall." : "Die Mitschrift ist noch nicht fertig, sie braucht den Ton.") {
            VStack(spacing: 0) {
                choice("Jetzt löschen", "trash") { if r.isWritten { player.close(); c.recorder.decide(.gone, for: id) } else { erasing = true } }
                choice("7 Tage behalten", "calendar") { c.recorder.decide(.week(TapeRules.expiry(from: Date())), for: id) }
                choice("Behalten", "tray.full") { c.recorder.decide(.keep, for: id) }
            }
        }
    }
    private func choice(_ text: String, _ icon: String, _ act: @escaping () -> Void) -> some View {
        Button { withAnimation(.torque) { act() }; c.sounds.play(.shift) } label: {
            HStack(spacing: 14) { Image(systemName: icon).font(.ui(17)).foregroundStyle(Ink.secondary).frame(width: 26); Text(text).font(.read).foregroundStyle(Ink.primary); Spacer() }.frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(PressStyle())
    }

    // MARK: Zusammenfassung

    @ViewBuilder private func notes(_ n: TapeNotes, _ r: Recording) -> some View {
        if !n.short.isEmpty { Text(n.short).font(.ui(19)).lineSpacing(5).foregroundStyle(Ink.primary).textSelection(.enabled) }
        if !n.tasks.isEmpty || !n.dates.isEmpty {
            Panel(title: "Gefunden", note: "Eingetragen wird nur, was du antippst.") {
                VStack(spacing: 0) {
                    ForEach(n.dates) { f in find(f, event: true) }
                    ForEach(n.tasks) { f in find(f, event: false) }
                }
            }
        }
        if !n.points.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(n.points, id: \.self) { p in
                    Button { jump(p.at) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 14) { mark(p.at); Text(p.text).font(.read).lineSpacing(4).foregroundStyle(Ink.primary).frame(maxWidth: .infinity, alignment: .leading) }.multilineTextAlignment(.leading).padding(.vertical, 10).contentShape(Rectangle())
                    }.buttonStyle(PressStyle()).disabled(r.sound == .gone)
                }
            }
        }
    }
    private func mark(_ at: Double) -> some View { Text(SpokenText.clock(at)).font(.ui(15, .medium)).monospacedDigit().foregroundStyle(Ink.muted).frame(minWidth: 52, alignment: .leading).accessibilityLabel(SpokenText.spokenClock(at)) }
    private func find(_ f: TapeFind, event: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(f.title).font(.read).foregroundStyle(Ink.primary)
                Text(f.date.map { when($0, f.hasTime) } ?? "Ohne Zeitpunkt").font(.small).foregroundStyle(Ink.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { take(f, event: event) } label: {
                Text(f.taken ? "Steht" : event ? "Eintragen" : "Merken").font(.ui(15, .semibold)).foregroundStyle(f.taken ? Ink.muted : Ink.primary).padding(.horizontal, 16).frame(minHeight: 44).modifier(ButtonFace(filled: false))
            }.buttonStyle(PressStyle()).disabled(f.taken).accessibilityLabel(f.taken ? "\(f.title) ist übernommen" : event ? "\(f.title) in den Kalender eintragen" : "\(f.title) als Erinnerung anlegen")
        }.padding(.vertical, 8)
    }
    private func when(_ d: Date, _ time: Bool) -> String { d.formatted(.dateTime.locale(.de).weekday(.wide).day().month(.wide)) + (time ? ", \(d.clock)" : "") }
    private func take(_ f: TapeFind, event: Bool) {
        Task {
            do {
                if event, let day = f.date {
                    // Ohne Uhrzeit wird es eine Erinnerung an dem Tag, sonst stünde ein erfundener Beginn im Kalender
                    if f.hasTime { _ = try await c.agenda.addEvent(title: f.title, start: day, end: day.addingTimeInterval(Double(f.minutes ?? 60) * 60)) }
                    else { _ = try await c.agenda.addReminder(title: f.title, due: day, hasTime: false) }
                } else { _ = try await c.agenda.addReminder(title: f.title, due: f.date, hasTime: f.hasTime) }
                c.recorder.take(f, in: id); c.sounds.play(.done); c.feedRing()
            } catch { c.say(error.localizedDescription) }
        }
    }

    // MARK: Mitschrift

    @ViewBuilder private func script(_ reader: ScrollViewProxy) -> some View {
        let hits = query.count > 1 ? SpokenText.hits(query, in: blocks) : []
        VStack(alignment: .leading, spacing: 10) {
            Text("Mitschrift").font(.wide(20)).foregroundStyle(Ink.primary)
            TextField("", text: $query, prompt: Text("Darin suchen").foregroundStyle(Ink.muted)).font(.read).foregroundStyle(Ink.primary).padding(.horizontal, 16).frame(minHeight: 48).background(Ink.field, in: .rect(cornerRadius: 14))
            if query.count > 1 { Text(hits.isEmpty ? "Kein Treffer" : hits.count == 1 ? "1 Stelle" : "\(hits.count) Stellen").font(.small).foregroundStyle(Ink.secondary) }
        }.padding(.top, 8)
        ForEach(query.count > 1 ? hits.map { blocks[$0] } : blocks, id: \.start) { b in
            ScriptRow(block: b, player: player, silent: c.recorder.recording(id)?.sound == .gone) { jump(b.start) }.id(b.start)
        }
    }

    private func bottom(_ r: Recording) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if r.isWritten, r.isWorthReading { ActionButton(title: "Lernkarten daraus") { cards(r) } }
                Menu {
                    ShareLink(item: c.recorder.text(of: r)) { Label("Text", systemImage: "doc.text") }
                    if r.sound != .gone { Button { share() } label: { Label("Ton", systemImage: "waveform") } }
                } label: { Group { if exporting { ProgressView() } else { Text("Teilen").font(.ui(15, .semibold)) } }.foregroundStyle(Ink.primary).padding(.horizontal, 20).frame(minHeight: 48).modifier(ButtonFace(filled: false)) }.disabled(exporting)
            }
            if r.notes != nil, c.recorder.work[id] == nil { Button("Noch mal zusammenfassen") { c.recorder.summarizeAgain(id) }.font(.ui(16)).foregroundStyle(Ink.secondary).frame(minHeight: 44) }
            if case .week(let end) = r.sound { Text("Der Ton wird am \(end.formatted(.dateTime.locale(.de).day().month(.wide))) gelöscht.").font(.small).foregroundStyle(Ink.secondary); Button("Doch behalten") { c.recorder.decide(.keep, for: id) }.font(.ui(16)).foregroundStyle(Ink.secondary).frame(minHeight: 44) }
            if r.sound == .keep { Button("Nur den Ton löschen") { player.close(); c.recorder.decide(.gone, for: id) }.font(.ui(16)).foregroundStyle(Ink.secondary).frame(minHeight: 44) }
            Button("Aufnahme löschen", role: .destructive) { deleting = true }.font(.ui(16)).frame(minHeight: 44)
        }.padding(.top, 8)
    }

    private func jump(_ at: Double) {
        guard c.recorder.recording(id)?.sound != .gone else { return }
        Task { do { try await player.play(id, at: at, in: c.recorder) } catch { c.say(error.localizedDescription) } }
    }
    private func share() {
        exporting = true
        Task { defer { exporting = false }; do { file = SharedTape(url: try await c.recorder.export(id)) } catch { c.say(error.localizedDescription) } }
    }
    private func cards(_ r: Recording) {
        let source = CardSource(title: r.title, text: SpokenText.paragraphs(r.lines).map(\.text).joined(separator: "\n\n"), origin: "Mitschrift")
        dismiss(); c.open(.cards)
        // Das nächste Blatt geht erst auf, wenn dieses ganz zu ist
        Task { try? await Task.sleep(for: .milliseconds(650)); c.cards.pending = source }
    }
}

/// Leiste zum Abspielen. Eigene Ansicht, sonst würde die ganze Seite fünfmal je Sekunde neu gebaut.
private struct TapeBar: View {
    @Environment(Conductor.self) private var c
    var id: UUID
    var seconds: Double
    var player: TapePlayer
    var body: some View {
        HStack(spacing: 12) {
            Button { Task { do { try await player.toggle(id, in: c.recorder) } catch { c.say(error.localizedDescription) } } } label: {
                Group { if player.isLoading { ProgressView().tint(Ink.onLight) } else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 18, weight: .semibold)).contentTransition(.symbolEffect(.replace)) } }
                    .foregroundStyle(Ink.onLight).frame(width: 46, height: 46).background(Ink.primary, in: Circle())
            }.buttonStyle(PressStyle()).accessibilityLabel(player.isPlaying ? "Anhalten" : "Abspielen")
            Slider(value: Binding(get: { min(player.time, seconds) }, set: { player.cue($0) }), in: 0...max(1, seconds)).tint(c.accent).accessibilityLabel("Stelle").accessibilityValue(SpokenText.spokenClock(player.time))
            Text(SpokenText.clock(player.time)).font(.ui(15, .medium)).monospacedDigit().foregroundStyle(Ink.secondary).frame(minWidth: 52, alignment: .trailing).accessibilityHidden(true)
        }.padding(6).padding(.trailing, 10).glassEffect(.regular, in: .capsule).padding(.horizontal, 16).padding(.bottom, 8)
    }
}

private struct ScriptRow: View {
    @Environment(\.accent) private var accent
    var block: SpokenLine
    var player: TapePlayer
    var silent: Bool
    var tap: () -> Void
    private var now: Bool { player.isPlaying && player.time >= block.start - 0.05 && player.time < block.end + 0.5 }
    var body: some View {
        Button(action: tap) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(SpokenText.clock(block.start)).font(.ui(15, .medium)).monospacedDigit().foregroundStyle(now ? accent : Ink.muted).frame(minWidth: 52, alignment: .leading)
                Text(block.text).font(.read).lineSpacing(5).foregroundStyle(now ? Ink.primary : Ink.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }.multilineTextAlignment(.leading).contentShape(Rectangle()).animation(.quick, value: now)
        }.buttonStyle(.plain).disabled(silent)
            .accessibilityElement().accessibilityLabel("\(SpokenText.spokenClock(block.start)). \(block.text)").accessibilityHint(silent ? "" : "Spielt ab hier").accessibilityAddTraits(silent ? [] : .isButton).accessibilityAction { if !silent { tap() } }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}
