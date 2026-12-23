import Foundation

public struct PlaceWish: Equatable, Sendable {
    public var place: String, task: String
    public var leaving = false      // beim Verlassen statt beim Ankommen
    public var always = false       // jedes Mal statt einmal
}

/// Liest „erinner mich beim Edeka an Milch“.
public enum PlacePhrase {
    public static func parse(_ text: String) -> PlaceWish? {
        let t = text.precomposedStringWithCanonicalMapping.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
        guard t.count < 240, !t.hasSuffix("?") else { return nil }
        let always = t.firstMatch(#"\b(jedes mal|jedesmal|immer),?\b"#) != nil
        let s = t.replacingOccurrences(of: #"\b(?:jedes mal|jedesmal|immer),? "#, with: "", options: [.regularExpression, .caseInsensitive])
        let ask = #"(?:bitte )?erinner(?:e|t)? mich(?: bitte)?"#, near = #"(beim|bei der|bei den|bei|am|an der|im|in der|in den|in|auf dem|auf der|vor dem|zu hause|zuhause|daheim)"#
        let about = #"(?:daran,? |an |ans |dass ich |zu )"#
        let arrive = #"(?:ankomme|bin|eintreffe|da bin|vorbeikomme|vorbeifahre|vorbeigehe|vorbei komme|komme|gehe|fahre)"#

        // wenn ich die Arbeit verlasse, erinner mich an …
        let leave = #"(?:wenn|sobald) ich (?:(?:von |vom |aus dem |aus der )?(.+?)) (?:verlasse|weggehe|losgehe|wegfahre|losfahre|gehe)"#
        if let w = pair(s, "^\(leave),? \(ask) (.+)$", place: 1, task: 2) ?? pair(s, "^\(ask),? \(leave),? (.+)$", place: 1, task: 2) ?? pair(s, "^\(ask) (\(about).+?),? \(leave)$", place: 2, task: 1) {
            return clean(place: w.0, task: w.1, leaving: true, always: always)
        }
        let come = #"(?:wenn|sobald) ich (?:(?:wieder )?(?:\#(near)|zum|zur|nach|den|die|das) ?)?(.*?) ?\#(arrive)"#
        for (pattern, near, place, task) in [
            ("^\(come),? \(ask) (.+)$", 1, 2, 3), ("^\(ask),? \(come),? (.+)$", 1, 2, 3), ("^\(ask) (\(about).+?),? \(come)$", 2, 3, 1),
            // erinner mich beim Edeka an Milch
            ("^\(ask) \(near) ?(.*?) (\(about).+)$", 1, 2, 3), ("^\(near) ?(.*?) \(ask) (.+)$", 1, 2, 3), ("^\(ask) (\(about).+) \(near) ?(.*)$", 2, 3, 1),
        ] {
            guard let m = s.firstMatch(pattern), let what = m[task] else { continue }
            let word = m[near]?.lowercased() ?? "", home = ["zu hause", "zuhause", "daheim"].contains(word)
            if let w = clean(place: home ? "Zuhause" : m[place] ?? "", task: what, leaving: false, always: always) { return w }
        }
        return nil
    }

    private static func pair(_ s: String, _ pattern: String, place: Int, task: Int) -> (String, String)? {
        guard let m = s.firstMatch(pattern), let a = m[place], let b = m[task] else { return nil }
        return (a, b)
    }

    private static func clean(place raw: String, task what: String, leaving: Bool, always: Bool) -> PlaceWish? {
        let trim = CharacterSet(charactersIn: " ,.;:")
        var place = raw.trimmingCharacters(in: trim).replacingOccurrences(of: #"^(?:der|die|das|den|dem|meine[mnr]?|mein|zu|von) "#, with: "", options: [.regularExpression, .caseInsensitive])
        if place.range(of: #"^(?:zu ?hause|daheim|hause|haus|heim|wohnung)$"#, options: [.regularExpression, .caseInsensitive]) != nil { place = "Zuhause" }
        let task = what.trimmingCharacters(in: trim).replacingOccurrences(of: #"^(?:daran,? (?:dass ich )?|an (?:die |das |den |meine[nr]? )?|ans |dass ich |zu )"#, with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: trim)
        guard place.count > 1, place.count < 60, !task.isEmpty, !isTime(place) else { return nil }
        return PlaceWish(place: place, task: task.prefix(1).uppercased() + task.dropFirst(), leaving: leaving, always: always)
    }

    /// „am Freitag“, „in zwei Stunden“, „im Sommer“ sind Zeiten und keine Orte.
    private static func isTime(_ s: String) -> Bool {
        s.range(of: #"^(?:(?:\w+ )?(?:montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonnabend|sonntag)\w*|(?:nächsten? |kommenden? )?(?:morgen|früh|vormittag|mittag|nachmittag|abend|nacht|wochenende|woche|monat|jahr|tag\w*)|januar|februar|märz|april|mai|juni|juli|august|september|oktober|november|dezember|frühling|frühjahr|sommer|herbst|winter|heiligabend|weihnachten|silvester|ostern|(?:\d+|einer?|einem|zwei|drei|vier|fünf|sechs|sieben|acht|neun|zehn|zwanzig|dreißig|paar|ein paar|halben) .*(?:minuten?|stunden?|tag\w*|wochen?|monat\w*|jahr\w*)|\d.*|(?:nächster|letzter) .*)(?: (?:um|gegen|ab|früh|abend) .*)?$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
