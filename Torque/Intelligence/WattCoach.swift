import Foundation
import TorqueCore

/// Slimelys Sätze rund um den Körper. Fest geschrieben, damit sie sofort kommen und kein Wert das iPhone verlässt.
/// Gestichelt wird gegen Trödeln und Schlafmangel. Auffällige Werte bleiben sachlich.
enum WattCoach {
    private static func pick(_ list: [String], _ turn: Int) -> String { list[abs(turn) % list.count] }
    /// Höflich, trocken, sarkastisch, derb
    private static func tone(_ bite: Int) -> Int { bite <= 2 ? 0 : bite <= 5 ? 1 : bite <= 7 ? 2 : 3 }

    static func start(_ sport: String, bite: Int, turn: Int) -> String {
        switch tone(bite) {
        case 0: "Los geht's. Ich zähle mit."
        case 1: pick(["Aufnahme läuft. Beweg dich.", "Ich höre deinen Puls. Fang an."], turn)
        case 2: pick(["Du trainierst freiwillig. Ich notiere das Datum.", "Schuhe an und wirklich losgegangen. Respekt."], turn)
        default: pick(["Na los, du fauler Sack. Ich hab nicht ewig Zeit.", "Beweg deinen Hintern, der Puls lügt nicht."], turn)
        }
    }

    static func line(_ cue: CoachCue, bpm: Int, bite: Int, turn: Int) -> String {
        let t = tone(bite)
        switch cue {
        case .tooHigh: return "Dein Puls ist bei \(bpm), über deinem Höchstwert. Mach langsamer. Wird dir schwindlig oder tut die Brust weh, hör auf und hol Hilfe."
        case .lost: return "Ich empfange keinen Puls mehr. Sitzt das Band noch?"
        case .zone(let z):
            let plain = "Zone \(z.rawValue), \(z.name.lowercased()). Puls \(bpm)."
            switch (z, t) {
            case (.rest, 0), (_, 0): return z == .rest ? "Du bist unter Zone eins. Puls \(bpm)." : plain
            case (.rest, 1): return "Puls \(bpm). Das zählt als Pause."
            case (.rest, 2): return "Puls \(bpm). So sitzen andere auf dem Sofa."
            case (.rest, _): return "Puls \(bpm). Bist du eingeschlafen, du Pfeife?"
            case (.peak, _): return plain + " Das hält keiner lange."
            case (.hard, 3...): return plain + " Na also, geht doch."
            default: return plain
            }
        case .push(let z):
            let low = z.name.lowercased()
            switch t {
            case 0: return "Etwas schneller, dann bist du wieder in Zone \(z.rawValue)."
            case 1: return pick(["Du wolltest \(low). Das hier ist weniger.", "Puls \(bpm). Leg etwas drauf."], turn)
            case 2: return pick(["Puls \(bpm). Du wolltest \(low), nicht spazieren.", "Da hinten überholt dich gleich eine Einkaufstüte.", "Ich will nicht drängeln. Doch, will ich. Schneller."], turn)
            default: return pick(["Puls \(bpm)? Meine Oma atmet beim Stricken schwerer. Gib Gas.", "Schneller, du lahme Ente. \(z.name) war deine Idee.", "Verdammt, beweg dich. Hinsetzen kannst du zu Hause."], turn)
            }
        case .ease(let z):
            switch t {
            case 0: return "Ein wenig langsamer. Zone \(z.rawValue) reicht heute."
            case 1: return pick(["Zu schnell für heute. Nimm Tempo raus.", "Puls \(bpm). Geplant war weniger."], turn)
            case 2: return pick(["Schön, dass du angeben willst. Geplant war \(z.name.lowercased()).", "Puls \(bpm). Dich schaut niemand an, mach langsam."], turn)
            default: return pick(["Langsam, du Held. Morgen jammerst du sonst rum.", "Bremsen, Depp. \(z.name) hast du gesagt."], turn)
            }
        }
    }

    static func verdict(_ t: Training, bite: Int) -> String {
        let facts = "\(t.minutes) \(t.minutes == 1 ? "Minute" : "Minuten"), im Schnitt Puls \(t.average), höchstens \(t.top)."
        guard let hit = t.hit, let target = t.target else {
            return facts + [" Gut gemacht.", " Notiert.", " Länger als deine letzte Ausrede.", " Immerhin mehr als gestern vom Sofa."][tone(bite)]
        }
        let share = " \(Int((hit * 100).rounded())) Prozent davon mindestens \(target.name.lowercased())."
        let good = hit >= 0.6
        let end = good
            ? [" Ziel erreicht, sehr schön.", " Ziel erreicht.", " Ziel erreicht. Ich bin kurz sprachlos.", " Ziel erreicht, du Tier. Jetzt duschen."]
            : [" Beim nächsten Mal klappt es länger.", " Da ist noch Luft.", " Der Rest war Landschaft anschauen.", " Der Rest war Rumgetrödel, du Pfeife."]
        return facts + share + end[tone(bite)]
    }

    static func morning(_ r: Recovery, bite: Int) -> String {
        let t = tone(bite)
        let why = r.reasons.map { reason -> String in
            switch reason {
            case .shortSleep(let h): "nur \(hours(h)) geschlafen"
            case .restingUp(let n): "Ruhepuls \(n) über deinem Normalwert"
            case .hrvDown(let n): "HRV \(n) Prozent unter deinem Normalwert"
            }
        }.joined(separator: ", ")
        switch r.level {
        case .good: return ["Du bist gut erholt.", "Erholt. Keine Einwände.", "Erholt. Damit fallen deine Ausreden heute aus.", "Ausgeschlafen. Also keine Ausreden, du fauler Hund."][t]
        case .fair: return sentence(why) + [" Lass es etwas ruhiger angehen.", " Plan eine Pause ein.", " Heldentaten verschieben wir.", " Heute kein Rumgeheize."][t]
        case .low:
            // Liegt es nur am kurzen Schlaf, darf Slimely sticheln
            let onlySleep = r.reasons.allSatisfy { if case .shortSleep = $0 { true } else { false } }
            return sentence(why) + (onlySleep ? [" Heute besser ruhig.", " Heute besser ruhig.", " Das Handy war wohl wieder spannend.", " Selbst schuld, du Nachteule. Heute langsam."][t] : " Mach heute langsam. Fühlst du dich krank oder bleibt das so, frag einen Arzt.")
        }
    }

    static func bed(at time: String, first: String?, bite: Int, turn: Int) -> String {
        let why = first.map { "Morgen: \($0). " } ?? ""
        switch tone(bite) {
        case 0: return why + "Um \(time) ins Bett, dann reicht dein Schlaf."
        case 1: return why + "Bettzeit ist um \(time)."
        case 2: return why + pick(["Um \(time) ist Schluss. Das Internet ist morgen auch noch da.", "Um \(time) ins Bett. Ja, freiwillig."], turn)
        default: return why + pick(["Um \(time) liegst du im Bett, sonst heulst du mir morgen wieder die Ohren voll.", "Handy weg, du Zombie. \(time) ist Bettzeit."], turn)
        }
    }

    static func hours(_ h: Double) -> String {
        let m = Int((h * 60).rounded())
        return m % 60 == 0 ? "\(m / 60) Std." : "\(m / 60) Std. \(m % 60) Min."
    }
    private static func sentence(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() + (s.hasSuffix(".") ? "" : ".") }
}
