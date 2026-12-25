import SwiftUI
import TorqueCore

/// Slimely fragt, wie es bei Hitze weitergeht. Erscheint von selbst, solange eine Frage offen ist.
struct HeatCard: View {
    @Environment(Conductor.self) private var c
    private var room: EngineRoom { c.brain.room }

    var body: some View {
        ZStack {
            if !room.question.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .bottom, spacing: 8) {
                        if c.rig.watt { WattFigure(pose: .worry).frame(width: 104, height: 136).padding(.leading, -8) }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Das iPhone ist heiß").font(.wide(20)).foregroundStyle(Ink.primary)
                            Text(line).font(.read).lineSpacing(3).foregroundStyle(Ink.secondary)
                        }.fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 10, alignment: .leading)], alignment: .leading, spacing: 10) {
                        ForEach(room.question, id: \.self) { choice in
                            ActionButton(title: Self.title(choice), filled: choice == best) { withAnimation(.torque) { room.answer(choice) } }
                        }
                    }
                }
                .padding(18).plate(strong: true)
                .sensoryFeedback(.warning, trigger: room.question)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .contain)
            }
        }
        .animation(.torque, value: room.question)
    }

    /// Das Schonendste, mit dem die Antwort noch fertig wird
    private var best: HeatChoice { [HeatChoice.slower, .smaller, .stop].first { room.question.contains($0) } ?? .goOn }
    private var line: String {
        room.question.contains(.slower) ? "Ich kann langsamer rechnen, dann hält es länger durch." : "Dieses Modell kann ich mittendrin nicht bremsen."
    }
    private static func title(_ choice: HeatChoice) -> String {
        switch choice { case .goOn: "Weiter"; case .slower: "Langsamer"; case .smaller: "Kleineres Modell"; case .stop: "Aufhören" }
    }
}

/// „Slimely arbeitet, noch etwa 12 s“. Ohne verlässliches Tempo steht nur da, was er tut.
struct WorkLine: View {
    @Environment(Conductor.self) private var c

    var body: some View {
        let reading = c.documents.reader.progress, work = c.brain.room.work
        if reading != nil || work != nil {
            TimelineView(.periodic(from: .now, by: 1)) { t in
                let finish = reading == nil ? work?.finish : reading?.finish
                let left = finish.flatMap { Remaining.text($0.timeIntervalSince(t.date)) }
                Text([reading?.line ?? Self.phase(work?.phase), left].compactMap { $0 }.joined(separator: ", "))
                    .font(.small.monospacedDigit()).foregroundStyle(Ink.secondary)
                    .contentTransition(.numericText()).animation(.quick, value: left)
            }
            .frame(minHeight: 28, alignment: .leading)
        }
    }
    private static func phase(_ phase: EngineRoom.Work.Phase?) -> String {
        switch phase { case .loading: "Slimely holt das Modell"; case .writing: "Slimely schreibt"; case .reading, nil: "Slimely arbeitet" }
    }
}

/// Umschalter Schnell, Kühl, Gründlich.
struct GearPanel: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        @Bindable var room = c.brain.room
        Panel(title: "Gang") {
            Tuner(options: Gear.allCases.map { ($0, $0.title) }, selection: $room.gear)
            Text(note(room.gear)).font(.small).foregroundStyle(Ink.secondary).padding(.top, 12)
                .contentTransition(.opacity).animation(.quick, value: room.gear)
            if let notice = room.notice {
                HStack(spacing: 12) { Lamp(on: true, color: Ink.warn); Text(notice).font(.small).foregroundStyle(Ink.primary) }.padding(.top, 12)
            }
        }
    }
    private func note(_ gear: Gear) -> String {
        switch gear {
        case .fast: "Volles Tempo mit dem Standardmodell."
        case .cool: "Rechnet mit kleinen Pausen und bleibt kühler. Gemma über LiteRT und Apple Intelligence lassen sich nur zwischen Abschnitten bremsen."
        case .thorough: "Nimmt das stärkste geladene Modell. Dauert länger und braucht mehr Akku."
        }
    }
}

/// Messlauf: Tempo jedes geladenen Modells, danach ein Vorschlag.
struct BenchPanel: View {
    @Environment(Conductor.self) private var c
    private var brain: Brain { c.brain }
    private var sources: [BrainSource] {
        brain.catalog.map { BrainSource.local($0.id) }.filter { brain.isUsable($0) } + (brain.isUsable(.apple) ? [.apple] : [])
    }

