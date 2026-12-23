import Foundation

/// Kopfzeilen, die für Antworten, Sortieren und Abbestellen zählen.
public struct MailHeaders: Equatable, Sendable {
    public static let wanted = ["Subject", "From", "To", "Cc", "Reply-To", "Date", "Message-ID", "In-Reply-To", "References", "List-Id",
                                "List-Unsubscribe", "List-Unsubscribe-Post", "Precedence", "Auto-Submitted"]
    public var subject: String, fromName: String, fromAddress: String
    public var to: [String], replyTo: String
    public var messageID: String, parents: [String], references: String
    public var isBulk: Bool
    public var unsubscribe: String, unsubscribePost: String

    public init(_ p: MailPart) {
        let from = p.header("From") ?? "", sender = MailText.addresses(from).first
        subject = MailText.headerSafe(MailText.decodeHeader(p.header("Subject") ?? ""))
        fromAddress = sender?.address.lowercased() ?? ""
        fromName = sender.map { $0.name.isEmpty ? $0.address : $0.name } ?? MailText.headerSafe(MailText.decodeHeader(from))
        to = MailText.addresses(p.header("To") ?? "").map { $0.address.lowercased() }
        replyTo = [p.header("Reply-To"), from].compactMap { $0 }.first { !MailText.addresses($0).isEmpty } ?? ""
        messageID = MailText.messageIDs(p.header("Message-ID") ?? "").first ?? ""
        references = p.header("References") ?? ""
        parents = MailText.messageIDs(references) + MailText.messageIDs(p.header("In-Reply-To") ?? "")
        unsubscribe = p.header("List-Unsubscribe") ?? ""
        unsubscribePost = p.header("List-Unsubscribe-Post") ?? ""
        let auto = (p.header("Auto-Submitted") ?? "no").lowercased(), precedence = (p.header("Precedence") ?? "").lowercased()
        isBulk = !unsubscribe.isEmpty || p.header("List-Id") != nil || !auto.hasPrefix("no") || ["bulk", "list", "junk", "auto_reply"].contains(precedence)
    }
    /// Erste Nachricht der Unterhaltung, soweit bekannt.
    public var conversation: String { parents.first ?? messageID }
}

/// Wartet jemand auf eine Antwort? Im Zweifel nein.
public enum MailWaiting {
    private static let robots = ["noreply", "no-reply", "no_reply", "donotreply", "do-not-reply", "nicht-antworten", "newsletter", "news", "notification", "notifications",
                                 "notify", "alert", "alerts", "mailer-daemon", "postmaster", "bounce", "bounces", "marketing", "promo", "info", "service", "support",
                                 "kundenservice", "kundendienst", "hello", "team", "updates", "billing", "rechnung", "invoice", "shop", "versand", "bestellung", "order", "orders"]

    /// Persönlich, direkt an mich und noch ohne Antwort. Erst dann lohnt der Blick in den Text.
    public static func isCandidate(_ h: MailHeaders, mine: Set<String>, answered: Bool) -> Bool {
        guard !answered, !h.isBulk, !h.fromAddress.isEmpty else { return false }
        let me = Set(mine.map(same))
        guard !me.contains(same(h.fromAddress)), h.to.contains(where: { me.contains(same($0)) }) else { return false }
        let local = String(h.fromAddress.prefix { $0 != "@" })
        if ["noreply", "no-reply", "donotreply", "no_reply"].contains(where: { local.contains($0) }) { return false }
        return !robots.contains(String(local.prefix { $0 != "+" }))
    }

