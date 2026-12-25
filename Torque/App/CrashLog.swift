import Foundation
import MetricKit

/// Legt Absturzberichte von iOS als Datei ab. Sie bleiben auf dem iPhone und sind in der Dateien-App unter Timely zu finden.
final class CrashLog: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashLog()
    private var folder: URL { URL.documentsDirectory.appending(path: "Protokolle") }

    func start() { MXMetricManager.shared.add(self) }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads where !(p.crashDiagnostics ?? []).isEmpty || !(p.hangDiagnostics ?? []).isEmpty { write(p.jsonRepresentation(), "Absturz", p.timeStampEnd) }
    }
    /// Enthält auch, wie oft iOS die App im Hintergrund beendet hat und warum.
    func didReceive(_ payloads: [MXMetricPayload]) {
        for p in payloads where p.applicationExitMetrics != nil { write(p.jsonRepresentation(), "Tag", p.timeStampEnd) }
    }
    private func write(_ data: Data, _ kind: String, _ date: Date) {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appending(path: "\(kind) \(date.formatted(.iso8601.year().month().day())) \(Int(date.timeIntervalSince1970) % 86_400).json"))
        // Höchstens 20 Berichte behalten
        let old = ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        for f in old.dropLast(20) { try? files.removeItem(at: f) }
    }
}
