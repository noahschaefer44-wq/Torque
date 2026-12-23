import Foundation

/// Frist oder Betrag mit der Textstelle, aus der er stammt.
public struct TextFinding: Equatable, Sendable {
    public var title: String
    /// Nur gesetzt, wenn Tag, Monat und Jahr im Text stehen.
    public var date: Date?
    public var amount: String?
    public var quote: String
}

/// Erkennt Fristen und Beträge in deutschem Text nach festen Regeln. Was nicht dasteht, bleibt leer.
public enum DocumentRules {
    private static let months = ["jan", "feb", "mär", "apr", "mai", "jun", "jul", "aug", "sep", "okt", "nov", "dez"]
    private static let monthWords = "Januar|Jänner|Februar|März|Maerz|April|Mai|Juni|Juli|August|September|Oktober|November|Dezember|Jan|Feb|Mär|Mrz|Apr|Jun|Jul|Aug|Sept|Sep|Okt|Nov|Dez"
    private static let day = "(?:\\d{4}-\\d{2}-\\d{2}|\\d{1,2}\\.\\s?\\d{1,2}\\.(?:\\s?(?:\\d{4}|\\d{2})(?!\\d|[.,]\\d))?|\\d{1,2}\\.\\s?(?:\(monthWords))\\b\\.?(?:\\s?\\d{4}(?!\\d))?)"
    private static let filler = "\\s*:?\\s*(?:(?:spätestens|einschließlich|einschl\\.|zum|zu|am|den|dem|bis)\\s*:?\\s+){0,4}(?:(?:Montag|Dienstag|Mittwoch|Donnerstag|Freitag|Samstag|Sonnabend|Sonntag|Mo|Di|Mi|Do|Fr|Sa|So)\\b\\.?,?\\s*(?:(?:den|dem)\\s+)?)?"
    private static let numbers = ["ein": 1, "einer": 1, "eines": 1, "einem": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8,
                                  "neun": 9, "zehn": 10, "zwölf": 12, "vierzehn": 14, "dreißig": 30]

    private static let dated = regex("\\b(bis|spätestens|fällig|Fälligkeit|Fälligkeitsdatum|Fälligkeitstermin|Zahlungsziel|Zahlungstermin|Frist|Fristende|Abgabetermin|Abgabefrist|Termin)\\b\(filler)(\(day))")
    private static let rangeBefore = regex("(?:\(day)|\\d{1,2}\\.)\\s*(?:-|–)?\\s*$")
    private static let span = "(\\d{1,3}|\(numbers.keys.sorted { $0.count > $1.count }.joined(separator: "|")))\\s+(Kalendertag|Werktag|Arbeitstag|Bankarbeitstag|Tag|Woche|Monat|Jahr)(?:en|es|e|n|s)?\\b"
    private static let since = "(\\s+(?:nach|ab|seit)\\s+(?:(?:dem|der|des|deren|dessen)\\s+)?(?-i:[A-ZÄÖÜ])[\\p{L}-]+)"
    private static let relative = regex("\\b(?:innerhalb|binnen|Zahlungsziel|mit\\s+einer\\s+Frist|Frist)\\b\\s*:?\\s*(?:(?:von|der\\s+nächsten|den\\s+nächsten)\\s+)?\(span)\(since)?")
    private static let relativeAfter = regex("\\b\(span)\(since)")
    private static let money = regex("(?<![\\d.,])(?:(-?(?:\\d{1,3}(?:\\.\\d{3})+|\\d+)(?:,(?:\\d{2}|-{1,2}|–|—))?)\\s?(?:€|EUR\\b|Euro\\b)|(?:€|\\bEUR)\\s?((?:\\d{1,3}(?:\\.\\d{3})+|\\d+)(?:,(?:\\d{2}|-{1,2}|–|—))?)(?!\\d|[.,]\\d))")
    private static let moneyTitles = regex("Gesamtbetrag|Rechnungsbetrag|Endbetrag|Zahlbetrag|Restbetrag|Nettobetrag|Bruttobetrag|Mahngebühr|Säumniszuschlag|Kaution|Kaltmiete|Warmmiete|Gesamtmiete|Miete|Nebenkosten|Heizkosten|Betriebskosten|Nachzahlung|Guthaben|Erstattung|\\bRate|Beitrag|Gebühr|Umsatzsteuer|Mehrwertsteuer|MwSt|USt|Zwischensumme|Gesamtsumme|Summe|Gesamt|Vergütung|Gehalt|Preis|Betrag")

