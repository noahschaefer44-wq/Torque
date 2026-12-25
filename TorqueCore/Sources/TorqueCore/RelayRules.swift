import Foundation

/// Baut, was an Claude geht, und erkennt, wann das sinnvoll ist.
public enum RelayRules {
    public struct Line: Sendable { public var fromUser: Bool; public var text: String; public var files: [(name: String, text: String)]
        public init(fromUser: Bool, text: String, files: [(name: String, text: String)] = []) { self.fromUser = fromUser; self.text = text; self.files = files } }

    public static let limit = 58_000

    /// Frage zuerst, dann Dateien, dann so viel vom Gespräch, wie Platz ist. Was fehlt, steht dabei.
    public static func task(question: String, note: String, before: [Line], files: [(name: String, text: String)], attempt: String) -> String {
        var parts = ["Aufgabe:\n" + String(question.prefix(12_000))]
        if !note.isEmpty { parts.append("Hinweis dazu:\n" + String(note.prefix(4_000))) }
        var left = limit - parts.joined(separator: "\n\n").count - 400
        if !attempt.isEmpty, left > 1_000 {
            let t = String(attempt.prefix(min(6_000, left / 2)))
            parts.append("Bisheriger Versuch einer kleinen KI, vermutlich falsch oder unvollständig:\n" + t); left -= t.count + 90
        }
        for f in files where left > 600 {
            let t = f.text.prefix(left - 200), cut = t.count < f.text.count
            parts.append("Datei „\(f.name)“\(cut ? ", gekürzt auf \(t.count) von \(f.text.count) Zeichen" : ""):\n" + t); left -= t.count + 120
        }
        var talk: [String] = []
        for l in before.reversed() where left > 200 {
            let t = (l.fromUser ? "Nutzer: " : "Slimely: ") + l.text
            guard t.count < left else { break }
            talk.insert(t, at: 0); left -= t.count + 2
        }
        if !talk.isEmpty { parts.append("Das Gespräch davor:\n" + talk.joined(separator: "\n")) }
        return parts.joined(separator: "\n\n")
    }

    /// Lohnt es sich, Claude vorzuschlagen? Nur, wenn eine kleine KI geantwortet hat.
    public static func tooHard(question: String, answer: String) -> Bool {
        let q = question.lowercased(), a = answer.lowercased()
        let gaveUp = ["weiß ich nicht", "kann ich nicht beantworten", "kann ich dir nicht", "bin mir nicht sicher", "bin ich mir nicht sicher", "fehlen mir", "das übersteigt", "überfordert", "keine informationen"]
        if gaveUp.contains(where: a.contains) { return true }
        if question.count > 1_500 { return true }
        let heavy = ["beweis", "leite her", "programmier", "schreib mir eine app", "schreib eine app", "refactor", "debug", "businessplan", "hausarbeit", "facharbeit", "referat", "analysier", "vergleiche ausführlich", "klausur", "gutachten", "vertrag prüf", "vertrag durch", "rechtlich", "steuerlich", "berechne", "optimier"]
        let hits = heavy.filter(q.contains).count
        return hits >= 2 || hits == 1 && question.count > 160
    }
}
