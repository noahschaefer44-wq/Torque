import Foundation

public enum PlanArea: String, Codable, CaseIterable, Sendable { case haut, gym, haus, bett, arbeit, familie, log
    public var name: String { switch self { case .haut: "Pflege"; case .gym: "Sport"; case .haus: "Alltag"; case .bett: "Schlaf"; case .arbeit: "Arbeit und Schule"; case .familie: "Familie und Freunde"; case .log: "Logbuch" } }
    /// Bereich nach dem Bild, damit neue Einträge von selbst die richtige Farbe haben.
    public static func of(picture: String?) -> PlanArea {
        switch picture ?? "" {
        case "hantel", "laufen", "schwimmen", "rad", "fussball", "klettern", "yoga", "tennis", "wandern", "ski", "reiten", "stiefel": .gym
        case "tube", "zahnarzt", "zahnbuerste", "arzt", "tablette", "dusche", "friseur", "puls", "waage", "impfung", "brille", "massage", "spenden": .haut
        case "bett", "mond", "wecker": .bett
        case "laptop", "schule", "lernen", "stift", "gespraech", "code", "amt": .arbeit
        case "familie", "freunde", "kuchen", "geschenk", "party", "bier", "kino", "herz", "kind", "tisch": .familie
        case "tagebuch": .log
        default: .haus
        }
    }
}

/// Wiederholung: Wochentage (1 = Montag … 7 = Sonntag), alle n Wochen ab dem Beginn.
public struct PlanRule: Codable, Hashable, Sendable {
    public var weekdays: [Int], every: Int, until: String?
    public init(weekdays: Set<Int>, every: Int = 1, until: String? = nil) { self.weekdays = weekdays.sorted(); self.every = max(1, every); self.until = until }
}

/// Ein Eintrag im eigenen Plan. Termin, Aufgabe oder ein Tag, an dem man woanders schläft.
public struct PlanItem: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case event, task, away }
    public var id: UUID, title: String, kind: Kind
    public var start: Date, minutes: Int, hasTime: Bool, allDay: Bool
    public var place: String, rule: PlanRule?
    public var skipped: [String], done: [String]      // Tage (yyyy-MM-dd)
    public var picture: String?, drawing: String?, area: PlanArea?
    public var pack: [String], packed: [String]       // Packliste, abgehakt für den nächsten Termin
    public var origin: String?                        // woher übernommen, gegen doppelte Einträge
    public init(id: UUID = UUID(), title: String, kind: Kind, start: Date, minutes: Int = 60, hasTime: Bool = true, allDay: Bool = false, place: String = "", rule: PlanRule? = nil, origin: String? = nil) {
        self.id = id; self.title = title; self.kind = kind; self.start = start; self.minutes = minutes; self.hasTime = hasTime; self.allDay = allDay; self.place = place; self.rule = rule
        skipped = []; done = []; picture = PictureBook.match(title); drawing = nil; area = nil; pack = []; packed = []; self.origin = origin
    }
    public var color: PlanArea { area ?? (kind == .away ? .familie : PlanArea.of(picture: picture)) }
}

/// Ein Vorkommen an einem bestimmten Tag.
public struct PlanHit: Identifiable, Hashable, Sendable {
    public var item: PlanItem, day: String, start: Date, end: Date
    public init(item: PlanItem, day: String, start: Date, end: Date) { self.item = item; self.day = day; self.start = start; self.end = end }
    public var id: String { "plan.\(item.id.uuidString).\(day)" }
    public var isDone: Bool { item.done.contains(day) }
    /// Kennung wieder zerlegen
    public static func parse(_ id: String) -> (item: UUID, day: String)? {
        let p = id.components(separatedBy: "."); guard p.count == 3, p[0] == "plan", let u = UUID(uuidString: p[1]) else { return nil }
        return (u, p[2])
    }
}

