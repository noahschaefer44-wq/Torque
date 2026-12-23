import XCTest
@testable import TorqueCore

final class FestiveTests: XCTestCase {
    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date { Calendar(identifier: .gregorian).date(from: DateComponents(year: y, month: m, day: d, hour: 10))! }
    func testEaster() {
        for (y, m, d) in [(2024, 3, 31), (2025, 4, 20), (2026, 4, 5), (2027, 3, 28), (2028, 4, 16)] { let e = Festive.easter(y); XCTAssertEqual([e.month, e.day], [m, d], "\(y)") }
    }
    func testDays() {
        XCTAssertEqual(Festive.today(day(2026, 12, 24))?.costume, .santa)
        XCTAssertEqual(Festive.today(day(2026, 4, 6))?.costume, .ears)
        XCTAssertEqual(Festive.today(day(2027, 2, 8))?.name, "Fasching")       // Rosenmontag
        XCTAssertEqual(Festive.today(day(2027, 5, 6))?.name, "Christi Himmelfahrt")
        XCTAssertNil(Festive.today(day(2026, 12, 23)))
        XCTAssertEqual(Festive.today(day(2026, 12, 23), birthday: true)?.costume, .party)
    }
}
