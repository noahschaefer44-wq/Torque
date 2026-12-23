import Foundation

/// Was von einem Dokument gelesen wird.
public enum ReadScope: Equatable, Sendable { case all, passages, sections }

/// Zwischenstand und Ergebnis einer vollständigen Lesung. Ohne Frage ist es die allgemeine Zusammenfassung.
public struct DocumentReading: Codable, Hashable, Sendable {
    public var question: String?
    public var fingerprint: String
    public var total: Int
    public var notes: [String] = []
    public var result: String?
    public var unreadable = 0
    public var updated = Date()
    public init(question: String?, fingerprint: String, total: Int) { self.question = question; self.fingerprint = fingerprint; self.total = total }
    public var isDone: Bool { result != nil }
}

public enum Reading {
    public static let sectionSize = 6000

    /// Fragen, die sich nur mit dem ganzen Text beantworten lassen.
    private static let wholeWords = ["zusammenfass", "fass zusammen", "worum geht", "überblick", "ueberblick", "insgesamt", "komplett", "vollständig", "gesamte", "ganze ", "ganzen ",
                                     "liste ", "liste alle", "alle ", "alles ", "jede ", "jeden ", "jedes ", "sämtliche", "wie viele", "wie oft", "vergleich", "was steht in", "was steht drin", "kernaussag", "das wichtigste"]

    public static func wantsWhole(_ question: String) -> Bool {
        let q = question.lowercased() + " "
        if q.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        if q.range(of: "\\bfass\\b.*\\bzusammen\\b", options: .regularExpression) != nil { return true }
        return wholeWords.contains { word in
            guard let hit = q.range(of: word) else { return false }
            // „alle“ soll nicht in „Halle“ stecken
            return hit.lowerBound == q.startIndex || !q[q.index(before: hit.lowerBound)].isLetter
        }
    }

    public static func scope(question: String, length: Int, room: Int) -> ReadScope {
        if length <= room { return .all }
        return wantsWhole(question) ? .sections : .passages
    }

    /// Nur die reine Bitte um eine Zusammenfassung darf die gespeicherte nehmen.
    public static func isPlainSummary(_ question: String) -> Bool {
        let q = question.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return true }
        guard q.count < 110 else { return false }
        return q.range(of: "\\bfass\\b.*\\bzusammen\\b", options: .regularExpression) != nil
            || ["zusammenfassung", "worum geht", "überblick", "was steht in", "was steht drin"].contains { q.contains($0) }
    }

    /// Teilt an Absätzen, notfalls an Satzenden, zuletzt hart.
    public static func sections(_ text: String, size: Int = sectionSize) -> [String] {
        var out: [String] = [], current = ""
        func flush() {
            let t = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(t) }
            current = ""
        }
        func add(_ piece: String, separator: String) {
            if !current.isEmpty, current.count + separator.count + piece.count > size { flush() }
            current += (current.isEmpty ? "" : separator) + piece
        }
        for paragraph in text.components(separatedBy: "\n\n") {
            guard paragraph.count > size else { add(paragraph, separator: "\n\n"); continue }
            for sentence in MemoryText.sentences(paragraph) {
                var rest = Substring(sentence)
                while !rest.isEmpty { add(String(rest.prefix(size)), separator: " "); rest = rest.dropFirst(size) }
            }
        }
        flush()
        return out
    }

    /// Fasst Notizen zu Bündeln, die einzeln noch ins Modell passen.
    public static func bundles(_ notes: [String], size: Int = sectionSize) -> [[String]] {
        var out: [[String]] = [], length = 0
        for note in notes {
            if out.isEmpty || length + note.count > size { out.append([]); length = 0 }
            out[out.count - 1].append(note); length += note.count + 2
        }
        return out
    }

    /// Bleibt über Neustarts gleich, anders als `hashValue`.
    public static func fingerprint(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return "\(sectionSize)-" + String(hash, radix: 16)
    }
}

/// Wählt aus einem Repo mit LiteRT-Modellen die allgemeine Datei.
public enum LiteFile {
    /// Fassungen für einen bestimmten Chip, den Browser oder nur eine Recheneinheit.
    private static let special = "(?i)(tensor|qualcomm|qcs\\d|sm\\d{4}|mediatek|mt\\d{4}|intel|_lnl|_ptl|web|npu|coreai|[-_.]gpu|[-_.]cpu)"

    public static func pick(repo: String, files: [String]) -> String? {
        let models = files.filter { $0.hasSuffix(".litertlm") && !$0.contains("/") }
        let name = repo.split(separator: "/").last.map(String.init) ?? ""
        let base = name.replacingOccurrences(of: "[-_]litert[-_]?lm$", with: "", options: [.regularExpression, .caseInsensitive])
        if let exact = models.first(where: { $0.lowercased() == (base + ".litertlm").lowercased() }) { return exact }
        let general = models.filter { $0.range(of: special, options: .regularExpression) == nil }
        return general.count == 1 ? general[0] : nil
    }
}
