import Foundation

/// Vorhersage für einen Tag, wie sie Open-Meteo liefert.
public struct ForecastDay: Codable, Equatable, Hashable, Sendable {
    public var date: Date
    public var low: Double, high: Double
    public var code: Int
    public var rain: Int?          // Wahrscheinlichkeit für Niederschlag in Prozent
    public var snow: Double        // Neuschnee in cm
    public init(date: Date, low: Double, high: Double, code: Int, rain: Int?, snow: Double) { self.date = date; self.low = low; self.high = high; self.code = code; self.rain = rain; self.snow = snow }
}

public enum Forecast {
    /// Für `daily` in der Anfrage, zusammen mit `forecast_days=10`
    public static let fields = "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,snowfall_sum"

    public static func decode(_ data: Data, calendar: Calendar = .current) -> [ForecastDay] {
        struct Raw: Decodable { struct Daily: Decodable { var time: [String]; var weather_code: [Int?]; var temperature_2m_max: [Double?]; var temperature_2m_min: [Double?]; var precipitation_probability_max: [Int?]?; var snowfall_sum: [Double?]? }; var daily: Daily }
        guard let d = (try? JSONDecoder().decode(Raw.self, from: data))?.daily else { return [] }
        func at<T>(_ list: [T?]?, _ i: Int) -> T? { list.flatMap { $0.indices.contains(i) ? $0[i] : nil } }
        return d.time.enumerated().compactMap { i, day in
            let p = day.split(separator: "-").compactMap { Int($0) }
            guard p.count == 3, let date = calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2])), let high = at(d.temperature_2m_max, i), let low = at(d.temperature_2m_min, i), let code = at(d.weather_code, i) else { return nil }
            return ForecastDay(date: date, low: low, high: high, code: code, rain: at(d.precipitation_probability_max, i), snow: at(d.snowfall_sum, i) ?? 0)
        }
    }

    private static let short = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"], long = ["sonntag", "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag"]
    private static func label(_ d: ForecastDay, _ cal: Calendar) -> String { let c = cal.dateComponents([.weekday, .day, .month], from: d.date); return "\(short[(c.weekday ?? 1) - 1]) \(c.day ?? 0).\(c.month ?? 0)." }
    private static func line(_ d: ForecastDay) -> String {
        var text = "\(Int(d.low.rounded())) bis \(Int(d.high.rounded())) Grad, \(WeatherCode.describe(d.code, isDay: true).text)"
        if let rain = d.rain { text += ", Niederschlag \(rain) %" }
        if d.snow >= 0.1 { text += ", Neuschnee \(QuickFacts.text((d.snow * 10).rounded() / 10)) cm" }
        return text
    }

    /// Eine Zeile je Tag für den Datenblock, etwa 60 Zeichen.
    public static func prompt(_ days: [ForecastDay], now: Date, calendar: Calendar = .current) -> String {
        let list = days.filter { $0.date >= calendar.startOfDay(for: now) }.prefix(10)
        return list.isEmpty ? "" : "Wetter der nächsten Tage:\n" + list.map { "\(label($0, calendar)) \(line($0))" }.joined(separator: "\n")
    }

    /// Direkte Antwort auf Wetterfragen. nil, wenn es nicht nur ums Wetter geht oder die Daten fehlen.
    public static func answer(_ question: String, days: [ForecastDay], place: String, now: Date, calendar cal: Calendar = .current) -> String? {
        let q = question.lowercased()
        func has(_ p: String) -> Bool { q.range(of: p, options: .regularExpression) != nil }
        guard question.count <= 120, has("\\bwetter\\b|vorhersage|regne[nt]|\\bregen\\b|schnei|schnee|wie (warm|kalt)|temperatur"), !has("diagramm|mail|termin|schreib|warum|wieso|erklär|training|anziehen|gestern|\\bletzte|\\bin [a-zäöü]{3,}\\b(?<!in den)(?<!in der)(?<!in zwei)(?<!in drei)") else { return nil }
        let today = cal.startOfDay(for: now), coming = days.filter { $0.date >= today }
        guard let last = coming.last else { return nil }
        func plus(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today) ?? today }
        var wanted: [Date] = []
        if has("weihnacht|heilig ?abend|feiertag") {
            let year = cal.component(.year, from: now)
            let eve = [year, year + 1].compactMap { cal.date(from: DateComponents(year: $0, month: 12, day: 24)) }.first { (cal.date(byAdding: .day, value: 2, to: $0) ?? $0) >= today }
            wanted = (0..<3).compactMap { n in eve.flatMap { cal.date(byAdding: .day, value: n, to: $0) } }.filter { $0 >= today }
            if has("heilig ?abend") { wanted = Array(wanted.prefix(1)) }
        } else if has("silvester") { wanted = [cal.date(from: DateComponents(year: cal.component(.year, from: now), month: 12, day: 31))].compactMap { $0 } }
        else if has("übermorgen") { wanted = [plus(2)] } else if has("\\bmorgen\\b") { wanted = [plus(1)] } else if has("heute|jetzt|gerade|abend") { wanted = [today] }
        else if has("wochenende") { wanted = (0..<8).map(plus).filter { [1, 7].contains(cal.component(.weekday, from: $0)) }; wanted = Array(wanted.prefix(cal.component(.weekday, from: today) == 1 ? 1 : 2)) }
        else if let i = long.firstIndex(where: { q.contains($0) }) { wanted = Array((0..<7).map(plus).filter { cal.component(.weekday, from: $0) == i + 1 }) }
        else { wanted = has("tage|woche") ? coming.prefix(7).map(\.date) : (0..<3).map(plus) }

        let hits = wanted.compactMap { day in coming.first { cal.isDate($0.date, inSameDayAs: day) } }
        let spot = place.isEmpty ? "" : " in \(place)"
        guard !hits.isEmpty else { return "So weit reicht die Vorhersage nicht. Sie geht bis \(label(last, cal)) Frag kurz vorher noch mal." }
        var text = ""
        if has("schnei|schnee") {
            let white = hits.filter { $0.snow >= 0.1 || [71, 73, 75, 77, 85, 86].contains($0.code) }
            text = white.isEmpty ? "Schnee ist\(spot) nicht vorhergesagt." : "Ja, Schnee ist\(spot) vorhergesagt: \(white.map { label($0, cal) }.joined(separator: " "))"
        } else if has("regne|regen") {
            let wet = hits.filter { ($0.rain ?? 0) >= 50 || (51...67).contains($0.code) || (80...82).contains($0.code) || $0.code >= 95 }
            text = wet.isEmpty ? "Regen ist\(spot) eher nicht zu erwarten." : "Ja, Regen ist\(spot) wahrscheinlich: \(wet.map { label($0, cal) }.joined(separator: " "))"
        } else { text = "Das Wetter\(spot):" }
        text += "\n" + hits.map { "\(label($0, cal)) \(line($0))" }.joined(separator: "\n")
        if hits.count < wanted.count { text += "\nWeiter reicht die Vorhersage noch nicht." }
        return text
    }
}

