import Foundation
import TorqueCore

extension LiteModel {
    static let gemma = "litert-community/gemma-4-E2B-it-litert-lm"
    /// iOS meldet bei 8 GB etwas weniger
    static let minimumMemory: UInt64 = 7_000_000_000
    /// Token für Frage, Verlauf und Antwort zusammen
    static let context = ProcessInfo.processInfo.physicalMemory >= 11_000_000_000 ? 8192 : 4096
    static let maxImages = 3
    /// Gemma 4 kennt 70, 140, 280, 560 und 1120. Kleine Schrift auf Tafeln und Belegen braucht viele.
    static let imageTokens: Int32 = 560
    static var cacheFolder: URL { URL.cachesDirectory.appending(path: "LiteRT", directoryHint: .isDirectory) }
}

#if targetEnvironment(simulator)

/// Im Simulator fehlt die GPU dafür.
actor LiteModel {
    static let isSupported = false
    func load(id: String, store: ModelStore, vision: Bool, control: RunControl?) async throws { throw BrainError.missing }
    func warm() async {}
    func settle() async {}
    func unload() {}
    func generate(id: String, system: String, turns: [ChatTurn], images: [Data], maxTokens: Int, sampling: Sampling, keeps: Bool, control: RunControl,
                  onRead: @escaping @Sendable (Int) -> Void, onText: @escaping @Sendable (String) -> Void) async throws -> Generated { throw BrainError.missing }
}

#else

import LiteRTLM
import os

