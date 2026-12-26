import Foundation

/// Hält das Briefing frei von Wiederholungen: gleiche Meldungen aus zwei Quellen, Themen von gestern, Fragen an den Leser.
public enum BriefFilter {
    private static let filler: Set<String> = ["der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer", "und", "oder", "aber", "auch", "nach", "vor", "bei", "mit", "von", "vom", "für", "auf", "aus", "ist", "sind", "war", "wird", "werden", "wurde", "hat", "haben", "sich", "nicht", "zum", "zur", "über", "unter", "gegen", "mehr", "neue", "neuer", "neues", "soll", "will", "noch", "wie", "was", "dass", "als", "bis", "seit", "sagt", "im", "in", "am", "an", "zu", "um", "es", "er", "sie"]
    /// Wortstämme, damit „Streiks“ und „Streik“ gleich zählen
    static func stems(_ s: String) -> Set<String> {
        Set(s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 2 && !filler.contains($0) }.map { String($0.prefix(6)) })
    }
    public static func same(_ a: String, _ b: String) -> Bool {
        let x = stems(a), y = stems(b), few = min(x.count, y.count)
        guard few > 0 else { return a.lowercased() == b.lowercased() }
        return Double(x.intersection(y).count) / Double(few) >= (few < 4 ? 1 : 0.6)
    }
    /// Behält von ähnlichen Texten den ersten.
    public static func unique<T>(_ list: [T], _ text: (T) -> String) -> [T] {
        var out: [T] = []
        for i in list where !out.contains(where: { same(text($0), text(i)) }) { out.append(i) }
        return out
    }
    /// Streicht Fragen an den Leser und doppelte Sätze. Ein Briefing sagt etwas, es fragt nicht.
    public static func statements(_ s: String) -> String {
        var seen: [String] = [], now = ""
        func close() {
            let t = now.trimmingCharacters(in: .whitespacesAndNewlines); now = ""
            if !t.isEmpty, !t.hasSuffix("?"), !t.hasSuffix("?“"), !seen.contains(t) { seen.append(t) }
        }
        let c = Array(s)
        for (i, x) in c.enumerated() {
            now.append(x)
            let next = i + 1 < c.count ? c[i + 1] : " "
            if ".!?".contains(x) || "“\"".contains(x) && i > 0 && ".!?".contains(c[i - 1]), next.isWhitespace { close() }
        }
        close()
        return seen.joined(separator: " ")
    }
}
