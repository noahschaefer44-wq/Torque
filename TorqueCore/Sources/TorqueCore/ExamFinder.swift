import Foundation

/// Termin, für den sich Lernen lohnt.
public struct Exam: Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var start: Date
    /// Passender Stapel. nil heißt: Der Nutzer muss zuordnen.
    public var deck: UUID?
    public init(id: String, title: String, start: Date, deck: UUID? = nil) { self.id = id; self.title = title; self.start = start; self.deck = deck }
}

/// Erkennt Prüfungen im Kalender nach festen Regeln. Lieber einmal zu wenig als eine Mitteilung zur TÜV-Prüfung.
public enum ExamFinder {
    /// Fächer und wie sie im Kalender stehen
    private static let subjects: [[String]] = [
        ["mathe", "mathematik", "analysis", "stochastik"], ["deutsch"], ["englisch", "english"], ["französisch"], ["spanisch"], ["italienisch"], ["latein"], ["physik"], ["chemie"], ["biologie", "bio"], ["informatik"],
        ["geschichte"], ["geografie", "geographie", "erdkunde", "geo"], ["sozialkunde", "politik", "pug", "wiso", "sowi", "gesellschaft"], ["wirtschaft", "bwl", "vwl", "wbl"], ["recht", "wirtschaftsrecht"],
        ["rechnungswesen", "buchführung", "rewe", "buchhaltung", "bwr"], ["religion", "ethik"], ["musik"], ["kunst"], ["philosophie"], ["psychologie"], ["mietrecht"], ["steuerrecht", "steuern"], ["immobilienwirtschaft", "immobilien"],
        ["vokabeln", "vokabel"], ["grammatik"], ["theorie"], ["anatomie"], ["statistik"],
    ]
    private static let subjectOf: [String: Int] = Dictionary(subjects.enumerated().flatMap { i, list in list.map { (MemoryText.key($0), i) } }, uniquingKeysWith: { a, _ in a })

    /// Der Termin dreht sich um die Prüfung, ist sie aber nicht selbst
    private static let around = "lernen|lerngruppe|vorbereit|nachhilfe|anmeld|besprech|ruckgabe|herausgabe|ergebnis|korrektur|korrigier|einsicht|abgesagt|entfallt|fallt aus|verschoben|feier|noten|repetitorium|uben fur|wiederholung fur"
    /// Prüfungen, für die niemand Karten lernt
    private static let technical = "\\btuv|\\bdekra|\\bhu\\b|\\bau\\b|heizung|aufzug|rauch|feuer|brand|spielplatz|leiter|\\buvv|\\bdguv|kasse|rechnung(?!swesen)|betriebspruf|steuerpruf|wartung|anlage|legionell|trinkwasser|wasser|abnahme|dach|gerat|elektro|e-check|fahrzeug|\\bkfz|\\bauto|"
        + "\\bakten|abrechnung|vertrag|beleg|konto|daten|sicherheitspruf|blitzschutz|statik|bonitat|qualitat|lufting|luftung|\\bgas|kamin|schornstein|corona|covid|schnelltest|sehtest|hortest|bluttest|allergie|schwangerschaft|belastung|\\bdna|drogen|\\bpcr|arzt|praxis|klinik|labor|"
        + "software|server|\\bapp\\b|wlan|drucker|kamera|probefahrt|produkt|material|penetration|druckpruf|dichtheit|objekt|wohnung|begehung"
    private static let examHead = "(?:abschluss|zwischen|ihk-?|hwk-?|gesellen|meister|fach|abitur|abi|theorie|nach|aufnahme|schul|semester|modul|zertifikats?|sprach|fuhrerschein|mundliche |schriftliche |probe|eignungs|abschlu(?:ss|ß))"

    public static func isExam(_ title: String) -> Bool { kind(title) != nil }

