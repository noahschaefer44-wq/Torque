import AppIntents
import SwiftUI

@main struct TorqueApp: App {
    @State private var conductor = Conductor.shared
    init() { CrashLog.shared.start() }
    var body: some Scene {
        WindowGroup { RootView().environment(conductor) }
            .backgroundTask(.appRefresh(Rounds.id)) { await Rounds.run() }
    }
}

/// Für Action-Taste, Siri und Kurzbefehle.
struct ListenIntent: AppIntent {
    static let title: LocalizedStringResource = "Torque zuhören lassen"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        let c = Conductor.shared
        c.open(.home)
        try? await Task.sleep(for: .milliseconds(600))
        if c.state != .listening { c.toggleListening() }
        return .result()
    }
}
struct JournalIntent: AppIntent {
    static let title: LocalizedStringResource = "Tagebuch einsprechen"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        let c = Conductor.shared
        c.open(.journal)
        try? await Task.sleep(for: .milliseconds(600))
        if !c.recording { c.startJournal() }
        return .result()
    }
}
struct TorqueShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ListenIntent(), phrases: ["Frag \(.applicationName)", "\(.applicationName) hör zu"], shortTitle: "Zuhören", systemImageName: "mic")
        AppShortcut(intent: JournalIntent(), phrases: ["Tagebuch in \(.applicationName)"], shortTitle: "Tagebuch", systemImageName: "waveform")
    }
}
