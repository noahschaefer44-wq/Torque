import Foundation

public struct WikiPage: Equatable, Sendable { public var title: String; public var text: String; public var url: String }

/// Anfrage und Antwort der MediaWiki-API (TextExtracts) für die deutsche Wikipedia.
public enum Wikipedia {
    public static func request(_ title: String) -> URL? {
        var c = URLComponents(string: "https://de.wikipedia.org/w/api.php")
        c?.queryItems = ["action": "query", "prop": "extracts|info", "explaintext": "1", "exsectionformat": "plain", "inprop": "url",
                         "redirects": "1", "format": "json", "formatversion": "2", "titles": title]
            .sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // Ein Plus im Titel gälte sonst als Leerzeichen.
        let query = c?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        c?.percentEncodedQuery = query
        return c?.url
    }

    /// nil, wenn es den Artikel nicht gibt oder er leer ist.
    public static func page(from data: Data) -> WikiPage? {
        struct Answer: Decodable {
            struct Query: Decodable { var pages: [Page] }
            struct Page: Decodable { var title: String; var extract: String?; var fullurl: String? }
            var query: Query?
        }
        guard let p = (try? JSONDecoder().decode(Answer.self, from: data))?.query?.pages.first,
              let raw = p.extract, let url = p.fullurl, url.hasPrefix("https://de.wikipedia.org/") else { return nil }
        let text = raw.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : WikiPage(title: p.title, text: text, url: url)
    }

    public static let essentials = [
        "Erste Hilfe", "Herz-Lungen-Wiederbelebung", "Stabile Seitenlage", "Automatisierter Externer Defibrillator", "Schock (Medizin)", "Blutung", "Verband (Medizin)",
        "Verbrennung (Medizin)", "Unterkühlung", "Hitzschlag", "Dehydratation (Medizin)", "Vergiftung", "Kohlenstoffmonoxidvergiftung", "Schlaganfall", "Herzinfarkt",
        "Knochenbruch", "Zecken", "Notruf", "Trinkwasser", "Trinkwasseraufbereitung", "Stromausfall", "Notvorrat", "Katastrophenschutz",
        "Hochwasser", "Sturm", "Gewitter", "Blitz", "Lawine", "Waldbrand", "Brandbekämpfung", "Feuerlöscher", "Wetter", "Wolke",
        "Kompass", "Himmelsrichtung", "Polarstern", "Alpines Notsignal", "Lagerfeuer", "Knoten (Knüpfen)", "Giftpflanze",
    ]
}
