import Foundation
import FoundationModels

/// Apples eingebautes Modell. Funktioniert ohne Download, hat aber nur rund 4000 Token Platz.
enum AppleModel {
    enum State: Equatable, Sendable { case ready, loading, off, unsupported }

    static var state: State {
        switch SystemLanguageModel.default.availability {
        case .available: .ready
        case .unavailable(.appleIntelligenceNotEnabled): .off
        case .unavailable(.modelNotReady): .loading
        case .unavailable: .unsupported
        }
    }

    static func generate(system: String, turns: [ChatTurn], maxTokens: Int, precise: Bool, control: RunControl,
                         onText: @escaping @Sendable (String) -> Void) async throws -> String {
        // Deutsch braucht grob ein Token je 2,8 Zeichen. Passt es trotzdem nicht, einmal mit der Hälfte versuchen.
        let reply = min(maxTokens, 1500)
        let budget = Int(Double(4096 - reply - 150) * 2.8)
        do {
            return try await attempt(system: system, turns: turns, reply: reply, budget: budget, precise: precise, control: control, onText: onText)
        } catch BrainError.tooLong where !precise {
            return try await attempt(system: system, turns: turns, reply: reply, budget: budget / 2, precise: precise, control: control, onText: onText)
        }
    }

    private static func attempt(system: String, turns: [ChatTurn], reply: Int, budget: Int, precise: Bool, control: RunControl,
                                onText: @escaping @Sendable (String) -> Void) async throws -> String {
        guard var prompt = turns.last?.text else { throw BrainError.empty }
        let room = budget - system.count
        if prompt.count > room {
            // Bei Aufgaben mit JSON-Ergebnis würden sonst still Termine fehlen
            guard !precise, room > 200 else { throw BrainError.tooLong }
            prompt = String(prompt.prefix(room - 20)) + " … [gekürzt]"
        }
        let history = turns.dropLast()
        let costs = history.map(\.text.count) + [prompt.count]
        let first = TextTools.firstKept(costs: costs, isUser: turns.map { $0.role == .user }, budget: room)

        var entries: [Transcript.Entry] = []
        if !system.isEmpty {
            entries.append(.instructions(Transcript.Instructions(segments: [segment(system)], toolDefinitions: [])))
        }
        for turn in history.dropFirst(first) {
            switch turn.role {
            case .user: entries.append(.prompt(Transcript.Prompt(segments: [segment(turn.text)])))
            case .assistant: entries.append(.response(Transcript.Response(assetIDs: [], segments: [segment(turn.text)])))
            }
        }
        let model = precise
            ? SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
            : SystemLanguageModel.default
        let session = LanguageModelSession(model: model, tools: [], transcript: Transcript(entries: entries))
        let options = GenerationOptions(sampling: nil, temperature: precise ? 0.1 : 0.7, maximumResponseTokens: reply)
        do {
            var answer = ""
            for try await snapshot in session.streamResponse(to: prompt, options: options) {
                if let reason = control.reason { throw reason }
                answer = snapshot.content
                if !answer.isEmpty { onText(answer) }
            }
            if let reason = control.reason { throw reason }
            guard !answer.isEmpty else { throw BrainError.empty }
            return answer
        } catch let error as LanguageModelSession.GenerationError {
            throw translated(error)
        }
    }

    private static func segment(_ text: String) -> Transcript.Segment { .text(Transcript.TextSegment(content: text)) }

    private static func translated(_ error: LanguageModelSession.GenerationError) -> Error {
        switch error {
        case .exceededContextWindowSize: BrainError.tooLong
        case .guardrailViolation, .refusal: BrainError.refused
        case .unsupportedLanguageOrLocale: BrainError.language
        case .assetsUnavailable: BrainError.appleNotReady
        case .rateLimited, .concurrentRequests: BrainError.busy
        default: BrainError.empty
        }
    }
}
