import Foundation

/// Ein Stück Mitschrift mit seiner Stelle in der Aufnahme, in Sekunden ab Beginn. Pausen zählen nicht mit.
public struct SpokenLine: Codable, Hashable, Sendable {
    public var start, end: Double
    public var text: String
    public init(start: Double, end: Double, text: String) { self.start = start; self.end = end; self.text = text }
}

public enum SpokenText {
    /// Ein Ergebnis der Erkennung kann mehrere Sätze lang sein. Die Zeit wird nach Zeichen auf die Sätze verteilt.
    public static func lines(_ text: String, start: Double, end: Double) -> [SpokenLine] {
        let parts = MemoryText.sentences(text), all = Double(parts.reduce(0) { $0 + $1.count }), span = max(0, end - start)
        guard all > 0 else { return [] }
        var at = start
        return parts.map { part in
            let next = at + span * Double(part.count) / all
            defer { at = next }
            return SpokenLine(start: at, end: next, text: part)
        }
    }

    /// Setzt neu Gehörtes ab `from` ein. Was dort schon stand, wird ersetzt und nie verdoppelt.
    public static func splice(_ new: [SpokenLine], into old: [SpokenLine], from: Double) -> [SpokenLine] {
        old.filter { $0.end <= from + 0.05 } + new
    }

    /// Lange Aufnahmen werden in Abschnitten gelesen. Der letzte Satz vor einem Schnitt kann halb sein, deshalb beginnt dort der nächste Abschnitt.
    public static func hold(_ lines: [SpokenLine], from: Double, cut: Double, isLast: Bool) -> (keep: [SpokenLine], resume: Double) {
        guard !isLast, lines.count > 1, let last = lines.last, cut - last.end < 3, last.start > from else { return (lines, cut) }
        return (Array(lines.dropLast()), last.start)
    }

    // MARK: Uhr

    /// 4:07 oder 1:02:03
    public static func clock(_ seconds: Double) -> String {
        let s = seconds.isFinite ? max(0, Int(seconds)) : 0
        let tail = String(format: "%02d", s % 60)
        return s >= 3600 ? "\(s / 3600):" + String(format: "%02d", s / 60 % 60) + ":" + tail : "\(s / 60):" + tail
    }
    /// Für VoiceOver
    public static func spokenClock(_ seconds: Double) -> String {
        let s = seconds.isFinite ? max(0, Int(seconds)) : 0
        func unit(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : n == 1 ? "1 \(one)" : "\(n) \(many)" }
        let parts = [unit(s / 3600, "Stunde", "Stunden"), unit(s / 60 % 60, "Minute", "Minuten"), unit(s % 60, "Sekunde", "Sekunden")].compactMap { $0 }
        return parts.isEmpty ? "Anfang" : parts.joined(separator: " ")
    }

    // MARK: Finden

    /// Zeile, die zu diesem Zeitpunkt läuft oder zuletzt lief.
    public static func index(at time: Double, in lines: [SpokenLine]) -> Int? {
        var low = 0, high = lines.count
        while low < high { let mid = (low + high) / 2; if lines[mid].start <= time + 0.01 { low = mid + 1 } else { high = mid } }
        return low == 0 ? nil : low - 1
    }
    public static func hits(_ query: String, in lines: [SpokenLine]) -> [Int] {
        guard query.contains(where: { !$0.isWhitespace }) else { return [] }
        return lines.indices.filter { TextSearch.snippet(for: query, in: lines[$0].text) != nil }
    }

    // MARK: Weitergeben

    /// Absätze nach Sprechpausen, höchstens etwa 700 Zeichen lang.
    public static func paragraphs(_ lines: [SpokenLine]) -> [SpokenLine] {
        var out: [SpokenLine] = []
        for l in lines {
            if let last = out.last, l.start - last.end < 2.5, last.text.count + l.text.count < 700 {
                out[out.count - 1].text += " " + l.text; out[out.count - 1].end = l.end
            } else { out.append(l) }
        }
        return out
    }
    public static func plain(_ lines: [SpokenLine]) -> String { paragraphs(lines).map { "[\(clock($0.start))] \($0.text)" }.joined(separator: "\n\n") }

    /// Abschnitte für die KI, geteilt zwischen Zeilen.
    public static func sections(_ lines: [SpokenLine], size: Int = Reading.sectionSize) -> [[SpokenLine]] {
        var out: [[SpokenLine]] = [], length = 0
        for l in lines {
            if out.isEmpty || length + l.text.count > size { out.append([]); length = 0 }
            out[out.count - 1].append(l); length += l.text.count + 1
        }
        return out
    }
}

public enum TapeRules {
    /// Zwei Stunden, danach hört Timely von selbst auf.
    public static let limit = 7200.0
    /// So lange nach einer Unterbrechung nimmt Timely ohne neue Frage weiter auf. Danach sitzt vielleicht jemand anderes dabei.
    public static let patience = 900.0

    public static func mayResume(heldSince: Date, now: Date) -> Bool { (0..<patience).contains(now.timeIntervalSince(heldSince)) }
    public static func expiry(from now: Date, calendar: Calendar = .current) -> Date { calendar.date(byAdding: .day, value: 7, to: now) ?? now.addingTimeInterval(7 * 86_400) }
}
