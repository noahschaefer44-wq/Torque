import Foundation

/// Entscheidet ohne KI, was eine Eingabe will. Schnell und vorhersehbar.
public enum Intent: Equatable, Sendable { case plan, journal, remember, mail, chat }

public enum Router {
    public static func intent(for text: String) -> Intent {
        let t = " " + text.lowercased().replacingOccurrences(of: "[^a-zäöüß0-9: ]", with: " ", options: .regularExpression) + " "
        func has(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        let first = t.split(separator: " ").first.map(String.init) ?? ""
        let asks = ["was", "wann", "wie", "wo", "wer", "warum", "welche", "welcher", "welches", "habe", "hab", "gibt", "steht", "ist"].contains(first)

        if has([" merk dir", " merke dir", " merk es dir"]) { return .remember }
        if !asks, has([" tagebuch", " logbuch"]) { return .journal }
        if has([" trag ", " trage ", " eintragen", " plane ", " plan mir", " plan meinen", " einplanen", " erinner mich", " erinnere mich", " leg einen termin", " neuer termin", " termine: "]) { return .plan }
        if has([" mails ", " mail ", " emails ", " email ", " e mail", " postfach", " gmail"]) { return .mail }
        // „Morgen 9 Uhr Zahnarzt, danach einkaufen“ ohne Befehlswort
        let when = has([" morgen ", " heute ", " übermorgen ", " montag ", " dienstag ", " mittwoch ", " donnerstag ", " freitag ", " samstag ", " sonntag "])
        let clock = t.range(of: " [0-9]{1,2}(:[0-9]{2})?( uhr | )", options: .regularExpression) != nil && has([" uhr ", ":"])
        if !asks, clock, when || has([" termin"]) { return .plan }
        return .chat
    }
}
