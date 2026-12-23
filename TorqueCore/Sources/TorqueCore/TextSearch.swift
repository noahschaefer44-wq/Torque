import Foundation

/// Suche ohne Rücksicht auf Groß- und Kleinschreibung, Umlaute und ß.
public enum TextSearch {
    /// Schreibweisen, unter denen gesucht wird: wie getippt, mit Umlauten statt ae/oe/ue, ss und ß.
    private static func spellings(_ word: String) -> [String] {
        let umlaut = word.lowercased().replacingOccurrences(of: "ae", with: "ä").replacingOccurrences(of: "oe", with: "ö").replacingOccurrences(of: "ue", with: "ü")
        var out = [word]
        for s in [umlaut, word.replacingOccurrences(of: "ß", with: "ss"), word.replacingOccurrences(of: "ss", with: "ß")] where !out.contains(s) { out.append(s) }
        return out
    }

    private static func find(_ word: String, in text: String) -> Range<String.Index>? {
        for s in spellings(word) { if let hit = text.range(of: s, options: [.caseInsensitive, .diacriticInsensitive]) { return hit } }
        return nil
    }

    /// Ausschnitt um die Fundstelle. nil, wenn nicht alle Wörter vorkommen.
    public static func snippet(for query: String, in text: String, length: Int = 120) -> String? {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return nil }
        if let hit = find(words.joined(separator: " "), in: text) { return cut(text, around: hit, length: length) }
        guard words.count > 1 else { return nil }
        let hits = words.compactMap { find($0, in: text) }
        guard hits.count == words.count, let first = hits.min(by: { $0.lowerBound < $1.lowerBound }) else { return nil }
        return cut(text, around: first, length: length)
    }

    /// Schneidet an Wortgrenzen und setzt Auslassungspunkte, wo etwas fehlt.
    static func cut(_ text: String, around hit: Range<String.Index>, length: Int) -> String {
        let spare = max(0, length - text.distance(from: hit.lowerBound, to: hit.upperBound))
        var from = text.index(hit.lowerBound, offsetBy: -(spare / 3), limitedBy: text.startIndex) ?? text.startIndex
        var to = text.index(hit.upperBound, offsetBy: spare - spare / 3, limitedBy: text.endIndex) ?? text.endIndex
        if from > text.startIndex, let gap = text[from..<hit.lowerBound].firstIndex(where: \.isWhitespace) { from = gap }
        if to < text.endIndex, let gap = text[hit.upperBound..<to].lastIndex(where: \.isWhitespace) { to = gap }
        let body = text[from..<to].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (from > text.startIndex ? "… " : "") + body + (to < text.endIndex ? " …" : "")
    }
}

/// Passagensuche nach BM25 über mehrere Texte.
public struct PassageIndex: Sendable {
    public struct Hit: Equatable, Sendable { public var id: UUID; public var text: String; public var score: Double }
    private struct Passage: Sendable { var id: UUID; var text: String; var counts: [String: Int]; var length: Double }
    private var store: [UUID: [Passage]] = [:]

    public init() {}

    public func contains(_ id: UUID) -> Bool { store[id] != nil }
    public mutating func remove(_ id: UUID) { store[id] = nil }
    public mutating func merge(_ other: PassageIndex) { store.merge(other.store) { $1 } }

    public mutating func add(_ id: UUID, title: String = "", text: String) {
        let heading = MemoryText.terms(title)
        store[id] = Self.split(text).map { part in
            let terms = MemoryText.terms(part)
            // Der Titel zählt in jeder Passage einmal mit.
            var counts = Dictionary(heading.map { ($0, 1) }, uniquingKeysWith: { a, _ in a })
            for t in terms { counts[t, default: 0] += 1 }
            return Passage(id: id, text: part, counts: counts, length: Double(terms.count + 1))
        }
    }

    /// Passagen von etwa 600 Zeichen, geteilt an Satzenden.
    static func split(_ text: String) -> [String] {
        var out: [String] = [], current = ""
        for sentence in MemoryText.sentences(text) {
            var rest = Substring(sentence)
            while !rest.isEmpty {
                let piece = rest.prefix(900)
                rest = rest.dropFirst(900)
                if !current.isEmpty, current.count + piece.count > 600 { out.append(current); current = "" }
                current += (current.isEmpty ? "" : " ") + piece
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    public func search(_ query: String, in id: UUID? = nil, limit: Int) -> [Hit] {
        let wanted = Set(MemoryText.terms(query))
        let pool: [Passage] = id.map { store[$0] ?? [] } ?? store.values.flatMap { $0 }
        guard !wanted.isEmpty, !pool.isEmpty, limit > 0 else { return [] }
        let average = pool.reduce(0) { $0 + $1.length } / Double(pool.count)
        var scores = [Double](repeating: 0, count: pool.count)
        for term in wanted {
            // Zusammensetzungen zählen anteilig, etwa Kosten in Heizkosten.
            let found = pool.map { p -> Double in
                if let n = p.counts[term] { return Double(n) }
                return p.counts.keys.reduce(0) { max($0, MemoryText.similarity(term, $1)) }
            }
            let having = Double(found.filter { $0 > 0 }.count)
            let weight = log(1 + (Double(pool.count) - having + 0.5) / (having + 0.5))
            for i in pool.indices where found[i] > 0 {
                scores[i] += weight * found[i] * 2.2 / (found[i] + 1.2 * (0.25 + 0.75 * pool[i].length / average))
            }
        }
        let hits = pool.indices.filter { scores[$0] > 0 }.map { Hit(id: pool[$0].id, text: pool[$0].text, score: scores[$0]) }
        return Array(hits.sorted { $0.score != $1.score ? $0.score > $1.score : $0.text < $1.text }.prefix(limit))
    }
}
