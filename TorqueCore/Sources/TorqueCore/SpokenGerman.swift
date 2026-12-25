import Foundation

/// Schreibt Zahlen, Zeiten, Beträge und Abkürzungen aus. Slimelys Stimme liest Wörter sicher, Ziffern nicht.
public enum SpokenGerman {
    public static func text(_ input: String) -> String {
        var t = input
        for (short, long) in shorts { t = replace(t, #"(?<![\p{L}\d])"# + short + #"(?![\p{L}])"#) { _ in long } }

        // Uhrzeit: 15:30, 15:30 Uhr, 9.15 Uhr
        t = replace(t, #"(?<![\d:.,])([01]?\d|2[0-4]):([0-5]\d)(?![\d:])(?:\s*Uhr\b)?"#) { g in time(g[1], g[2]) }
        t = replace(t, #"(?<![\d:.,])([01]?\d|2[0-4])\.([0-5]\d)\s*Uhr\b"#) { g in time(g[1], g[2]) }
        // Datum: 24.12.2026, 24.12., 24. Dezember
        t = replace(t, #"(?:\b(\p{L}+)(\s+))?(?<![\d.,])(0?[1-9]|[12]\d|3[01])\.\s?(0?[1-9]|1[0-2])\.(\d{4}|\d{2})?(?!\d)"#) { g in
            let year = g[5].isEmpty ? "" : " " + yearWords(Int(g[5])! + (g[5].count == 2 ? 2000 : 0))
            return g[1] + g[2] + ordinal(Int(g[3])!, after: g[1]) + " " + months[Int(g[4])! - 1] + year
        }
        t = replace(t, #"(?:\b(\p{L}+)(\s+))?(?<![\d.,])([1-9]|[12]\d|3[01])\.(?=\s+\p{L})"#) { g in g[1] + g[2] + ordinal(Int(g[3])!, after: g[1]) }
        // Geld
        t = replace(t, #"(?<![\d.,])(-?)"# + whole + #"(?:,(\d{2}|-{1,2}))?\s*(?:€|EUR\b|Euro\b)"#) { g in
            let cents = Int(g[3]) ?? 0
            return sign(g[1]) + one(count(g[2])) + " Euro" + (cents > 0 ? " " + words(cents) : "")
        }
        t = replace(t, #"(?<![\d.,])(-?)"# + whole + #",(\d+)"#) { g in sign(g[1]) + count(g[2]) + " Komma " + digits(g[3]) }
        // Spannen: 9–10, 9-10
        t = replace(t, #"(?<=\d)\s?[–-]\s?(?=\d)"#) { _ in " bis " }
        // Telefonnummern und führende Nullen Ziffer für Ziffer
        t = replace(t, #"(?<![\d.,])\+?(0\d+|\d{10,})(?![\d])"#) { g in (g[0].hasPrefix("+") ? "plus " : "") + digits(g[1]) }
        t = replace(t, #"(?<![\d.,\p{L}])(1[1-9]\d\d)(?![\d.,]*\d)(?=\s*(?:[.,;:!?)]|$|\p{L}))"#) { g in yearWords(Int(g[1])!) }
        t = replace(t, #"(?<![\p{L}\d])-(?=\d)"#) { _ in "minus " }
        t = replace(t, whole) { g in count(g[1]) }
        // Hinter Zahlen
        for (unit, long) in units { t = replace(t, #"(?<=\p{L})\s?"# + unit + #"(?![\p{L}\d])"#, only: Self.numberEnds) { _ in " " + long } }
        t = replace(t, #"(?<!Uhr )\beins(?=\s+\p{Lu})"#) { _ in "ein" }
        t = replace(t, #"\s*&\s*"#) { _ in " und " }
        t = replace(t, #"\s*→\s*"#) { _ in ", " }
        // Buchstabe für Buchstabe, was sonst als Wort gelesen wird
        for (a, b) in spelled { t = replace(t, #"(?<![\p{L}\d])"# + a + #"(?![\p{L}\d])"#) { _ in b } }
        return replace(t, #"[ \t]{2,}"#) { _ in " " }
    }

    /// Fertige Häppchen für die Stimme: ausgeschrieben, ohne Zeichen, die sie nicht kennt, höchstens `limit` lang.
    public static func pieces(_ input: String, limit: Int = 240) -> [String] {
        var t = text(input)
        t = replace(t, "[„“”»«\"\\[\\]{}|#*_~<>^`\\\\]") { _ in " " }
        t = replace(t, "\\s[–—-]\\s") { _ in ", " }
        t = replace(t, "[–—/]") { _ in " " }
        t = replace(t, "[’‘´]") { _ in "'" }
        t = replace(t, "\\s+") { _ in " " }
        t = replace(t, "\\s+([.,!?;:])") { g in g[1] }.trimmingCharacters(in: .whitespaces)
        var out: [String] = [], rest = Substring(t)
        while rest.count > limit {
            let head = rest.prefix(limit)
            // Am liebsten hinter einem Satzzeichen teilen, sonst zwischen zwei Wörtern
            let cut = head.lastIndex(where: { ",;:.!?".contains($0) }).flatMap { head.distance(from: head.startIndex, to: $0) > 40 ? $0 : nil } ?? head.lastIndex(of: " ") ?? head.index(before: head.endIndex)
            out.append(String(rest[...cut])); rest = rest[rest.index(after: cut)...]
        }
        out.append(String(rest))
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.contains(where: { $0.isLetter || $0.isNumber }) }.map { ".!?;:,".contains($0.last!) || $0.last == "…" ? $0 : $0 + "." }
    }

    // MARK: Zahlen

    public static func words(_ n: Int) -> String {
        if n < 0 { return "minus " + words(-n) }
        if n < 13 { return ["null", "eins", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "elf", "zwölf"][n] }
        if n < 20 { return (n == 16 ? "sech" : n == 17 ? "sieb" : words(n - 10)) + "zehn" }
        if n < 100 {
            let tens = ["", "", "zwanzig", "dreißig", "vierzig", "fünfzig", "sechzig", "siebzig", "achtzig", "neunzig"][n / 10]
            return n % 10 == 0 ? tens : stem(n % 10) + "und" + tens
        }
        if n < 1000 { return stem(n / 100) + "hundert" + (n % 100 == 0 ? "" : words(n % 100)) }
        if n < 1_000_000 { return stem(n / 1000) + "tausend" + (n % 1000 == 0 ? "" : words(n % 1000)) }
        guard n < 1_000_000_000_000 else { return digits(String(n)) }
        let (size, one, many) = n < 1_000_000_000 ? (1_000_000, "eine Million", "Millionen") : (1_000_000_000, "eine Milliarde", "Milliarden")
        return (n / size == 1 ? one : words(n / size) + " " + many) + (n % size == 0 ? "" : " " + words(n % size))
    }
    /// „eins“ verliert vorn im Wort das s: einundzwanzig, einhundert, einhunderteintausend
    private static func stem(_ n: Int) -> String { let w = words(n); return w.hasSuffix("eins") ? String(w.dropLast()) : w }
    private static func one(_ w: String) -> String { w.hasSuffix("eins") ? String(w.dropLast()) : w }
    private static func yearWords(_ y: Int) -> String {
        guard (1100...1999).contains(y) else { return words(y) }
        return words(y / 100) + "hundert" + (y % 100 == 0 ? "" : words(y % 100))
    }
    private static func digits(_ s: String) -> String { s.compactMap(\.wholeNumberValue).map(words).joined(separator: " ") }
    private static func count(_ s: String) -> String {
        let bare = s.filter(\.isNumber)
        guard bare.count < 13, let n = Int(bare) else { return digits(bare) }
        return words(n)
    }
    private static func sign(_ s: String) -> String { s.isEmpty ? "" : "minus " }
    private static func time(_ h: String, _ m: String) -> String {
        let hour = Int(h) ?? 0, minute = Int(m) ?? 0
        return one(words(hour)) + " Uhr" + (minute == 0 ? "" : " " + words(minute))
    }
    private static func ordinal(_ n: Int, after word: String) -> String {
        let base = switch n { case 1: "ers"; case 3: "drit"; case 7: "sieb"; case 8: "ach"; default: n < 20 ? words(n) : words(n) + "s" }
        let w = word.lowercased()
        if ["der", "das", "die"].contains(w) { return base + "te" }
        return base + (["am", "vom", "zum", "beim", "im", "bis", "den", "dem", "des", "seit", "ab", "dieser", "diesem", "nächsten"].contains(w) ? "ten" : "ter")
    }

    // MARK: Tabellen

    private static let whole = #"(\d{1,3}(?:\.\d{3})+(?!\d)|\d+)"#
    private static let months = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]
    private static let shorts = [
        (#"z\.\s?B\."#, "zum Beispiel"), (#"d\.\s?h\."#, "das heißt"), (#"u\.\s?a\."#, "unter anderem"), (#"o\.\s?Ä\."#, "oder Ähnliches"), (#"usw\."#, "und so weiter"),
        (#"etc\."#, "et cetera"), (#"bzw\."#, "beziehungsweise"), (#"ca\."#, "circa"), (#"ggf\."#, "gegebenenfalls"), (#"evtl\."#, "eventuell"), (#"inkl\."#, "inklusive"),
        (#"exkl\."#, "exklusive"), (#"zzgl\."#, "zuzüglich"), (#"Nr\."#, "Nummer"), (#"Dr\."#, "Doktor"), (#"Prof\."#, "Professor"), (#"Hr\."#, "Herr"), (#"Fr\.(?=\s+\p{Lu})"#, "Frau"),
        (#"Tel\."#, "Telefon"), (#"Std\."#, "Stunden"), (#"Min\."#, "Minuten"), (#"max\."#, "maximal"), (#"min\."#, "mindestens"), (#"vgl\."#, "vergleiche"), (#"Abs\."#, "Absatz"),
    ]
    private static let units = [
        (#"°\s?C"#, "Grad"), ("°", "Grad"), ("%", "Prozent"), (#"km/h"#, "Kilometer pro Stunde"), ("km", "Kilometer"), ("cm", "Zentimeter"), ("mm", "Millimeter"), ("m²", "Quadratmeter"), ("m", "Meter"),
        ("kg", "Kilo"), ("g", "Gramm"), ("GB", "Gigabyte"), ("MB", "Megabyte"), ("kWh", "Kilowattstunden"), ("W", "Slimely"), ("h", "Stunden"), ("min", "Minuten"), ("s", "Sekunden"), ("ml", "Milliliter"), ("l", "Liter"),
    ]
    private static let spelled = [("KI", "Ka I"), ("KIs", "Ka Is"), ("WLAN", "We Lan"), ("PDF", "Pe De Eff"), ("PDFs", "Pe De Effs"), ("USB", "U Es Be"), ("VPN", "Vau Pe En"), ("SMS", "Es Em Es"), ("PC", "Pe Ce"), ("URL", "U Er El")]
    /// Einheiten zählen nur direkt hinter einem Zahlwort, sonst würde aus jedem einzelnen „m“ ein Meter.
    private static let numberEnds = try! NSRegularExpression(pattern: #"(?:null|eins|zwei|drei|vier|fünf|sechs|sieben|acht|neun|zehn|elf|zwölf|zig|ßig|hundert|tausend|Millionen|Million)$"#)

    private static func replace(_ text: String, _ pattern: String, only before: NSRegularExpression? = nil, _ make: ([String]) -> String) -> String {
        guard let regex = regex(pattern) else { return text }
        let source = text as NSString
        var out = "", at = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            if let before {
                let head = source.substring(with: NSRange(location: max(0, m.range.location - 12), length: min(12, m.range.location)))
                if before.firstMatch(in: head, range: NSRange(location: 0, length: (head as NSString).length)) == nil { continue }
            }
            let groups = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : source.substring(with: m.range(at: $0)) }
            out += source.substring(with: NSRange(location: at, length: m.range.location - at)) + make(groups)
            at = m.range.location + m.range.length
        }
        return at == 0 ? text : out + source.substring(from: at)
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var compiled: [String: NSRegularExpression] = [:]
    private static func regex(_ pattern: String) -> NSRegularExpression? {
        lock.lock(); defer { lock.unlock() }
        if let r = compiled[pattern] { return r }
        let r = try? NSRegularExpression(pattern: pattern)
        compiled[pattern] = r
        return r
    }
}