public enum PlanLogic {
    /// Alle Vorkommen zwischen zwei Tagen, jeweils einschließlich, nach Zeit sortiert.
    public static func hits(_ items: [PlanItem], from: Date, days: Int, calendar cal: Calendar = .current) -> [PlanHit] {
        let first = cal.startOfDay(for: from)
        var out: [PlanHit] = []
        for item in items {
            for n in 0..<max(0, days) {
                guard let day = cal.date(byAdding: .day, value: n, to: first), let hit = hit(item, on: day, calendar: cal) else { continue }
                out.append(hit)
            }
        }
        return out.sorted { ($0.start, $0.item.title) < ($1.start, $1.item.title) }
    }
    public static func hit(_ item: PlanItem, on day: Date, calendar cal: Calendar = .current) -> PlanHit? {
        let day = cal.startOfDay(for: day), key = HabitLogic.key(day, zone: cal.timeZone), begin = cal.startOfDay(for: item.start)
        guard !item.skipped.contains(key) else { return nil }
        if let r = item.rule {
            guard day >= begin, r.until.map({ key <= $0 }) ?? true, r.weekdays.contains(HabitLogic.weekday(day, zone: cal.timeZone)) else { return nil }
            // Wochen ab dem Montag der ersten Woche, damit Samstag und Sonntag zusammenbleiben
            func monday(_ d: Date) -> Date { cal.date(byAdding: .day, value: 1 - HabitLogic.weekday(d, zone: cal.timeZone), to: d) ?? d }
            let weeks = Int((monday(day).timeIntervalSince(monday(begin)) / 604_800).rounded())
            guard weeks % r.every == 0 else { return nil }
        } else {
            // Mehrtägiges steht an jedem Tag
            let last = item.allDay && item.minutes > 1440 ? cal.date(byAdding: .day, value: item.minutes / 1440 - 1, to: begin) ?? begin : begin
            guard day >= begin, day <= last else { return nil }
        }
        let t = cal.dateComponents([.hour, .minute], from: item.start)
        let start = item.allDay || !item.hasTime ? day : cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: 0, of: day) ?? day
        let end = item.allDay ? cal.date(byAdding: .day, value: 1, to: day) ?? day : start.addingTimeInterval(Double(max(0, item.minutes)) * 60)
        return PlanHit(item: item, day: key, start: start, end: end)
    }
    /// Offene Aufgaben: ohne Wiederholung bleibt Liegengebliebenes stehen, mit Wiederholung zählt nur heute und danach.
    public static func open(_ items: [PlanItem], now: Date, ahead: Int = 14, calendar cal: Calendar = .current) -> [PlanHit] {
        let today = cal.startOfDay(for: now)
        return items.filter { $0.kind == .task }.compactMap { item -> PlanHit? in
            if item.rule != nil {
                for n in 0..<max(8, ahead) { if let d = cal.date(byAdding: .day, value: n, to: today), let h = hit(item, on: d, calendar: cal), !h.isDone { return h } }
                return nil
            }
            guard item.done.isEmpty else { return nil }
            let day = cal.startOfDay(for: item.start)
            return PlanHit(item: item, day: HabitLogic.key(day, zone: cal.timeZone), start: item.hasTime ? item.start : day, end: item.start)
        }.sorted { ($0.start, $0.item.title) < ($1.start, $1.item.title) }
    }

    /// Der Abend vor einem Tag woanders: was morgen losgeht und was eingepackt werden muss.
    public static func packing(_ items: [PlanItem], now: Date, calendar cal: Calendar = .current) -> PlanHit? {
        guard let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) else { return nil }
        return items.filter { $0.kind == .away }.compactMap { item in
            // Nur am ersten Abend: gestern Abend war man noch nicht dort
            hit(item, on: now, calendar: cal) == nil ? hit(item, on: tomorrow, calendar: cal) : nil
        }.first
    }

    // MARK: Übernehmen

    public struct Seen: Sendable { public var id: String, title: String, start: Date, end: Date, allDay: Bool, place: String
        public init(id: String, title: String, start: Date, end: Date, allDay: Bool, place: String) { self.id = id; self.title = title; self.start = start; self.end = end; self.allDay = allDay; self.place = place } }
    static func norm(_ t: String) -> String { t.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ") }

    /// Macht aus vielen Einzelterminen Einträge mit Wiederholung und lässt weg, was schon da ist oder doppelt vorkommt.
    public static func adopt(_ found: [Seen], tasks: [Seen], known: [PlanItem], streaks: [String], calendar cal: Calendar = .current) -> [PlanItem] {
        var out: [PlanItem] = [], taken = Set(known.compactMap(\.origin)), names = Set(streaks.map(norm))
        func slot(_ s: Seen) -> String { let t = cal.dateComponents([.hour, .minute], from: s.start); return "\(norm(s.title))|\(s.allDay ? "ganz" : "\(t.hour ?? 0):\(t.minute ?? 0)")" }
        let have = Set(known.map { i in "\(norm(i.title))|\(HabitLogic.key(i.start, zone: cal.timeZone))" })
        for (list, kind) in [(found, PlanItem.Kind.event), (tasks, .task)] {
            for (key, group) in Dictionary(grouping: list, by: slot).sorted(by: { $0.key < $1.key }) {
                let g = group.sorted { $0.start < $1.start }; guard let first = g.first else { continue }
                let origin = "\(kind.rawValue)|\(key)"
                // Dieselbe Sache als Termin und als Aufgabe zählt einmal
                guard !names.contains(norm(first.title)), !taken.contains(origin), !taken.contains("event|\(key)"), !have.contains("\(norm(first.title))|\(HabitLogic.key(first.start, zone: cal.timeZone))") else { continue }
                let days = Set(g.map { HabitLogic.weekday($0.start, zone: cal.timeZone) }), length = Int(first.end.timeIntervalSince(first.start) / 60)
                var item = PlanItem(title: first.title, kind: kind, start: first.start, minutes: max(0, length), hasTime: !first.allDay, allDay: first.allDay && kind == .event, place: first.place, origin: origin)
                let span = (g.last?.start.timeIntervalSince(first.start) ?? 0) / 86_400
                if g.count >= 3, span >= 7 {
                    let weeks = Set(g.map { cal.component(.weekOfYear, from: $0.start) }).count, expected = Int((span / 7).rounded(.down)) + 1
                    item.rule = PlanRule(weekdays: days, every: weeks * 2 <= expected + 1 && weeks > 1 ? 2 : 1)
                    out.append(item)
                } else {
                    for s in g { var one = item; one.id = UUID(); one.start = s.start; one.origin = origin + "|" + HabitLogic.key(s.start, zone: cal.timeZone); out.append(one) }
                }
                taken.insert(origin); names.insert("")
            }
        }
        return out
    }
}

