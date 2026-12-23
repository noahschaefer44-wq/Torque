import Foundation
import TorqueCore

/// Einstellungen für eine Antwort
struct Sampling: Sendable {
    var temperature: Float, topP: Float, topK: Int, repetitionPenalty: Float?
    static let chat = Sampling(temperature: 0.7, topP: 0.8, topK: 20, repetitionPenalty: 1.05)
    static let precise = Sampling(temperature: 0.1, topP: 0.9, topK: 0, repetitionPenalty: nil)
}

#if targetEnvironment(simulator)

/// MLX läuft im Simulator nicht.
actor LocalModel {
    static let isSupported = false
    static func supports(_ manifest: ModelManifest) async -> Bool { false }
    func load(id: String, store: ModelStore, control: RunControl?) async throws { throw BrainError.missing }
    func unload() {}
    func generate(id: String, system: String, turns: [ChatTurn], maxTokens: Int, sampling: Sampling, keeps: Bool, control: RunControl,
                  onRead: @escaping @Sendable (Int) -> Void, onText: @escaping @Sendable (String) -> Void) async throws -> Generated { throw BrainError.missing }
}

#else

import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers
import os

/// Das geladene MLX-Modell. Nutzt bewusst MLXLLM statt MLXVLM: Qwen 3.5 lädt dort ohne den Bildteil.
actor LocalModel {
    static let isSupported = true
    private static let promptBudget = 8192   // Token, damit der Cache klein und die Wartezeit kurz bleibt

    /// Das laufende Gespräch: was das Modell schon gelesen hat. Wird nur innerhalb von `perform` angefasst.
    private final class Shelf: @unchecked Sendable {
        struct Talk {
            var cache: [KVCache]
            var state: LMOutput.State?
            var tokens: [Int]
            var ledger: PromptLedger
        }
        var talk: Talk?
    }

    private var container: ModelContainer?
    private var shelf = Shelf()
    private var loadedID: String?
    private var loading: (id: String, task: Task<ModelContainer, Error>)?

    /// Prüft die Modellart, bevor Gigabytes geladen werden.
    static func supports(_ manifest: ModelManifest) async -> Bool {
        await LLMTypeRegistry.shared.contains(manifest.modelType, configuration: manifest.config)
    }

    func load(id: String, store: ModelStore, control: RunControl?) async throws {
        if loadedID == id, container != nil { return }
        if let loading, loading.id == id {
            let loaded = try await loading.task.value
            if self.loading?.id == id { adopt(loaded, id: id) }
            return
        }
        try control?.waitForTurn()
        unload()
        // Platz für die Gewichte plus Cache, sonst beendet iOS die App ohne Meldung
        let needed = Int(Double(store.weightBytes(id)) * 0.85) + 400_000_000
        guard os_proc_available_memory() > needed else { throw ModelError.notEnoughMemory }

        MLX.Memory.cacheLimit = 64 * 1024 * 1024
        let directory = store.directory(for: id)
        let task = Task<ModelContainer, Error> {
            do {
                return try await LLMModelFactory.shared.loadContainer(from: directory, using: TokenizerFolderLoader())
            } catch ModelFactoryError.unsupportedModelType(let type) {
                throw ModelError.unsupported(type)
            } catch {
                throw ModelError.loadFailed(error.localizedDescription)
            }
        }
        loading = (id, task)
        do {
            let loaded = try await task.value
            // Während des Ladens entladen (Hintergrund): Ergebnis verwerfen
            guard loading?.id == id || loadedID == id else { throw BrainError.background }
            adopt(loaded, id: id)
        } catch {
            if loading?.id == id { loading = nil }
            MLX.Memory.clearCache()
            throw error
        }
    }

    private func adopt(_ loaded: ModelContainer, id: String) {
        container = loaded
        loadedID = id
        loading = nil
    }

    func unload() {
        shelf = Shelf()
        container = nil
        loadedID = nil
        loading = nil
        MLX.Memory.clearCache()
    }

    func generate(id: String, system: String, turns: [ChatTurn], maxTokens: Int, sampling: Sampling, keeps: Bool, control: RunControl,
                  onRead: @escaping @Sendable (Int) -> Void, onText: @escaping @Sendable (String) -> Void) async throws -> Generated {
        guard let container, loadedID == id else { throw BrainError.busy }
        defer { MLX.Memory.clearCache() }
        let shelf = shelf
        return try await container.perform { context in
            try Self.run(context, system: system, turns: turns, maxTokens: maxTokens, sampling: sampling, shelf: keeps ? shelf : nil, control: control, onRead: onRead, onText: onText)
        }
    }

    /// Eigene Schleife statt ChatSession: nur so lässt sich zwischen zwei Token sicher anhalten.
    private static func run(_ context: ModelContext, system: String, turns: [ChatTurn], maxTokens: Int, sampling: Sampling, shelf: Shelf?,
                            control: RunControl, onRead: @Sendable (Int) -> Void, onText: @Sendable (String) -> Void) throws -> Generated {
        let tokenizer = context.tokenizer
        let turns = TextTools.merged(turns)
        guard let question = turns.last else { throw BrainError.empty }

        // Folgefrage: nur das Neue an das Gelesene hängen. Scheitert die Antwort, ist das Gespräch verbraucht.
        let earlier = shelf?.talk
        shelf?.talk = nil
        var old: Shelf.Talk?
        var tokens: [Int] = []
        if let earlier, let message = earlier.ledger.next(system: system, turns: turns.map(noted)), let marks = turnMarks(tokenizer) {
            var changed = turns
            changed[changed.count - 1].text = message
            let whole = try promptTokens(tokenizer, system: system, turns: changed)
            if let tail = TokenTail.after(earlier.tokens, in: whole, opener: marks.opener, closer: marks.closer), earlier.tokens.count + tail.count <= promptBudget {
                old = earlier
                tokens = tail
            }
        }
        if old == nil { tokens = try promptTokens(tokenizer, system: system, turns: turns) }
        onRead(tokens.count)

        var parameters = GenerateParameters(maxTokens: maxTokens, temperature: sampling.temperature, topP: sampling.topP, topK: sampling.topK,
                                            repetitionPenalty: sampling.repetitionPenalty, repetitionContextSize: 64)
        parameters.prefill.stepSize = 256   // kurze GPU-Blöcke, damit das Anhalten schnell greift
        let clock = StepClock()
        parameters.prefill.progress = { _, _ in
            control.rest(after: clock.lap())
            control.waitUntilOpen()
            clock.restart()
        }

        var stops = context.configuration.eosTokenIds
        if let id = tokenizer.eosTokenId { stops.insert(id) }
        for name in ["<|im_end|>", "<|endoftext|>", "<end_of_turn>", "<turn|>", "<|eot_id|>"] {
            if let id = tokenizer.convertTokenToId(name), id != tokenizer.unknownTokenId { stops.insert(id) }
        }

        return try withError { errors in
            defer { MLX.Stream.defaultStream.synchronize() }   // nichts mehr auf der GPU, bevor Speicher frei wird
            try control.waitForTurn()
            let start = Date()
            clock.restart()
            let cache = try old?.cache ?? context.model.newCache(parameters: parameters)
            var iterator = try TokenIterator(input: LMInput(tokens: MLXArray(tokens)), model: context.model, cache: cache, state: old?.state, parameters: parameters)
            var detokenizer = NaiveStreamingDetokenizer(tokenizer: tokenizer)
            var raw = "", spoken: [Int] = []
            var first: Date?
            var lastUpdate = Date.distantPast
            while true {
                try control.waitForTurn()
                try errors.check()
                let step = Date()
                guard let token = iterator.next() else { break }
                // Auch das Endzeichen liegt jetzt schon im Cache
                spoken.append(token)
                if first == nil { first = Date() }
                if stops.contains(token) { break }
                detokenizer.append(token: token)
                if let piece = detokenizer.next() { raw += piece }
                if Date().timeIntervalSince(lastUpdate) > 0.05 {
                    lastUpdate = Date()
                    let visible = TextTools.stripThinking(raw)
                    if !visible.isEmpty { onText(visible) }
                }
                control.rest(after: Date().timeIntervalSince(step))
            }
            let end = Date()
            try errors.check()
            if let rest = detokenizer.finish() { raw += rest }
            let answer = TextTools.stripThinking(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty else { throw BrainError.empty }
            onText(answer)

            if let shelf, os_proc_available_memory() > 700_000_000 {
                var ledger: PromptLedger
                if let old { ledger = old.ledger; ledger.asked(system: system, question: question.text) } else { ledger = PromptLedger(system: system, turns: turns.map(noted)) }
                ledger.answered(answer)
                shelf.talk = Shelf.Talk(cache: cache, state: iterator.state, tokens: (old?.tokens ?? []) + tokens + spoken, ledger: ledger)
            }
            let stats = control.wasHeldUp ? nil : first.map {
                RunStats(read: tokens.count, readSeconds: $0.timeIntervalSince(start), written: spoken.count, writeSeconds: end.timeIntervalSince($0), guessed: false)
            }
            return Generated(text: answer, stats: stats)
        }
    }

    private static func noted(_ turn: ChatTurn) -> PromptLedger.Turn { .init(fromUser: turn.role == .user, text: turn.text) }

    /// Womit die Chatvorlage eine Nachricht beginnt und beendet
    private static func turnMarks(_ tokenizer: any MLXLMCommon.Tokenizer) -> (opener: Int, closer: Int)? {
        for (open, close) in [("<|im_start|>", "<|im_end|>"), ("<|turn>", "<turn|>"), ("<start_of_turn>", "<end_of_turn>")] {
            if let a = tokenizer.convertTokenToId(open), let b = tokenizer.convertTokenToId(close), a != b, a != tokenizer.unknownTokenId, b != tokenizer.unknownTokenId { return (a, b) }
        }
        return nil
    }

    private static func promptTokens(_ tokenizer: any MLXLMCommon.Tokenizer, system: String, turns: [ChatTurn]) throws -> [Int] {
        func cost(_ text: String) -> Int { tokenizer.encode(text: text, addSpecialTokens: false).count + 8 }
        let contents = turns.map { TextTools.neutralized($0.text) }
        let costs = contents.map(cost)
        let budget = promptBudget - cost(system)
        guard let last = costs.last, last <= budget else { throw BrainError.tooLong }

        let first = TextTools.firstKept(costs: costs, isUser: turns.map { $0.role == .user }, budget: budget)
        var messages: [[String: any Sendable]] = system.isEmpty ? [] : [["role": "system", "content": TextTools.neutralized(system)]]
        for index in first..<turns.count {
            messages.append(["role": turns[index].role.rawValue, "content": contents[index]])
        }
        do {
            let tokens = try tokenizer.applyChatTemplate(messages: messages, tools: nil, additionalContext: ["enable_thinking": false])
            return TextTools.closingOpenThinking(tokens, id: { tokenizer.convertTokenToId($0) },
                                                 encode: { tokenizer.encode(text: $0, addSpecialTokens: false) })
        } catch MLXLMCommon.TokenizerError.missingChatTemplate {
            throw BrainError.noTemplate
        }
    }
}

/// Dauer eines Blocks beim Lesen. Läuft nur auf dem Thread, der gerade rechnet.
private final class StepClock: @unchecked Sendable {
    private var begun = Date()
    func restart() { begun = Date() }
    func lap() -> TimeInterval { Date().timeIntervalSince(begun) }
}

/// Verbindet swift-transformers mit mlx-swift-lm. Selbst geschrieben, dann braucht der Build keine Makro-Freigabe.
private struct TokenizerFolderLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        TokenizerBridge(base: try await Tokenizers.AutoTokenizer.from(modelFolder: directory))
    }
}

private struct TokenizerBridge: MLXLMCommon.Tokenizer {
    let base: any Tokenizers.Tokenizer

    func encode(text: String, addSpecialTokens: Bool) -> [Int] { base.encode(text: text, addSpecialTokens: addSpecialTokens) }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String { base.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens) }
    func convertTokenToId(_ token: String) -> Int? { base.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { base.convertIdToToken(id) }
    var bosToken: String? { base.bosToken }
    var eosToken: String? { base.eosToken }
    var unknownToken: String? { base.unknownToken }

    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
                           additionalContext: [String: any Sendable]?) throws -> [Int] {
        do {
            return try base.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}

#endif
