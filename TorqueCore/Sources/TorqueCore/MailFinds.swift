import Foundation

/// Etwas Brauchbares aus einer Mail, immer mit der Textstelle.
public struct MailFind: Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case appointment, deadline, parcel, invoice, subscription, code }
    public var kind: Kind, title: String
    public var date: Date?
    public var hasTime = false
    /// false: Jahr oder Wochentag wurde aus dem Eingangsdatum ergänzt.
    public var dateIsWritten = true
    public var amount: String?
    /// Anmeldecode oder Sendungsnummer
    public var code: String?
    public var quote: String
}

/// Feste Regeln für deutsche und englische Mails. Was nicht dasteht, bleibt leer.
public enum MailFinds {
    public static func find(subject: String, text: String, received: Date, calendar: Calendar = .current) -> [MailFind] {
        // Bei Weiterleitungen steht das Wichtige im zitierten Teil.
        let own = MailWaiting.fresh(text), body = own.count < 40 ? text : own
        let mail = Material(subject: subject, parts: DocumentRules.segments(String(body.prefix(20_000))), received: received, calendar: calendar)
        var out: [MailFind] = []
        if let c = code(mail) { out.append(c) }
        if let p = parcel(mail) { out.append(p) }
        let bill = invoice(mail)
        if let bill { out.append(bill) }
        let plan = subscription(mail)
        if let plan { out.append(plan) }
        let used = Set([bill, plan].compactMap { $0?.date })
        out += dated(mail, skipParcels: out.contains { $0.kind == .parcel }).filter { !($0.kind == .deadline && used.contains($0.date ?? .distantPast)) }
        return out
    }

    struct Material {
        var subject: String, parts: [String], received: Date, calendar: Calendar
        var all: [String] { [subject] + parts }
        var today: Date { calendar.startOfDay(for: received) }
    }

    private static func has(_ s: String, _ r: Pattern) -> Bool { s.firstMatch(of: r) != nil }
    private static func rx(_ s: String) -> Pattern { Pattern.cached(s) }
    private static func cut(_ s: String) -> String { String(s.prefix(240)) }

    // MARK: Anmeldecodes

