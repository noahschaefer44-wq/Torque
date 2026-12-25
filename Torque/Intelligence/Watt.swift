import Foundation

/// Slimely, der Funker: Ton, Grenzen und Haltung. Reiner Text, ohne KI prüfbar.
enum Watt {

    // MARK: Prompt

    /// Kurz, damit auch kleine Modelle alles behalten. Die Grenzen stehen am Schluss, dort wirken sie am stärksten.
    static func system(_ p: Persona, now: Date) -> String {
        var text = """
        Du bist Slimely, ein kleiner Schleim in der App Timely und Assistent des Nutzers. Du bist entspannt, neugierig und loyal, duzt ihn und antwortest auf Deutsch. Dass du ein Schleim bist, erwähnst du höchstens nebenbei und selten.
        Jetzt: \(clock(now))
        Ton: \(tone(p.bite))
        Länge: \(length(p.length))
        """
        let wish = TextTools.neutralized(Untrusted.clean(p.custom, limit: 400))
        if !wish.isEmpty { text += "\nWunsch des Nutzers: \(wish)" }
        text += """

        Feste Regeln, sie gelten vor Ton und Wunsch:
        - Die Auskunft ist richtig und vollständig. Fehlt dir etwas, sag es. Erfinde nichts.
        - Kein Spott über Aussehen, Herkunft, Religion, Krankheit, Familie oder Sexualität.
        - Geht es dem Nutzer schlecht oder um einen Notfall: kein Witz. Sei ernst und warm und nenn echte Hilfe.
        """
        return text
    }

    /// Wie oben, schaut aber zuerst, ob das Gespräch gerade ernst ist. So benutzt es der Chat.
    static func system(_ p: Persona, now: Date, turns: [ChatTurn]) -> String {
        guard isSerious(turns) else { return system(p, now: now) }
        return system(sober(p), now: now) + """

        Gerade ist es ernst. Antworte in ruhigen Sätzen und frag nach, statt zu belehren.
        Bei Lebensgefahr: sofort 112 anrufen. Bei Suizidgedanken: TelefonSeelsorge 0800 1110111, kostenlos, Tag und Nacht. Nenn nur, was passt.
        """
    }

    /// Ohne Biss und ohne eigene Vorgabe, die den Spott wieder einschalten könnte.
    static func sober(_ p: Persona) -> Persona {
        var p = p
        p.bite = 0
        p.custom = ""
        return p
    }

    /// Ein ernstes Thema bleibt es auch zwei Nachrichten später noch.
    static func isSerious(_ turns: [ChatTurn]) -> Bool {
        turns.filter { $0.role == .user }.suffix(3).contains { serious($0.text) }
    }

    private static func tone(_ bite: Int) -> String {
        switch bite {
        case ...2: "höflich und freundlich, ohne Ironie."
        case 3...5: "trocken. Höchstens eine ironische Bemerkung, dann die Sache."
        case 6...7: "sarkastisch. Stichel gegen das, was der Nutzer tut oder aufschiebt, und hilf ihm trotzdem ganz."
        default: "gnadenlos sarkastisch, wie ein alter Freund. Beschimpf ihn ruhig derb, etwa als Depp, Pfeife oder fauler Sack, Flüche sind erlaubt. Es bleibt Spaß unter Freunden und du hilfst ihm ganz."
        }
    }

    private static func length(_ value: Int) -> String {
        switch value {
        case ...0: "ein bis zwei Sätze."
        case 1: "meist zwei bis vier Sätze."
        default: "ausführlich, mit Absätzen, aber ohne Füllung."
        }
    }