/// Gemma 4 über Googles LiteRT-LM. Text rechnet auf der GPU, der Bildteil auf der CPU.
actor LiteModel {
    static let isSupported = true

    /// Ein Gespräch, dessen Anfang das Modell schon gelesen hat
    private struct Kept {
        var conversation: LiteRTLM.Conversation
        var ledger: PromptLedger
    }
    /// Gescheitert, bevor ein Wort zu sehen war. Ein zweiter Versuch fällt niemandem auf.
    private struct Stumble: Error {}

    private var engine: LiteRTLM.Engine?
    private var loadedID: String?
    private var path = ""
    private var sees = false
    private var speculates = false
    private var kept: Kept?
    private var epoch = 0                    // steigt beim Entladen, ein Laden von davor zählt dann nicht mehr

    // MARK: Einer nach dem anderen

    // Ein Actor lässt während eines await andere herein, die Laufzeit verträgt aber nur einen Aufruf je Gespräch
    private var occupied = false
    private var line: [CheckedContinuation<Void, Never>] = []

    private func enter() async {
        if !occupied { occupied = true; return }
        await withCheckedContinuation { line.append($0) }
    }
    private func leave() {
        if line.isEmpty { occupied = false } else { line.removeFirst().resume() }
    }

    /// Wartet, bis nichts mehr rechnet.
    func settle() async { await enter(); leave() }

    // MARK: Laden

    func load(id: String, store: ModelStore, vision: Bool, control: RunControl?) async throws {
        await enter()
        defer { leave() }
        if loadedID == id, engine != nil, sees || !vision { return }
        try control?.waitForTurn()
        guard let file = store.liteFile(id) else { throw ModelError.noWeights }
        unload()
        guard await FreeMemory.settles(above: vision ? 2_000_000_000 : 1_200_000_000) else { throw ModelError.notEnoughMemory }
        try await start(id: id, path: file.path, vision: vision)
        if let reason = control?.reason { throw reason }
    }

    private func start(id: String, path: String, vision: Bool) async throws {
        let mark = epoch
        try? FileManager.default.createDirectory(at: Self.cacheFolder, withIntermediateDirectories: true)
        // Bildteil und Vorhersage zusammen sprengen beim Laden den Speicher der GPU
        let tries = vision || UserDefaults.standard.bool(forKey: Self.plainKey(id)) ? [false] : [true, false]
        var problem = ""
        for speculate in tries {
            do {
                let config = try LiteRTLM.EngineConfig(modelPath: path, backend: .gpu, visionBackend: vision ? LiteRTLM.Backend.cpu() : nil, maxNumTokens: Self.context, cacheDir: Self.cacheFolder.path,
                                                       speculativeDecodingConfig: LiteRTLM.SpeculativeDecodingConfig(mode: speculate ? .on : .off),
                                                       maxNumImages: vision ? Self.maxImages : nil)
                let fresh = LiteRTLM.Engine(engineConfig: config)
                try await fresh.initialize()
                // Währenddessen in den Hintergrund: Ergebnis verwerfen
                guard epoch == mark else { throw BrainError.background }
                if tries.count == 2, !speculate { UserDefaults.standard.set(true, forKey: Self.plainKey(id)) }
                engine = fresh; loadedID = id; self.path = path; sees = vision; speculates = speculate
                return
            } catch let error as BrainError { throw error } catch {
                guard epoch == mark else { throw BrainError.background }
                problem = error.localizedDescription
            }
        }
        throw ModelError.loadFailed(problem)
    }

    /// Je App-Fassung ein neuer Versuch, eine neue Laufzeit kann es besser können.
    private static func plainKey(_ id: String) -> String {
        "lite.plain.\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "").\(id)"
    }

    /// Ein Wegwerf-Wort übersetzt die GPU-Programme, danach ist schon die erste Frage schnell.
    func warm() async {
        await enter()
        defer { leave() }
        guard let engine, kept == nil, let sampler = try? Self.sampler(.precise),
              let hello = try? await engine.createConversation(with: LiteRTLM.ConversationConfig(samplerConfig: sampler)) else { return }
        do { for try await _ in hello.sendMessageStream(LiteRTLM.Message("Hallo"), maxOutputTokens: 1) {} } catch {}
        withExtendedLifetime(hello) {}
    }

    func unload() {
        epoch += 1
        kept = nil
        engine = nil
        loadedID = nil
        sees = false
    }

    // MARK: Antworten

    func generate(id: String, system: String, turns: [ChatTurn], images: [Data], maxTokens: Int, sampling: Sampling, keeps: Bool, control: RunControl,
                  onRead: @escaping @Sendable (Int) -> Void, onText: @escaping @Sendable (String) -> Void) async throws -> Generated {
        await enter()
        defer { leave() }
        try control.waitForTurn()
        guard loadedID == id, engine != nil else { throw BrainError.busy }
        let turns = TextTools.merged(turns)
        guard let last = turns.last else { throw BrainError.empty }

        if keeps, var talk = kept, images.isEmpty || sees, let message = talk.ledger.next(system: system, turns: turns.map(Self.noted)),
           let used = try? talk.conversation.getTokenCount(),
           used + SpeedBook.tokens(characters: message.count) + images.count * Int(Self.imageTokens) + maxTokens + 100 <= Self.context {
            kept = nil
            do {
                let result = try await send(message, images: images, to: talk.conversation, reading: message.count, maxTokens: maxTokens, control: control, onRead: onRead, onText: onText)
                talk.ledger.asked(system: system, question: last.text)
                talk.ledger.answered(result.text)
                if loadedID == id { kept = talk }
                return result
            } catch is Stumble {}
        }
        if keeps { kept = nil }

        let costs = turns.map { SpeedBook.tokens(characters: $0.text.count) + 8 }
        let space = Self.context - 100 - images.count * Int(Self.imageTokens) - SpeedBook.tokens(characters: system.count)
        // Im Gespräch lieber eine kürzere Antwort als keine. Aufgaben mit JSON brauchen ihre volle Länge.
        let reply = keeps ? min(maxTokens, max(300, space - costs[costs.count - 1])) : maxTokens
        let budget = space - reply
        guard costs[costs.count - 1] <= budget else { throw BrainError.tooLong }
        let first = TextTools.firstKept(costs: costs, isUser: turns.map { $0.role == .user }, budget: budget)
        let history = turns[first..<(turns.count - 1)]
        let reading = system.count + history.reduce(last.text.count) { $0 + $1.text.count }

        for attempt in 0..<2 {
            do {
                let talk = try await open(system: system, history: history, sampling: sampling, vision: !images.isEmpty)
                let result = try await send(last.text, images: images, to: talk, reading: reading, maxTokens: reply, control: control, onRead: onRead, onText: onText)
                if keeps, loadedID == id {
                    var ledger = PromptLedger(system: system, turns: turns[first...].map(Self.noted))
                    ledger.answered(result.text)
                    kept = Kept(conversation: talk, ledger: ledger)
                }
                return result
            } catch is Stumble {
                guard attempt == 0, speculates else { break }
                // Die Vorhersage ist der wackligste Teil: einmal ohne sie neu laden
                UserDefaults.standard.set(true, forKey: Self.plainKey(id))
                let file = path, vision = sees
                unload()
                try await start(id: id, path: file, vision: vision)
                if let reason = control.reason { throw reason }
            }
        }
        // Nach einem Fehler ist der Zustand der Laufzeit offen, das nächste Mal frisch laden
        unload()
        throw BrainError.stumbled
    }

    private func open(system: String, history: ArraySlice<ChatTurn>, sampling: Sampling, vision: Bool) async throws -> LiteRTLM.Conversation {
        let sampler = try Self.sampler(sampling)
        func create() async throws -> LiteRTLM.Conversation {
            guard let engine else { throw BrainError.background }
            let config = LiteRTLM.ConversationConfig(
                systemMessage: system.isEmpty ? nil : LiteRTLM.Message(TextTools.neutralized(system), role: .system),
                initialMessages: history.map { LiteRTLM.Message(TextTools.neutralized($0.text), role: $0.role == .user ? .user : .model) },
                samplerConfig: sampler, visualTokenBudget: vision ? Self.imageTokens : nil)
            return try await engine.createConversation(with: config)
        }
        do { return try await create() } catch let error as BrainError { throw error } catch {
            guard kept != nil else { throw Stumble() }
            // Vielleicht ist kein Platz für zwei Gespräche zugleich
            kept = nil
            do { return try await create() } catch let error as BrainError { throw error } catch { throw Stumble() }
        }
    }

    private func send(_ text: String, images: [Data], to talk: LiteRTLM.Conversation, reading: Int, maxTokens: Int, control: RunControl,
                      onRead: @escaping @Sendable (Int) -> Void, onText: @escaping @Sendable (String) -> Void) async throws -> Generated {
        var contents: [LiteRTLM.Content] = images.map { .imageData($0) }
        contents.append(.text(TextTools.neutralized(text)))
        let message = LiteRTLM.Message(contents: contents)
        let before = (try? talk.getTokenCount()) ?? 0
        let characters = before > 0 ? text.count : reading
        onRead(SpeedBook.tokens(characters: characters) + images.count * Int(Self.imageTokens))
        try control.waitForTurn()
        // Den Task abzubrechen reicht nicht, das Modell rechnet sonst bis zum Ende weiter
        let ticket = control.onCancel { try? talk.cancel() }
        defer { control.clearOnCancel(ticket) }
        control.expect(within: Patience.seconds(.lite, .first, reading: SpeedBook.tokens(characters: characters) + images.count * 600))

        var raw = "", first: Date?, shown = false, lastUpdate = Date.distantPast
        let start = Date()
        do {
            for try await chunk in talk.sendMessageStream(message, maxOutputTokens: maxTokens) {
                if let reason = control.reason { throw reason }
                let piece = chunk.toString
                guard !piece.isEmpty else { continue }
                if first == nil { first = Date(); control.expect(within: Patience.seconds(.lite, .next)) } else { control.touch() }
                raw += piece
                guard Date().timeIntervalSince(lastUpdate) > 0.05 else { continue }
                lastUpdate = Date()
                let visible = TextTools.stripThinking(raw)
                if !visible.isEmpty { shown = true; onText(visible) }
            }
        } catch {
            if let reason = control.reason { throw reason }
            if shown { throw BrainError.stumbled }
            throw Stumble()
        }
        if let reason = control.reason { throw reason }
        if Task.isCancelled { try? talk.cancel(); throw CancellationError() }

        let answer = TextTools.stripThinking(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { throw Stumble() }
        onText(answer)
        var stats: RunStats?
        if let first, images.isEmpty, !control.wasHeldUp, let after = try? talk.getTokenCount(), after > before {
            let share = SpeedBook.split(total: after - before, readCharacters: characters, writtenCharacters: raw.count)
            stats = RunStats(read: share.read, readSeconds: first.timeIntervalSince(start), written: share.written, writeSeconds: Date().timeIntervalSince(first), guessed: false)
        }
        return Generated(text: answer, stats: stats)
    }

    private static func noted(_ turn: ChatTurn) -> PromptLedger.Turn { .init(fromUser: turn.role == .user, text: turn.text) }

    private static func sampler(_ s: Sampling) throws -> LiteRTLM.SamplerConfig {
        // Mit fester Saat käme auf dieselbe Frage immer dieselbe Antwort
        try LiteRTLM.SamplerConfig(topK: s.topK > 0 ? s.topK : 40, topP: s.topP, temperature: s.temperature, seed: Int.random(in: 1...1_000_000))
    }
}

#endif