    /// Der Satz, auf den eine Antwort fehlt, als Zitat. nil heißt: niemand wartet.
    public static func question(_ h: MailHeaders, text: String, mine: Set<String>, answered: Bool) -> String? {
        guard isCandidate(h, mine: mine, answered: answered) else { return nil }
        let empty = #/(?i)^(?:(?:noch|weitere|haben sie|hast du|any|more)\s+)*(?:fragen|questions)\s*\?$|^wie geht|^how are you|^na\s*\?|^alles gut|^all good/#
        let request = #/(?i)\b(?:bitte (?:um|gib|geben|melde|antworte|sag|sagen|bestätige)|(?:gib|geben sie|gebt) mir|sag mir|bescheid (?:geben|sagen)|um (?:eine )?(?:kurze )?(?:rückmeldung|antwort)|let me know|please (?:reply|respond|confirm|get back)|looking forward to your (?:reply|answer))\b/#
        for s in DocumentRules.segments(String(fresh(text).prefix(8000))) {
            // Ein Fragezeichen in einer Adresse ist keine Frage.
            let words = s.split(separator: " ").filter { !$0.contains("://") }.joined(separator: " ")
            guard words.contains(where: \.isLetter), words.firstMatch(of: empty) == nil else { continue }
            if words.contains(#/\p{L}["”“»)]?\s?\?/#) || words.contains(request) { return String(s.prefix(240)) }
        }
        return nil
    }

    /// Nur was neu geschrieben wurde: ohne zitierten Verlauf und ohne Signatur.
    public static func fresh(_ text: String) -> String {
        var out: [Substring] = []
        let intro = #/(?i)^(?:am\s.{4,120}\sschrieb.{0,120}|on\s.{4,120}\swrote):?$|^-{2,}\s?(?:original|ursprüngliche|weitergeleitete|forwarded).*$|^_{10,}$/#
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (i, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == "--" || line == "—" { break }
            if line.hasPrefix(">") { continue }
            if line.wholeMatch(of: intro) != nil { break }
            // Lange Einleitungen brechen um: "Am 3. Mai 2027 um 10:00 schrieb\nAlex <a@b.de>:"
            if i + 1 < lines.count, line.contains(#/(?i)^(?:am|on)\s.*\d/#) {
                let joined = line + " " + lines[i + 1].trimmingCharacters(in: .whitespaces)
                if joined.hasSuffix(":"), joined.wholeMatch(of: intro) != nil { break }
            }
            // Outlook: Von: … gefolgt von Gesendet: …
            if line.contains(#/(?i)^(?:von|from):\s/#), i + 1 < lines.count, lines[i + 1].contains(#/(?i)^\s*(?:gesendet|sent|datum|date):/#) { break }
            out.append(raw)
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Gleiche Postfächer trotz Zusatz (+x), Punkten bei Gmail oder googlemail.com.
    static func same(_ address: String) -> String {
        let p = address.lowercased().split(separator: "@", maxSplits: 1).map(String.init)
        guard p.count == 2 else { return address.lowercased() }
        let local = String(p[0].prefix { $0 != "+" })
        guard p[1] == "gmail.com" || p[1] == "googlemail.com" else { return local + "@" + p[1] }
        return local.replacingOccurrences(of: ".", with: "") + "@gmail.com"
    }
}

/// Eine Regel des Nutzers: Absender oder Domain in einen Ordner.
public struct MailRule: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID, sender: String, folder: String
    /// nil, wenn der Absender keine Adresse und keine Domain ist oder der Ordner fehlt.
    public init?(sender: String, folder: String) {
        var s = sender.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("@") { s.removeFirst() }
        let f = MailText.headerSafe(folder)
        guard s.wholeMatch(of: #/(?:[^\s@<>,;]+@)?[a-z0-9-]+(?:\.[a-z0-9-]+)+/#) != nil, !f.isEmpty, f.count <= 100 else { return nil }
        id = UUID(); self.sender = s; self.folder = f
    }
    /// Domains gelten mit Unterdomains, aber nicht für fremde Namen mit gleichem Ende.
    public func matches(_ address: String) -> Bool {
        let a = address.lowercased()
        if sender.contains("@") { return a == sender }
        guard let domain = a.split(separator: "@").last, a.contains("@") else { return false }
        return domain == sender || domain.hasSuffix("." + sender)
    }
    /// Genaue Adresse geht vor Domain, lange Domain vor kurzer.
    public static func first(in rules: [MailRule], for address: String) -> MailRule? {
        rules.filter { $0.matches(address) }.max { ($0.sender.contains("@") ? 1 : 0, $0.sender.count) < ($1.sender.contains("@") ? 1 : 0, $1.sender.count) }
    }
}

public enum MailUnsubscribe: Equatable, Sendable {
    case oneClick(URL)                                    // RFC 8058, ohne Seite
    case mail(to: String, subject: String, body: String)  // als Entwurf zeigen
    case page(URL)                                        // im Browser öffnen

    public static func read(_ h: MailHeaders) -> MailUnsubscribe? {
        let links = h.unsubscribe.matches(of: #/<\s*([^<>]+?)\s*>/#).map { $0.1.filter { !$0.isWhitespace } }
        let web = links.lazy.compactMap { URL(string: $0) }.first(where: isSafe)
        let oneClick = h.unsubscribePost.trimmingCharacters(in: .whitespaces).lowercased() == "list-unsubscribe=one-click"
        if oneClick, let web { return .oneClick(web) }
        if let mail = links.lazy.compactMap(mailto).first { return mail }
        return web.map { .page($0) }
    }

    /// Nur https zu einem öffentlichen Namen. Die Adresse stammt von Fremden und soll nichts im Heimnetz treffen.
    static func isSafe(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port ?? 443 == 443,
              let host = url.host?.lowercased(), host.contains("."), !host.contains(":"), !host.hasSuffix(".") else { return false }
        let last = host.split(separator: ".").last ?? ""
        return !last.allSatisfy(\.isNumber) && !last.hasPrefix("0x") && !["local", "localhost", "internal", "lan", "home", "arpa", "box"].contains(String(last))
    }

    private static func mailto(_ link: String) -> MailUnsubscribe? {
        guard link.lowercased().hasPrefix("mailto:") else { return nil }
        let parts = link.dropFirst(7).split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        guard let to = String(parts[0]).removingPercentEncoding, let address = MailText.addresses(to).first?.address, !to.contains(",") else { return nil }
        var fields: [String: String] = [:]
        for pair in parts.count > 1 ? parts[1].replacingOccurrences(of: "&amp;", with: "&").split(separator: "&") : [] {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { fields[kv[0].lowercased()] = String(kv[1]).removingPercentEncoding }
        }
        // cc und bcc aus dem Link werden absichtlich ignoriert.
        return .mail(to: address, subject: String(MailText.headerSafe(fields["subject"] ?? "unsubscribe").prefix(300)), body: String((fields["body"] ?? "").prefix(1000)))
    }
}
