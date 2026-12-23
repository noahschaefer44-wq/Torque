import Foundation
import UIKit

/// JSON-Dateien in „Application Support“. Lesbar ab dem ersten Entsperren nach dem Neustart, auch bei gesperrtem Bildschirm.
enum LocalFiles {
    nonisolated static func folder(_ name: String, backup: Bool = true) -> URL {
        var url = URL.applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        if !backup {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        return url
    }

    nonisolated static func write(_ value: some Encodable, to url: URL) throws { try write(data: JSONEncoder().encode(value), to: url) }
    nonisolated static func write(data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    enum Loaded<T> { case value(T), missing, locked }

    /// Unlesbares wird beiseitegelegt und nie überschrieben.
    nonisolated static func read<T: Decodable>(_ type: T.Type, at url: URL) -> Loaded<T> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .locked }
        if let value = try? JSONDecoder().decode(type, from: data) { return .value(value) }
        try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("defekt-\(Int(Date.now.timeIntervalSince1970))"))
        return .missing
    }

    /// Alle JSON-Dateien eines Ordners. nil, solange das Gerät noch gesperrt ist.
    nonisolated static func readAll<T: Decodable>(_ type: T.Type, in folder: URL) -> [T]? {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return nil }
        var out: [T] = []
        for file in files where file.pathExtension == "json" {
            switch read(type, at: file) { case .value(let v): out.append(v); case .missing: break; case .locked: return nil }
        }
        return out
    }

    /// Ruft `action` auf, sobald die Dateien nach einem Neustart lesbar werden.
    @MainActor static func whenUnlocked(_ action: @escaping @MainActor () -> Void) {
        for name in [UIApplication.protectedDataDidBecomeAvailableNotification, UIApplication.didBecomeActiveNotification] {
            _ = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in Task { @MainActor in action() } }
        }
    }
}