    var body: some View {
        Panel(title: "Messlauf", note: "Jedes geladene Modell liest denselben Text und fasst ihn zusammen.") {
            if let bench = brain.bench {
                HStack(alignment: .bottom, spacing: 10) {
                    if c.rig.watt { WattFigure(pose: .think).frame(width: 88, height: 114) }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(bench.name).font(.wide(18)).foregroundStyle(Ink.primary).contentTransition(.opacity)
                        Scale(fraction: Double(bench.index - 1) / Double(max(1, bench.total)), color: c.accent).frame(height: 12).animation(.torque, value: bench.index).accessibilityHidden(true)
                        Text("Modell \(bench.index) von \(bench.total)").font(.small).foregroundStyle(Ink.secondary)
                    }.padding(.bottom, 8)
                }
                ActionButton(title: "Abbrechen") { brain.cancelMeasuring() }.padding(.top, 12)
            } else {
                ForEach(sources, id: \.self) { row($0) }
                if let note = brain.benchNote { Text(note).font(.small).foregroundStyle(Ink.warn).padding(.top, 10) }
                if let best = brain.advice, brain.activeSource != best {
                    HStack(alignment: .bottom, spacing: 10) {
                        if c.rig.watt { WattFigure(pose: .point).frame(width: 88, height: 114) }
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Nimm \(brain.title(of: best)). Klüger wird es bei dem Tempo auf diesem iPhone nicht.").font(.read).foregroundStyle(Ink.primary)
                            ActionButton(title: "Nutzen", filled: true) { c.stopAll(); withAnimation(.torque) { brain.accept(best) }; c.guardConversation(); c.sounds.play(.done) }
                        }.padding(.bottom, 8)
                    }.padding(.top, 12)
                }
                ActionButton(title: brain.advice == nil ? "Messen" : "Neu messen", icon: "gauge.with.needle") { Task { await brain.measureAll() } }.padding(.top, 14).disabled(sources.isEmpty)
            }
        }
    }

    private func row(_ source: BrainSource) -> some View {
        let speed = brain.speed(of: source), seconds = speed?.measured == nil ? nil : speed?.typical
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(brain.title(of: source)).font(.ui(17, .medium)).foregroundStyle(Ink.primary)
                if let speed, seconds != nil {
                    Text(speed.guessed ? "Aus der Textlänge geschätzt, Apple nennt keine genauen Werte" : "Schreibt \(Int(speed.write.rounded())) und liest \(Int(speed.read.rounded())) Token je Sekunde").font(.small).foregroundStyle(Ink.secondary)
                } else { Text("Noch nicht gemessen").font(.small).foregroundStyle(Ink.muted) }
            }
            Spacer(minLength: 8)
            if let seconds { Text("\(speed?.guessed == true ? "etwa " : "")\(max(1, Int(seconds.rounded()))) s").font(.wide(20)).monospacedDigit().foregroundStyle(Ink.primary).accessibilityLabel("\(Int(seconds.rounded())) Sekunden für eine typische Frage") }
        }
        .frame(minHeight: 48).padding(.vertical, 6).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}

/// Zusammenfassung eines Dokuments: anstoßen, zusehen, anhalten, weiterlesen.
struct ReadingCard: View {
    @Environment(Conductor.self) private var c
    var id: UUID
    private var reader: DocumentReader { c.documents.reader }

    var body: some View {
        if let document = c.documents.documents.first(where: { $0.id == id }), !document.text.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if let p = reader.progress, p.document == id {
                    HStack(alignment: .bottom, spacing: 10) {
                        if c.rig.watt { WattFigure(pose: p.cooling ? .sip : .think).frame(width: 96, height: 125).padding(.leading, -8) }
                        VStack(alignment: .leading, spacing: 8) {
                            WorkLine()
                            Scale(fraction: Double(p.index - 1) / Double(max(1, p.total)), color: c.accent).frame(height: 12).animation(.torque, value: p.index).accessibilityHidden(true)
                            ActionButton(title: "Anhalten") { reader.cancel() }
                        }.padding(.bottom, 6)
                    }
                    HeatCard()
                } else if let summary = document.summary {
                    Text(summary).font(.read).lineSpacing(4).foregroundStyle(Ink.primary).textSelection(.enabled)
                    if let r = document.readings?.first(where: { $0.question == nil }) {
                        Text(r.unreadable == 0 ? "Slimely hat den ganzen Text gelesen." : "\(r.unreadable) von \(r.total) Abschnitten ließen sich nicht lesen.").font(.small).foregroundStyle(Ink.secondary)
                    }
                } else {
                    let resume = reader.resumePoint(document)
                    ActionButton(title: resume == nil ? "Zusammenfassen" : "Weiterlesen") { reader.start(document, brain: c.brain) }.disabled(reader.progress != nil)
                    if let resume { Text("\(resume.done) von \(resume.total) Abschnitten sind fertig.").font(.small).foregroundStyle(Ink.secondary) }
                    if let problem = reader.problem, problem.document == id { Text(problem.text).font(.small).foregroundStyle(Ink.warn) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.torque, value: reader.progress?.document)
        }
    }
}
