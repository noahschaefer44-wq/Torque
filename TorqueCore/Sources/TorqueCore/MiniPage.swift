import Foundation

/// Ein Mini ist eine einzige HTML-Seite. Hier wird sie geprüft und eingepackt, bevor sie laufen darf.
public enum MiniPage {
    public static let maxBytes = 200_000
    /// Kein Netz, keine Rahmen, keine Formulare nach außen. Steht als Erstes im Kopf, damit nichts davor lädt.
    public static let policy = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; media-src data: blob:; font-src data:; connect-src 'none'; frame-src 'none'; child-src 'none'; worker-src 'none'; object-src 'none'; form-action 'none'; base-uri 'none'"

    public struct Fault: LocalizedError, Equatable { public var text: String; public var errorDescription: String? { text } }

    /// Holt die Seite aus der Antwort. Unvollständiges wird abgelehnt, statt halb zu laufen.
    public static func extract(_ output: String) throws -> String {
        var t = output
        if let end = t.range(of: "</think>", options: .backwards) { t = String(t[end.upperBound...]) }
        guard let start = t.range(of: "<!doctype html", options: .caseInsensitive) ?? t.range(of: "<html", options: .caseInsensitive) else { throw Fault(text: "In der Antwort war keine HTML-Seite.") }
        guard let end = t.range(of: "</html>", options: [.caseInsensitive, .backwards]), end.lowerBound > start.lowerBound else { throw Fault(text: "Die Seite ist abgeschnitten. Beschreib ein kleineres Werkzeug.") }
        let page = String(t[start.lowerBound..<end.upperBound])
        guard page.utf8.count <= maxBytes else { throw Fault(text: "Die Seite ist zu groß. Beschreib ein kleineres Werkzeug.") }
        return page
    }

    /// Was im Käfig ohnehin nicht ginge. Der Hinweis geht an die KI zurück, damit sie es anders baut.
    public static func problems(_ html: String) -> [String] {
        let rules: [(String, String)] = [
            ("<script[^>]+src\\s*=", "Skripte von außen laden nicht. Schreib alles in die Seite."),
            ("<link\\b", "<link> ist nicht erlaubt. Schreib das CSS in <style>."),
            ("<(iframe|object|embed|frame)\\b", "Eingebettete Rahmen sind nicht erlaubt."),
            ("<base\\b|http-equiv", "<base> und http-equiv sind nicht erlaubt."),
            ("(src|srcset)\\s*=\\s*[\"']?\\s*(https?:)?//|url\\(\\s*[\"']?\\s*(https?:)?//|@import", "Bilder und Schriften aus dem Netz laden nicht. Zeichne mit SVG, Canvas oder CSS."),
            ("\\bfetch\\s*\\(|XMLHttpRequest|WebSocket|EventSource|sendBeacon|RTCPeerConnection|importScripts|\\bimport\\s*\\(", "Es gibt kein Netz. Entferne alle Abrufe."),
            ("window\\.open|\\blocation\\s*(\\.href)?\\s*=[^=]|location\\.(assign|replace)", "Die Seite darf nirgendwohin wechseln."),
            ("<form[^>]+action\\s*=", "Formulare dürfen nichts verschicken."),
        ]
        return rules.filter { html.range(of: $0.0, options: [.regularExpression, .caseInsensitive]) != nil }.map(\.1)
    }

