import SwiftUI
import TorqueCore

/// Ein Programm auf dem Weg vom Wunsch bis zum Ergebnis.
struct ShellTask: Equatable {
    enum Phase: Equatable {
        case working, running, done, stopped
        case approve(String)          // wartet auf Zustimmung, mit Grund
        case install([String])        // braucht geprüfte Pakete
        case failed(String)
    }
    struct Step: Identifiable, Equatable { let id = UUID(); var title: String; var start = Date(); var end: Date? }
    var id = UUID()
    var wish: String
    var name = ""
    var language = ScriptFile.Language.python
    var code = ""
    var previous: String?             // Fassung vor der Änderung
    var made = true                   // von Slimely geschrieben, er darf es selbst reparieren
    var phase = Phase.working
    var steps: [Step] = []
    var round = 0
    var output: String?
    var say = ""
    var model = ""
    var stopping = false
    var busy: Bool { phase == .working || phase == .running }
}

extension Conductor {
    private static let rounds = 2     // so oft repariert Slimely von selbst

    // MARK: Knöpfe

    /// Slimely schreibt ein Programm. Nennt der Wunsch eine Datei aus dem Ordner, ändert er die.
    func writeScript(for wish: String) {
        let wish = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wish.isEmpty else { return }
        let files = LinuxBox.scripts().map(\.lastPathComponent), old = ScriptReader.mentioned(in: wish, files: files)
        let code = old.flatMap { try? String(contentsOf: LinuxBox.folder.appending(path: $0), encoding: .utf8) }
        var t = ShellTask(wish: wish)
        if let old, let code { t.name = old; t.previous = code }
        begin(t, "Slimely liest den Auftrag") { c, id in
            try await c.develop(id, draft: Draft(prompt: ScriptPrompt.first(wish: wish, file: code.map { (old ?? "", $0) }), personal: code != nil))
        }
    }
    /// Startet eine vorhandene Datei. Fremdes ändert Slimely erst, wenn der Nutzer „Reparieren“ tippt.
    func runFile(_ name: String) {
        guard let code = try? String(contentsOf: LinuxBox.folder.appending(path: name), encoding: .utf8) else { say("\(name) lässt sich nicht lesen."); return }
        runCode(code, name: name, wish: "\(name) starten")
    }
    /// Startet Code des Nutzers oder aus dem Chat. Ohne Namen bekommt er einen freien.
    func runCode(_ code: String, language: ScriptFile.Language = .python, name: String? = nil, wish: String, approved: Bool = true, onOutput: ((String) -> Void)? = nil) {
        let file = name ?? ScriptReader.free(ScriptReader.name(for: wish, language), taken: Set(LinuxBox.names()))
        let kind: ScriptFile.Language = file.lowercased().hasSuffix(".sh") ? .shell : .python
        begin(ShellTask(wish: wish, name: file, language: kind, code: code, made: false), "Slimely legt \(file) bereit") { c, id in try await c.develop(id, approved: approved, onOutput: onOutput) }
    }
    func approveScript() {
        guard let t = script, case .approve = t.phase else { return }
        begin(t, "Slimely legt \(t.name) bereit") { c, id in try await c.develop(id, approved: true) }
    }
    func installForScript() {
        guard let t = script, case .install(let packages) = t.phase else { return }
        begin(t, "Installiert \(packages.joined(separator: ", "))") { c, id in
            c.edit(id) { $0.phase = .running }; c.state = .idle
            let r = try await c.linux.launch(["+" + packages[0]] + packages.dropFirst())
            if r.code == 130 { throw CancellationError() }
            guard r.code == 0 else { c.edit(id) { $0.output = r.text }; throw Problem("Installieren ging nicht. Prüf, ob Netz da ist. Die Meldung steht im Terminal.") }
            c.edit(id) { $0.phase = .working }
            try await c.develop(id, installed: true)
        }
    }
    func repairScript() {
        guard var t = script, !t.busy else { return }
        t.round = 0; t.made = true
        let fault = t.output.map { ScriptFault(output: $0, code: 1, file: t.name).excerpt } ?? { if case .failed(let why) = t.phase { why } else { "" } }()
        if t.code.isEmpty { writeScript(for: t.wish); return }
        begin(t, "Slimely liest den Fehler") { c, id in
            try await c.develop(id, draft: Draft(prompt: ScriptPrompt.repair(wish: t.wish, code: t.code, fault: fault), personal: ScriptReader.touchesFiles(t.code)))
        }
    }
    func stopScript() {
        guard let t = script, t.busy, !t.stopping else { return }
        sounds.play(.shift)
        edit(t.id) { $0.stopping = true }
        // Ein laufendes Programm meldet sein Ende selbst, alles andere hängt am Auftrag
        if linux.running { linux.interrupt() } else { job?.cancel(); brain.cancel() }
    }
    func closeScript() {
        guard script?.busy != true else { return }
        linux.watt("")
        withAnimation(.torque) { script = nil }
    }
    func saveScript(_ name: String, _ code: String) {
        sounds.play(.shift)
        Task { do { try await linux.store(name, code); say("\(name) gesichert.") } catch { fail(error) } }
    }

