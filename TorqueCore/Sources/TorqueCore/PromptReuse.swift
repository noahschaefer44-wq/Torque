import Foundation

/// Ein Abschnitt aus dem Datenblock, etwa „Termine der nächsten 14 Tage“ mit seinen Zeilen.
public struct PromptSection: Equatable, Sendable {
    public var key: String
    public var lines: [String]
    public init(key: String, lines: [String]) { self.key = key; self.lines = lines }
}

/// Trennt den festen Teil des System-Prompts von den Daten, die sich von Frage zu Frage ändern.
public struct PromptParts: Equatable, Sendable {
    public var fixed: String
    public var sections: [PromptSection]

    /// Anfänge, an denen ein neuer Abschnitt beginnt. Unbekannte Zeilen gehören zum Abschnitt davor und werden mit ihm neu geschickt.
    static let starts = ["Jetzt:", "Name des Nutzers:", "Aus dem Gedächtnis:", "Termine der nächsten", "Offene Aufgaben:", "Kalender:", "Serien:",
                         "Heute ", "Geburtstag:", "Wetter", "Aus Dokumenten:", "Mails:", "Persönliche Daten", "Nicht beigelegt:"]
    /// Hier ist eine fehlende Zeile keine Änderung, sie passte nur nicht zur neuen Frage.
    static let additive = ["Aus dem Gedächtnis:", "Aus Dokumenten:"]

    public init(_ system: String) {
        var fixed: [String] = [], data: [String] = [], inside = false
        for line in system.components(separatedBy: "\n") {
            if line == "<daten>" { inside = true; continue }
            if line == "</daten>" { inside = false; continue }
            // Die Uhrzeit steht auch im festen Teil und änderte ihn sonst jede Minute
            if inside || line.hasPrefix("Jetzt: ") { data.append(line) } else { fixed.append(line) }
        }
        self.fixed = fixed.joined(separator: "\n")
        sections = []
        for line in data {
            if let start = Self.starts.first(where: { line.hasPrefix($0) }) {
                if let i = sections.firstIndex(where: { $0.key == start }) { sections[i].lines = start == "Jetzt:" ? [line] : sections[i].lines + [line] } else { sections.append(PromptSection(key: start, lines: [line])) }
            } else if sections.isEmpty {
                sections.append(PromptSection(key: "", lines: [line]))
            } else { sections[sections.count - 1].lines.append(line) }
        }
    }

    /// Nur was sich seit `old` geändert hat.
    public func news(since old: PromptParts) -> [String] {
        sections.flatMap { section -> [String] in
            guard let before = old.sections.first(where: { $0.key == section.key }) else { return section.lines }
            guard before != section else { return [] }
            guard Self.additive.contains(section.key) else { return section.lines }
            let fresh = section.lines.dropFirst().filter { !before.lines.contains($0) }
            return fresh.isEmpty ? [] : [section.lines[0]] + fresh
        }
    }
}

/// Merkt sich, was das Modell im laufenden Gespräch schon gelesen hat.
public struct PromptLedger: Sendable {
    public struct Turn: Equatable, Sendable {
        public var fromUser: Bool
        public var text: String
        public init(fromUser: Bool, text: String) { self.fromUser = fromUser; self.text = text }
    }

    private var parts: PromptParts
    private var turns: [Turn]

    /// `turns` endet mit der Frage, die gerade beantwortet wird.
    public init(system: String, turns: [Turn]) {
        parts = PromptParts(system)
        self.turns = turns
    }

    public mutating func answered(_ text: String) { turns.append(Turn(fromUser: false, text: text)) }

    /// Die nächste Nachricht samt neuer Daten, wenn das Gespräch weitergeht. nil heißt: von vorn lesen.
    public func next(system: String, turns new: [Turn]) -> String? {
        guard let question = new.last, question.fromUser, turns.last?.fromUser == false else { return nil }
        let history = new.dropLast()
        // Der Verlauf darf vorne gekürzt sein, muss aber lückenlos auf das Gelesene passen
        guard history.count >= 2, history.count <= turns.count else { return nil }
        guard zip(history, turns.suffix(history.count)).allSatisfy({ Self.same($0, $1) }) else { return nil }
        let now = PromptParts(system)
        guard now.fixed == parts.fixed else { return nil }
        let news = now.news(since: parts)
        guard !news.isEmpty else { return question.text }
        return "<daten>\nNeuer Stand, ersetzt ältere Angaben zum selben Punkt:\n" + news.joined(separator: "\n") + "\n</daten>\n\n" + question.text
    }

    /// Nach dem Senden aufrufen.
    public mutating func asked(system: String, question: String) {
        var now = PromptParts(system)
        // Zusätzliches bleibt gelesen, auch wenn es im neuen Prompt nicht mehr steht
        for old in parts.sections where PromptParts.additive.contains(old.key) {
            if let i = now.sections.firstIndex(where: { $0.key == old.key }) {
                now.sections[i].lines += old.lines.dropFirst().filter { !now.sections[i].lines.contains($0) }
            } else { now.sections.append(old) }
        }
        for old in parts.sections where !now.sections.contains(where: { $0.key == old.key }) { now.sections.append(old) }
        parts = now
        turns.append(Turn(fromUser: true, text: question))
    }

    static func same(_ a: Turn, _ b: Turn) -> Bool { a.fromUser == b.fromUser && plain(a) == plain(b) }

    /// Der Chat speichert Antworten ohne Codeblöcke und Fragen ohne beigelegtes Material.
    static func plain(_ turn: Turn) -> String {
        var text = turn.text
        if turn.fromUser {
            for tag in ["datei", "ergebnisse", "daten"] {
                text = text.replacingOccurrences(of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>", with: " ", options: .regularExpression)
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("Frage: "), turn.text.contains("<ergebnisse") { text = String(text.dropFirst(7)) }
        } else {
            text = text.components(separatedBy: "```").enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element).joined(separator: " ")
        }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

public enum TokenTail {
    /// Was an einen vorhandenen Cache angehängt werden muss, damit das Modell nur die neue Frage liest.
    /// `full` ist das ganze Gespräch durch die Chatvorlage, `cached` alles, was das Modell schon verarbeitet hat.
    /// nil, wenn die Vorlage keine klaren Grenzen zwischen den Nachrichten hat.
    public static func after(_ cached: [Int], in full: [Int], opener: Int, closer: Int) -> [Int]? {
        guard !cached.isEmpty, opener != closer else { return nil }
        let starts = full.indices.filter { full[$0] == opener }
        guard starts.count >= 3 else { return nil }
        // Der letzte Anfang gehört der Antwort, die noch kommt, der davor der neuen Frage
        var from = starts[starts.count - 2]
        var steps = 0
        while from > 0, full[from - 1] != closer {
            from -= 1; steps += 1
            if steps > 3 { return nil }
        }
        guard from > 0 else { return nil }
        return (cached.last == closer ? [] : [closer]) + full[from...]
    }
}