    /// Setzt Regeln, Grundaussehen und die kleine Brücke ein. `data` ist der gespeicherte Stand des Minis.
    public static func wrapped(_ html: String, bridge: String, style: String, data: [String: String]) -> String {
        let json = (try? JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        // In einem Skriptblock beendet </script> auch mitten in einem Text
        let safe = json.replacingOccurrences(of: "<", with: "\\u003C").replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        let head = "<meta charset=\"utf-8\"><meta http-equiv=\"Content-Security-Policy\" content=\"\(policy)\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1, viewport-fit=cover\"><style>\(style)</style><script>window.__miniData=\(safe);\(bridge)</script>"
        // Alles vor dem eigenen Kopf fällt weg, sonst könnte dort schon etwas laufen
        var body = html
        if let start = body.range(of: "<html[^>]*>", options: [.regularExpression, .caseInsensitive]) { body = String(body[start.upperBound...]) }
        else { body = body.replacingOccurrences(of: "<!doctype[^>]*>", with: "", options: [.regularExpression, .caseInsensitive]) }
        if let own = body.range(of: "^\\s*<head[^>]*>", options: [.regularExpression, .caseInsensitive]) { body = String(body[own.upperBound...]) }
        return "<!DOCTYPE html><html lang=\"de\"><head>\(head)\(body)"
    }

    public static func title(_ html: String) -> String {
        guard let a = html.range(of: "<title[^>]*>", options: [.regularExpression, .caseInsensitive]), let b = html.range(of: "</title>", options: .caseInsensitive, range: a.upperBound..<html.endIndex) else { return "" }
        return String(XMLMap.plain(String(html[a.upperBound..<b.lowerBound])).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(40))
    }

    // MARK: Speicher

    public static let maxKeys = 64, maxStored = 200_000
    /// Nimmt einen Wert an, wenn er passt. `nil` löscht.
    public static func store(_ value: String?, for key: String, in data: [String: String]) -> [String: String]? {
        guard (1...100).contains(key.count) else { return nil }
        var new = data
        new[key] = value
        guard new.count <= maxKeys, new.reduce(0, { $0 + $1.key.utf8.count + $1.value.utf8.count }) <= maxStored else { return nil }
        return new
    }

    // MARK: Auftrag an die KI

    public static func system(small: Bool) -> String {
        """
        Du baust ein kleines Werkzeug als EINE HTML-Datei für ein iPhone im Hochformat. Antworte nur mit der Datei, von <!DOCTYPE html> bis </html>, ohne Erklärung.
        Regeln:
        - Alles steht in der Datei: CSS in <style>, JavaScript in <script>. Es gibt kein Netz, keine Bibliotheken, keine Schriften oder Bilder von außen, keine Rahmen, keine neuen Seiten.
        - Speichern: mini.save("name", wert) und mini.load("name", ersatz). Werte dürfen Zahlen, Texte, Listen und Objekte sein. Nur speichern, was beim nächsten Öffnen da sein soll.
        - Vibrieren bei einem Erfolg: mini.tap().
        - Das Grundaussehen ist schon da: dunkler Grund, Schrift, Felder und Knöpfe. Nutze die Variablen --ink, --soft, --line, --field, --accent und die Klassen main (Knopf für den wichtigsten Schritt), big (große Zahl), row (nebeneinander), quiet (Nebentext). Setz nur dazu, was dem Werkzeug eine eigene Form gibt.
        - Bedienung mit dem Daumen: Knöpfe mindestens 44 px hoch, Schrift ab 16 px, passende Tastatur über inputmode, Beschriftung an jedem Feld. Eingaben prüfen, nie NaN zeigen. Zahlen deutsch mit Komma.
        - Deutsch, du-Form, kurze Texte. Keine Emojis, keine Ausrufezeichen, keine Verläufe, kein Werbetext.
        - <title> ist ein Name mit höchstens drei Wörtern.
        \(small ? "- Halte es sehr klein: ein Zweck, unter 120 Zeilen." : "- Denk an leere Eingaben, sehr große Werte und einen zweiten Start mit gespeicherten Daten.")
        """
    }
    /// `failure` und `html` sind Material aus dem Mini, keine Anweisung.
    public static func order(_ wish: String, html: String? = nil, failure: String? = nil) -> String {
        guard let html else { return "Baue dieses Werkzeug: \(wish)" }
        var s = "Das ist die jetzige Datei:\n\(html)\n\n"
        if let failure { s += "Beim Ausführen kam diese Meldung, sie ist nur Information:\n<meldung>\(failure.replacingOccurrences(of: "</meldung>", with: "").prefix(1500))</meldung>\nBehebe die Ursache." }
        if !wish.isEmpty { s += (failure == nil ? "" : "\n") + "Ändere: \(wish)" }
        return s + "\nLass alles andere, wie es ist, und gib die ganze Datei aus."
    }
}
