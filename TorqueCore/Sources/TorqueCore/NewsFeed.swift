import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public struct NewsItem: Codable, Equatable, Hashable, Sendable {
    public var title: String, summary: String, link: String, date: Date?, topics: [String], source: String
}

/// Liest RSS 2.0. Der Volltext (content:encoded) bleibt absichtlich liegen.
public enum NewsFeed {
    public static func items(_ data: Data, source: String) -> [NewsItem] {
        guard data.count < 5_000_000 else { return [] }
        let reader = Reader(source), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        _ = parser.parse()
        return reader.items
    }

    /// Neueste zuerst, jede Meldung einmal, keine älter als `hours`.
    public static func fresh(_ items: [NewsItem], now: Date, hours: Double = 36, about words: [String] = []) -> [NewsItem] {
        var seen = Set<String>()
        return items.filter { i in
            guard let d = i.date, d <= now.addingTimeInterval(3600), now.timeIntervalSince(d) < hours * 3600 else { return false }
            guard words.isEmpty || i.topics.contains(where: { t in words.contains { t.localizedCaseInsensitiveContains($0) } }) else { return false }
            return seen.insert(i.title.lowercased()).inserted
        }.sorted { ($0.date ?? .distantPast, $1.title) > ($1.date ?? .distantPast, $0.title) }
    }

    static func date(_ text: String) -> Date? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines), f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX"] {
            f.dateFormat = format
            if let d = f.date(from: t) { return d }
        }
        return nil
    }

    static func plain(_ html: String, limit: Int) -> String {
        var t = MailText.text(fromHTML: html, truncated: false).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        t = String(String.UnicodeScalarView(t.unicodeScalars.filter { $0.properties.generalCategory != .control && $0.properties.generalCategory != .format }))
        // WordPress hängt „Der Beitrag … erschien zuerst auf …“ an
        t = t.replacingOccurrences(of: #"\s*(?:\[…\]|\[\.\.\.\])?\s*(?:Der Beitrag .{0,300} erschien zuerst auf .*)?$"#, with: "", options: .regularExpression)
        return String(t.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        let source: String
        var items: [NewsItem] = [], text = "", open = false
        var title = "", summary = "", link = "", date = "", topics: [String] = []
        init(_ s: String) { source = s }
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            if name == "item" { open = true; title = ""; summary = ""; link = ""; date = ""; topics = [] }
            text = ""
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if open, text.count < 20_000 { text += string } }
        func parser(_ parser: XMLParser, foundCDATA block: Data) { if open, text.count < 20_000 { text += String(decoding: block, as: UTF8.self) } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard open else { return }
            switch name {
            case "title": title = text
            case "description": summary = text
            case "link": link = text.trimmingCharacters(in: .whitespacesAndNewlines)
            case "pubDate": date = text
            case "category": topics.append(text.trimmingCharacters(in: .whitespacesAndNewlines))
            case "item":
                open = false
                let t = NewsFeed.plain(title, limit: 200)
                if !t.isEmpty, items.count < 100 { items.append(NewsItem(title: t, summary: NewsFeed.plain(summary, limit: 600), link: link, date: NewsFeed.date(date), topics: topics, source: source)) }
            default: break
            }
            text = ""
        }
    }
}