    // MARK: Ablauf

    private struct Draft { var prompt: String; var personal: Bool; var reading: String? }

    /// Zeigt den Tipp sofort an und lässt keinen zweiten Auftrag daneben zu.
    private func begin(_ task: ShellTask, _ first: String, _ work: @escaping @MainActor (Conductor, UUID) async throws -> Void) {
        guard script?.busy != true else { return }
        sounds.play(.shift); driver.pulse(0.3)
        var t = task
        t.phase = .working; t.stopping = false; t.output = nil; t.say = ""; t.steps = [ShellTask.Step(title: first)]
        linux.watt("")
        withAnimation(.torque) { script = t }
        runQuietly { [self] in
            do { try await work(self, t.id) } catch {
                let stopped = error is CancellationError || Task.isCancelled
                edit(t.id) { $0.phase = stopped ? .stopped : .failed(error.localizedDescription) }
                if !stopped { sounds.play(.warn) }
                if !Task.isCancelled { state = .idle }
            }
            finishSteps(t.id)
        }
    }

    private func edit(_ id: UUID, _ change: (inout ShellTask) -> Void) {
        guard var t = script, t.id == id else { return }
        change(&t)
        if t != script { script = t }
    }
    private func finishSteps(_ id: UUID) { edit(id) { t in for i in t.steps.indices where t.steps[i].end == nil { t.steps[i].end = Date() } } }
    private func step(_ id: UUID, _ title: String) {
        finishSteps(id)
        withAnimation(.quick) { edit(id) { $0.steps.append(ShellTask.Step(title: title)) } }
    }

