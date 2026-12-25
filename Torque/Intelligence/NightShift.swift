import BackgroundTasks
import Foundation

/// Nachts am Ladekabel liest Slimely Dokumente vor, die noch keine Zusammenfassung haben. Wann genau, entscheidet iOS.
enum NightShift {
    static let id = "app.torque.night"

    /// Einmal beim Start, bevor die App fertig geladen ist. SwiftUI hat für diese Art von Aufgabe keinen eigenen Weg.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
            let work = Task { @MainActor in
                plan()
                let c = Conductor.shared
                await c.documents.reader.prepareAtNight(brain: c.brain)
                task.setTaskCompleted(success: !Task.isCancelled)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func plan() {
        let request = BGProcessingTaskRequest(identifier: id)
        request.requiresExternalPower = true
        request.requiresNetworkConnectivity = false
        let cal = Calendar.current, now = Date()
        request.earliestBeginDate = cal.nextDate(after: now, matching: DateComponents(hour: 1), matchingPolicy: .nextTime)
        try? BGTaskScheduler.shared.submit(request)
    }
}
