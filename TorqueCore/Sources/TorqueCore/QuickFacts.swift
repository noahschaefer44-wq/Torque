import Foundation

/// Rechnet und schlägt nach, was ein Sprachmodell nur raten würde. Liefert nil, sobald etwas an der Frage unklar ist.
public enum QuickFacts {
    public struct Answer: Equatable, Sendable {
        public var text: String
        /// false bei langen Ziffernreihen, die niemand vorgelesen haben will
        public var aloud = true
        public init(text: String, aloud: Bool = true) { self.text = text; self.aloud = aloud }
    }

    public static func answer(_ question: String, now: Date = Date(), calendar: Calendar = .current) -> Answer? {
        var q = question.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, q.count <= 160, !q.contains("\n") else { return nil }
        while let last = q.last, "?!=. ".contains(last) { q.removeLast() }
        q = q.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        for rule in ["^(hey |hallo )?(slimely|timely|watt),? ", "^(kannst du mir (bitte )?|bitte |sag mir (bitte )?|sag mal,? |weißt du,? )"] { q = q.replacingOccurrences(of: rule, with: "", options: .regularExpression) }
        if q.hasSuffix(" bitte") { q.removeLast(6) }
        return constant(q) ?? dates(q, now: now, calendar: calendar).map { Answer(text: $0) } ?? percent(q).map { Answer(text: $0) }
            ?? units(q).map { Answer(text: $0) } ?? arithmetic(q).map { Answer(text: $0) }
    }

    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern), let hit = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<hit.numberOfRanges).map { i in Range(hit.range(at: i), in: text).map { String(text[$0]) } ?? "" }
    }

    // MARK: Zahlen

    static let number = "-?[0-9][0-9.,]*"
    /// Deutsch gelesen: 1.234,5 ist eintausend…, 3.5 dreieinhalb.
    static func value(_ raw: String) -> Double? {
        var t = raw.trimmingCharacters(in: .whitespaces)
        if t.range(of: "^-?[0-9]{1,3}(\\.[0-9]{3})+(,[0-9]+)?$", options: .regularExpression) != nil { t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
        else if t.range(of: "^-?[0-9]+(,[0-9]+)?$", options: .regularExpression) != nil { t = t.replacingOccurrences(of: ",", with: ".") }
        else if t.range(of: "^-?[0-9]+\\.[0-9]+$", options: .regularExpression) == nil { return nil }
        return Double(t)
    }

    static func text(_ v: Double) -> String {
        if v == 0 { return "0" }
        if abs(v) >= 1e15 || abs(v) < 1e-6 { return String(format: "%.6g", v).replacingOccurrences(of: ".", with: ",") }
        let whole = max(1, Int(log10(abs(v)).rounded(.down)) + 1), places = min(8, max(0, 12 - whole))
        var s = String(format: "%.\(places)f", abs(v))
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        let split = s.split(separator: ".")
        var digits = String(split[0]), grouped = ""
        while digits.count > 3 { grouped = "." + digits.suffix(3) + grouped; digits.removeLast(3) }
        return (v < 0 ? "-" : "") + digits + grouped + (split.count > 1 ? "," + split[1] : "")
    }

    // MARK: Grundrechnen

    private static func arithmetic(_ q: String) -> String? {
        var t = q.replacingOccurrences(of: "^(was (ist|sind|ergibt|macht|gibt)|wie ?viel (ist|sind|ergibt|macht|gibt)|berechne|rechne( mal)?( aus)?|was kommt raus bei) ", with: "", options: .regularExpression)
        for (word, sign) in [("(quadrat)?wurzel (aus|von) ", "√"), (" geteilt durch ", "/"), (" durch ", "/"), (" mal ", "*"), (" plus ", "+"), (" minus ", "-"), (" hoch ", "^"), ("[×·]", "*"), (" x ", "*"), ("[÷:]", "/"), ("[−–]", "-"), ("²", "^2"), ("³", "^3")] {
            t = t.replacingOccurrences(of: word, with: sign, options: .regularExpression)
        }
        t = t.replacingOccurrences(of: "([0-9])x([0-9])", with: "$1*$2", options: .regularExpression).replacingOccurrences(of: " ", with: "")
        guard t.range(of: "^[0-9.,+\\-*/^()√]+$", options: .regularExpression) != nil, t.range(of: "[+*/^√]|[0-9)]-", options: .regularExpression) != nil,
              // Datum, Telefonnummer und Uhrzeit sind keine Aufgabe
              t.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$|^0[0-9]+[-/]|[0-9]+\\.[0-9]+\\.([^0-9]|$)|^[0-9]{1,2}/[0-9]{1,2}(/[0-9]+)?$", options: .regularExpression) == nil || q.contains("durch") || q.contains(":") && q.range(of: "^[0-9]{1,2}:[0-9]{2}$", options: .regularExpression) == nil
        else { return nil }
        if q.range(of: "^[0-9]{1,2}:[0-9]{2}$", options: .regularExpression) != nil { return nil }
        var parser = Sums(t)
        do {
            let result = try parser.run()
            guard result.isFinite else { return "Das wird zu groß für mich." }
            return "\(pretty(t)) = \(text(result))"
        } catch Sums.Problem.zero { return "Durch null kann man nicht teilen." }
        catch Sums.Problem.negative { return "Aus einer negativen Zahl gibt es keine reelle Wurzel." }
        catch { return nil }
    }
    private static func pretty(_ t: String) -> String {
        t.replacingOccurrences(of: "(?<=[0-9)])([+\\-*/])", with: " $1 ", options: .regularExpression).replacingOccurrences(of: "*", with: "×").replacingOccurrences(of: "/", with: ":")
    }

    private struct Sums {
        enum Problem: Error { case syntax, zero, negative }
        var c: [Character], i = 0, depth = 0
        init(_ t: String) { c = Array(t) }
        mutating func run() throws -> Double { let v = try sum(); guard i == c.count else { throw Problem.syntax }; return v }
        mutating func sum() throws -> Double {
            var v = try product()
            while i < c.count, c[i] == "+" || c[i] == "-" { let plus = c[i] == "+"; i += 1; let r = try product(); v = plus ? v + r : v - r }
            return v
        }
        mutating func product() throws -> Double {
            var v = try signed()
            while i < c.count, c[i] == "*" || c[i] == "/" {
                let times = c[i] == "*"; i += 1; let r = try signed()
                if !times, r == 0 { throw Problem.zero }
                v = times ? v * r : v / r
            }
            return v
        }
        mutating func signed() throws -> Double {
            depth += 1; defer { depth -= 1 }
            guard depth < 40 else { throw Problem.syntax }
            if i < c.count, c[i] == "-" { i += 1; return -(try signed()) }
            let base = try atom()
            guard i < c.count, c[i] == "^" else { return base }
            i += 1
            return pow(base, try signed())
        }
        mutating func atom() throws -> Double {
            guard i < c.count else { throw Problem.syntax }
            if c[i] == "√" { i += 1; let v = try atom(); if v < 0 { throw Problem.negative }; return v.squareRoot() }
            if c[i] == "(" {
                i += 1; depth += 1; defer { depth -= 1 }
                guard depth < 40 else { throw Problem.syntax }
                let v = try sum(); guard i < c.count, c[i] == ")" else { throw Problem.syntax }; i += 1; return v
            }
            let from = i
            while i < c.count, c[i].isNumber || c[i] == "." || c[i] == "," { i += 1 }
            guard from < i, let v = QuickFacts.value(String(c[from..<i])) else { throw Problem.syntax }
            return v
        }
    }

    // MARK: Prozent

    private static func percent(_ q: String) -> String? {
        let ask = "^(?:was (?:ist|sind)|wie ?viel (?:ist|sind)|berechne|rechne)? ?", unit = "( ?(?:€|euro))?"
        if let m = match(ask + "(\(number)) ?(?:%|prozent) (?:von|aus) (\(number))\(unit)$", q), let p = value(m[1]), let v = value(m[2]) { return "\(text(p)) % von \(text(v))\(euro(m[3])) sind \(text(p * v / 100))\(euro(m[3]))." }
        if let m = match("^wie ?viel (?:%|prozent) sind (\(number))\(unit) von (\(number))\(unit)$", q), let a = value(m[1]), let b = value(m[3]) { return b == 0 ? "Von null gibt es keinen Anteil." : "\(text(a)) von \(text(b)) sind \(text((a / b * 10_000).rounded() / 100)) %." }
        if let m = match(ask + "(\(number))\(unit) (plus|minus|\\+|-) (\(number)) ?(?:%|prozent)$", q), let v = value(m[1]), let p = value(m[4]) {
            let up = m[3] == "plus" || m[3] == "+"
            return "\(text(v))\(euro(m[2])) \(up ? "plus" : "minus") \(text(p)) % sind \(text(v * (1 + (up ? p : -p) / 100)))\(euro(m[2]))."
        }
        return nil
    }
    private static func euro(_ raw: String) -> String { raw.isEmpty ? "" : " €" }

    // MARK: Einheiten

    private struct Unit { var kind: Int; var factor: Double; var names: [String]; var label: String }
    private static let table: [Unit] = [
        Unit(kind: 0, factor: 0.001, names: ["mm", "millimeter"], label: "mm"), Unit(kind: 0, factor: 0.01, names: ["cm", "zentimeter"], label: "cm"), Unit(kind: 0, factor: 1, names: ["m", "meter", "metern"], label: "m"),
        Unit(kind: 0, factor: 1000, names: ["km", "kilometer", "kilometern"], label: "km"), Unit(kind: 0, factor: 0.0254, names: ["zoll", "inch"], label: "Zoll"), Unit(kind: 0, factor: 0.3048, names: ["fuß", "feet", "ft"], label: "Fuß"),
        Unit(kind: 0, factor: 1609.344, names: ["meile", "meilen"], label: "Meilen"), Unit(kind: 0, factor: 1852, names: ["seemeile", "seemeilen"], label: "Seemeilen"),
        Unit(kind: 1, factor: 0.001, names: ["mg", "milligramm"], label: "mg"), Unit(kind: 1, factor: 1, names: ["g", "gramm"], label: "g"), Unit(kind: 1, factor: 1000, names: ["kg", "kilo", "kilogramm"], label: "kg"),
        Unit(kind: 1, factor: 500, names: ["pfund"], label: "Pfund"), Unit(kind: 1, factor: 1e6, names: ["tonne", "tonnen"], label: "Tonnen"), Unit(kind: 1, factor: 28.349523125, names: ["unze", "unzen"], label: "Unzen"),
        Unit(kind: 2, factor: 0.001, names: ["ml", "milliliter"], label: "ml"), Unit(kind: 2, factor: 0.01, names: ["cl", "zentiliter"], label: "cl"), Unit(kind: 2, factor: 1, names: ["l", "liter", "litern"], label: "Liter"), Unit(kind: 2, factor: 1000, names: ["kubikmeter", "m³"], label: "Kubikmeter"),
        Unit(kind: 3, factor: 1, names: ["sekunde", "sekunden", "s"], label: "Sekunden"), Unit(kind: 3, factor: 60, names: ["minute", "minuten", "min"], label: "Minuten"), Unit(kind: 3, factor: 3600, names: ["stunde", "stunden", "h"], label: "Stunden"),
        Unit(kind: 3, factor: 86_400, names: ["tag", "tage", "tagen"], label: "Tage"), Unit(kind: 3, factor: 604_800, names: ["woche", "wochen"], label: "Wochen"),
        Unit(kind: 4, factor: 1, names: ["m²", "qm", "quadratmeter"], label: "m²"), Unit(kind: 4, factor: 100, names: ["ar"], label: "Ar"), Unit(kind: 4, factor: 10_000, names: ["ha", "hektar"], label: "Hektar"), Unit(kind: 4, factor: 1e6, names: ["km²", "quadratkilometer"], label: "km²"),
        Unit(kind: 5, factor: 1, names: ["km/h", "kmh", "stundenkilometer"], label: "km/h"), Unit(kind: 5, factor: 3.6, names: ["m/s"], label: "m/s"), Unit(kind: 5, factor: 1.852, names: ["knoten"], label: "Knoten"), Unit(kind: 5, factor: 1.609344, names: ["mph"], label: "mph"),
        Unit(kind: 6, factor: 1, names: ["mb", "megabyte"], label: "MB"), Unit(kind: 6, factor: 1000, names: ["gb", "gigabyte"], label: "GB"), Unit(kind: 6, factor: 1e6, names: ["tb", "terabyte"], label: "TB"),
        Unit(kind: 7, factor: 1, names: ["°c", "grad", "celsius", "grad celsius"], label: "°C"), Unit(kind: 7, factor: 2, names: ["°f", "fahrenheit", "grad fahrenheit"], label: "°F"), Unit(kind: 7, factor: 3, names: ["kelvin"], label: "Kelvin"),
    ]
    private static func unit(_ name: String) -> Unit? { table.first { $0.names.contains(name.trimmingCharacters(in: .whitespaces)) } }

    private static func units(_ q: String) -> String? {
        var amount = "", from = "", to = ""
        if let m = match("^wie ?viele? (\\S+(?: celsius| fahrenheit)?) (?:sind|hat|haben|ist) (\(number)|eine?|einem) ?(.+)$", q) { to = m[1]; amount = m[2]; from = m[3] }
        else if let m = match("^(?:was sind |wie ?viel sind |rechne |wandle )?(\(number)|eine?) ?(.+?) (?:in|nach) (.+?)(?: um)?$", q) { amount = m[1]; from = m[2]; to = m[3] } else { return nil }
        guard let a = unit(from), let b = unit(to), a.kind == b.kind, a.label != b.label, let n = amount.hasPrefix("ein") ? 1 : value(amount) else { return nil }
        let result: Double
        if a.kind == 7 {
            let celsius = a.factor == 1 ? n : a.factor == 2 ? (n - 32) * 5 / 9 : n - 273.15
            result = b.factor == 1 ? celsius : b.factor == 2 ? celsius * 9 / 5 + 32 : celsius + 273.15
        } else { result = n * a.factor / b.factor }
        let short = result == 0 ? 0 : { let s = pow(10, Double(6 - Int(log10(abs(result)).rounded(.up)))); return (result * s).rounded() / s }()
        let one = ["Wochen": "Woche", "Tage": "Tag", "Stunden": "Stunde", "Minuten": "Minute", "Sekunden": "Sekunde", "Meilen": "Meile", "Seemeilen": "Seemeile", "Tonnen": "Tonne", "Unzen": "Unze"]
        return "\(text(n)) \(n == 1 ? one[a.label] ?? a.label : a.label) sind \(abs(short - result) > abs(result) * 1e-9 ? "etwa " : "")\(text(short)) \(b.label)."
    }

    // MARK: Datum

    private static let months = ["januar", "februar", "märz", "april", "mai", "juni", "juli", "august", "september", "oktober", "november", "dezember"]
    private static let feasts: [String: (Int, Int, String)] = ["heiligabend": (24, 12, "Heiligabend"), "heilig abend": (24, 12, "Heiligabend"), "weihnachten": (24, 12, "Heiligabend"), "silvester": (31, 12, "Silvester"), "neujahr": (1, 1, "Neujahr"),
                                                              "nikolaus": (6, 12, "Nikolaus"), "halloween": (31, 10, "Halloween")]

    /// Ohne Jahr zählt der nächste solche Tag, bei `past` der letzte.
    private static func day(_ raw: String, now: Date, calendar: Calendar, past: Bool = false) -> (date: Date, name: String?)? {
        let t = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "^(zum |zur |dem |den |der |an |am )+", with: "", options: .regularExpression)
        let today = calendar.startOfDay(for: now)
        if let shift = ["heute": 0, "morgen": 1, "übermorgen": 2, "gestern": -1, "vorgestern": -2][t] { return calendar.date(byAdding: .day, value: shift, to: today).map { ($0, nil) } }
        var d = 0, m = 0, y: Int?, name: String?
        if let f = feasts[t] { d = f.0; m = f.1; name = f.2 }
        else if let f = match("^(\\S+(?: abend)?) ([0-9]{4})$", t), let hit = feasts[f[1]] { d = hit.0; m = hit.1; y = Int(f[2]); name = hit.2 }
        else if let f = match("^([0-9]{1,2})\\. ?([0-9]{1,2})(?:\\. ?([0-9]{4}|[0-9]{2})?)?$", t) { d = Int(f[1]) ?? 0; m = Int(f[2]) ?? 0; y = Int(f[3]).map { $0 < 100 ? 2000 + $0 : $0 } }
        else if let f = match("^([0-9]{1,2})\\. ?([a-zä]+)(?: ([0-9]{4}))?$", t), let i = months.firstIndex(of: f[2]) { d = Int(f[1]) ?? 0; m = i + 1; y = Int(f[3]) }
        else { return nil }
        func make(_ year: Int) -> Date? {
            guard let date = calendar.date(from: DateComponents(year: year, month: m, day: d)) else { return nil }
            let c = calendar.dateComponents([.day, .month], from: date)
            return c.day == d && c.month == m ? date : nil
        }
        if let y { return make(y).map { ($0, name) } }
        let year = calendar.component(.year, from: now)
        let list = (past ? [year, year - 1] : [year, year + 1]).compactMap(make)
        return list.first { past ? $0 <= today : $0 >= today }.map { ($0, name) }
    }

    private static func dates(_ q: String, now: Date, calendar cal: Calendar) -> String? {
        let today = cal.startOfDay(for: now)
        func weekday(_ d: Date) -> String { ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"][cal.component(.weekday, from: d) - 1] }
        func written(_ d: Date) -> String { let c = cal.dateComponents([.day, .month, .year], from: d); return "\(c.day ?? 0). \(months[(c.month ?? 1) - 1].capitalized) \(c.year ?? 0)" }
        func days(_ a: Date, _ b: Date) -> Int { cal.dateComponents([.day], from: a, to: b).day ?? 0 }
        func count(_ n: Int, _ unit: String) -> String {
            guard unit.hasPrefix("woche") else { return n == 1 ? "1 Tag" : "\(n) Tage" }
            let w = n / 7, rest = n % 7
            return (w == 1 ? "1 Woche" : "\(w) Wochen") + (rest == 0 ? "" : rest == 1 ? " und 1 Tag" : " und \(rest) Tage")
        }
        if match("^(welches datum|welcher tag|der wievielte|welcher wochentag|was für ein tag) (ist|haben wir)( denn)?( heute)?$|^welches datum haben wir heute$|^den wievielten haben wir( heute)?$", q) != nil { return "Heute ist \(weekday(today)), der \(written(today))." }
        if match("^(wie ?viel uhr ist es|wie spät ist es)( gerade| jetzt)?$", q) != nil { let c = cal.dateComponents([.hour, .minute], from: now); return String(format: "Es ist %d:%02d Uhr.", c.hour ?? 0, c.minute ?? 0) }
        if let m = match("^(?:welcher wochentag|was für ein (?:wochen)?tag|welcher tag|auf welchen (?:wochen)?tag) (ist|war|wird|fällt|fiel) (.+?)(?: sein)?$", q), let d = day(m[2], now: now, calendar: cal, past: ["war", "fiel"].contains(m[1])) {
            return "\(d.name.map { "\($0), der \(written(d.date))," } ?? "Der \(written(d.date))") \(d.date < today ? "war" : "ist") ein \(weekday(d.date))."
        }
        if let m = match("^wie ?viele? (tage|wochen) (?:sind es )?(?:noch )?(?:sind (?:es )?(?:noch )?)?bis (.+)$|^wie lange (?:ist es |dauert es )?(?:noch )?bis (.+)$", q) {
            let unit = m[1].isEmpty ? "tage" : m[1]
            guard let d = day(m[2].isEmpty ? m[3] : m[2], now: now, calendar: cal) else { return nil }
            let n = days(today, d.date)
            guard n >= 0 else { return "Der \(written(d.date)) ist schon \(count(-n, unit)) her." }
            let goal = d.name.map { "\($0), \(weekday(d.date)), den \(written(d.date))" } ?? "\(weekday(d.date)), den \(written(d.date))"
            return n == 0 ? "Das ist heute." : "Noch \(count(n, unit)) bis \(goal)."
        }
        if let m = match("^wie ?viele? (tage|wochen) (?:liegen |sind |sind es )?(?:zwischen|vom|von) (.+?) (?:und|bis)(?: zum)? (.+)$", q), let a = day(m[2], now: now, calendar: cal), let b = day(m[3], now: now, calendar: cal) {
            return "Vom \(written(a.date)) bis zum \(written(b.date)) sind es \(count(abs(days(a.date, b.date)), m[1]))."
        }
        if let m = match("^wie ?viele? (tage|wochen) (?:sind |ist es )?(?:es )?(?:her )?seit (.+)$", q), let d = day(m[2], now: now, calendar: cal, past: true) { return "Seit dem \(written(d.date)) sind es \(count(days(d.date, today), m[1]))." }
        if let m = match("^(?:welches datum|welcher tag|was für ein (?:wochen)?tag|welcher wochentag) (?:ist|haben wir|war) (in|vor) ([0-9]{1,5}) (tag|woche|monat|jahr)(?:en|n)?$", q), let n = Int(m[2]) {
            let unit: Calendar.Component = ["tag": .day, "woche": .weekOfYear, "monat": .month, "jahr": .year][m[3]] ?? .day, back = m[1] == "vor"
            return cal.date(byAdding: unit, value: back ? -n : n, to: today).map { "Das \(back ? "war" : "ist") \(weekday($0)), der \(written($0))." }
        }
        return nil
    }

    // MARK: Pi, e, Wurzel 2

    public enum Constant: Sendable { case pi, e, root2 }

    private static func constant(_ q: String) -> Answer? {
        let name = "(pi|π|e|der eulerschen zahl|eulersche zahl|(?:der )?(?:quadrat)?wurzel (?:aus|von) (?:2|zwei)|√2|√ 2)"
        var amount = "", which = ""
        if let m = match("(?:^|\\s)([0-9]{1,6}|zehn|zwanzig|fünfzig|hundert|tausend)? ?(?:(?:ersten |erste )?([0-9]{1,6}) )?(?:nachkomma|dezimal|komma)?stellen (?:von |der (?:zahl |kreiszahl )?)?\(name)$", q) { amount = m[2].isEmpty ? m[1] : m[2]; which = m[3] }
        else if let m = match("^\(name) (?:auf|mit) ([0-9]{1,6}) (?:nachkomma|dezimal|komma)?stellen(?: genau)?$", q) { which = m[1]; amount = m[2] } else { return nil }
        let wanted = Int(amount) ?? ["zehn": 10, "zwanzig": 20, "fünfzig": 50, "hundert": 100, "tausend": 1000][amount] ?? 100
        guard wanted > 0 else { return nil }
        let kind: Constant = which.contains("pi") || which == "π" ? .pi : which == "e" || which.contains("euler") ? .e : .root2, n = min(1000, wanted)
        let title = kind == .pi ? "Pi" : kind == .e ? "Die Eulersche Zahl e" : "Die Wurzel aus 2"
        let head = wanted > n ? "Bis 1000 Stellen kann ich auswendig. " : ""
        return Answer(text: "\(head)\(title) mit \(n == 1 ? "einer Nachkommastelle" : "\(n) Nachkommastellen"), abgeschnitten und nicht gerundet:\n\(kind == .pi ? 3 : kind == .e ? 2 : 1),\(digits(kind, n))", aloud: n <= 10)
    }

    /// Nachkommastellen, in Blöcken zu neun Ziffern gerechnet. Drei Blöcke Reserve fangen die Rundungsfehler ab.
    public static func digits(_ kind: Constant, _ count: Int) -> String {
        let size = count / 9 + 4, base: UInt64 = 1_000_000_000
        typealias Big = [UInt64]                    // vorne die Stelle vor dem Komma
        func whole(_ n: UInt64) -> Big { var b = Big(repeating: 0, count: size); b[0] = n; return b }
        func divide(_ a: Big, _ n: UInt64) -> Big { var rest: UInt64 = 0; return a.map { let v = rest * base + $0; rest = v % n; return v / n } }
        func times(_ a: Big, _ n: UInt64) -> Big { var out = a, carry: UInt64 = 0; for i in a.indices.reversed() { let v = a[i] * n + carry; out[i] = i == 0 ? v : v % base; carry = v / base }; return out }
        func plus(_ a: Big, _ b: Big) -> Big { var out = a, carry: UInt64 = 0; for i in a.indices.reversed() { let v = a[i] + b[i] + carry; out[i] = i == 0 ? v : v % base; carry = v / base }; return out }
        func minus(_ a: Big, _ b: Big) -> Big { var out = a, borrow: UInt64 = 0; for i in a.indices.reversed() { let take = b[i] + borrow; if a[i] >= take { out[i] = a[i] - take; borrow = 0 } else { out[i] = a[i] + base - take; borrow = 1 } }; return out }
        func isZero(_ a: Big) -> Bool { a.allSatisfy { $0 == 0 } }
        var result: Big
        switch kind {
        case .pi:
            func arctan(_ start: UInt64, _ x: UInt64) -> Big {      // start · arctan(1/x)
                var power = divide(whole(start), x), sum = power, n: UInt64 = 3, add = false
                while !isZero(power) { power = divide(power, x * x); let term = divide(power, n); sum = add ? plus(sum, term) : minus(sum, term); add.toggle(); n += 2 }
                return sum
            }
            result = minus(arctan(16, 5), arctan(4, 239))
        case .e:
            var term = whole(1), n: UInt64 = 1; result = term
            while !isZero(term) { term = divide(term, n); result = plus(result, term); n += 1 }
        case .root2:
            // 1,4 · (1 − 1/50)^(−1/2)
            var term = divide(whole(14), 10), n: UInt64 = 1; result = term
            while !isZero(term) { term = divide(times(term, 2 * n - 1), 100 * n); result = plus(result, term); n += 1 }
        }
        return String(result.dropFirst().map { let s = String($0); return String(repeating: "0", count: 9 - s.count) + s }.joined().prefix(count))
    }
}