    /// Feste Muster, durch Tests abgedeckt.
    private static func regex(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern, options: .caseInsensitive) }

    public static func findings(in text: String, calendar: Calendar = .current, limit: Int = 40) -> [TextFinding] {
        var deadlines: [TextFinding] = [], amounts: [TextFinding] = []
        for part in segments(text) {
            let s = part as NSString, all = NSRange(location: 0, length: s.length)
            let sums = money.matches(in: part, range: all)
            var found: [TextFinding] = [], taken: [NSRange] = []

            for m in dated.matches(in: part, range: all) {
                let cue = s.substring(with: m.range(at: 1)).lowercased()
                // "vom 1.1. bis 31.1." ist ein Zeitraum und keine Frist.
                if cue == "bis", rangeBefore.firstMatch(in: part, range: NSRange(location: 0, length: m.range.location)) != nil { continue }
                guard let day = date(s.substring(with: m.range(at: 2)), calendar) else { continue }
                found.append(TextFinding(title: title(part, cue) + (day.known == nil ? ", Jahr fehlt im Text" : ""), date: day.known, amount: nil, quote: quote(part, m.range)))
                taken.append(m.range)
            }
            for m in relative.matches(in: part, range: all) + relativeAfter.matches(in: part, range: all) where !taken.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) {
                let word = s.substring(with: m.range(at: 1)).lowercased()
                guard let n = Int(word) ?? numbers[word], n > 0 else { continue }
                let unit = s.substring(with: m.range(at: 2)).capitalized
                let plural = unit == "Woche" ? "Wochen" : unit + "e"
                let tail = m.range(at: 3).location == NSNotFound ? "" : " " + s.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
                // Wann die Frist beginnt, steht nicht im Text. Deshalb kein Datum.
                found.append(TextFinding(title: title(part, "") + ": \(n) \(n == 1 ? unit : plural)\(tail)", date: nil, amount: nil, quote: quote(part, m.range)))
                taken.append(m.range)
            }
            // Genau eine Zahlungsfrist und ein Betrag im selben Satz gehören zusammen.
            if sums.count == 1, found.count == 1, found[0].title.hasPrefix("Zahlung") {
                found[0].amount = amount(s, sums[0])
                found[0].quote = quote(part, NSUnionRange(taken[0], sums[0].range))
            } else {
                for m in sums { amounts.append(TextFinding(title: amountTitle(part, m.range), date: nil, amount: amount(s, m), quote: quote(part, m.range))) }
            }
            deadlines += found
        }
        var seen = Set<String>()
        return Array((deadlines + amounts).filter { seen.insert("\($0.title)|\($0.date?.timeIntervalSince1970 ?? 0)|\($0.amount ?? "")").inserted }.prefix(limit))
    }

    // MARK: Teile

    /// Sätze und kurze Zeilen. Umbrüche mitten im Satz werden zu Leerzeichen.
    static func segments(_ text: String) -> [String] {
        var out: [String] = [], current = "", lastLine = 0
        func close() { if !current.isEmpty { out.append(current); current = "" } }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard let first = line.first else { close(); continue }
            if first.isUppercase, lastLine < 45 { close() }
            current += (current.isEmpty ? "" : " ") + line
            lastLine = line.count
        }
        close()
        return out.flatMap(MemoryText.sentences)
    }

    /// `known` fehlt, wenn im Text kein Jahr steht.
    struct Day { var known: Date? }

    /// nil bei einem Datum, das es nicht gibt.
    static func date(_ text: String, _ calendar: Calendar) -> Day? {
        let numbers = text.split { !$0.isNumber }.compactMap { Int($0) }
        let d: Int, m: Int
        var y: Int?
        if text.contains("-") {
            guard numbers.count == 3 else { return nil }
            y = numbers[0]; m = numbers[1]; d = numbers[2]
        } else if let word = text.split(whereSeparator: { !$0.isLetter }).first {
            let key = word.lowercased().replacingOccurrences(of: "mae", with: "mä").replacingOccurrences(of: "mrz", with: "mär").replacingOccurrences(of: "jän", with: "jan")
            guard let i = months.firstIndex(where: { key.hasPrefix($0) }), let first = numbers.first else { return nil }
            d = first; m = i + 1; y = numbers.count > 1 ? numbers[1] : nil
        } else {
            guard numbers.count >= 2 else { return nil }
            d = numbers[0]; m = numbers[1]; y = numbers.count > 2 ? numbers[2] : nil
        }
        // Zweistellig nur, wo das Jahrhundert klar ist.
        if let short = y, short < 100 { y = short <= 60 ? 2000 + short : nil }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = calendar.timeZone
        // Ohne Jahr im Schaltjahr prüfen, damit der 29.02. gilt.
        guard (1...12).contains(m), (1...31).contains(d), let made = c.date(from: DateComponents(year: y ?? 2028, month: m, day: d)),
              c.component(.day, from: made) == d else { return nil }
        return Day(known: y == nil ? nil : made)
    }

    private static func title(_ part: String, _ cue: String) -> String {
        let t = part.lowercased()
        func has(_ words: String...) -> Bool { words.contains { t.contains($0) } }
        if cue == "termin" { return "Termin" }
        if cue.hasPrefix("fällig") || cue.hasPrefix("zahlung") { return "Zahlung fällig" }
        if cue.hasPrefix("abgabe") { return "Abgabe" }
        if has("widerspruch", "einspruch") { return "Widerspruch" }
        if has("kündig", "kündb") { return "Kündigung" }
        if has("zahlbar", "zahlung", "bezahl", "zu zahlen", "überweis", "begleich", "fällig", "rechnungsbetrag") { return "Zahlung fällig" }
        if has("gültig", "gilt bis") { return "Gültig bis" }
        if has("einreich", "einzureich", "abgabe", "abzugeben") { return "Abgabe" }
        return "Frist"
    }

    private static func amount(_ s: NSString, _ m: NSTextCheckingResult) -> String {
        s.substring(with: m.range(at: 1).location == NSNotFound ? m.range(at: 2) : m.range(at: 1)) + " €"
    }

    private static func amountTitle(_ part: String, _ range: NSRange) -> String {
        guard let hit = moneyTitles.matches(in: part, range: NSRange(location: 0, length: range.location)).last else { return "Betrag" }
        let word = (part as NSString).substring(with: hit.range)
        return word.prefix(1).uppercased() + word.dropFirst()
    }

    private static func quote(_ part: String, _ range: NSRange) -> String {
        guard part.count > 240, let r = Range(range, in: part) else { return part }
        return TextSearch.cut(part, around: r, length: 240)
    }
}
