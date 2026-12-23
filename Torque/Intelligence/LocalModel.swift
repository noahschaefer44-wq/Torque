import Foundation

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
    func generate(id: String, system: String, turns: [ChatTurn], maxTokens: Int, sampling: Sampling, control: RunControl,
                  onText: @escaping @Sendable (String) -> Void) async throws -> String { throw BrainError.missing }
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

    private var container: ModelContainer?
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
        container = nil
        loadedID = nil
        loading = nil
        MLX.Memory.clearCache()
    }

    func generate(id: String, system: String, turns: [ChatTurn], maxTokens: Int, sampling: Sampling, control: RunControl,
                  onText: @escaping @Sendable (String) -> Void) async throws -> String {
        guard let container, loadedID == id else { throw BrainError.busy }
        defer { MLX.Memory.clearCache() }
        return try await container.perform { context in
            try Self.run(context, system: system, turns: turns, maxTokens: maxTokens, sampling: sampling, control: control, onText: onText)
        }
    }

    /// Eigene Schleife statt ChatSession: nur so lässt sich zwischen zwei Token sicher anhalten.
    private static func run(_ context: ModelContext, system: String, turns: [ChatTurn], maxTokens: Int, sampling: Sampling,
                            control: RunControl, onText: @Sendable (String) -> Void) throws -> String {
        let tokenizer = context.tokenizer
        let tokens = try promptTokens(tokenizer, system: system, turns: TextTools.merged(turns))

        var parameters = GenerateParameters(maxTokens: maxTokens, temperature: sampling.temperature, topP: sampling.topP, topK: sampling.topK,
                                            repetitionPenalty: sampling.repetitionPenalty, repetitionContextSize: 64)
        parameters.prefill.stepSize = 256   // kurze GPU-Blöcke, damit das Anhalten schnell greift
        parameters.prefill.progress = { _, _ in control.waitUntilOpen() }

        var stops = context.configuration.eosTokenIds
        if let id = tokenizer.eosTokenId { stops.insert(id) }
        for name in ["<|im_end|>", "<|endoftext|>", "<end_of_turn>", "<turn|>", "<|eot_id|>"] {
            if let id = tokenizer.convertTokenToId(name), id != tokenizer.unknownTokenId { stops.insert(id) }
        }

        return try withError { errors in
            defer { MLX.Stream.defaultStream.synchronize() }   // nichts mehr auf der GPU, bevor Speicher frei wird
            try control.waitForTurn()
            var iterator = try TokenIterator(input: LMInput(tokens: MLXArray(tokens)), model: context.model, parameters: parameters)
            var detokenizer = NaiveStreamingDetokenizer(tokenizer: tokenizer)
            var raw = ""
            var lastUpdate = Date.distantPast
            while true {
                try control.waitForTurn()
                try errors.check()
                guard let token = iterator.next(), !stops.contains(token) else { break }
                detokenizer.append(token: token)
                if let piece = detokenizer.next() { raw += piece }
                if Date().timeIntervalSince(lastUpdate) > 0.05 {
                    lastUpdate = Date()
                    let visible = TextTools.stripThinking(raw)
                    if !visible.isEmpty { onText(visible) }
                }
            }
            if let rest = detokenizer.finish() { raw += rest }
            let answer = TextTools.stripThinking(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty else { throw BrainError.empty }
            onText(answer)
            return answer
        }
    }

    private static func promptTokens(_ tokenizer: any MLXLMCommon.Tokenizer, system: String, turns: [ChatTurn]) throws -> [Int] {
        func cost(_ text: String) -> Int { tokenizer.encode(text: text, addSpecialTokens: false).count + 8 }
        let contents = turns.map { TextTools.neutralized($0.text) }
        let costs = contents.map(cost)
        let budget = promptBudget - cost(system)
        guard let last = costs.last, last <= budget else { throw BrainError.tooLong }

        let first = TextTools.firstKept(costs: costs, isUser: turns.map { $0.role == .user }, budget: budget)
        var messages: [[String: any Sendable]] = system.isEmpty ? [] : [["role": "system", "content": system]]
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
