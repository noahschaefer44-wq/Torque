import Foundation

public struct PagePrice: Codable, Equatable, Sendable {
    public var cents: Int, currency: String
    /// true: aus Produktdaten der Seite. false: aus dem sichtbaren Text geraten.
    public var sure: Bool
    public init(cents: Int, currency: String = "EUR", sure: Bool) { self.cents = cents; self.currency = currency; self.sure = sure }
    public var text: String {
        let whole = String(abs(cents) / 100), grouped = stride(from: 0, to: whole.count, by: 3).reversed().map { i in String(whole.suffix(i + 3).prefix(min(3, whole.count - i))) }.joined(separator: ".")
        return grouped + "," + String(format: "%02d", abs(cents) % 100) + " " + (currency == "EUR" ? "€" : currency)
    }
}

/// Findet den Preis einer Produktseite ohne KI.
public enum PriceFinder {
    public static func find(html: String, text: String) -> PagePrice? {
        fromJSON(html) ?? fromMeta(html) ?? fromText(text)
    }

    /// „1.299,00“, „1,299.00“, „1299“, „49,-“. Bei einem einzelnen Trennzeichen mit drei Stellen dahinter ist es ein Tausenderpunkt.
    public static func cents(_ raw: String) -> Int? {
        var s = raw.replacingOccurrences(of: #"[\s\u00A0\u202F'’]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[.,](?:-+|–|—)$"#, with: "", options: .regularExpression)
        guard s.range(of: #"^\d[\d.,]*$"#, options: .regularExpression) != nil, s.count < 14 else { return nil }
        guard let last = s.lastIndex(where: { $0 == "." || $0 == "," }) else { return Int(s).map { $0 * 100 } }
        let tail = s[s.index(after: last)...], mark = s[last], other: Character = mark == "." ? "," : "."
        let single = s.filter { $0 == mark }.count == 1
        let decimal = single && (tail.count <= 2 || s.contains(other) || s.hasPrefix("0"))
        guard !tail.isEmpty else { return nil }
        let whole = (decimal ? s[..<last] : s[...]).filter(\.isNumber)
        guard let euros = Int(whole.isEmpty ? "0" : whole) else { return nil }
        let part = decimal ? Int((String(tail) + "00").prefix(2)) ?? 0 : 0
        return euros * 100 + part
    }

    // MARK: Produktdaten

    private static func fromJSON(_ html: String) -> PagePrice? {
        var loose: PagePrice?
        for m in html.allMatches(#"<script[^>]+type\s*=\s*["']?application/ld\+json["']?[^>]*>([\s\S]*?)</script>"#, limit: 20) {
            guard let body = m[1]?.trimmingCharacters(in: .whitespacesAndNewlines), body.utf8.count < 600_000,
                  let root = try? JSONSerialization.jsonObject(with: Data(body.utf8), options: .fragmentsAllowed) else { continue }
            if let hit = product(root, depth: 0) { return hit }
            loose = loose ?? offer(root, depth: 0)
        }
        return loose
    }
    /// Nur Angebote, die zu einem Produkt gehören. Ähnliche Artikel auf der Seite zählen nicht.
    private static func product(_ any: Any, depth: Int) -> PagePrice? {
        guard depth < 12 else { return nil }
        if let list = any as? [Any] { return list.lazy.compactMap { product($0, depth: depth + 1) }.first }
        guard let o = any as? [String: Any] else { return nil }
        if types(o).contains(where: { $0.hasSuffix("Product") || $0.hasSuffix("ProductGroup") || $0.hasSuffix("Vehicle") || $0.hasSuffix("Book") }) {
            for key in ["offers", "hasVariant"] { if let hit = o[key].flatMap({ offer($0, depth: depth + 1) }) { return hit } }
        }
        return ["@graph", "mainEntity", "itemOffered"].lazy.compactMap { o[$0].flatMap { product($0, depth: depth + 1) } }.first
    }
    private static func offer(_ any: Any, depth: Int) -> PagePrice? {
        guard depth < 12 else { return nil }
        if let list = any as? [Any] { return list.lazy.compactMap { offer($0, depth: depth + 1) }.first }
        guard let o = any as? [String: Any] else { return nil }
        let money = (o["priceCurrency"] as? String)?.uppercased()
        for key in ["price", "lowPrice"] {
            if let c = number(o[key]), c > 0 { return PagePrice(cents: c, currency: money ?? "EUR", sure: true) }
        }
        return ["priceSpecification", "offers", "hasVariant"].lazy.compactMap { o[$0].flatMap { offer($0, depth: depth + 1) } }.first.map {
            money == nil || $0.currency != "EUR" ? $0 : PagePrice(cents: $0.cents, currency: money!, sure: true)
        }
    }
    private static func types(_ o: [String: Any]) -> [String] { (o["@type"] as? [String]) ?? (o["@type"] as? String).map { [$0] } ?? [] }
    private static func number(_ any: Any?) -> Int? {
        if let s = any as? String { return cents(s.replacingOccurrences(of: #"[€$£]|EUR|USD|CHF"#, with: "", options: .regularExpression)) }
        guard let n = any as? NSNumber else { return nil }
        return Int((n.doubleValue * 100).rounded())
    }

    private static func fromMeta(_ html: String) -> PagePrice? {
        let tags = html.allMatches(#"<(?:meta|span|div|data|p|strong|b)\b[^>]{0,600}>"#, limit: 4000).compactMap { $0[0] }
        func content(_ names: String) -> String? {
            for tag in tags where tag.firstMatch(#"(?:property|name|itemprop)\s*=\s*["']?(?:\#(names))["'\s/>]"#) != nil {
                if let v = tag.firstMatch(#"\b(?:content|value)\s*=\s*["']([^"']{1,40})["']"#)?[1] { return v }
            }
            return nil
        }
        guard let c = content("product:price:amount|og:price:amount|product:sale_price:amount|price|twitter:data1").flatMap({ number($0) }), c > 0 else { return nil }
        return PagePrice(cents: c, currency: content("product:price:currency|og:price:currency|priceCurrency")?.uppercased() ?? "EUR", sure: true)
    }

    // MARK: Sichtbarer Text

    /// Der erste Preis, vor dem kein „statt“, „UVP“, „Versand“ oder „Rate“ steht.
    private static func fromText(_ text: String) -> PagePrice? {
        let head = String(text.prefix(12_000))
        let amount = #"(\d{1,3}(?:[. \u00A0]\d{3})+(?:,\d{2})?|\d{1,6}(?:[.,]\d{2})?)(?:,-+|,–)?"#
        guard let regex = try? NSRegularExpression(pattern: #"(?<![\d.,])(?:\#(amount)\s?(?:€|EUR\b|Euro\b)|(?:€|EUR)\s?\#(amount))(?![\d])"#) else { return nil }
        for m in regex.matches(in: head, range: NSRange(head.startIndex..., in: head)) {
            guard let all = Range(m.range, in: head), let r = Range(m.range(at: 1), in: head) ?? Range(m.range(at: 2), in: head), let c = cents(String(head[r])), c > 0 else { continue }
            let before = head[..<all.lowerBound].suffix(28).split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline || $0 == "€" }).last.map(String.init) ?? ""
            let after = head[all.upperBound...].prefix(22).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).first.map(String.init) ?? ""
            if before.firstMatch(#"statt|uvp|versand|liefer|rate|mtl|monat|spar|gutschein|rabatt|ab einem|früher|bisher|alter preis|mindest"#) != nil { continue }
            if after.firstMatch(#"^\s*(?:/|pro |je |versand|im monat|mtl|monatlich|rabatt|gespart|gutschein|günstiger)"#) != nil { continue }
            return PagePrice(cents: c, sure: false)
        }
        return nil
    }
}

/// Der lesbare Inhalt einer Seite zum Vergleichen, ohne das, was sich bei jedem Aufruf ändert.
public enum PageText {
    public static func lines(_ text: String, limit: Int = 400) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t-•|")).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            guard line.count > 3, line.range(of: noise, options: [.regularExpression, .caseInsensitive]) == nil, seen.insert(line).inserted else { continue }
            out.append(String(line.prefix(300)))
            if out.count == limit { break }
        }
        return out
    }
    private static let noise = #"^vor (?:\d+|einer|einem|wenigen) \w+$|^(?:stand|aktualisiert|uhrzeit|datum)\b.{0,40}$|^\d{1,2}[:.]\d{2}(?: uhr)?$|^\d+ (?:aufrufe|besucher|personen|kommentare|bewertungen)\b.{0,40}$|cookie"#

    /// Anteil der Zeilen, die neu oder weg sind, in Prozent, dazu das Neue.
    public static func change(from old: [String], to new: [String]) -> (percent: Double, added: [String], removed: [String]) {
        let a = Set(old), b = Set(new), added = new.filter { !a.contains($0) }, removed = old.filter { !b.contains($0) }
        let total = max(1, a.union(b).count)
        return (Double(added.count + removed.count) / Double(total) * 100, added, removed)
    }

    public static func contains(_ phrase: String, in text: String) -> Bool {
        func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_DE")).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) }
        let p = fold(phrase).trimmingCharacters(in: .whitespaces)
        return !p.isEmpty && fold(text).contains(p)
    }
}

/// Was der Wächter gesehen hat und was er daraus macht.
public enum WatchKind: Codable, Hashable, Sendable {
    case price(below: Int?)         // Wunschpreis in Cent, sonst jede Änderung ab der Schwelle
    case phrase(String)
    case page
}
public struct WatchSight: Codable, Equatable, Sendable {
    public var price: PagePrice?, found: Bool?, lines: [String]?
    public init(price: PagePrice? = nil, found: Bool? = nil, lines: [String]? = nil) { self.price = price; self.found = found; self.lines = lines }
}

public enum WatchLogic {
    public static let steps = [1, 3, 6, 12, 24]        // Stunden

    /// Vergleicht mit dem zuletzt gemeldeten Stand. nil heißt: nichts zu melden.
    public static func news(_ kind: WatchKind, old: WatchSight?, new: WatchSight, percent: Double) -> String? {
        switch kind {
        case .price(let below):
            guard let now = new.price else { return nil }
            if let below {
                // Nur beim Unterschreiten, danach erst wieder, wenn er noch einmal fällt
                guard now.cents <= below else { return nil }
                guard let before = old?.price, before.cents <= below else { return "Jetzt \(now.text), dein Ziel war \(PagePrice(cents: below, currency: now.currency, sure: true).text)." }
                return now.cents < before.cents ? "Noch weiter runter: \(now.text) statt \(before.text)." : nil
            }
            guard let before = old?.price, before.cents != now.cents, before.currency == now.currency else { return nil }
            let share = abs(Double(now.cents - before.cents)) / Double(max(1, before.cents)) * 100
            return share >= percent ? "\(now.cents < before.cents ? "Gefallen" : "Gestiegen") auf \(now.text), vorher \(before.text)." : nil
        case .phrase(let phrase):
            guard let before = old?.found, let now = new.found, before != now else { return nil }
            return now ? "„\(phrase)“ steht jetzt auf der Seite." : "„\(phrase)“ steht nicht mehr auf der Seite."
        case .page:
            guard let before = old?.lines, let now = new.lines else { return nil }
            let c = PageText.change(from: before, to: now)
            guard c.percent >= max(0.1, percent), !(c.added.isEmpty && c.removed.isEmpty) else { return nil }
            return c.added.first.map { "Neu: „\($0.count > 110 ? $0.prefix(109) + "…" : Substring($0))“" } ?? "\(c.removed.count) \(c.removed.count == 1 ? "Zeile ist" : "Zeilen sind") verschwunden."
        }
    }

    public enum Outcome: Equatable, Sendable { case fine, network, gone, refused, limited(retryAfter: Int?), server, unreadable, robots }
    /// Wie lange bis zum nächsten Versuch. `fails` zählt die Fehlschläge in Folge, dieser eingeschlossen. `stop`: Der Wächter hält an und sagt es.
    public static func wait(_ outcome: Outcome, everyHours: Int, fails: Int) -> (seconds: TimeInterval, stop: Bool) {
        let normal = Double(max(1, everyHours)) * 3600, n = Double(min(6, max(0, fails - 1)))
        switch outcome {
        case .fine: return (normal, false)
        case .network: return (max(3600, min(normal, 6 * 3600)), false)
        case .server: return (min(86_400, max(normal, 3600 * pow(2, n))), false)
        case .limited(let after): return (min(7 * 86_400, max(normal, Double(after ?? 0), 6 * 3600 * pow(2, n))), false)
        case .refused: return (min(7 * 86_400, max(normal, 86_400 * pow(2, n))), fails >= 3)
        case .gone, .unreadable: return (max(normal, 86_400), fails >= 3)
        case .robots: return (7 * 86_400, true)
        }
    }
}

/// robots.txt nach RFC 9309: eigene Gruppe vor „*“, längste passende Regel gewinnt, bei Gleichstand erlaubt.
public struct RobotRules: Codable, Equatable, Sendable {
    struct Rule: Codable, Equatable, Sendable { var allow: Bool; var path: String }
    var rules: [Rule]
    public static let open = RobotRules(rules: [])

    public init(_ text: String, agent: String) {
        var own: [Rule] = [], all: [Rule] = [], hasOwn = false, names: [String] = [], reading = false
        for raw in text.prefix(500_000).split(whereSeparator: \.isNewline) {
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let key = parts.first?.lowercased(), parts.count == 2 || key == "disallow:" else { continue }
            let value = parts.count == 2 ? parts[1] : ""
            switch key {
            case "user-agent":
                if reading { names = []; reading = false }
                names.append(value.lowercased())
                if value.lowercased() == agent.lowercased() { hasOwn = true }
            case "allow", "disallow":
                reading = true
                guard !value.isEmpty else { continue }
                let rule = Rule(allow: key == "allow", path: value)
                if names.contains(agent.lowercased()) { own.append(rule) }
                if names.contains("*") { all.append(rule) }
            default: break
            }
        }
        rules = hasOwn ? own : all
    }
    init(rules: [Rule]) { self.rules = rules }

    public func allows(_ path: String) -> Bool {
        let path = path.isEmpty ? "/" : path
        let hits = rules.filter { Self.matches($0.path, path) }
        guard let longest = hits.map(\.path.count).max() else { return true }
        return hits.contains { $0.path.count == longest && $0.allow }
    }
    private static func matches(_ rule: String, _ path: String) -> Bool {
        let end = rule.hasSuffix("$"), parts = (end ? String(rule.dropLast()) : rule).components(separatedBy: "*")
        guard path.hasPrefix(parts[0]) else { return false }
        var rest = path.dropFirst(parts[0].count)
        for (i, part) in parts.enumerated().dropFirst() where !part.isEmpty {
            if end, i == parts.count - 1 { return rest.hasSuffix(part) }
            guard let r = rest.range(of: part) else { return false }
            rest = rest[r.upperBound...]
        }
        return !end || rest.isEmpty || parts.count > 1 && parts.last == ""
    }
}
