import Foundation

/// Was Slimely im Widget sagt. Jeder Satz hängt an etwas, das heute stimmt. Steht auf dem Sperrbildschirm, deshalb nie derb.
public struct WattFacts: Sendable {
    public var now: Date
    public var next: (title: String, start: Date, end: Date)?
    public var left = 0                 // Termine, die heute noch kommen
    public var tomorrow: (title: String, start: Date)?
    public var tasks = 0, overdue = 0
    public var topTask: String?
    public var streak: (title: String, count: Int)?     // heute noch offen
    public var allHabitsDone = false
    public var bite = 4
    public var knowsCalendar = true
    public init(now: Date) { self.now = now }
}
public struct WattLine: Equatable, Sendable {
    public var text: String
    /// Name einer WattPose
    public var pose: String
}

public enum WattLines {
    /// Bei diesen Themen macht niemand Witze.
    static let delicate = "arzt|ärzt|praxis|klinik|krankenhaus|operation|(?<!\\p{L})op(?!\\p{L})|therap|psych|untersuchung|befund|beerdigung|bestatt|friedhof|trauer|gericht|anwalt|scheidung|jugendamt|polizei|selbsthilfe|tumor|krebs|notfall"
    static func isDelicate(_ s: String) -> Bool { GermanWhen.rx(delicate)?.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }

