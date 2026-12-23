import XCTest
@testable import TorqueCore

final class QuickSortTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }
    /// Mittwoch, 23. Dezember 2026, 14:00
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 14))! }
    private func stamp(_ d: Date) -> String { let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: d); return String(format: "%04d-%02d-%02d %02d:%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!) }

    func testKinds() {
        let table: [(NoteKind, [String])] = [
            (.task, ["Milch kaufen", "Ich muss morgen noch Oma anrufen", "Erinner mich morgen um 9 Uhr daran, den Müll rauszubringen", "Bis Freitag Berichtsheft abgeben", "Müll rausbringen nicht vergessen",
                     "Aufgabe: Steuererklärung", "Ruf den Vermieter an", "Zahnpasta", "Rechnung überweisen", "Übermorgen Paket abholen", "Kauf noch Brot und Butter", "Todo Reifen wechseln",
                     "Wir müssen noch das Hotel buchen", "Heute Abend Wäsche waschen", "Für die Klausur lernen", "Denk dran, die Heizung abzulesen", "Bis zum 5. Januar den Antrag ausfüllen", "Morgen unbedingt Zahnarzt anrufen",
                     "Ich brauche noch ein Geschenk für Mama", "Bitte schick Frau Meier die Unterlagen",
                     "Handyvertrag kündigen bis Ende des Monats", "Batterien, Klebeband, Müllbeutel", "Ronja wegen der Schlüsselübergabe fragen", "Schau mal nach einem neuen Fahrradschloss", "Am Freitag muss die Miete raus",
                     "Ich will noch die Fotos vom Urlaub sortieren", "Kannst du mich um 18 Uhr an die Tabletten erinnern", "Mit Tim über das Projekt reden"]),
            (.event, ["Morgen um 9 Uhr Zahnarzt", "Freitag 18 Uhr Kino mit Jonas", "Termin: 5. Januar 10:30 Friseur", "Am Samstag bin ich bei Oma", "Montag von 9 bis 11 Uhr Besprechung", "Trag Donnerstag 15 Uhr Training ein",
                      "Übermorgen um halb acht Elternabend", "Nächsten Dienstag Prüfung", "Am 3.2. um 14 Uhr Wohnungsübergabe", "Heute Abend Essen mit Lisa", "Morgen treffe ich Max um drei", "Am Donnerstag um 17 Uhr Physio", "Samstag Grillen bei Max", "Zug nach München morgen 7 Uhr 42", "Um 16 Uhr kommt der Handwerker",
                      "In zwei Wochen Berufsschule Prüfung", "Wir treffen uns morgen Abend bei Leon", "Vom 2. bis 5. Januar Skifahren", "Silvester ist am 31.12. um 20 Uhr Party bei Tom"]),
            (.journal, ["Heute war ein richtig guter Tag", "Liebes Tagebuch, heute hat alles geklappt", "Ich bin total müde und genervt", "Gestern war ich mit Jonas klettern, das hat Spaß gemacht", "Mir geht es heute nicht so gut",
                        "Ich habe heute zum ersten Mal eine Wohnung allein übergeben", "Das Gespräch mit dem Chef hat mich echt geärgert", "Es war ein langer Tag in der Schule", "Heute lief es in der Arbeit echt mies", "Bin heute kaum zum Essen gekommen", "Ich hab mich mit Papa gestritten",
                        "War echt schön am See gestern", "Irgendwie läuft gerade alles schief", "Ich bin stolz, weil die Präsentation gut lief"]),
            (.memory, ["Merk dir, dass Jonas keine Nüsse verträgt", "Lisa hat am 4. März Geburtstag", "Mein Auto steht auf Parkdeck 3", "Mamas Schuhgröße ist 39", "Der Hausmeister heißt Krause", "Ich mag keinen Koriander",
                       "Papa trinkt keinen Kaffee mehr, er mag lieber Tee", "Der Ersatzschlüssel liegt bei Frau Weber", "Tante Eva wohnt jetzt in Ulm", "Mein Kennzeichen ist A NS 123", "Die Kundennummer bei den Stadtwerken ist 48213", "Opa hat früher bei MAN gearbeitet", "Jana ist Vegetarierin",
                       "Bens Lieblingspizza ist Funghi", "Lena studiert in Regensburg Jura", "Gut zu wissen: der Kopierer braucht die Karte"]),
        ]
        for (kind, list) in table { for s in list {
            let v = QuickSort.sort(s, now: now, calendar: cal)
            XCTAssertEqual(v.kind, kind, s)
        } }
    }

    func testWhen() {
        let table: [(String, String)] = [
            ("morgen um 9 Uhr", "2026-12-24 09:00"), ("um drei", "2026-12-23 15:00"), ("übermorgen halb acht abends", "2026-12-25 19:30"), ("Freitag um halb neun", "2026-12-25 08:30"),
            ("Mittwoch 10 Uhr", "2026-12-30 10:00"), ("am 5.1. um 14:30", "2027-01-05 14:30"), ("5. März", "2027-03-05 00:00"), ("am 28.", "2026-12-28 00:00"), ("in zwei Stunden", "2026-12-23 16:00"),
            ("in einer halben Stunde", "2026-12-23 14:30"), ("in drei Tagen", "2026-12-26 00:00"), ("in einem Monat", "2027-01-23 00:00"), ("in einer Woche", "2026-12-30 00:00"),
            ("nächste Woche Freitag", "2027-01-01 00:00"), ("Dienstag nächster Woche", "2026-12-29 00:00"), ("morgen früh", "2026-12-24 08:00"), ("heute Abend", "2026-12-23 19:00"), ("Montagabend um acht", "2026-12-28 20:00"),
            ("um 9", "2026-12-23 21:00"), ("um 9:15 Uhr", "2026-12-24 09:15"), ("viertel nach vier", "2026-12-23 16:15"), ("dreiviertel acht morgen früh", "2026-12-24 07:45"), ("zehn vor sechs", "2026-12-23 17:50"),
            ("fünf nach halb sieben morgens", "2026-12-24 06:35"), ("am Morgen", "2026-12-24 08:00"), ("heute Nacht um zwei", "2026-12-24 02:00"), ("24.12.2026 18 Uhr", "2026-12-24 18:00"), ("am Monatsende", "2026-12-31 00:00"),
            ("morgen 15 Uhr 30", "2026-12-24 15:30"), ("um zwölf", "2026-12-24 12:00"),
        ]
        for (s, want) in table { XCTAssertEqual(GermanWhen.find(in: s, now: now, calendar: cal).map { stamp($0.start) }, want, s) }
        for s in ["Milch kaufen", "jeden Morgen joggen", "Guten Morgen", "montags Training", "kostet 3.50 Euro", "Kapitel 4 lesen"] { XCTAssertNil(GermanWhen.find(in: s, now: now, calendar: cal), s) }
        XCTAssertEqual(GermanWhen.find(in: "Montag von 9 bis 11 Uhr", now: now, calendar: cal)?.minutes, 120)
        XCTAssertEqual(GermanWhen.find(in: "morgen 14 Uhr für zwei Stunden", now: now, calendar: cal)?.minutes, 120)
        let trip = GermanWhen.find(in: "vom 30.12. bis 5.1. weg", now: now, calendar: cal)
        XCTAssertEqual(trip.map { stamp($0.start) }, "2026-12-30 00:00"); XCTAssertEqual(trip?.until.map(stamp), "2027-01-05 00:00")
        XCTAssertEqual(GermanWhen.find(in: "bis Freitag", now: now, calendar: cal)?.deadline, true)
        XCTAssertEqual(GermanWhen.find(in: "letzten Montag", now: now, calendar: cal)?.past, true)
    }

    func testTitles() {
        let table = [("Erinner mich morgen um 9 Uhr daran, den Müll rauszubringen", "Den Müll rausbringen"), ("Ich muss morgen noch Oma anrufen", "Oma anrufen"), ("Morgen um 9 Uhr Zahnarzt", "Zahnarzt"),
                     ("Freitag 18 Uhr Kino mit Jonas", "Kino mit Jonas"), ("Trag Donnerstag 15 Uhr Training ein", "Training"), ("Aufgabe: Steuererklärung", "Steuererklärung"), ("Bis Freitag Berichtsheft abgeben", "Berichtsheft abgeben"),
                     ("Müll rausbringen nicht vergessen", "Müll rausbringen"), ("Merk dir, dass Jonas keine Nüsse verträgt", "Jonas keine Nüsse verträgt"), ("Kannst du mich um 18 Uhr an die Tabletten erinnern", "Tabletten"), ("Vom 2. bis 5. Januar Skifahren", "Skifahren"), ("morgen", "Morgen"), ("Termin: 5. Januar 10:30 Friseur", "Friseur")]
        for (s, want) in table { XCTAssertEqual(QuickSort.sort(s, now: now, calendar: cal).title, want, s) }
    }

    func testDoubtAndAnswer() {
        XCTAssertTrue(QuickSort.sort("Erinner mich an die Blumen", now: now, calendar: cal).sure)
        XCTAssertFalse(QuickSort.sort("Das mit dem Boot und Jule", now: now, calendar: cal).sure)
        XCTAssertEqual(QuickSort.parse("Gedächtnis."), .memory)
        XCTAssertNil(QuickSort.parse("aufgabe oder termin"))
        XCTAssertNotNil(QuickSort.verdict(.event, for: "Morgen Oma anrufen", now: now, calendar: cal).when)
        XCTAssertNil(QuickSort.sort("Gestern war ich bei Max", now: now, calendar: cal).when)
    }
}
