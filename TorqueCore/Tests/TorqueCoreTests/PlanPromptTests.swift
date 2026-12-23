import XCTest
@testable import TorqueCore

final class PlanPromptTests: XCTestCase {
    func testSystemHasFourteenDaysAndExample() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 9, minute: 5))!
        let s = PlanPrompt.system(now: now, calendar: cal)
        XCTAssertTrue(s.contains("Jetzt: Mittwoch, 2026-12-23, 09:05 Uhr"))
        XCTAssertTrue(s.contains("2026-12-24 Donnerstag (morgen)"))
        XCTAssertTrue(s.contains("2027-01-05 Dienstag")); XCTAssertFalse(s.contains("2027-01-06"))
        let example = PlanPrompt.parse(String(s[s.range(of: "Antwort: [")!.lowerBound...]))
        XCTAssertEqual(example.map(\.title), ["Zahnarzt", "Lernen", "Milch holen"])
        XCTAssertEqual(example[0].time, "08:30"); XCTAssertNil(example[2].date)
    }
    func testFenceAndJunk() {
        let r = PlanPrompt.parse("Gerne [hier]:\n```json\n[{\"title\":\"A\",\"kind\":\"reminder\",\"date\":\"2026-12-24\",\"time\":\"9:00\",\"minutes\":\"90\",\"part\":\"noon\",\"location\":\"null\"},]\n```\nViel Erfolg {x}")
        XCTAssertEqual(r, [DraftItem(title: "A", kind: .reminder, date: "2026-12-24", time: "09:00", minutes: 90, part: .noon)])
    }
    func testWrappers() {
        XCTAssertEqual(PlanPrompt.parse(#"{"items":[{"title":"A"},{"title":"B"}]}"#).map(\.title), ["A", "B"])
        XCTAssertEqual(PlanPrompt.parse(#"{"title":"A"}"#).map(\.title), ["A"])
        XCTAssertEqual(PlanPrompt.parse("{\"title\":\"A\"}\n{\"title\":\"B\"}").map(\.title), ["A", "B"])
    }
    func testTruncatedKeepsCompleteItems() {
        XCTAssertEqual(PlanPrompt.parse(#"[{"title":"A"},{"title":"B"},{"title":"C","ti"#).map(\.title), ["A", "B"])
    }
    func testThinkingIgnored() {
        XCTAssertEqual(PlanPrompt.parse(#"<think>[{"title":"X"}]</think>[{"title":"A"}]"#).map(\.title), ["A"])
        XCTAssertEqual(PlanPrompt.parse(#"[{"title":"Entwurf"}] besser: [{"title":"A"}]"#).map(\.title), ["A"])
    }
    func testUnknownValuesAndInvalid() {
        let r = PlanPrompt.parse(#"[{"title":"A","kind":"party","part":"dawn","date":"2026-02-30","time":"25:99","minutes":"viel"},{"kind":"event"},{"title":"  "},5,null,{"title":7,"time":true}]"#)
        XCTAssertEqual(r, [DraftItem(title: "A", kind: .event), DraftItem(title: "7", kind: .event)])
    }
    func testTimes() {
        let cases: [(String, String?)] = [("9:00", "09:00"), ("9 Uhr", "09:00"), ("9 Uhr 30", "09:30"), ("9.30", "09:30"), ("09:15:00", "09:15"),
            ("um 14 Uhr", "14:00"), ("halb 10", "09:30"), ("3 pm", "15:00"), ("12 am", "00:00"), ("9h", "09:00"), ("24:00", "24:00"),
            ("9:00-10:30", "09:00"), ("9", "09:00"), ("24:30", nil), ("99", nil), ("abends", nil), ("", nil)]
        for (i, o) in cases { XCTAssertEqual(PlanPrompt.readTime(i), o, i) }
        XCTAssertEqual(PlanPrompt.parse(#"[{"title":"A","time":9}]"#)[0].time, "09:00")
        XCTAssertEqual(PlanPrompt.parse(#"[{"title":"A","time":"9:00 bis 10:30"}]"#)[0].minutes, 90)
        XCTAssertEqual(PlanPrompt.parse(#"[{"title":"A","date":"2026-12-24T18:15:00"}]"#)[0], DraftItem(title: "A", kind: .event, date: "2026-12-24", time: "18:15"))
    }
    func testMinutes() {
        let cases: [(String, Int?)] = [("90", 90), ("90 min", 90), ("1h", 60), ("1,5 Stunden", 90), ("1 h 30 min", 90), ("1:30", 90), ("90.0", 90), ("0", nil), ("-20", nil), ("99999", nil)]
        for (i, o) in cases { XCTAssertEqual(PlanPrompt.readMinutes(i), o, i) }
        XCTAssertEqual(PlanPrompt.parse(#"[{"title":"A","minutes":45.0}]"#)[0].minutes, 45)
    }
    func testDates() {
        XCTAssertEqual(PlanPrompt.isoDay("24.12.2026"), "2026-12-24"); XCTAssertEqual(PlanPrompt.isoDay("2028-2-29"), "2028-02-29")
        for bad in ["2027-02-29", "morgen", "2026-13-01", "24.12.", ""] { XCTAssertNil(PlanPrompt.isoDay(bad)) }
    }
    func testStringsWithBracketsNewlinesAndUnicode() {
        XCTAssertEqual(PlanPrompt.parse("[{\"title\":\"Bü}ro [2]\n\\\"x\\\" 👨‍👩‍👧\"}]")[0].title, "Bü}ro [2] \"x\" 👨‍👩‍👧")
    }
    func testGarbageAndLimits() {
        XCTAssertEqual(PlanPrompt.parse(""), []); XCTAssertEqual(PlanPrompt.parse("[]"), []); XCTAssertEqual(PlanPrompt.parse("nichts ]}{["), [])
        XCTAssertEqual(PlanPrompt.parse("[" + Array(repeating: #"{"title":"A"}"#, count: 100).joined(separator: ",") + "]").count, 40)
        let start = Date()
        _ = PlanPrompt.parse(String(repeating: "[", count: 100_000)); _ = PlanPrompt.parse(String(repeating: "{\"a\":", count: 20_000))
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
    }
}
