import Foundation

/// Reine Textfunktionen ohne Apple-Abhängigkeiten, damit sie auch unter Linux testbar sind.
enum TextTools {

    // MARK: Denktext

    /// Klammern der Denkblöcke: Qwen, DeepSeek und andere, danach Gemma 4.
    private static let thinkingTags = [("<think>", "</think>"), ("<|channel>", "<channel|>")]

    /// Entfernt Denkblöcke. Offene Blöcke und halb gestreamte Tags am Ende bleiben unsichtbar.
    static func stripThinking(_ text: String) -> String {
        guard text.contains("<") else { return trimmedStart(text) }
        return trimmedStart(thinkingTags.reduce(text) { strip($0, open: $1.0, close: $1.1) })
    }

    private static func strip(_ text: String, open: String, close: String) -> String {
        var result = ""
        var rest = Substring(text)
        while !rest.isEmpty {
            let start = rest.range(of: open)
            let end = rest.range(of: close)
            if let end, start == nil || end.lowerBound < start!.lowerBound {
                // Schließendes Tag ohne Anfang: das Modell war schon im Denkblock, alles davor zählt nicht.
                result = ""
                rest = rest[end.upperBound...]
            } else if let start {
                result += rest[..<start.lowerBound]
                let inner = rest[start.upperBound...]
                guard let innerEnd = inner.range(of: close) else { rest = ""; break }
                rest = inner[innerEnd.upperBound...]
            } else {
                result += rest
                rest = ""
            }
        }
        // Angefangenes Tag am Ende zurückhalten
        for tag in [close, open] {
            for length in stride(from: tag.count - 1, to: 0, by: -1) where result.hasSuffix(tag.prefix(length)) {
                result.removeLast(length)
                return result
            }
        }
        return result
    }

    private static func trimmedStart(_ text: String) -> String {
        String(text.drop(while: \.isWhitespace))
    }