/// Ehrliche Auskunft über die App aus ihrem wirklichen Zustand.
public enum AppHelp {
    public struct State: Sendable {
        public var mailConnected: Bool, calendar: Bool, webSearch: Bool, images: Bool, online: Bool
        public init(mailConnected: Bool, calendar: Bool, webSearch: Bool, images: Bool, online: Bool) { self.mailConnected = mailConnected; self.calendar = calendar; self.webSearch = webSearch; self.images = images; self.online = online }
    }
    public static let mailSteps = "Öffne die Post, tippe auf „Gmail“ oder „iCloud“ und dann auf „App-Passwort erstellen“. Bei Gmail muss vorher die Bestätigung in zwei Schritten an sein. Das App-Passwort trägst du mit deiner Adresse ein. Dein normales Passwort brauche ich nicht."

    public static func answer(_ question: String, _ s: State) -> String? {
        let q = question.lowercased().replacingOccurrences(of: "e-mail", with: "email").replacingOccurrences(of: "[?!.]", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        func has(_ p: String) -> Bool { q.range(of: p, options: .regularExpression) != nil }
        guard q.count <= 70 else { return nil }
        let mail = "(meine |die |auch |mir |auch meine )*(e?mails?|post|postfach|gmail|nachrichten)"
        if has("^(kannst|darfst|könntest) du \(mail)( von mir)?( auch)? (lesen|sehen|ansehen|anschauen|checken|abrufen)$|^hast du zugriff auf \(mail)$|^siehst du \(mail)$") {
            return s.mailConnected ? "Ja, dein Postfach ist verbunden. Ich lese die neuesten Mails, fasse sie zusammen und entwerfe Antworten. Abschicken musst du selbst. Frag zum Beispiel: Was ist neu in meiner Post?"
                : "Noch nicht, es ist kein Postfach verbunden. " + mailSteps
        }
        if has("^(wie|wo) (kann ich |verbinde ich |richte ich )\(mail)( verbinden| einrichten| ein)?$|^\(mail) (verbinden|einrichten)$") { return s.mailConnected ? "Dein Postfach ist schon verbunden. Ein weiteres kannst du in der Post dazunehmen." : mailSteps }
        if has("^(kannst|darfst|könntest) du (auch )?(e?mails?|nachrichten) (senden|verschicken|abschicken|schreiben|beantworten)$") {
            return "Entwerfen ja, abschicken nein. Auf „Senden“ tippst immer du." + (s.mailConnected ? "" : " Dafür muss erst ein Postfach verbunden sein. " + mailSteps)
        }
        if has("^(kannst|darfst) du (meinen |in meinen |auf meinen )?(kalender|termine|meine termine)( auch)? (lesen|sehen|ansehen|zugreifen|eintragen)$|^hast du zugriff auf (meinen kalender|meine termine)$") {
            return s.calendar ? "Ja. Ich sehe die nächsten 14 Tage und trage Termine ein. Sag zum Beispiel: Trag morgen 9 Uhr Zahnarzt ein." : "Noch nicht, mir fehlt die Erlaubnis. Schalte sie in den iOS-Einstellungen unter Timely bei Kalender ein."
        }
        if has("(dark ?mode|dunkel ?modus|dunkles design|helles design|hell und dunkel)"), has("^(wie|wo|kann ich|kann man)") {
            return "Sag einfach „Mach den Dark Mode an“ oder „aus“. Von Hand geht es über die drei Punkte bei Heute, ganz oben unter Aussehen."
        }
        guard has("^(was|wobei|womit) kannst du( alles| so| mir| für mich| eigentlich| alles für mich)*( machen| tun| helfen)?$|^(hilfe|wer bist du|was bist du|was geht hier|welche funktionen hast du)$") else { return nil }
        var can = ["Fragen beantworten und rechnen", "Aufgaben, Streaks und Logbuch führen", "die App bedienen, etwa „Mach den Dark Mode an“ oder „Weck mich um sieben“"]
        if s.calendar { can.append("Termine lesen und eintragen") }
        if s.mailConnected { can.append("Post zusammenfassen und Antworten entwerfen") }
        if s.images { can.append("Bilder ansehen") }
        if s.webSearch && s.online { can.append("im Netz nachschlagen") }
        var off: [String] = []
        if !s.mailConnected { off.append("dein Postfach ist nicht verbunden") }
        if !s.calendar { off.append("der Kalender ist nicht freigegeben") }
        if !s.images { off.append("für Bilder fehlt ein Modell") }
        if !s.online { off.append("gerade ist kein Netz da") }
        var text = "Ich bin Slimely. Das geht gerade: \(can.joined(separator: ", "))."
        if !off.isEmpty { text += " Was fehlt: \(off.joined(separator: ", "))." }
        if !s.mailConnected { text += " Frag „Kannst du meine Mails lesen?“, dann erkläre ich dir das Verbinden." }
        return text
    }
}
