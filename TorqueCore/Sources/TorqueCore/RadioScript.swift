import Foundation

public struct RadioPart: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case opening, weather, agenda, mail, news, region, closing
        public var name: String {
            switch self { case .opening: "Auftakt"; case .weather: "Wetter"; case .agenda: "Termine"; case .mail: "Post"; case .news: "Nachrichten"; case .region: "Augsburg und Region"; case .closing: "Abspann" }
        }
    }
    public var id: String { kind.rawValue }
    public var kind: Kind
    public var text: String
    public var sources: [Source]
    public struct Source: Codable, Equatable, Hashable, Sendable { public var title: String, url: String }
    public init(_ kind: Kind, _ text: String, sources: [Source] = []) { self.kind = kind; self.text = text; self.sources = sources }
}

public struct RadioInput: Sendable {
    public struct Weather: Sendable {
        public var place: String, now: Int, low: Int, high: Int, text: String, rain: Int, soon: String?
        public init(place: String, now: Int, low: Int, high: Int, text: String, rain: Int, soon: String?) { self.place = place; self.now = now; self.low = low; self.high = high; self.text = text; self.rain = rain; self.soon = soon }
    }
    public struct Event: Sendable {
        public var title: String, clock: String?          // nil = ganztägig
        public init(title: String, clock: String?) { self.title = title; self.clock = clock }
    }
    public var date: Date, name = "", minutes = 3, bite = 4
    public var weather: Weather?
    public var events: [Event]?, tasks: [String] = []      // events nil = kein Zugriff
    public var mails: [(from: String, subject: String)]?, waiting: [String] = []
    public var news: [NewsItem] = [], region: [NewsItem] = []
    /// Nachrichten waren gewünscht, kamen aber nicht an.
    public var newsFailed = false
    public init(date: Date) { self.date = date }
}

/// Baut die Sendung aus festen Sätzen. Läuft ohne KI und ohne Netz.
public enum RadioScript {
    static let wordsPerMinute = 135.0
    public static func words(_ parts: [RadioPart]) -> Int { parts.reduce(0) { $0 + $1.text.split(separator: " ").count } }
    public static func seconds(_ part: RadioPart) -> Double { Double(part.text.split(separator: " ").count) / wordsPerMinute * 60 }

    public static func build(_ i: RadioInput, calendar: Calendar = .current) -> [RadioPart] {
        let size = i.minutes <= 1 ? 0 : i.minutes <= 3 ? 1 : 2
        var parts = [RadioPart(.opening, opening(i, calendar))]
        if let w = i.weather { parts.append(RadioPart(.weather, weather(w, size))) }
        if let a = agenda(i, size) { parts.append(RadioPart(.agenda, a)) }
        if let m = mail(i, size) { parts.append(RadioPart(.mail, m)) }
        // Auf fünf Minuten kommen mehr Meldungen und je ein Satz dazu
        let budget = Double(max(1, i.minutes)) * wordsPerMinute * 1.05 - 20
        var world = Array(i.news.prefix([2, 7, 14][size])), home = Array(i.region.prefix([1, 4, 8][size]))
        func block() -> [RadioPart] {
            [news(.news, world, size), news(.region, home, size)].compactMap { $0 }
        }
        while Double(words(parts + block())) > budget, world.count + home.count > 1 { if world.count > home.count { world.removeLast() } else { home.removeLast() } }
        parts += block()
        if i.newsFailed, i.news.isEmpty, i.region.isEmpty { parts.append(RadioPart(.news, "Die Nachrichten kamen heute nicht durch. Kein Netz oder keine Lust, das lässt sich von hier aus nicht sagen.")) }
        parts.append(RadioPart(.closing, closing(i)))
        return parts
    }

    private static func pick(_ lines: [String], _ date: Date) -> String { lines[Int(date.timeIntervalSince1970 / 86_400) % lines.count] }

