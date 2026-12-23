import Foundation

/// Welche App Groups die Signatur wirklich erlaubt. Signierer wie zsign ersetzen die Berechtigungen durch die aus dem Profil,
/// deshalb steht der Name erst nach dem Signieren fest.
public enum AppGroupFinder {
    private static let key = "com.apple.security.application-groups"

    /// Aus einer signierten Programmdatei (Mach-O, 64 Bit, auch als Fat-Datei).
    public static func groups(executable d: Data) -> [String] {
        for start in slices(d) {
            guard let magic = le(d, start), magic == 0xFEED_FACF, let count = le(d, start + 16), count < 4096 else { continue }
            var at = start + 32
            for _ in 0..<count {
                guard let cmd = le(d, at), let size = le(d, at + 4), size >= 8 else { break }
                if cmd == 0x1D, let off = le(d, at + 8) { return entitlements(d, start + Int(off)) }     // LC_CODE_SIGNATURE
                at += Int(size)
            }
        }
        return []
    }
    /// Aus embedded.mobileprovision. Die Liste liegt dort lesbar in der Signaturhülle.
    public static func groups(profile d: Data) -> [String] {
        guard let a = d.range(of: Data("<?xml".utf8)), let b = d.range(of: Data("</plist>".utf8), in: a.lowerBound..<d.endIndex),
              let all = plist(d.subdata(in: a.lowerBound..<b.upperBound)), let e = all["Entitlements"] as? [String: Any] else { return [] }
        return names(e)
    }
    /// Reihenfolge für App und Erweiterungen gleich, damit alle denselben Ordner nehmen. Eigene Gruppe zuerst.
    public static func ranked(_ found: [String]) -> [String] {
        Set(found.filter { !$0.contains("*") && !$0.isEmpty }).sorted { (own($0) ? 0 : 1, $0) < (own($1) ? 0 : 1, $1) }
    }
    /// AltStore und andere hängen die Team-Kennung an.
    public static func own(_ group: String) -> Bool { group.hasPrefix("group.app.torque") }

    private static func slices(_ d: Data) -> [Int] {
        guard let m = be(d, 0) else { return [] }
        guard m == 0xCAFE_BABE, let n = be(d, 4), n < 32 else { return [0] }
        return (0..<Int(n)).compactMap { be(d, 8 + $0 * 20 + 8).map(Int.init) }
    }
    private static func entitlements(_ d: Data, _ base: Int) -> [String] {
        guard be(d, base) == 0xFADE_0CC0, let n = be(d, base + 8), n < 64 else { return [] }
        for i in 0..<Int(n) {
            guard be(d, base + 12 + i * 8) == 5, let off = be(d, base + 16 + i * 8) else { continue }
            let at = base + Int(off)
            guard be(d, at) == 0xFADE_7171, let size = be(d, at + 4), size > 8, at + Int(size) <= d.count else { return [] }
            return plist(d.subdata(in: d.startIndex + at + 8..<d.startIndex + at + Int(size))).map(names) ?? []
        }
        return []
    }
    private static func names(_ e: [String: Any]) -> [String] { e[key] as? [String] ?? (e[key] as? String).map { [$0] } ?? [] }
    private static func plist(_ d: Data) -> [String: Any]? { (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any] }
    private static func be(_ d: Data, _ at: Int) -> UInt32? {
        guard at >= 0, at + 4 <= d.count else { return nil }
        return (0..<4).reduce(0) { $0 << 8 | UInt32(d[d.startIndex + at + $1]) }
    }
    private static func le(_ d: Data, _ at: Int) -> UInt32? { be(d, at)?.byteSwapped }
}
