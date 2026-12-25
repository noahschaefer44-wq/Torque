import Foundation
import Security
import TorqueCore

/// Was die Widgets nicht selbst nachsehen können. Termine und Erinnerungen lesen sie direkt aus dem Kalender.
struct OutsideSnapshot: Codable, Equatable {
    struct Streak: Codable, Equatable, Identifiable {
        var id: UUID, title: String, symbol: String, plans: [HabitPlan], done: [String]
        var picture: String?, area: String?, minute: Int?
        func planned(_ day: Date) -> Bool { HabitLogic.isPlanned(day, plans: plans) }
        func isDone(_ day: Date) -> Bool { done.contains(HabitLogic.key(day)) }
        func count(_ now: Date) -> Int { HabitLogic.streak(done: Set(done), plans: plans, now: now) }
    }
    struct Task: Codable, Equatable { var title: String; var due: Date?; var hasTime: Bool }
    struct Event: Codable, Equatable { var id: String; var title: String; var start: Date; var end: Date; var isAllDay: Bool; var location: String }
    var streaks: [Streak] = []
    var tasks: [Task] = []           // Todoist
    var events: [Event]?             // nur, wenn die Widgets selbst nicht in den Kalender dürfen
    var bite = 4
    var accent: [Double] = [1, 0.72, 0.37]
    // Ab Timely. Alles kann fehlen, wenn noch ein alter Stand liegt.
    /// Offenes und heute Erledigtes aus dem eigenen Plan
    struct Item: Codable, Equatable { var id: String; var title: String; var due: Date?; var hasTime: Bool; var done: Bool; var picture: String?; var drawing: String?; var area: String }
    var plan: [Item]?                // nil: der Plan liegt noch bei iOS
    var calm: Bool?
    var color: UInt32?, gear: String?, asleep: Bool?
}

/// Verbindung zwischen App und Erweiterungen. Nach dem Signieren mit ESign ist offen, was davon übrig ist:
/// 1. gemeinsamer Ordner, unter dem Namen, den die Signatur wirklich hergibt,
/// 2. sonst der Schlüsselbund, den Programme mit demselben Profil teilen,
/// 3. sonst nichts. Dann sagen die Widgets, was fehlt.
enum Bridge {
    /// Eigener Unterordner, weil eine fremde Gruppe auch anderen Apps gehören kann.
    static let folder: URL? = {
        for group in groups {
            guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { continue }
            let url = root.appending(path: "Torque", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            if FileManager.default.isWritableFile(atPath: url.path) { return url }
        }
        return nil
    }()

    private static var groups: [String] {
        var found: [String] = []
        if let url = Bundle.main.executableURL, let d = try? Data(contentsOf: url, options: .mappedIfSafe) { found = AppGroupFinder.groups(executable: d) }
        if found.isEmpty {
            // In Erweiterungen liegt das Profil oft nur zwei Ebenen höher in der App
            var place = Bundle.main.bundleURL
            for _ in 0..<3 where found.isEmpty {
                if let d = try? Data(contentsOf: place.appending(path: "embedded.mobileprovision")) { found = AppGroupFinder.groups(profile: d) }
                place = place.deletingLastPathComponent()
            }
        }
        return AppGroupFinder.ranked(found + ["group.app.torque"])
    }

    // MARK: Kleine Daten

    static func write(_ value: some Encodable, _ name: String) {
        guard let d = try? JSONEncoder().encode(value) else { return }
        if let folder { try? d.write(to: folder.appending(path: name + ".json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        let new: [String: Any] = [kSecValueData as String: d, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(query(name) as CFDictionary, new as CFDictionary) == errSecItemNotFound { SecItemAdd(query(name).merging(new) { $1 } as CFDictionary, nil) }
    }
    static func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        if let folder, let d = try? Data(contentsOf: folder.appending(path: name + ".json")), let v = try? JSONDecoder().decode(type, from: d) { return v }
        var q = query(name), out: CFTypeRef?
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: d)
    }
    static func remove(_ name: String) {
        if let folder { try? FileManager.default.removeItem(at: folder.appending(path: name + ".json")) }
        SecItemDelete(query(name) as CFDictionary)
    }
    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.torque.bridge", kSecAttrAccount as String: name]
    }
}

enum BridgeName { static let snapshot = "stand", taps = "haken", ticks = "plan-haken", blind = "kalender-gesperrt" }

/// Etwas aus dem Teilen-Menü, das auf die App wartet.
struct Parcel: Codable, Identifiable {
    var id = UUID(); var made = Date()
    var item: SharedItem; var action: ShareAction
    var file: String?                // Dateiname neben der Beschreibung

    static var box: URL? { Bridge.folder?.appending(path: "Eingang", directoryHint: .isDirectory) }

    func post(_ data: Data?) throws {
        guard let box = Self.box else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        if let data, let file { try data.write(to: box.appending(path: file), options: options) }
        try JSONEncoder().encode(self).write(to: box.appending(path: id.uuidString + ".json"), options: options)
    }
    /// Holt alles ab und leert den Eingang.
    static func collect() -> [(parcel: Parcel, data: Data?)] {
        guard let box, let files = try? FileManager.default.contentsOfDirectory(at: box, includingPropertiesForKeys: nil) else { return [] }
        var out: [(parcel: Parcel, data: Data?)] = []
        for f in files where f.pathExtension == "json" {
            guard let d = try? Data(contentsOf: f) else { continue }
            if let p = try? JSONDecoder().decode(Parcel.self, from: d) {
                let extra = p.file.map { box.appending(path: ($0 as NSString).lastPathComponent) }
                out.append((p, extra.flatMap { try? Data(contentsOf: $0) }))
                if let extra { try? FileManager.default.removeItem(at: extra) }
            }
            try? FileManager.default.removeItem(at: f)
        }
        return out.sorted { $0.parcel.made < $1.parcel.made }
    }
}

/// Haken aus dem Widget, den die App noch nachträgt.
struct HabitNote: Codable { var id: UUID; var day: Date }
