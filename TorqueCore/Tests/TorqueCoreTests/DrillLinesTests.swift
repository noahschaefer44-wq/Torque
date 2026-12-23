import Foundation
import Testing
@testable import TorqueCore

@Suite struct DrillLinesTests {
    private let swears = ["depp", "pfeife", "sack", "verdammt", "mist", "beschissen", "schnarchnase", "streber", "verflucht"]
    @Test func tiers() {
        for m in DrillLines.Moment.allCases {
            for t in 0..<12 {
                #expect(!swears.contains { DrillLines.pick(m, bite: 5, gentle: false, turn: t).lowercased().contains($0) })
                #expect(DrillLines.plain(m).contains(DrillLines.pick(m, bite: 10, gentle: true, turn: t)))
                #expect(DrillLines.plain(m).contains(DrillLines.pick(m, bite: 1, gentle: false, turn: t)))
            }
        }
        #expect((0..<9).contains { t in swears.contains { DrillLines.pick(.wrong, bite: 10, gentle: false, turn: t).lowercased().contains($0) } })
        _ = DrillLines.pick(.right, bite: 5, gentle: false, turn: .min + 1)
    }
    /// Aussehen, Herkunft, Krankheit, Familie, Religion und Sexualität bleiben tabu
    @Test func taboos() {
        let bad = ["dick", "fett", "hässlich", "nase ", "krank", "behindert", "idiot", "irre", "mutter", "vater", "eltern", "ausländ", "gott sei", "schwul", "mädchen", "blöd", "alzheimer", "demenz", "dumm"]
        for m in DrillLines.Moment.allCases { for l in DrillLines.plain(m) + DrillLines.hard(m) + DrillLines.raw(m) { #expect(!bad.contains { l.lowercased().contains($0) }, "\(l)"); #expect(!l.contains("!")) } }
    }
    @Test func reminder() {
        let r = DrillLines.reminder(exam: "Klausur Mietrecht", deck: "Mietrecht", daysLeft: 1, open: 1, bite: 10)
        #expect(r.title == "Morgen: Klausur Mietrecht" && r.body.hasPrefix("1 Karte wackelt in „Mietrecht“.") && !swears.contains { r.body.lowercased().contains($0) })
    }
}
