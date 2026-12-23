import Foundation
import TorqueCore

/// Fragt ausdrücklich ein Cloud-Modell, für Minis und den Browser. Nur aus einem Knopf heraus, neben dem steht, was rausgeht.
/// Geht nicht über `Brain`, weil dort je nach Einstellung still ein lokales Modell einspringt. Das darf im Browser nicht passieren.
@MainActor enum CloudDesk {
    /// Gemini zuerst, sonst was verbunden ist. nil ohne Netz oder ohne Zugang.
    static func kind(_ brain: Brain) -> CloudKind? {
        guard NetGate.shared.allowed else { return nil }
        return [CloudKind.gemini, .claude, .custom].first { brain.isConnected($0) && brain.cloudModel($0) != nil }
    }
    static func name(_ kind: CloudKind) -> String {
        switch kind { case .gemini: "Gemini"; case .claude: "Claude"; case .custom: "Dein Server" }
    }

    static func ask(_ kind: CloudKind, brain: Brain, system: String, turns: [ChatTurn], maxTokens: Int, onText: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        try NetGate.shared.check()
        guard let model = brain.cloudModel(kind), let secret = Keychain.get("cloud.\(kind.rawValue).key") else { throw CloudError.badKey }
        let access = try CloudAccess(kind: kind, key: String(decoding: secret, as: UTF8.self), baseURL: brain.cloudBaseURL(kind))
        let text = try await CloudModel.generate(access: access, model: model, system: system, turns: turns, maxTokens: maxTokens, precise: true,
                                                 isCancelled: { Task.isCancelled }, onText: onText)
        try Task.checkCancellation()
        return text
    }

    /// Wie viele Zeichen Material das Modell verträgt, das voraussichtlich antwortet
    static func room(_ brain: Brain, task: BrainTask, personal: Bool) -> (characters: Int, tokens: Int, cloud: Bool) {
        switch brain.expected(for: task, personal: personal) {
        case .cloud: (30_000, 6000, true)
        case .local: (3500, 1300, false)
        case .apple, nil: (2500, 1000, false)
        }
    }
}