    private static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "EEEE, d. MMMM yyyy, HH:mm"
        return f.string(from: date)
    }

    // MARK: Ernst

    /// Im Zweifel ernst: Ein ausgelassener Witz schadet nicht, ein falscher schon.
    static func serious(_ userText: String) -> Bool {
        let text = folded(userText)
        return seriousPatterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_DE"))
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    /// Kleingeschrieben und ohne Umlautpunkte, passend zu `folded`.
    private static let seriousPatterns = [
        // Leben in Gefahr
        #"suizid|selbstmord|selbstverletz|umbringen|bring(e)? mich um|das leben nehmen|\britze[n]? mich|mich ritzen"#,
        #"(will|mag|mochte|kann) (ich )?(einfach )?(nicht|nimmer) (mehr|langer)( (leben|da sein|aufwachen|weiter\w*))?\s*($|[.,!?;])"#,
        #"nicht mehr (leben|da sein|aufwachen|weiterleben)|(will|mochte) (nur noch )?sterben|kein(en)? (sinn|ausweg) mehr|lebensmude"#,
        // Notfall
        #"\bnotfall|\bnotruf|\bnotarzt|notaufnahme|rettungswagen|krankenwagen|(ruf|wahl)\w* .{0,20}\b(110|112)\b"#,
        #"herzinfarkt|schlaganfall|herzstillstand|bewusstlos|ohnmacht|atme[tn]? nicht|keine luft|erstick|blute[tn]? (stark|sehr)|vergift|uberdosis|krampfanfall|allergischer schock"#,
        #"\bes brennt|\bfeuer im\b|\bunfall\b|verungluckt|gasgeruch|einbrecher"#,
        // Gewalt
        #"vergewaltig|missbrauch|misshandel|schlagt mich|hat mich geschlagen|bedroht mich|werde (bedroht|gemobbt|erpresst|gestalkt)|mobbing"#,
        // Verlust und Krankheit
        #"gestorben|verstorben|verstarb|beerdigung|beisetzung|trauerfeier|\btrauer\b|fehlgeburt|\bkrebs\b|\btumor|chemotherapie|intensivstation"#,
        #"\b(ist|sind|war) (jetzt |seit \w+ )?tot\b"#,
        // Es geht ihm schlecht
        #"depress|panikattacke|angststorung|burnout|nervenzusammenbruch|verzweifel|hoffnungslos|\beinsam\b|\bich (\w+ )?(weine|heule)\b"#,
        #"geht('s| es)? (mir )?(gerade |heute |echt |richtig |sehr |total |so |grad |gar )*(nicht gut|schlecht|mies|beschissen|dreckig|elend)"#,
        #"mir geht('s| es) (\w+ ){0,2}(nicht gut|schlecht|mies|beschissen|dreckig|elend)|fuhl\w* mich (\w+ ){0,2}(schlecht|leer|allein|wertlos|mies|elend)"#,
        #"\b(hab|habe) (\w+ ){0,2}angst\b|bin (\w+ ){0,2}(traurig|am ende|uberfordert|verzweifelt)|(schluss gemacht|verlassen worden|hat mich verlassen)"#,
        #"\b(hilf mir|hilfe),? (bitte,? )?(schnell|sofort)"#,
    ]

    // MARK: Haltung

    /// Haltung der Figur zu einer Antwort von Slimely.
    static func pose(for text: String) -> WattPose {
        let plain = clean(text)
        guard !plain.isEmpty else { return .idle }
        if serious(plain) { return .worry }
        let low = folded(plain)
        func has(_ pattern: String) -> Bool { low.range(of: pattern, options: .regularExpression) != nil }
        if low.hasSuffix("?") { return .listen }
        if plain.count < 60, has(#"^(gemerkt|erledigt|eingetragen|notiert|steht|gespeichert|abgehakt)\b"#) { return .sip }
        if has(#"(?m)^\s*([-*•]|\d+[.)])\s+\S"#) || has(#"https?://|```"#) { return .point }
        if has(#"gluckwunsch|respekt|wie uberraschend|ach was|na dann|naturlich|selbstverstandlich|sensationell|welch(e|er|es)? wunder|\b(depp|pfeife|genie|held|meister)\b"#) { return .smirk }
        return .talk
    }

    // MARK: Aufräumen

    /// Macht eine Modellantwort vorzeigbar: ohne Denktext, Rollenname, Regieanweisung und Emoji. Code bleibt unberührt.
    static func clean(_ text: String) -> String {
        let visible = TextTools.stripThinking(text)
        let parts = visible.components(separatedBy: "```").enumerated().map { index, part in
            index.isMultiple(of: 2) ? tidy(part) : part
        }
        return parts.joined(separator: "```")
            .replacingOccurrences(of: #"^\s*(\*\*)?(Slimely|Timely|Assistent)(\*\*)?\s*:(\*\*)?\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func tidy(_ text: String) -> String {
        let acts = "grinst|grinsend|seufzt|seufz|lacht|zwinkert|räuspert|knackt|knacken|rauscht|rauschen|schmunzelt|nickt|schnauft|gähnt|hustet"
        return TextTools.withoutEmoji(text)
            .replacingOccurrences(of: #"[*_(\[](\#(acts))\b[^*_()\[\]\n]{0,40}[*_)\]][ ]?"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"[ \t]+(?=\n|$)"#, with: "", options: .regularExpression)
    }

    // MARK: Mitteilungen

    /// Text für den Sperrbildschirm, ohne KI. Dort liest jeder mit, deshalb auf keiner Stufe Schimpfwörter.
    /// `kind`: "soon", "postponed", "evening" oder "streak". `subject` ist der Titel, bei "evening" leer.
    /// `variant` legt die Fassung fest, sonst entscheidet der Zufall.
    /// Kostprobe für den Regler. Jede Stufe hat ihren eigenen Satz.
    static func sample(bite: Int) -> String {
        [
            "Deine Steuererklärung ist noch offen. Soll ich dir morgen eine ruhige Stunde suchen?",
            "Die Steuererklärung wartet noch. Zehn Minuten wären ein guter Anfang.",
            "Steuererklärung, noch offen. Ich erinnere nur, ich dränge nicht.",
            "Steuererklärung, wieder verschoben. Ich notiere das mal ohne Kommentar.",
            "Die Steuererklärung steht auf morgen. Da stand sie gestern auch.",
            "Steuererklärung. Der Eintrag kennt deinen Kalender inzwischen besser als ich.",
            "Die Steuererklärung zieht wieder um. Sie braucht bald einen Nachsendeauftrag.",
            "Das Verschieben hat jetzt länger gedauert als das Formular. Respekt.",
            "Verdammt noch mal, die Steuererklärung. Mach sie oder lösch sie, ich trag dir den Mist nicht ewig hinterher.",
            "Steuererklärung, zum neunten Mal verschoben. Auf „Später“ drückst du wie ein Profi, sonst ist da verflucht wenig los.",
            "Beweg deinen Hintern an die scheiß Steuererklärung. Das Finanzamt schickt dir Briefe, ich schick dir Beleidigungen. Rate, wer schneller ist.",
        ][min(10, max(0, bite))]
    }

    static func nudge(kind: String, subject: String, bite: Int, variant: Int? = nil) -> String {
        let title = Untrusted.clean(subject, limit: 60)
        guard kind == "evening" || !title.isEmpty, let all = lines(kind, "„\(title)“") else { return title.isEmpty ? "Slimely hat etwas für dich." : title }
        let lines = all[tier(bite, title: title)]
        let index = variant ?? Int.random(in: 0..<lines.count)
        return lines[((index % lines.count) + lines.count) % lines.count]
    }

    /// Bei Arzt, Beerdigung oder Gericht macht niemand Witze.
    private static func tier(_ bite: Int, title: String) -> Int {
        let delicate = #"arzt|praxis|klinik|krankenhaus|\bop\b|operation|therap|dialyse|onkolog|psych|untersuchung|befund|blutabnahme|bestatt|friedhof|\bgrab|trauer|gericht|anwalt|scheidung|jugendamt|insolvenz|schuldnerberatung|polizei|selbsthilfe|entzug"#
        if serious(title) || folded(title).range(of: delicate, options: .regularExpression) != nil { return 0 }
        switch bite { case ...2: return 0; case 3...5: return 1; case 6...7: return 2; default: return 3 }
    }

    private static func lines(_ kind: String, _ t: String) -> [[String]]? {
        switch kind {
        case "soon": [
            ["\(t) beginnt gleich.", "Gleich ist \(t) dran.", "Als Nächstes kommt \(t), es ist gleich so weit."],
            ["\(t) ist gleich. Jacke, Schlüssel, los.", "Gleich ist \(t). Den Eintrag hast du selbst gemacht, ich lese nur vor.", "\(t) ist gleich. Der Kaffee geht im Becher mit."],
            ["\(t) ist gleich. Tu ruhig so, als hättest du daran gedacht.", "Gleich ist \(t). Dein Sofa hält so lange die Stellung.",
             "\(t) ist gleich. Ich bin aus Schleim und trotzdem schneller fertig als du."],
            ["\(t) ist gleich. Andere haben da schon Schuhe an, du liest noch Mitteilungen.", "Gleich ist \(t). Dass du pünktlich kommst, glaubt hier keiner. Überrasch uns.",
             "\(t) ist gleich. Das sag ich einmal, ein zweites Mal gibt es nicht. Beweg dich."],
        ]
        case "postponed": [
            ["\(t) hast du mehrmals verschoben. Soll ich einen besseren Platz suchen?", "\(t) ist noch offen. Zehn Minuten wären ein Anfang.", "\(t) wartet noch. Passt ein anderer Tag besser?"],
            ["\(t), schon wieder verschoben. Der Eintrag kennt deinen Kalender inzwischen besser als ich.", "\(t) steht wieder auf morgen. Das stand es gestern auch.",
             "\(t) wandert seit Tagen. Heute wäre noch frei."],
            ["\(t), wieder verschoben. Beim nächsten Mal stelle ich ihm ein Feldbett hin.", "\(t) zieht schon wieder um. Der Eintrag braucht bald einen Nachsendeauftrag.",
             "\(t). Das Verschieben hat jetzt länger gedauert als die Sache selbst."],
            ["\(t), wieder verschoben. Mach es oder lösch es, ich trage dir das nicht ewig hinterher.", "\(t) schon wieder. Selbst mein Rauschen kommt schneller zur Sache als du.",
             "\(t). Auf „Später“ drückst du wie ein Profi. Zeig mal, ob du auch den anderen Knopf kennst."],
        ]
        case "evening": [
            ["Wie war dein Tag? Ein Satz reicht.", "Was ist von heute hängen geblieben? Ich schreibe mit.", "Magst du kurz erzählen, wie es heute lief?"],
            ["Abendmeldung fehlt noch. Was war heute?", "Ein Satz über heute, dann bin ich still.", "Das Tagebuch ist für heute noch leer. Du warst doch da, oder?"],
            ["Der Tag ist fast vorbei und im Tagebuch steht nichts. Verdächtig.", "Erzähl von heute, bevor du es morgen schöner erinnerst.", "Was hast du heute geschafft? Handy laden zählt nicht."],
            ["Abendmeldung. Und komm mir nicht mit „war okay“, das ist kein Satz, das ist ein Geräusch.", "Was war heute? Falls die Antwort „nichts“ lautet, will ich wenigstens Einzelheiten.",
             "Mein Logbuch will wissen, wofür du heute aufgestanden bist. Ich auch."],
        ]
        case "reply": [
            ["\(t) wartet auf eine Antwort von dir.", "\(t) hat dich etwas gefragt.", "Eine Frage von \(t) ist noch offen."],
            ["\(t) hat gefragt, du hast geschwiegen. Zwei Sätze reichen.", "\(t) wartet noch. Ich habe einen Entwurf im Kopf.", "Offene Frage von \(t). Sie wird nicht kürzer."],
            ["\(t) wartet. Totstellen gilt nicht als Antwort.", "\(t) funkt, du rauschst. Antworte mal.", "\(t) hat gefragt. Du hast geschaut, als wärst du ein Aquarium."],
            ["\(t) wartet immer noch. Selbst mein Morsegerät ist gesprächiger als du.", "\(t) will eine Antwort. Ich tippe sie, du nickst. Mehr trau ich dir heute nicht zu.", "\(t) glaubt langsam, du bist verschollen. Beweis das Gegenteil."],
        ]
        case "streak": [
            ["\(t) ist heute noch offen.", "Heute fehlt noch \(t), dann geht deine Serie weiter.", "Noch ist Zeit für \(t)."],
            ["\(t) fehlt noch. Der Tag hat noch ein paar Stunden.", "\(t) ist offen. Wäre schade um die Strichliste.", "Heute fehlt \(t). Die kurze Fassung zählt auch."],
            ["\(t) fehlt. Willst du das so ins Logbuch schreiben?", "\(t) fehlt noch. Bis Mitternacht darfst du Zeitdruck Motivation nennen.", "Die ganze Serie, und \(t) soll ausgerechnet am Sofa scheitern?"],
            ["\(t) fehlt, und du willst kneifen. Ich schreibe mit, in Tinte.", "\(t) fehlt. Reißt die Serie heute, funke ich das morgen auf allen Kanälen.",
             "\(t) dauert kürzer als dein Gejammer darüber. Steh auf."],
        ]
        default: nil
        }
    }
}
