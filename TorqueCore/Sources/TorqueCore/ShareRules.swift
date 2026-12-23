import Foundation

public enum SharedKind: String, Codable, Sendable { case text, link, image, pdf }
public enum ShareAction: String, Codable, CaseIterable, Sendable { case summarize, event, task, remember, translate, file, ask }

/// Was aus einer anderen App kam. `text` ist fremder Inhalt und nie eine Anweisung.
public struct SharedItem: Codable, Equatable, Sendable {
    public var kind: SharedKind
    public var text: String          // Text, erkannter Text oder Adresse
    public var title: String         // Seitentitel oder Dateiname
    public init(kind: SharedKind, text: String, title: String = "") { self.kind = kind; self.text = text; self.title = title }
}
public struct ShareIdea: Equatable, Sendable, Identifiable {
    public var action: ShareAction, label: String, note: String
    public var id: String { action.rawValue }
}

/// Vorschläge für geteilte Inhalte, passendster zuerst. Ohne KI, damit die Erweiterung sofort antwortet.
public enum ShareRules {
    public static func ideas(for item: SharedItem, now: Date, calendar: Calendar = .current) -> [ShareIdea] {
        let body = item.kind == .link ? item.title : item.text
        let words = body.split { !$0.isLetter && !$0.isNumber }.count
        let when = words > 0 && words < 400 ? GermanWhen.find(in: body, now: now, calendar: calendar) : nil
        let ahead = when.flatMap { !$0.past && $0.start >= calendar.startOfDay(for: now) && ($0.hasDay || $0.hasTime) ? $0 : nil }
        let verdict = item.kind == .text && words <= 40 && words > 0 ? QuickSort.sort(body, now: now, calendar: calendar).kind : nil
        let foreign = isForeign(body)

        var points: [ShareAction: Int]
        switch item.kind {
        case .text: points = [.summarize: words > 90 ? 7 : words > 40 ? 3 : 0, .task: 3, .remember: 3, .ask: 2, .event: 0, .translate: 0]
        case .link: points = [.summarize: 6, .task: 5, .remember: 3, .ask: 2, .event: 0, .translate: 0]
        case .image: points = [.file: words > 25 ? 7 : 4, .ask: 5, .event: 0, .task: words > 0 ? 2 : 0, .remember: words > 0 ? 2 : 0, .summarize: words > 60 ? 6 : 0, .translate: 0]
        case .pdf: points = [.file: 8, .summarize: 7, .ask: 4, .task: 2, .event: 0, .translate: 0]
        }
        if ahead?.hasTime == true { points[.event] = 9 } else if ahead != nil { points[.event] = 5 }
        if foreign { points[.translate] = 8 }
        switch verdict { case .task: points[.task, default: 0] += 4; case .event where ahead != nil: points[.event, default: 0] += 2; case .memory: points[.remember, default: 0] += 5; default: break }
        if ahead?.deadline == true { points[.task, default: 0] += 7 }

        let order = ShareAction.allCases
        return points.filter { $0.value > 0 }
            .sorted { ($0.value, -(order.firstIndex(of: $0.key) ?? 0)) > ($1.value, -(order.firstIndex(of: $1.key) ?? 0)) }
            .prefix(5).map { idea($0.key, item, ahead, calendar) }
    }