    /// Schreiben, prüfen, starten. Fehler gehen bis zu zweimal samt Meldung an die KI zurück.
    private func develop(_ id: UUID, draft: Draft? = nil, approved: Bool = false, installed: Bool = false, onOutput: ((String) -> Void)? = nil) async throws {
        var draft = draft, approved = approved
        while true {
            if let d = draft {
                if let r = d.reading { step(id, r) }
                try await compose(id, d); draft = nil; approved = false
            }
            guard let t = script, t.id == id else { throw CancellationError() }

            /// Zurück an die KI, solange noch ein Versuch frei ist
            func again(_ fault: String, reading: String, cutOff: Bool = false) -> Draft? {
                guard t.made, t.round < Self.rounds else { return nil }
                edit(id) { $0.round += 1 }
                return Draft(prompt: ScriptPrompt.repair(wish: t.wish, code: t.code, fault: fault, cutOff: cutOff), personal: ScriptReader.touchesFiles(t.code), reading: reading)
            }

            step(id, "Prüft \(t.name)")
            let check = try await inspect(t)
            if let s = check.syntax {
                let fault = ScriptFault(syntax: s), cut = t.made && check.cutOff(lines: t.code.components(separatedBy: "\n").count)
                draft = again(fault.excerpt, reading: cut ? "Der Code war abgeschnitten, Slimely fasst sich kürzer" : "Slimely liest den Fehler in Zeile \(s.line)", cutOff: cut)
                if draft != nil { continue }
                throw Problem(fault.sentence)
            }
            if t.made, ScriptReader.installs(t.code) {
                draft = again("Das Programm installiert selbst etwas. Das ist hier verboten. Nimm nur die Standardbibliothek.", reading: "Slimely streicht das Installieren")
                if draft != nil { continue }
                throw Problem("Das Programm will selbst etwas installieren. Das lasse ich nicht laufen.")
            }
            if !check.missing.isEmpty {
                let list = check.missing.joined(separator: ", ")
                // Erst ohne fremde Module versuchen, dann das Installieren anbieten
                if check.packages == nil || t.round == 0, !installed {
                    draft = again("Diese Module gibt es hier nicht: \(list). Schreibe das Programm nur mit der Standardbibliothek und als Textprogramm ohne Fenster.", reading: "\(list) gibt es hier nicht, Slimely schreibt es ohne")
                    if draft != nil { continue }
                }
                guard let packages = check.packages, !installed else { throw Problem("Es braucht \(list). Das gibt es in diesem Linux nicht.") }
                finishSteps(id); state = .idle
                withAnimation(.torque) { edit(id) { $0.phase = .install(packages) } }
                return
            }
            let risk = ScriptReader.risk(t.code, files: LinuxBox.names().filter { $0 != t.name })
            if !approved, risk != nil || !rig.mayScript {
                finishSteps(id); state = .idle; sounds.play(.open)
                withAnimation(.torque) { edit(id) { $0.phase = .approve(risk ?? "Du wolltest vorher gefragt werden.") } }
                return
            }

            try await linux.store(t.name, t.code)
            step(id, "Startet \(t.name)")
            edit(id) { $0.phase = .running }; state = .idle
            let r = try await linux.launch([t.name])
            finishSteps(id)
            onOutput?(r.text)
            let fault = r.code == 0 ? nil : ScriptFault(output: r.text, code: r.code, file: t.name)
            if r.code == 130 || ["KeyboardInterrupt", "EOFError"].contains(fault?.kind ?? "") { edit(id) { $0.phase = .stopped }; return }
            // sys.exit(1) ohne Traceback ist ein gewolltes Ende, kein Absturz
            if let fault, t.language == .shell || !fault.kind.hasPrefix("Exit") {
                edit(id) { $0.output = r.text; $0.phase = .working }
                state = .thinking
                draft = again(fault.excerpt, reading: fault.line.map { "Slimely liest den Fehler in Zeile \($0)" } ?? "Slimely liest den Fehler")
                if draft != nil { continue }
                throw Problem(fault.sentence)
            }
            sounds.play(.done); driver.pulse(0.5)
            withAnimation(.torque) { edit(id) { $0.phase = .done; $0.output = r.text; $0.say = ScriptTalk.plain(output: r.text, asked: check.asks, name: t.name) } }
            await comment(id, asked: check.asks, r.text)
            return
        }
    }