extension PlanLogic {
    /// Wochentage aus der Wiederholung von Todoist, deutsch oder englisch. nil: monatlich oder unverständlich.
    public static func weekdays(_ rule: String) -> Set<Int>? {
        let r = rule.lowercased(); guard !r.isEmpty else { return nil }
        if r.range(of: #"monat|month|jahr|year|quartal|quarter"#, options: .regularExpression) != nil { return nil }
        var out = Set<Int>()
        let names = [("mo(n|ntag|ntags|nday)?", 1), ("di(e|enstag|enstags)?|tue(s|sday)?", 2), ("mi(t|ttwoch|ttwochs)?|wed(nesday)?", 3), ("do(n|nnerstag|nnerstags)?|thu(r|rs|rsday)?", 4), ("fr(e|eitag|eitags|i|iday)?", 5), ("sa(m|mstag|mstags|t|turday)?", 6), ("so(n|nntag|nntags)?|sun(day)?", 7)]
        for (p, d) in names where r.range(of: "(?<![\\p{L}])(\(p))(?![\\p{L}])", options: .regularExpression) != nil { out.insert(d) }
        if r.range(of: #"werktag|weekday|wochentag|workday"#, options: .regularExpression) != nil { out.formUnion(1...5) }
        if r.range(of: #"wochenende|weekend"#, options: .regularExpression) != nil { out.formUnion([6, 7]) }
        if out.isEmpty, r.range(of: #"tag|day|täglich|daily|morgen|morning|abend|evening|night"#, options: .regularExpression) != nil { out = Set(1...7) }
        return out.isEmpty ? nil : out
    }
    public static func isEverySecondDay(_ rule: String) -> Bool { rule.lowercased().range(of: #"(alle|every|jede[nr]?)\s*(!?\s*)?(2|zwei|zweite[nr]?|other|2nd|2\.)\s*(tag|day)"#, options: .regularExpression) != nil }
}
