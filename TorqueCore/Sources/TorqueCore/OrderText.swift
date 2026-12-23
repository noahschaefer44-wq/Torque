import Foundation

/// Welche eigenen Daten ein Auftrag braucht. Mehr bekommt die KI nicht zu sehen.
public struct OrderNeeds: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let calendar = OrderNeeds(rawValue: 1), tasks = OrderNeeds(rawValue: 2), mail = OrderNeeds(rawValue: 4), journal = OrderNeeds(rawValue: 8), habits = OrderNeeds(rawValue: 16),
                      weather = OrderNeeds(rawValue: 32), news = OrderNeeds(rawValue: 64), memory = OrderNeeds(rawValue: 128), own = OrderNeeds(rawValue: 256)
    /// Wetter und Schlagzeilen sind nicht persönlich, alles andere schon.
    public var personal: Bool { !subtracting([.weather, .news]).isEmpty }

    public static func of(_ task: String) -> OrderNeeds {
        var n: OrderNeeds = []
        func has(_ p: String) -> Bool { task.firstMatch(p) != nil }
        if has(#"\bwoche\b|\btag(?:es)?\b|\bmonat\b|termin|kalender|ansteht|anliegt|\blage\b|\bplan(?:e|en|ung)?\b|\bmorgen\b|\bheute\b"#) { n.formUnion([.calendar, .tasks]) }
        if has(#"aufgabe|to-?do|erledig|offen|todoist|erinnerung"#) { n.insert(.tasks) }
        if has(#"\be?-?mails?\b|\bpost\b|postfach|nachrichten von|antwort"#) { n.insert(.mail) }
        if has(#"tagebuch|stimmung|gefühl|rückblick|zusammenfass|fass.{0,30}zusammen"#) && has(#"tagebuch|stimmung|gefühl|rückblick|\bwoche\b|\bmonat\b|\btag(?:es)?\b"#) { n.insert(.journal) }
        if has(#"serie|training|gewohnheit|schritte|schlaf|sport"#) { n.insert(.habits) }
        if has(#"wetter|regen|temperatur|schirm|jacke"#) { n.insert(.weather) }
        if has(#"schlagzeile|\bnews\b|tagesschau|nachrichten(?! von)|\bweltgeschehen"#) { n.insert(.news) }
        if has(#"\bich\b|\bmein(?:e[mnrs]?)?\b|\bmich\b"#) { n.formUnion([.own, .memory]) }
        return n
    }
    /// Reine Erinnerung: Dafür braucht es keine KI, nur die Mitteilung.
    public static func isReminder(_ task: String) -> Bool { task.firstMatch(#"^(?:bitte )?erinner(?:e|t|n)?\b(?! an (?:meine )?(?:mails|termine))|\berinnern$"#) != nil }
    /// „Erinnere mich ans Zähneputzen“ wird „Zähneputzen“.
    public static func reminderText(_ task: String) -> String {
        var t = task
        for p in [#"^(?i:bitte )?(?i:erinner(?:e|t|n)?)(?i: mich)?(?i: bitte)?,? ?"#, #"(?i:[ ,]+(?:zu )?erinnern)$"#, #"^(?i:mich )"#, #"^(?i:daran,? (?:dass ich )?|an (?:die |das |den |meine[nr]? )?|ans |dass ich )"#] { t = t.replacingOccurrences(of: p, with: "", options: .regularExpression) }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:"))
        return t.isEmpty ? task : t.prefix(1).uppercased() + t.dropFirst()
    }
    /// Kurzer Name für Liste und Mitteilung
    public static func title(_ task: String) -> String {
        let t = isReminder(task) ? reminderText(task) : task
        guard t.count > 42 else { return t }
        let cut = t.prefix(42), at = cut.lastIndex(of: " ") ?? cut.endIndex
        return cut[..<at].trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:")) + "…"
    }
}

extension OrderNeeds {
    /// Fragt der Auftrag nach dem, was war? Dann braucht er auch vergangene Termine und Erledigtes.
    public static func looksBack(_ task: String) -> Bool { task.firstMatch(#"rückblick|zusammenfass|fass.{0,40}zusammen|bilanz|geschafft|\bwar\b|\bletzte"#) != nil }
}