    public static func line(_ f: WattFacts, calendar: Calendar = .current) -> WattLine {
        let hour = calendar.component(.hour, from: f.now), day = calendar.ordinality(of: .day, in: .era, for: f.now) ?? 0
        let sharp = f.bite >= 6, mild = f.bite <= 2
        /// Wechselt mit dem Tag und dem Tagesabschnitt, bleibt dazwischen stehen.
        func pick(_ pose: String, _ soft: [String], _ dry: [String], _ hard: [String]) -> WattLine {
            let list = mild ? soft : sharp ? hard : dry
            return WattLine(text: list[(day + hour / 6) % list.count], pose: pose)
        }
        func quoted(_ s: String) -> String { "„" + (s.count > 28 ? String(s.prefix(27)).trimmingCharacters(in: .whitespaces) + "…" : s) + "“" }
        func clock(_ d: Date) -> String { let c = calendar.dateComponents([.hour, .minute], from: d); return c.minute == 0 ? "\(c.hour ?? 0) Uhr" : String(format: "%d:%02d", c.hour ?? 0, c.minute ?? 0) }

        if let n = f.next {
            let t = quoted(n.title), min = Int((n.start.timeIntervalSince(f.now) / 60).rounded(.up))
            if n.start <= f.now {
                if isDelicate(n.title) { return WattLine(text: "\(t) läuft bis \(clock(n.end)). Ich halte alles andere zurück.", pose: "listen") }
                return pick("listen", ["\(t) läuft bis \(clock(n.end))."], ["\(t) läuft bis \(clock(n.end)). Und du schaust aufs Handy.", "Bis \(clock(n.end)) hat \(t) Vorrang."],
                            ["\(t) läuft. Dass du das hier liest, spricht Bände.", "Du sitzt in \(t) und starrst mich an. Schmeichelhaft."])
            }
            if min <= 90 {
                if isDelicate(n.title) { return WattLine(text: "\(t) um \(clock(n.start)). Plan den Weg ein.", pose: "listen") }
                return pick("point", ["Um \(clock(n.start)) kommt \(t)."], ["\(t) um \(clock(n.start)). Schuhe zählen als Vorbereitung.", "Um \(clock(n.start)) ist \(t). Der Weg dahin geht von der Zeit ab."],
                            ["\(t) um \(clock(n.start)). Dein „gleich“ kenne ich, geh vorher.", "Um \(clock(n.start)) ist \(t). Noch genug Zeit, um es knapp zu machen."])
            }
        }
        if hour >= 22 || hour < 5 {
            if let m = f.tomorrow { return isDelicate(m.title) ? WattLine(text: "Morgen \(clock(m.start)): \(quoted(m.title)). Schlaf gut.", pose: "sleepy")
                : pick("sleepy", ["Morgen geht es \(clock(m.start)) los."], ["Morgen \(clock(m.start)): \(quoted(m.title)). Rechne selbst rückwärts.", "\(quoted(m.title)) wartet morgen um \(clock(m.start)). Das Bett wartet jetzt."],
                       ["Morgen \(clock(m.start)), \(quoted(m.title)). Und du bist noch wach. Mutig.", "\(clock(m.start)) morgen. Ich wecke dich nicht, ich lache nur."]) }
            return pick("sleepy", ["Sendeschluss. Schlaf gut."], ["Nachts funkt hier keiner mehr. Du auch nicht.", "Morgen steht nichts im Kalender. Heute auch nichts mehr."], ["Sendeschluss. Der Bildschirm ist keine Nachtlampe.", "Um diese Zeit funken nur Seenot und du."])
        }
        if f.overdue > 0 {
            let one = f.overdue == 1
            if let t = f.topTask, isDelicate(t) { return WattLine(text: "\(quoted(t)) ist noch offen.", pose: "listen") }
            let what = one ? f.topTask.map(quoted) ?? "Eine Aufgabe" : "\(f.overdue) Aufgaben"
            return pick("worry", ["\(what) \(one ? "ist" : "sind") überfällig."], ["\(what) \(one ? "ist" : "sind") überfällig. \(one ? "Das" : "Eine davon") schaffst du vor dem nächsten Kaffee.", "Überfällig: \(what). Fang mit der kleinsten Sache an."],
                        ["\(what) \(one ? "ist" : "sind") überfällig. Von allein ist noch nichts verjährt.", "Überfällig: \(what). Ich habe schon Staub angesetzt vom Zusehen."])
        }
        if hour >= 17, let s = f.streak {
            return pick("point", ["\(quoted(s.title)) ist heute noch offen."], s.count > 1 ? ["\(s.count) Tage \(quoted(s.title)). Heute fehlt noch.", "\(quoted(s.title)) steht bei \(s.count). Bis Mitternacht darf es \(s.count + 1) werden."] : ["\(quoted(s.title)) fehlt heute noch."],
                        s.count > 1 ? ["\(s.count) Tage \(quoted(s.title)), und heute willst du kneifen?", "\(quoted(s.title)) fehlt. \(s.count) Tage Arbeit gegen ein Sofa."] : ["\(quoted(s.title)) fehlt. Ein Streak aus null Tagen ist auch eine."])
        }
        if let n = f.next, f.left > 0 {
            if isDelicate(n.title) { return WattLine(text: "Als Nächstes \(quoted(n.title)), \(clock(n.start)).", pose: "idle") }
            return f.left >= 4
                ? pick("think", ["Heute noch \(f.left) Termine."], ["Noch \(f.left) Termine heute. Iss zwischendurch was.", "\(f.left) Termine stehen noch an, der nächste um \(clock(n.start))."], ["Noch \(f.left) Termine. Wer hat dir den Kalender gegeben?", "\(f.left) Termine. Pausen stehen da keine, ich habe gesucht."])
                : pick("sip", ["Bis \(clock(n.start)) ist nichts."], ["Ruhe bis \(clock(n.start)). Dann \(quoted(n.title)).", "Frei bis \(clock(n.start)). Danach will \(quoted(n.title)) was von dir."], ["Frei bis \(clock(n.start)). Ich wette auf Handy.", "Bis \(clock(n.start)) gehört der Tag dir. Tu was damit, ich sehe zu."])
        }
        if f.tasks > 0 {
            let t = f.topTask.map(quoted) ?? "eine Aufgabe"
            if let top = f.topTask, isDelicate(top) { return WattLine(text: "Offen ist noch \(t).", pose: "idle") }
            return pick("smirk", ["Offen: \(f.tasks). Zuerst \(t)."], ["Kein Termin im Weg. \(t) hätte jetzt Platz.", "\(f.tasks) offen, ganz oben \(t)."], ["Kein Termin, keine Ausrede. \(t) schaut dich an.", "\(t) liegt immer noch da. Ich habe es nicht angefasst."])
        }
        if f.allHabitsDone { return pick("smirk", ["Alle Streaks für heute sind abgehakt."], ["Alles abgehakt. Ich habe zweimal nachgezählt.", "Streaks komplett. Der Kaffee ist verdient."], ["Alles abgehakt. Wer bist du, und wo ist mein Nutzer?", "Streaks komplett. Ich bin fast beeindruckt."]) }
        if !f.knowsCalendar { return WattLine(text: "Ich sehe deinen Kalender nicht. Erlaub ihn einmal in Timely.", pose: "peek") }
        return pick("sip", ["Heute steht nichts mehr an."], ["Keine Termine, keine Aufgaben. Ich prüfe das lieber noch mal.", "Der Kalender rauscht nur. Genieß es."], ["Nichts eingetragen. Entweder frei oder vergessen, bei dir beides möglich.", "Leerer Kalender. Ich behalte dich trotzdem im Blick."])
    }
}
