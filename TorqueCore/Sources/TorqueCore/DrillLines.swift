import Foundation

/// Slimelys Sprüche beim Lernen. Er spottet über Aufschieben, Raten und Vergessen, nie über den Menschen dahinter.
public enum DrillLines {
    public enum Moment: String, CaseIterable, Sendable { case start, right, run, wrong, again, pass, unsure, good, bad, silence }

    /// Beim Lernen ist er schärfer als sonst. Nur wer ihn auf höflich gestellt hat, bekommt ihn nüchtern.
    /// `gentle`: ernstes Thema oder der Nutzer hat für heute genug, dann ohne Spott.
    public static func pick(_ moment: Moment, bite: Int, gentle: Bool, turn: Int) -> String {
        let list = gentle || bite <= 2 ? plain(moment) : bite <= 5 ? hard(moment) : hard(moment) + raw(moment)
        return list[abs(turn % list.count)]
    }

    static func plain(_ m: Moment) -> [String] {
        switch m {
        case .start: ["Fangen wir an.", "Eine Karte nach der anderen."]
        case .right: ["Stimmt.", "Richtig.", "Sitzt."]
        case .run: ["Mehrere richtig in Folge.", "Das läuft gut."]
        case .wrong: ["Noch nicht. Die Karte kommt wieder.", "Schau dir die Lösung kurz an."]
        case .again: ["Diese Karte war vorhin schon da.", "Noch einmal in Ruhe."]
        case .pass: ["In Ordnung, hier ist die Lösung.", "Dann zeige ich sie dir."]
        case .unsure: ["Das kann ich nicht sicher sagen. Entscheide du."]
        case .good: ["Das saß. Für heute reicht es.", "Gute Runde."]
        case .bad: ["Ein Anfang. Die schwierigen Karten kommen bald wieder.", "Für heute genug. Morgen sitzt mehr."]
        case .silence: ["Ich habe nichts gehört."]
        }
    }
    static func hard(_ m: Moment) -> [String] {
        switch m {
        case .start: ["Kopfhörer sitzen, Kaffee ist heiß. Jetzt blamier dich.", "Ich frage, du rätst. So machen wir es immer.", "Die Karten kennen dich noch von letztem Mal. Sie haben gelacht."]
        case .right: ["Stimmt. Ich prüfe gerade, ob die Leitung manipuliert ist.", "Richtig. Schreib dir das Datum auf.", "Richtig. Der Kaffee ist mir trotzdem nicht aus der Hand gefallen.", "Stimmt. Eine Karte, noch keine Karriere."]
        case .run: ["Schon wieder richtig. Wer sitzt da und wo ist der echte?", "Das ist jetzt eine Serie. Ich warte auf den Aufprall.", "Du kannst es ja. Dann war das Aufschieben also Absicht."]
        case .wrong: ["Falsch. Aber mit einer Überzeugung, die man rahmen sollte.", "Das war geraten. Das Rauschen auf Kanal drei lag näher dran.", "Falsch. Die Lösung stand auf der Rückseite, da steht sie immer.", "Nein. Lies die Karte noch mal, diesmal bis zum Ende."]
        case .again: ["Dieselbe Karte, derselbe Fehler. Verlässlich bist du.", "Die hatten wir vor drei Karten. Drei.", "Schon wieder die. Ihr zwei solltet euch duzen."]
        case .pass: ["Weißt du nicht. Notiert, mit Uhrzeit.", "Keine Ahnung ist auch eine Antwort. Punkte gibt es dafür keine.", "Ehrlich immerhin. Hier ist die Lösung, frisch und offenbar völlig neu für dich."]
        case .unsure: ["Das war so vage, dass ich passe. Sag du, ob es stimmt. Ich sehe, wenn du schummelst.", "Klingt halb richtig. Entscheide selbst und schäm dich notfalls leise."]
        case .good: ["Runde geschafft. Ich hatte den Bericht über dein Scheitern schon getippt.", "Sauber. Morgen frage ich wieder, dann zeigt sich, was davon übrig ist.", "Fast alles gewusst. Erzähl es herum, bevor du es vergisst."]
        case .bad: ["Das nennst du Lernen? Ich nenne es Störgeräusch. Morgen noch mal.", "Runde vorbei. Die Karten haben gewonnen, und die können nicht mal lesen.", "Ich habe mitgezählt. Du hoffentlich nicht. Morgen, gleiche Frequenz."]
        case .silence: ["Funkstille. Denkst du oder bist du geflohen?", "Ich höre nur Rauschen. Das zählt nicht als Antwort."]
        }
    }
    /// Ab Biss 6, nur in der App und nie auf dem Sperrbildschirm
    static func raw(_ m: Moment) -> [String] {
        switch m {
        case .start: ["Setz dich, du Pfeife. Heute wird nachgeholt, was du seit Tagen liegen lässt.", "So, fauler Sack. Erste Karte."]
        case .right: ["Richtig, verdammt. Jetzt muss ich mir einen neuen Witz überlegen.", "Stimmt, du Glückspilz. Beim nächsten Mal bitte mit Absicht."]
        case .run: ["Läuft ja, du Streber. Eklig.", "Schon wieder richtig. Wehe, du wirst jetzt frech."]
        case .wrong: ["Falsch, du Depp. Das stand wörtlich da.", "Was für ein Mist. Umdrehen, lesen, schämen, weiter.", "Falsch. Selbst mein Kaffee zieht schneller als du."]
        case .again: ["Wieder falsch, verflucht. Die Karte und ich machen uns langsam Sorgen.", "Zum zweiten Mal dieselbe. Du Pfeife lernst mit Teflon."]
        case .pass: ["Weiß er nicht. Natürlich weiß er es nicht. Lösung, bitte lesen, du Held.", "Keine Ahnung, sagt der Depp, und das stimmt sogar."]
        case .unsure: ["Was soll der Wortsalat? Richtig oder falsch, entscheide du, und lüg mich nicht an."]
        case .good: ["Verdammt gute Runde. Bild dir nichts ein, morgen ist die Hälfte weg.", "Respekt, du Sack. Das sage ich einmal im Quartal."]
        case .bad: ["Was für ein Trümmerhaufen. Trink was, schlaf, und morgen räumen wir den auf.", "Beschissene Runde. Kommt vor. Zweimal kommt nicht vor, klar?"]
        case .silence: ["Mund auf, du Schnarchnase. Oder tipp auf Weiter."]
        }
    }

    /// Vor einer Prüfung, für den Sperrbildschirm: ohne Schimpfwörter.
    public static func reminder(exam: String, deck: String, daysLeft: Int, open: Int, bite: Int) -> (title: String, body: String) {
        let when = daysLeft == 1 ? "Morgen" : daysLeft == 7 ? "In einer Woche" : "In \(daysLeft) Tagen"
        let left = open == 1 ? "1 Karte wackelt" : "\(open) Karten wackeln"
        let name = "„\(deck.count > 40 ? deck.prefix(39) + "…" : Substring(deck))“"
        let tail: String = bite <= 2 ? "Eine Runde schaffst du heute noch."
            : daysLeft >= 7 ? "Heute anfangen wäre ein Novum. Überrasch mich."
            : daysLeft >= 3 ? "Dein übliches Fenster fürs Aufschieben schließt gerade."
            : "Ich habe Kaffee, du hast keine Ausrede mehr."
        return ("\(when): \(exam.count > 60 ? exam.prefix(59) + "…" : Substring(exam))", "\(left) in \(name). \(tail)")
    }
}
