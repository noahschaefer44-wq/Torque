import XCTest
@testable import TorqueCore

final class OutsideTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 14))! }
    private func first(_ kind: SharedKind, _ text: String, _ title: String = "") -> [ShareAction] { ShareRules.ideas(for: SharedItem(kind: kind, text: text, title: title), now: now, calendar: cal).map(\.action) }

    func testShareIdeas() {
        XCTAssertEqual(first(.text, "Hey, sehen wir uns am Freitag um 18 Uhr im Kino?").first, .event)
        XCTAssertEqual(first(.text, "Bitte die Unterlagen bis Freitag abgeben").first, .task)
        XCTAssertEqual(first(.text, "The package is on the way and will be with you in the morning").first, .translate)
        XCTAssertEqual(first(.text, "Jonas verträgt keine Nüsse").first, .remember)
        XCTAssertEqual(first(.text, String(repeating: "Der Vermieter hat die Pflicht zur Instandhaltung der Wohnung. ", count: 20)).first, .summarize)
        XCTAssertEqual(first(.link, "https://example.org/a", "Neue Regeln im Mietrecht").prefix(2), [.summarize, .task])
        XCTAssertEqual(first(.pdf, "").prefix(2), [.file, .summarize])
        XCTAssertFalse(first(.image, "").contains(.event)); XCTAssertEqual(first(.image, "").first, .ask)
        XCTAssertEqual(first(.image, "Konzert am 12.1. um 20 Uhr, Kulturhaus").first, .event)
        XCTAssertFalse(first(.text, "Gestern war es schön").contains(.event))
        XCTAssertEqual(ShareRules.ideas(for: SharedItem(kind: .text, text: "Freitag 18 Uhr Kino"), now: now, calendar: cal).first?.note, "Fr 25.12., 18:00")
        for k in [SharedKind.text, .link, .image, .pdf] { XCTAssertFalse(first(k, "").isEmpty); XCTAssertLessThanOrEqual(first(k, "Morgen 9 Uhr the and is of to you").count, 5) }
    }

    func testLinks() {
        let all: [TorqueLink] = [.open("day"), .note, .talk, .listen, .journal, .inbox, .pasted(.pdf, .file), .shared(SharedItem(kind: .text, text: "1+1 & ä=ö? #x\nneu", title: "T"), .ask), .shared(SharedItem(kind: .link, text: "https://a.de/?q=1&b=%20", title: ""), .summarize)]
        for l in all { XCTAssertEqual(l.url.flatMap { TorqueLink($0) }, l) }
        for s in ["torque://auth?code=1", "https://open/day", "torque://share?a=file&k=pdf&x=1", "torque://share?a=boese&k=text&x=1", "torque://"] { XCTAssertNil(URL(string: s).flatMap { TorqueLink($0) }, s) }
    }

    func testGroupsFromSignature() throws {
        func plist(_ v: Any) throws -> Data { try PropertyListSerialization.data(fromPropertyList: v, format: .xml, options: 0) }
        let rights: [String: Any] = ["com.apple.security.application-groups": ["group.zzz", "group.app.torque.ABC", "TEAM.*"]]
        func be(_ v: UInt32) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
        func le(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        let xml = try plist(rights)
        func join(_ parts: [Data]) -> Data { parts.reduce(Data(), +) }
        let blob = join([be(0xFADE_7171), be(UInt32(xml.count + 8)), xml])
        let sign = join([be(0xFADE_0CC0), be(0), be(1), be(5), be(20), blob])
        // Kopf mit einem fremden Befehl und danach LC_CODE_SIGNATURE
        let words: [UInt32] = [0xFEED_FACF, 0, 0, 2, 2, 32, 0, 0, 0x19, 16, 0, 0, 0x1D, 16, 64, UInt32(sign.count)]
        let head = join(words.map(le))
        let found = AppGroupFinder.groups(executable: head + sign)
        XCTAssertEqual(AppGroupFinder.ranked(found), ["group.app.torque.ABC", "group.zzz"])
        let fat = join([0xCAFE_BABE, 1, 0, 0, 28, 0, 0].map(be))
        XCTAssertEqual(AppGroupFinder.groups(executable: fat + head + sign), found)
        for cut in stride(from: 0, to: (head + sign).count, by: 7) { _ = AppGroupFinder.groups(executable: (head + sign).prefix(cut)) }
        let profile = join([Data([0x30, 0x82, 1]), try plist(["Entitlements": rights, "Name": "x"]), Data([0, 1, 2])])
        XCTAssertEqual(AppGroupFinder.groups(profile: profile), found)
        XCTAssertEqual(AppGroupFinder.groups(profile: Data("nichts".utf8)), [])
        XCTAssertFalse(AppGroupFinder.own("group.zzz"))
    }

    func testLines() {
        var f = WattFacts(now: now)
        f.next = ("Zahnarzt", now.addingTimeInterval(1800), now.addingTimeInterval(5400)); f.left = 1
        for bite in 0...10 { f.bite = bite; XCTAssertEqual(WattLines.line(f, calendar: cal).text, "„Zahnarzt“ um 14:30. Plan den Weg ein.") }
        f.next = ("Kino", now.addingTimeInterval(1800), now.addingTimeInterval(5400))
        XCTAssertEqual(WattLines.line(f, calendar: cal).pose, "point")
        // Kein Satz ist leer oder zu lang fürs mittlere Widget, keiner enthält Reste
        for hour in 0..<24 { for bite in [0, 4, 9] { for k in 0..<64 { for shift in 0..<3 {
            var g = WattFacts(now: cal.date(bySettingHour: hour, minute: 5, second: 0, of: now.addingTimeInterval(Double(shift) * 86_400))!)
            g.bite = bite
            if k & 1 > 0 { g.next = ("Besprechung mit dem ganzen Team im Haus", g.now.addingTimeInterval(k & 32 > 0 ? -60 : 4 * 3600), g.now.addingTimeInterval(6 * 3600)); g.left = k & 2 > 0 ? 5 : 1 }
            if k & 2 > 0 { g.tomorrow = ("Berufsschule", g.now.addingTimeInterval(80_000)) }
            if k & 4 > 0 { g.tasks = 3; g.topTask = "Steuer" }
            if k & 8 > 0 { g.overdue = k & 4 > 0 ? 1 : 3 }
            if k & 16 > 0 { g.streak = ("Klettern", k & 1 > 0 ? 12 : 0) }
            let t = WattLines.line(g, calendar: cal).text
            XCTAssertFalse(t.isEmpty); XCTAssertLessThan(t.count, 110, t); XCTAssertFalse(t.contains("\u{0}") || t.contains("Optional") || t.contains(" – "), t)
        } } } }
    }
}