    private static func code(_ m: Material) -> MailFind? {
        let clear = rx(#"(?i)\b(?:(?:bestätigungs|einmal|verifizierungs|verifikations|sicherheits|anmelde|zugangs|login|aktivierungs)-?\s?code|einmalpasswort|(?:verification|security|confirmation|login|log-in|sign-in|access|authentication|one-time)\s(?:code|passcode|password|pin)|passcode|otp|m?tan)\b"#)
        let plain = rx(#"(?i)\b(?:code|pin)\b"#)
        let login = rx(#"(?i)anmeld|einlogg|log ?in|sign(?:ing)? ?in|verif|bestätig|confirm your|zwei-faktor|two-factor|2fa"#)
        let other = rx(#"(?i)rabatt|gutschein|coupon|promo|voucher|discount|% off|fehlercode|error code|postal code|zip code|qr-code|quellcode|source code|abhol"#)
        let context = m.all.contains { has($0, login) }
        for (i, part) in m.all.enumerated() where !has(part, other) {
            let named = part.firstMatch(of: clear)?.range
            guard let cue = named ?? (context ? part.firstMatch(of: plain)?.range : nil) else { continue }
            let after = tokens(String(part[cue.upperBound...])), before = tokens(String(part[..<cue.lowerBound]))
            var hits = Set(after.isEmpty ? before : after), quote = part
            // Der Code steht oft groß in einer eigenen Zeile darunter.
            if hits.isEmpty, i + 1 < m.all.count, m.all[i + 1].count <= 12 { hits = Set(tokens(m.all[i + 1])); quote += " " + m.all[i + 1] }
            // "Code of Conduct 2024" ist kein Anmeldecode.
            if named == nil { hits = hits.filter { !has($0, rx(#"^(?:19|20)\d\d$"#)) } }
            // Zwei Möglichkeiten heißt: nicht raten.
            guard hits.count == 1, let hit = hits.first else { continue }
            return MailFind(kind: .code, title: "Anmeldecode", code: hit, quote: cut(quote))
        }
        return nil
    }

    private static func tokens(_ s: String) -> [String] {
        s.matches(of: rx(#"(?<![\p{L}\d.,:/+#€$=-])(?:[A-Z]{1,2}-\d{4,8}|\d{3}[ -]\d{3}|\d{4,8}|[A-Z0-9]{3,5}-[A-Z0-9]{3,5}|[A-Z0-9]{5,8})(?![\p{L}\d/€$%-]|[.,:]\d|\s?(?:€|EUR|Uhr))"#))
            .map(\.text).filter { t in t.contains(where: \.isNumber) }
    }

    // MARK: Pakete

    private static func parcel(_ m: Material) -> MailFind? {
        let thing = rx(#"(?i)\b(?:paket|päckchen|sendung|lieferung|bestellung|package|parcel|shipment|delivery|order)\b"#)
        let moving = rx(#"(?i)\b(?:wird|kommt|trifft|voraussichtlich\w*|liefertermin|zustelltermin|zustellung|ankunft|lieferdatum|unterwegs|versandt|verschickt|abholbereit|arriv\w+|expected|estimated|out for delivery|on (?:its|the) way|shipped|will be delivered|delivery date|ready for pickup)\b"#)
        let arrival = rx(#"(?i)\b(?:zugestellt|geliefert|zustellung|kommt|trifft|liefertermin|zustelltermin|lieferdatum|lieferung|ankunft|abholbereit|arriv\w+|expected|estimated|deliver\w*)\b"#)
        let done = rx(#"(?i)\bwurde\b.{0,60}\b(?:zugestellt|geliefert|abgegeben)\b|\b(?:has been|was) delivered\b"#)
        guard !m.all.contains(where: { has($0, done) }) else { return nil }
        let carrier = rx(#"(?i)\b(?:dhl|hermes|dpd|gls|ups|fedex|sendungsnummer|sendungsverfolgung|tracking|trackingnummer)\b"#)
        let lines = m.all.filter { has($0, thing) && has($0, moving) }
        guard let first = lines.first, m.all.contains(where: { has($0, carrier) || has($0, rx(#"(?i)paket|parcel|package|shipment|sendung"#)) || has($0, arrival) }) else { return nil }
        var number: String?
        for p in m.all {
            let r = rx(#"(?i)\b(?:sendungsnummer|paketnummer|trackingnummer|tracking (?:number|no\.?|id)|tracking)\b\s*(?:lautet|is)?\s*[:#]?\s*([A-Z0-9]{8,35})\b"#)
            if let hit = p.firstMatch(of: r)?[1], hit.contains(where: \.isNumber) { number = hit; break }
        }
        for p in m.all where has(p, arrival) {
            guard let d = dates(p, m, words: true).first(where: { $0.date >= m.today }) else { continue }
            // Ein Versanddatum ist keine Ankunft.
            if has(p, rx(#"(?i)\b(?:versandt am|verschickt am|shipped on|bestellt am|ordered on|bestelldatum|order date)\b"#)) { continue }
            return MailFind(kind: .parcel, title: "Paket kommt", date: d.date, dateIsWritten: d.written, code: number, quote: cut(p))
        }
        return MailFind(kind: .parcel, title: "Paket unterwegs", code: number, quote: cut(first))
    }

    // MARK: Rechnungen und Abos

    private static let money = rx(#"(?<![\d.,])(?:[€$£]|\b(?:EUR|USD|GBP|CHF))\s?\d{1,3}(?:[.,]?\d{3})*(?:[.,]\d{2})?(?![\d]|[.,]\d)|(?<![\d.,])\d{1,3}(?:[.,]?\d{3})*(?:[.,]\d{2})?\s?(?:€|£|(?:EUR|Euro|USD|GBP|CHF)\b)"#)
    private static func amounts(_ s: String) -> [String] { s.matches(of: money).map(\.text) }
    private static let billWord = rx(#"(?i)\b(?:\p{L}*rechnung|zahlungserinnerung|mahnung|quittung|zahlungsbeleg|invoice|receipt|bill|payment due)\b"#)

    private static func invoice(_ m: Material) -> MailFind? {
        let word = rx(#"(?i)\b(?:rechnung(?:snummer|sbetrag|sdatum)?|\p{L}+rechnung|invoice)\b"#)
        guard has(m.subject, billWord) || m.parts.contains(where: { has($0, word) && !amounts($0).isEmpty }) else { return nil }
        // Je weiter vorn, desto eindeutiger ist die Summe.
        let totals: [Pattern] = [
            rx(#"(?i)zu zahlen|zahlbetrag|offener betrag|amount due|balance due|total due"#),
            rx(#"(?i)rechnungsbetrag|gesamtbetrag|endbetrag|gesamtsumme|grand total|amount paid|total amount"#),
            rx(#"(?i)\b(?:gesamt|summe|total|betrag|amount)\b"#),
        ]
        var find = MailFind(kind: .invoice, title: "Rechnung", quote: cut(m.all.first { has($0, billWord) } ?? m.subject))
        if has(m.subject, rx(#"(?i)mahnung|zahlungserinnerung|overdue|payment reminder"#)) { find.title = "Zahlungserinnerung" }
        search: for r in totals {
            for p in m.parts {
                guard let cue = p.firstMatch(of: r), !has(p, rx(#"(?i)zwischensumme|subtotal"#)), let a = amounts(String(p[cue.range.upperBound...])).first else { continue }
                find.amount = a
                find.quote = cut(p)
                break search
            }
        }
        if find.amount == nil {
            let found = m.all.flatMap { p in amounts(p).map { ($0, p) } }
            if Set(found.map(\.0)).count == 1 { find.amount = found[0].0; find.quote = cut(found[0].1) }
        }
        let due = rx(#"(?i)fällig|zahlbar|zahlungsziel|überweis|begleich|bezahl|zahlung|abgebucht|\bdue\b|pay by"#)
        for p in m.parts where has(p, due) {
            guard let d = deadlines(p, m).first ?? (has(p, rx(#"(?i)abgebucht|fällig am|due on"#)) ? dates(p, m).first : nil) else { continue }
            find.date = d.date
            find.dateIsWritten = d.written
            if !find.quote.contains(p.prefix(200)) { find.quote = cut(find.amount == nil ? p : find.quote + " … " + p) }
            break
        }
        return find
    }

    private static func subscription(_ m: Material) -> MailFind? {
        let thing = rx(#"(?i)\b(?:\p{L}*abo|abos|\p{L}*abonnements?|mitgliedschaft|subscription|membership|free trial|trial|testphase|probemonat|probezeitraum)\b"#)
        let event = rx(#"(?i)verlänger|läuft ab|läuft am|endet|abgebucht|kündig|preis|renew|expires?\b|\bends?\b|charged|billed|price"#)
        let news = rx(#"(?i)newsletter|mailing"#)
        guard let part = m.all.first(where: { has($0, thing) && has($0, event) && !has($0, news) }) else { return nil }
        let sums = amounts(part)
        let day = dates(part, m).filter { $0.date >= m.today }
        let ends = has(part, rx(#"(?i)läuft ab|endet|expires?\b|\bends?\b"#))
        return MailFind(kind: .subscription, title: ends ? "Abo endet" : has(part, rx(#"(?i)verlänger|renew"#)) ? "Abo verlängert sich" : "Abo",
                        date: day.count == 1 ? day[0].date : nil, dateIsWritten: day.count == 1 ? day[0].written : true,
                        amount: Set(sums).count == 1 ? sums[0] : nil, quote: cut(part))
    }

    // MARK: Termine und Fristen

    private static func dated(_ m: Material, skipParcels: Bool) -> [MailFind] {
        let cue = rx(#"(?i)\b(?:\p{L}*termin|treffen|besprechung|besichtigung|begehung|einladung|reservierung|buchung|\p{L}*gespräch|sprechstunde|untersuchung|prüfung|findet|beginnt|flug|appointment|meeting|interview|reservation|booking|webinar|call|event|takes place|starts|scheduled|flight)\b"#)
        let off = rx(#"(?i)abgesagt|entfällt|storniert|cancell?ed|verschoben vom|valid (?:until|through)|gültig bis|gilt bis"#)
        let parcelWord = rx(#"(?i)\b(?:paket|sendung|liefer\w*|zustell\w*|parcel|package|shipment|delivery|delivered)\b"#)
        var out: [MailFind] = [], seen = Set<String>()
        for (i, p) in m.all.enumerated() where !has(p, off) && !(skipParcels && has(p, parcelWord)) {
            let limits = deadlines(p, m)
            for d in limits where d.date >= m.today && seen.insert("f\(d.date)").inserted {
                out.append(MailFind(kind: .deadline, title: deadlineTitle(p), date: d.date, dateIsWritten: d.written, quote: cut(p)))
            }
            // Zeiträume und Verläufe sind kein einzelner Termin.
            guard limits.isEmpty, let d = dates(p, m).first, d.date >= m.today, !has(p, billWord) else { continue }
            var clock = time(p, avoiding: d.range), quote = p
            if clock == nil, i + 1 < m.all.count, i > 0, has(m.all[i + 1], rx(#"(?i)^(?:uhrzeit|zeit|time|beginn|um)\b"#)), let next = time(m.all[i + 1], avoiding: nil) {
                clock = next
                quote += " " + m.all[i + 1]
            }
            guard has(p, cue) || (clock != nil && has(m.subject, cue)) else { continue }
            var date = d.date
            if let clock { date = m.calendar.date(bySettingHour: clock.0, minute: clock.1, second: 0, of: d.date) ?? d.date }
            guard seen.insert("t\(d.date)").inserted else {
                // Betreff ohne Uhrzeit, Text mit: die genauere Angabe gewinnt.
                if clock != nil, let k = out.firstIndex(where: { $0.kind == .appointment && !$0.hasTime && $0.date == d.date }) {
                    out[k].date = date; out[k].hasTime = true; out[k].quote = cut(quote)
                }
                continue
            }
            out.append(MailFind(kind: .appointment, title: m.subject.isEmpty ? "Termin" : m.subject, date: date, hasTime: clock != nil, dateIsWritten: d.written, quote: cut(quote)))
        }
        return Array(out.prefix(12))
    }

    private static func deadlineTitle(_ p: String) -> String {
        if has(p, rx(#"(?i)zahl|überweis|begleich|fällig|\bpay|\bdue\b"#)) { return has(p, rx(#"(?i)zahl|überweis|begleich|\bpay"#)) ? "Zahlung fällig" : "Fällig" }
        if has(p, rx(#"(?i)anmeld|register|rsvp"#)) { return "Anmeldeschluss" }
        if has(p, rx(#"(?i)kündig|cancel"#)) { return "Kündigung" }
        if has(p, rx(#"(?i)antwort|rückmeld|bescheid|reply|respond"#)) { return "Antwort bis" }
        return "Frist"
    }

    /// Daten, vor denen ein Fristwort steht.
    private static func deadlines(_ p: String, _ m: Material) -> [Day] {
        dates(p, m).filter { d in
            let before = String(p[..<d.range.lowerBound])
            // "vom 1.1. bis 31.1." ist ein Zeitraum.
            if has(before, rx(#"(?i)(?:\d\.?|\d{4}|januar|februar|märz|april|mai|juni|juli|august|september|oktober|november|dezember)\s*(?:bis|-|–|until|to)\s*(?:zum\s*)?$"#)) { return false }
            return has(before, rx(#"(?i)\b(?:bis|spätestens|fällig|fälligkeit(?:sdatum)?|frist(?:ende)?|zahlungsziel|(?:abgabe|anmelde|einsende)(?:schluss|frist|termin)|deadline|due(?: date)?|by|until|before|no later than)\b\s*:?\s*(?:(?:ist|is|zum|zu|am|den|dem|der|on|the|spätestens|einschließlich)\s+)*(?:\p{L}+tag|\p{L}+day|mittwoch)?,?\s*(?:(?:den|dem|the)\s+)?$"#))
        }
    }

    // MARK: Datum und Uhrzeit

    private static func number(_ s: String?) -> Int? { s.flatMap { Int($0) } }

    struct Day { var date: Date, written: Bool, range: Range<String.Index> }

    static func dates(_ s: String, _ m: Material, words: Bool = false) -> [Day] {
        var out: [Day] = []
        func add(_ range: Range<String.Index>, _ y: Int?, _ mo: Int, _ d: Int) {
            guard !out.contains(where: { $0.range.overlaps(range) }), let date = make(y, mo, d, m) else { return }
            out.append(Day(date: date, written: y != nil, range: range))
        }
        for h in s.matches(of: rx(#"(?<!\d)(20\d{2})-(\d{2})-(\d{2})(?!\d)"#)) { add(h.range, number(h[1]), number(h[2]) ?? 0, number(h[3]) ?? 0) }
        for h in s.matches(of: rx(#"(?<![\d.,])(\d{1,2})\.\s?(\d{1,2})\.(?:\s?(20\d{2}|\d{2})(?![\d:]|[.,]\d))?"#)) {
            add(h.range, number(h[3]).map { $0 < 100 ? 2000 + $0 : $0 }, number(h[2]) ?? 0, number(h[1]) ?? 0)
        }
        for h in s.matches(of: rx(#"(?i)(?<![\d.,])(\d{1,2})(?:\.|st|nd|rd|th)?\s?(?:of\s)?([a-zäöü]{3,9})\b\.?(?:,?\s?(20\d{2})(?!\d))?"#)) {
            if let mo = month(h[2] ?? "") { add(h.range, number(h[3]), mo, number(h[1]) ?? 0) }
        }
        for h in s.matches(of: rx(#"(?i)\b([a-z]{3,9})\.?\s(\d{1,2})(?:st|nd|rd|th)?(?![\d:]|\.\d)(?:,?\s(20\d{2})(?!\d))?"#)) {
            if let mo = month(h[1] ?? "") { add(h.range, number(h[3]), mo, number(h[2]) ?? 0) }
        }
        // Nur bei Paketen: Dort meinen diese Wörter sicher die Ankunft.
        if words, out.isEmpty {
            for (r, plus) in [(rx(#"\bübermorgen\b"#), 2), (rx(#"(?<!über)\b(?:morgen|tomorrow|Tomorrow)\b"#), 1), (rx(#"\b(?:heute|Heute|today|Today)\b"#), 0)] as [(Pattern, Int)] {
                if let h = s.firstMatch(of: r), let d = m.calendar.date(byAdding: .day, value: plus, to: m.today) { out.append(Day(date: d, written: true, range: h.range)); break }
            }
            let names = ["sonntag", "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag"], english = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
            if out.isEmpty, let h = s.firstMatch(of: rx(#"(?i)\b(?:am|on|by|this)\s+(\p{L}+)\b"#)), let i = names.firstIndex(of: (h[1] ?? "").lowercased()) ?? english.firstIndex(of: (h[1] ?? "").lowercased()) {
                let ahead = (i + 1 - m.calendar.component(.weekday, from: m.today) + 7) % 7
                if let d = m.calendar.date(byAdding: .day, value: ahead == 0 ? 7 : ahead, to: m.today) { out.append(Day(date: d, written: false, range: h.range)) }
            }
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func month(_ w: String) -> Int? {
        let names = [["jan", "january", "januar", "jänner"], ["feb", "february", "februar"], ["mar", "mär", "mrz", "march", "märz", "maerz"], ["apr", "april"], ["may", "mai"],
                     ["jun", "june", "juni"], ["jul", "july", "juli"], ["aug", "august"], ["sep", "sept", "september"], ["oct", "okt", "october", "oktober"],
                     ["nov", "november"], ["dec", "dez", "december", "dezember"]]
        return names.firstIndex { $0.contains(w.lowercased()) }.map { $0 + 1 }
    }

    /// Ohne Jahr gilt der nächste passende Tag, höchstens neun Monate voraus. Sonst lieber nichts.
    private static func make(_ y: Int?, _ mo: Int, _ d: Int, _ m: Material) -> Date? {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = m.calendar.timeZone
        func day(_ y: Int) -> Date? {
            guard (1...12).contains(mo), (1...31).contains(d), let made = c.date(from: DateComponents(year: y, month: mo, day: d)), c.component(.day, from: made) == d else { return nil }
            return made
        }
        if let y { return day(y) }
        let now = c.component(.year, from: m.received)
        guard let next = [now, now + 1].compactMap(day).first(where: { $0 >= m.today }), let end = c.date(byAdding: .month, value: 9, to: m.today), next < end else { return nil }
        return next
    }

    private static func time(_ s: String, avoiding: Range<String.Index>?) -> (Int, Int)? {
        for h in s.matches(of: rx(#"(?i)(?<![\d.,:])(\d{1,2})(?:([.:])(\d{2}))?\s?(uhr|h\b|a\.?m\.?\b|p\.?m\.?\b)?(?![\d]|[.,:]\d)"#)) {
            if let avoiding, avoiding.overlaps(h.range) { continue }
            let unit = h[4]?.lowercased().first
            // "15:30" reicht, "15.30" und "15" brauchen Uhr oder pm.
            guard unit != nil || h[2] == ":", var hour = number(h[1]) else { continue }
            let minute = number(h[3]) ?? 0
            if unit == "p", hour < 12 { hour += 12 }
            if unit == "a", hour == 12 { hour = 0 }
            if (0...23).contains(hour), (0...59).contains(minute) { return (hour, minute) }
        }
        return nil
    }
}

/// NSRegularExpression statt Regex, weil Swifts Regex kein Lookbehind kann.
private final class Pattern: @unchecked Sendable {
    let regex: NSRegularExpression
    private init(_ s: String) { regex = try! NSRegularExpression(pattern: s) }   // feste Muster, durch Tests abgedeckt
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: Pattern] = [:]
    static func cached(_ s: String) -> Pattern {
        lock.lock()
        defer { lock.unlock() }
        if let p = known[s] { return p }
        let p = Pattern(s)
        known[s] = p
        return p
    }
}
private struct Hit {
    var range: Range<String.Index>, groups: [String?]
    var text: String { groups[0] ?? "" }
    subscript(_ i: Int) -> String? { groups[i] }
}
private extension String {
    func matches(of p: Pattern) -> [Hit] { p.regex.matches(in: self, range: NSRange(startIndex..., in: self)).compactMap(hit) }
    func firstMatch(of p: Pattern) -> Hit? { p.regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)).flatMap(hit) }
    private func hit(_ m: NSTextCheckingResult) -> Hit? {
        guard let r = Range(m.range, in: self) else { return nil }
        return Hit(range: r, groups: (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: self).map { String(self[$0]) } })
    }
}