    private static func opening(_ i: RadioInput, _ cal: Calendar) -> String {
        let hour = cal.component(.hour, from: i.date), hello = hour < 11 ? "Guten Morgen" : hour < 18 ? "Guten Tag" : "Guten Abend"
        let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.calendar = cal; f.timeZone = cal.timeZone; f.dateFormat = "EEEE, 'der' d. MMMM"
        let tail = i.bite <= 2 ? "Schön, dass du zuhörst." : i.bite <= 7 ? pick(["Ich habe die Nacht über mitgehört, du offenbar nicht.", "Der Kaffee ist heiß, die Leitung steht.", "Ein Hörer reicht mir."], i.date)
            : pick(["Du bist wach. Damit hat hier keiner gerechnet.", "Setz dich hin und hör zu, ich sage alles nur einmal.", "Die gute Nachricht zuerst: Du musst nur zuhören."], i.date)
        return "\(hello)\(i.name.isEmpty ? "" : ", \(i.name)"). Hier ist Radio Slimely. Heute ist \(f.string(from: i.date)). \(tail)"
    }
    private static func degrees(_ n: Int) -> String { n < 0 ? "minus \(-n)" : "\(n)" }
    private static func weather(_ w: RadioInput.Weather, _ size: Int) -> String {
        var s = "Das Wetter\(w.place.isEmpty ? "" : " für \(w.place)"): \(w.text), gerade \(degrees(w.now)) Grad."
        if size > 0 { s += " Heute zwischen \(degrees(w.low)) und \(degrees(w.high)) Grad, Regenrisiko \(w.rain) Prozent." }
        if let soon = w.soon { s += " \(soon)." } else if w.rain >= 60 { s += " Nimm einen Schirm mit." }
        if w.low <= 0 { s += " Es kann glatt sein." }
        return s
    }
    private static func agenda(_ i: RadioInput, _ size: Int) -> String? {
        guard let events = i.events else { return nil }
        var s = events.isEmpty ? "Im Kalender steht heute nichts." : "\(events.count == 1 ? "Ein Termin" : "\(events.count) Termine") heute."
        s += events.prefix([2, 5, 8][size]).map { e in " " + (e.clock.map { "\($0) Uhr: " } ?? "Ganztägig: ") + clean(e.title) + "." }.joined()
        let more = events.count - [2, 5, 8][size]
        if more > 0 { s += " Und \(more == 1 ? "einer mehr" : "\(more) weitere")." }
        if !i.tasks.isEmpty {
            let shown = i.tasks.prefix([1, 3, 5][size]).map(clean)
            s += " Offen \(i.tasks.count == 1 ? "ist" : "sind") noch: \(Schedule.list(Array(shown)))."
        }
        return s
    }
    private static func mail(_ i: RadioInput, _ size: Int) -> String? {
        guard let mails = i.mails else { return nil }
        var s = mails.isEmpty ? "Keine neue Post." : mails.count == 1 ? "Eine neue Mail." : "\(mails.count) neue Mails."
        if size > 0 { s += mails.prefix(size == 1 ? 2 : 4).map { " \(clean($0.from)): \(clean($0.subject))." }.joined() }
        if !i.waiting.isEmpty { s += " Auf eine Antwort \(i.waiting.count == 1 ? "wartet" : "warten") \(Schedule.list(i.waiting.prefix(3).map(clean)))." }
        return s
    }
    /// Überschrift und bei längeren Sendungen ein Satz dazu. Die Quelle wird genannt, der Artikel nicht vorgelesen.
    private static func news(_ kind: RadioPart.Kind, _ items: [NewsItem], _ size: Int) -> RadioPart? {
        guard !items.isEmpty else { return nil }
        var s = kind == .news ? "Die Nachrichten." : "Aus Augsburg und der Region.", last = ""
        for i in items {
            if i.source != last { s += " \(i.source) meldet:"; last = i.source }
            s += " " + sentence(clean(i.title))
            if size > 0, let extra = firstSentence(i.summary) { s += " " + extra }
        }
        return RadioPart(kind, s, sources: items.map { .init(title: "\($0.source): \($0.title)", url: $0.link) })
    }
    private static func closing(_ i: RadioInput) -> String {
        i.bite <= 2 ? "Das war Radio Slimely. Ich wünsche dir einen guten Tag." : i.bite <= 7 ? pick(["Das war Radio Slimely. Ich gehe wieder ans Gerät, du an die Arbeit.", "Radio Slimely, Ende. Der Tag gehört dir, mach was damit."], i.date)
            : pick(["Das war Radio Slimely. Jetzt hoch mit dir, das Sofa hat genug gelitten.", "Radio Slimely, Ende. Weniger Ausreden, mehr Tag."], i.date)
    }

    static func clean(_ s: String) -> String { s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).replacingOccurrences(of: #"^(?i:(?:re|aw|fwd?|wg): )+"#, with: "", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " .")) }
    static func sentence(_ s: String) -> String { s.last.map { "?!".contains($0) } ?? false ? s : s + "." }
    /// Höchstens 200 Zeichen. Ist der erste Satz länger, fällt er weg, statt mittendrin zu enden.
    static func firstSentence(_ text: String) -> String? {
        guard let m = text.firstMatch(#"^(.{25,200}?[^\d\s.][.!?])(?:\s+["„A-ZÄÖÜ]|$)"#)?[1], m.firstMatch(#"\b(?:Dr|Prof|bzw|ca|Nr|St|Str|u\.a|z\.B)\.$"#) == nil else { return nil }
        return m
    }

    // MARK: Moderation durch die KI

    /// Diese Abschnitte darf die KI umformulieren. Nachrichten bleiben, wie die Quelle sie meldet.
    public static let rewritable: Set<RadioPart.Kind> = [.opening, .weather, .agenda, .mail, .closing]

    /// Liest „## wetter“-Blöcke. Was fehlt, zu lang ist oder Zahlen erfindet, behält den festen Satz.
    public static func merge(_ answer: String, into parts: [RadioPart]) -> [RadioPart] {
        var found: [String: String] = [:], key: String?
        for line in answer.split(whereSeparator: \.isNewline) {
            if let k = String(line).firstMatch(#"^\s*#+\s*(\w+)\s*:?\s*$"#)?[1] { key = k.lowercased(); continue }
            if let key { found[key, default: ""] += (found[key] == nil ? "" : " ") + line.trimmingCharacters(in: .whitespaces) }
        }
        return parts.map { p in
            guard rewritable.contains(p.kind), let raw = found[p.kind.rawValue] else { return p }
            let text = raw.replacingOccurrences(of: #"[*_`#<>]"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
            let known = Set(p.text.allMatches(#"\d+"#).compactMap { $0[0] }), said = Set(text.allMatches(#"\d+"#).compactMap { $0[0] })
            guard text.count > 10, text.count < p.text.count * 2 + 160, said.isSubset(of: known), text.firstMatch(#"https?:|www\."#) == nil else { return p }
            // Termine und Uhrzeiten dürfen beim Umschreiben auch nicht verloren gehen
            if p.kind == .agenda, !known.isSubset(of: said) { return p }
            var new = p; new.text = text
            return new
        }
    }
}