    /// Lässt die KI schreiben und zeigt den Code, während er entsteht.
    private func compose(_ id: UUID, _ d: Draft) async throws {
        guard let task = script, task.id == id else { throw CancellationError() }
        state = .thinking
        let source = brain.expected(for: .code, personal: d.personal)
        var cloud = false
        if case .cloud = source { cloud = true }
        edit(id) { $0.model = modelName(source) }
        // Eine Cloud rechnet ihr Nachdenken mit, auf dem iPhone muss alles in den kleinen Kontext passen
        let limit = cloud ? 8000 : d.prompt.count > 1500 ? 1700 : 2300
        var answer = "", shown = Date.distantPast, writing = false
        for try await text in brain.run(BrainRequest(task: .code, system: ScriptPrompt.system, messages: [ChatTurn(role: .user, text: d.prompt)], maxTokens: limit, personal: d.personal)) {
            try Task.checkCancellation()
            answer = text
            guard Date().timeIntervalSince(shown) > 0.2 else { continue }
            shown = Date()
            let live = ScriptReader.live(text)
            guard !live.isEmpty else { continue }
            if !writing { writing = true; step(id, "Schreibt") }
            let n = live.components(separatedBy: "\n").count
            edit(id) { $0.code = live; $0.steps[$0.steps.count - 1].title = n == 1 ? "Schreibt, 1 Zeile" : "Schreibt, \(n) Zeilen" }
        }
        try Task.checkCancellation()
        guard let file = ScriptReader.read(answer) else { throw Problem("\(brain.lastModelName) hat keinen Code geliefert. Beschreib die Aufgabe genauer oder nimm ein stärkeres Modell.") }
        if !writing { step(id, "Schreibt") }
        edit(id) { t in
            t.code = file.code; t.model = brain.lastModelName
            t.steps[t.steps.count - 1].title = file.lines == 1 ? "Schreibt, 1 Zeile" : "Schreibt, \(file.lines) Zeilen"
            if t.name.isEmpty || (t.name as NSString).pathExtension != file.language.ending {
                let own = ScriptReader.name(for: t.wish, file.language)
                t.name = ScriptReader.free(own.hasPrefix("programm.") ? file.name ?? own : own, taken: Set(LinuxBox.names())); t.previous = nil
            }
            t.language = file.language
        }
    }
    private func modelName(_ source: BrainSource?) -> String {
        switch source {
        case .apple: "Apple Intelligence"
        case .local(let id): brain.catalog.first { $0.id == id }?.name ?? id
        case .cloud(let kind): kind.name
        case nil: ""
        }
    }

    /// Prüft neben der Shell, ohne etwas auszuführen.
    private func inspect(_ t: ShellTask) async throws -> ScriptCheck {
        let probe = ".pruefung." + t.language.ending
        try await linux.store(probe, t.code)
        let r = try await linux.ask(t.language == .python ? "torque-pruefen /ablage/\(probe)" : "bash -n /ablage/\(probe) 2>&1")
        guard t.language == .shell || r.code == 0 else { throw Problem("Die Prüfung lief nicht durch: \(r.text.suffix(160))") }
        return t.language == .python ? ScriptCheck(python: r.text) : ScriptCheck(shell: r.text, code: r.code, source: t.code)
    }

    /// Slimelys Satz zum Ergebnis. Bringt die KI nichts Belegbares, bleibt der sichere stehen.
    private func comment(_ id: UUID, asked: Bool, _ output: String) async {
        guard let t = script, t.id == id else { return }
        var line = t.say
        if !asked, output.contains(where: { $0.isLetter || $0.isNumber }), brain.canAnswerPersonal {
            let material = output.replacingOccurrences(of: "</ausgabe>", with: "").suffix(2000)
            let said = try? await brain.finish(BrainRequest(task: .quick, system: ScriptPrompt.result, messages: [ChatTurn(role: .user, text: "Aufgabe: \(t.wish)\n<ausgabe>\n\(material)\n</ausgabe>")], maxTokens: 90, personal: true))
            guard !Task.isCancelled else { return }
            if let fair = said.flatMap({ ScriptTalk.fair(Watt.clean($0), output: output, wish: t.wish) }) { line = fair }
        }
        guard script?.id == id else { return }
        edit(id) { $0.say = line }
        if rig.watt { linux.watt("smirk", line) }
        if voiceOn { speaker.speak(line) }
        try? await Task.sleep(for: .seconds(20))
        if !Task.isCancelled { linux.watt("") }
    }
}