    private static func idea(_ a: ShareAction, _ item: SharedItem, _ when: When?, _ cal: Calendar) -> ShareIdea {
        switch a {
        case .summarize: ShareIdea(action: a, label: "Zusammenfassen", note: item.kind == .link ? "Ich lese die Seite, du liest drei Sätze" : "Drei Sätze statt alles")
        case .event: ShareIdea(action: a, label: "Termin daraus", note: when.map { stamp($0, cal) } ?? "")
        case .task: ShareIdea(action: a, label: item.kind == .link ? "Später lesen" : "Als Aufgabe", note: when.flatMap { $0.deadline ? "bis " + stamp($0, cal) : nil } ?? "Kommt in deine Erinnerungen")
        case .remember: ShareIdea(action: a, label: "Merken", note: "Landet im Gedächtnis")
        case .translate: ShareIdea(action: a, label: "Übersetzen", note: "Ins Deutsche")
        case .file: ShareIdea(action: a, label: "Ablegen", note: item.kind == .pdf ? "Zu den Dokumenten, mit Fristen und Beträgen" : "Als Scan zu den Dokumenten")
        case .ask: ShareIdea(action: a, label: "Etwas dazu fragen", note: "Öffnet den Chat")
        }
    }
    /// „Fr 25.12., 18:00“
    static func stamp(_ w: When, _ calendar: Calendar) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = calendar.timeZone
        let c = cal.dateComponents([.weekday, .day, .month, .hour, .minute], from: w.start)
        let day = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"][(c.weekday ?? 1) - 1] + " \(c.day ?? 0).\(c.month ?? 0)."
        return w.hasTime ? day + String(format: ", %d:%02d", c.hour ?? 0, c.minute ?? 0) : day
    }

    /// Grobe Spracherkennung über Funktionswörter. Im Zweifel deutsch.
    static func isForeign(_ text: String) -> Bool {
        let words = text.lowercased().split { !$0.isLetter }.prefix(300)
        guard words.count >= 5 else { return false }
        let german: Set<Substring> = ["der", "die", "das", "und", "ist", "ich", "nicht", "ein", "eine", "zu", "mit", "für", "auf", "von", "im", "den", "dem", "wir", "sie", "es", "auch", "wird", "sind", "bei", "am", "um", "bis"]
        let other: Set<Substring> = ["the", "and", "is", "of", "to", "in", "you", "for", "with", "that", "this", "are", "on", "your", "we", "be", "it", "le", "la", "les", "et", "est", "une", "des", "pour", "que", "il", "di", "che", "per", "non",
                                     "el", "los", "y", "con", "para", "una", "del", "ve", "bir", "bu", "için", "nie", "jest", "się", "na", "do"]
        let g = words.filter(german.contains).count, o = words.filter { other.contains($0) && !german.contains($0) }.count
        let script = text.unicodeScalars.filter { $0.properties.isAlphabetic && $0.value > 0x24F }.count
        return script * 2 > text.unicodeScalars.filter { $0.properties.isAlphabetic }.count || o >= 2 && o > g * 2
    }
}

/// Adressen, mit denen Widgets und Teilen-Menü die App öffnen: torque://…
public enum TorqueLink: Equatable, Sendable {
    case open(String)                          // Name eines Bereichs
    case note, talk, listen, journal
    case shared(SharedItem, ShareAction)       // Inhalt steckt in der Adresse
    case pasted(SharedKind, ShareAction)       // Inhalt liegt in der Zwischenablage
    case inbox                                 // Inhalt liegt im gemeinsamen Ordner

    /// Darüber geht der Inhalt über die Zwischenablage.
    public static let limit = 12_000

    public var url: URL? {
        var c = URLComponents(); c.scheme = "torque"
        func q(_ items: [String: String]) { c.queryItems = items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        switch self {
        case .open(let m): c.host = "open"; c.path = "/" + m
        case .note: c.host = "note"
        case .talk: c.host = "talk"
        case .listen: c.host = "listen"
        case .journal: c.host = "journal"
        case .inbox: c.host = "inbox"
        case .shared(let i, let a): c.host = "share"; q(["a": a.rawValue, "k": i.kind.rawValue, "t": i.title, "x": i.text])
        case .pasted(let k, let a): c.host = "pasted"; q(["a": a.rawValue, "k": k.rawValue])
        }
        // „+“ bliebe sonst stehen und käme bei manchen Lesern als Leerzeichen an
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url
    }
    /// nil für alles Unbekannte, auch für torque://auth.
    public init?(_ url: URL) {
        guard url.scheme?.lowercased() == "torque", let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        func v(_ n: String) -> String { c.queryItems?.first { $0.name == n }?.value ?? "" }
        switch c.host?.lowercased() {
        case "open": self = .open(String(c.path.dropFirst()))
        case "note": self = .note
        case "talk": self = .talk
        case "listen": self = .listen
        case "journal": self = .journal
        case "inbox": self = .inbox
        case "share":
            guard let k = SharedKind(rawValue: v("k")), k == .text || k == .link, let a = ShareAction(rawValue: v("a")), !v("x").isEmpty, v("x").count <= Self.limit else { return nil }
            self = .shared(SharedItem(kind: k, text: v("x"), title: String(v("t").prefix(200))), a)
        case "pasted":
            guard let k = SharedKind(rawValue: v("k")), let a = ShareAction(rawValue: v("a")) else { return nil }
            self = .pasted(k, a)
        default: return nil
        }
    }
}