    /// Fremder Text (Mails) darf keine Steuerzeichen der Chatvorlage enthalten.
    static func neutralized(_ text: String) -> String {
        [("<|", "< |"), ("|>", "| >"), ("<think>", "(think)"), ("</think>", "(/think)"), ("[INST]", "(INST)"), ("[/INST]", "(/INST)"),
         ("<start_of_turn>", "(turn)"), ("<end_of_turn>", "(/turn)"), ("</s>", "(/s)")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    // MARK: JSON

    /// Erstes gültiges JSON-Objekt oder -Array in einer Modellantwort, auch mit Codezaun oder Text drumherum.
    static func firstJSON(in output: String) -> String? {
        let text = stripThinking(output)
        var start = text.startIndex
        while let begin = text[start...].firstIndex(where: { $0 == "{" || $0 == "[" }) {
            if let end = balancedEnd(in: text, from: begin) {
                let candidate = String(text[begin...end])
                if isJSON(candidate) { return candidate }
                let repaired = withoutTrailingCommas(candidate)
                if isJSON(repaired) { return repaired }
            }
            start = text.index(after: begin)
        }
        return nil
    }

    static func decode<T: Decodable>(_ type: T.Type, from output: String) -> T? {
        guard let json = firstJSON(in: output) else { return nil }
        return try? JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private static func isJSON(_ text: String) -> Bool {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil
    }

    private static func balancedEnd(in text: String, from begin: String.Index) -> String.Index? {
        var stack: [Character] = []
        var inString = false, escaped = false
        var index = begin
        while index < text.endIndex {
            let c = text[index]
            if inString {
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" { inString = false }
            } else {
                switch c {
                case "\"": inString = true
                case "{": stack.append("}")
                case "[": stack.append("]")
                case "}", "]":
                    guard stack.popLast() == c else { return nil }
                    if stack.isEmpty { return index }
                default: break
                }
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func withoutTrailingCommas(_ text: String) -> String {
        var result = ""
        var inString = false, escaped = false
        for c in text {
            if inString {
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" { inString = false }
            } else if c == "\"" {
                inString = true
            } else if c == "}" || c == "]" {
                let kept = result.reversed().drop(while: \.isWhitespace)
                if kept.first == "," { result = String(kept.dropFirst().reversed()) }
            }
            result.append(c)
        }
        return result
    }

    // MARK: Sätze

    private static let abbreviations: Set<String> = [
        "z", "b", "d", "h", "u", "a", "o", "s", "v", "i", "e", "g", "dr", "prof", "nr", "ca", "bzw", "usw", "evtl",
        "inkl", "exkl", "ggf", "str", "tel", "hr", "fr", "st", "min", "vgl", "abs", "zzgl",
        "mo", "mi", "do", "sa", "jan", "feb", "apr", "aug", "sept", "sep", "okt", "nov", "dez",
    ]

    /// Zerlegt laufenden Text in Sätze. Ein einmal gelieferter Satz ändert sich nicht mehr, wenn Text dazukommt.
    /// Ohne `finished` fehlt der noch offene letzte Satz. Codeblöcke fallen weg.
    static func sentences(in full: String, finished: Bool) -> [String] {
        let text = withoutCodeBlocks(full)
        var result: [String] = []
        var current = ""
        func flush() {
            let sentence = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { result.append(sentence) }
            current = ""
        }
        for c in text {
            if c.isNewline {
                flush()
            } else {
                if c.isWhitespace, endsSentence(current) { flush() } else { current.append(c) }
            }
        }
        if finished { flush() }
        return result
    }

    private static func endsSentence(_ text: String) -> Bool {
        var body = Substring(text)
        while let last = body.last, "\"“”»«)*_'’".contains(last) { body.removeLast() }
        guard let last = body.last else { return false }
        if "!?…".contains(last) { return true }
        guard last == "." else { return false }
        body.removeLast()
        let word = body.split(whereSeparator: { $0.isWhitespace || $0 == "." || $0 == "(" }).last.map(String.init) ?? ""
        if word.isEmpty { return false }
        // "14. März" ist kein Satzende, "2026." schon
        if word.allSatisfy(\.isNumber) { return word.count >= 3 }
        return !abbreviations.contains(word.lowercased())
    }

    /// Entfernt ```-Blöcke, auch einen noch offenen am Ende.
    private static func withoutCodeBlocks(_ text: String) -> String {
        guard text.contains("```") else { return text }
        let parts = text.components(separatedBy: "```")
        return parts.enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element).joined(separator: "\n")
    }

    // MARK: Vorlesen

    /// Macht einen Satz sprechbar: ohne Markdown, Adressen und Emoji.
    static func speakable(_ sentence: String) -> String {
        var text = sentence
        for (pattern, replacement) in [
            (#"!?\[([^\]]*)\]\([^)]*\)"#, "$1"),                       // Links und Bilder
            (#"(https?://|www\.)\S+"#, ""),                             // nackte Adressen
            (#"^\s*#{1,6}\s+"#, ""), (#"^\s*>\s?"#, ""),                // Überschrift, Zitat
            (#"^\s*[-*+•]\s+(\[[ xX]\]\s*)?"#, ""),                     // Aufzählung, Kästchen
            (#"^[\s|:\-]+$"#, ""),                                      // Trennzeile einer Tabelle
            (#"\s*\|\s*"#, ", "),
            (#"\*\*|__|~~|`"#, ""), (#"(?<!\w)[*_](?=\S)|(?<=\S)[*_](?!\w)"#, ""),
        ] {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        text = withoutEmoji(text)
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s+([.,!?;:])"#, with: "$1", options: .regularExpression)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        return text.contains(where: { $0.isLetter || $0.isNumber }) ? text : ""
    }

    static func withoutEmoji(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { !isEmoji($0) }))
    }

    private static func isEmoji(_ scalar: Unicode.Scalar) -> Bool {
        let p = scalar.properties
        if p.isEmojiPresentation || p.isEmojiModifier { return true }
        if scalar.value == 0x200D || scalar.value == 0x20E3 || (0xFE00...0xFE0F).contains(scalar.value) { return true }
        // Symbole wie Haken und Sterne, aber keine Ziffern, kein © und kein €
        return p.isEmoji && scalar.value > 0x238C
    }

    // MARK: Verlauf kürzen

    /// Index der ältesten Nachricht, die noch ins Budget passt. Die letzte bleibt immer, der Rest beginnt beim Nutzer.
    static func firstKept(costs: [Int], isUser: [Bool], budget: Int) -> Int {
        guard var first = costs.indices.last else { return 0 }
        var sum = costs[first]
        while first > 0, sum + costs[first - 1] <= budget {
            first -= 1
            sum += costs[first]
        }
        while first < costs.count - 1, !isUser[first] { first += 1 }
        return first
    }

    /// Fasst aufeinanderfolgende Nachrichten derselben Seite zusammen. Einige Modelle verlangen strengen Wechsel.
    static func merged(_ turns: [ChatTurn]) -> [ChatTurn] {
        var result: [ChatTurn] = []
        for turn in turns where !turn.text.allSatisfy(\.isWhitespace) {
            if result.last?.role == turn.role {
                result[result.count - 1].text += "\n\n" + turn.text
            } else {
                result.append(turn)
            }
        }
        return result
    }

    // MARK: Denkblock schließen

    /// Manche Vorlagen (z. B. die abliterated-Variante) öffnen den Denkblock immer und ignorieren enable_thinking.
    /// Dann wird er direkt im Prompt leer geschlossen, so wie es Qwen selbst tut.
    static func closingOpenThinking(_ tokens: [Int], id: (String) -> Int?, encode: (String) -> [Int]) -> [Int] {
        guard let open = id("<think>"), let close = id("</think>"), open != close,
              let last = tokens.lastIndex(of: open), tokens.count - last <= 3, !tokens[last...].contains(close)
        else { return tokens }
        return Array(tokens[...last]) + encode("\n\n</think>\n\n")
    }
}

/// Setzt den Text aus mehreren Erkennungsabschnitten zusammen.
/// iOS fängt nach einer Sprechpause manchmal wieder bei null an, der alte Text darf dabei nicht verloren gehen.
struct TranscriptAssembler {
    private var earlier: [String] = []     // aus früheren Erkennungsläufen
    private var segments: [String] = []    // abgeschlossen im laufenden Lauf
    private var current = ""
    private var segmentEnded = false

    var text: String {
        (earlier + segments + [current]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    mutating func update(_ new: String, endsSegment: Bool) {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty else { return }
        let joined = Self.words((segments + [current]).joined(separator: " "))
        let words = Self.words(new)
        if !segments.isEmpty, words.count >= joined.count, Self.overlap(of: joined, in: words) >= 0.75 {
            // Der Lauf liefert doch wieder den Gesamttext
            segments = []
        } else {
            let old = Self.words(current)
            let restarted = segmentEnded
                ? words.count < old.count || Self.overlap(of: old, in: words) < 0.6
                : old.count >= 4 && words.count * 2 <= old.count
            if !old.isEmpty, restarted { segments.append(current) }
        }
        current = new
        segmentEnded = endsSegment
    }

    /// Ein Erkennungslauf ist zu Ende, der nächste beginnt leer.
    mutating func closeRun() {
        earlier += segments + [current]
        segments = []; current = ""; segmentEnded = false
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// Anteil von `old`, der im etwa gleich langen Anfang von `new` wieder vorkommt.
    private static func overlap(of old: [String], in new: [String]) -> Double {
        guard !old.isEmpty else { return 0 }
        var pool: [String: Int] = [:]
        for word in new.prefix(old.count + 2) { pool[word, default: 0] += 1 }
        var hits = 0
        for word in old where pool[word, default: 0] > 0 { pool[word]! -= 1; hits += 1 }
        return Double(hits) / Double(old.count)
    }
}