    private enum Sure { case yes, needsTopic }
    private static func kind(_ raw: String) -> Sure? {
        let t = MemoryText.key(raw)
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if has(around) { return nil }
        // In „Klausur Mietvertrag“ geht es um den Stoff, deshalb sperren technische Wörter nur die mehrdeutigen Begriffe
        if has("(?:klausur(?:en)?|schulaufgabe(?:n)?|kurzarbeit(?:en)?|stegreifaufgabe)\\b") { return has("klausur(?:tagung|en? stellen|en? drucken)") ? nil : .yes }
        if has("\\b\(examHead)(?:prufung(?:en)?)\\b(?!-)") { return has("\\btuv|fahrzeug|\\bkfz") ? nil : .yes }
        guard !has(technical) else { return nil }
        if has("\\bprufung(?:en)?\\b(?!-)") { return .yes }
        // Fach davor, etwa Englischprüfung oder Vokabeltest
        if let m = t.firstMatch(of: #/\b(\p{L}+?)s?-?(prufung|test)\b(?!-)/#), subjectOf[String(m.1)] != nil { return .yes }
        if has("(?<!-)\\btest\\b(?!-)") { return .needsTopic }
        // „Ex“ heißt in Bayern Stegreifaufgabe, meistens aber etwas anderes
        if raw.range(of: "(?<![\\p{L}-])Ex(?![\\p{L}-])", options: .regularExpression) != nil, !has("\\b(?:mein|meine|meiner|meinem|der|die|vom|von|treffen|freund|freundin|frau|mann)\\b") { return .needsTopic }
        return nil
    }

    /// Prüfungen, die noch kommen, früheste zuerst. `chosen`: Zuordnungen des Nutzers, Schlüssel ist die Kennung des Termins, nil heißt „keine Prüfung“.
    public static func exams(in events: [(id: String, title: String, start: Date)], decks: [CardDeck], chosen: [String: UUID?] = [:], now: Date) -> [Exam] {
        events.filter { $0.start > now }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }.compactMap { e in
            if let own = chosen[e.id] {
                guard let own else { return nil }
                return Exam(id: e.id, title: e.title, start: e.start, deck: decks.contains { $0.id == own } ? own : nil)
            }
            guard let kind = kind(e.title) else { return nil }
            let deck = match(e.title, decks)
            if kind == .needsTopic, deck == nil, topics(e.title).subjects.isEmpty, topics(e.title).field == nil { return nil }
            return Exam(id: e.id, title: e.title, start: e.start, deck: deck)
        }
    }

    private static func topics(_ title: String) -> (subjects: Set<Int>, words: Set<String>, field: String?) {
        let key = MemoryText.key(title)
        // LF 5, LF5 und Lernfeld 5 sind dasselbe
        let field = key.firstMatch(of: #/\b(?:lf|lernfeld)\s*(\d{1,2})\b/#).map { String($0.1) }
        let bare = key.replacingOccurrences(of: "\\b(?:lf|lernfeld)\\s*\\d{1,2}\\b", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "(prufung(?:en)?|klausur(?:en)?|schulaufgabe|kurzarbeit|stegreifaufgabe|test)\\b", with: " ", options: .regularExpression)
        let raw = bare.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let found = Set(raw.compactMap { subjectOf[$0] ?? ($0.hasSuffix("s") ? subjectOf[String($0.dropLast())] : nil) })
        let dull: Set<String> = Set(["ex", "raum", "uhr", "berufsschule", "schule", "ihk", "abschluss", "zwischen", "teil", "erste", "zweite", "mundliche", "schriftliche", "karten", "kapitel", "stapel", "mitschrift", "aufnahme", "scan"].flatMap { MemoryText.terms($0) })
        return (found, Set(MemoryText.terms(bare)).filter { !dull.contains($0) && !$0.allSatisfy(\.isNumber) }, field)
    }

    static func match(_ title: String, _ decks: [CardDeck]) -> UUID? {
        let want = topics(title)
        let scored = decks.map { d -> (id: UUID, score: Double) in
            let have = topics(d.title + " " + d.source)
            // Verschiedene Lernfelder schließen sich aus
            if let a = want.field, let b = have.field { return (d.id, a == b ? 5 : 0) }
            var score = Double(want.subjects.intersection(have.subjects).count) * 3
            for w in want.words { score += 2 * (have.words.map { MemoryText.similarity(w, $0) }.max() ?? 0) }
            return (d.id, score)
        }.filter { $0.score >= 1.2 }.sorted { $0.score > $1.score }
        guard let best = scored.first else { return nil }
        // Zwei gleich gute Stapel: nicht raten
        return scored.count > 1 && scored[1].score == best.score ? nil : best.id
    }

    /// Eine Woche, drei Tage und einen Tag vorher um 17 Uhr.
    public static func reminders(for exam: Exam, now: Date, calendar: Calendar = .current) -> [(at: Date, daysLeft: Int)] {
        [7, 3, 1].compactMap { days in
            guard let day = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: exam.start)),
                  let at = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: day), at > now else { return nil }
            return (at, days)
        }
    }
}
