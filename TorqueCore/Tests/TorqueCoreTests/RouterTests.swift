import XCTest
@testable import TorqueCore

final class RouterTests: XCTestCase {
    func testPlan() {
        for t in ["Trag morgen um 9 Uhr Zahnarzt ein", "morgen 9 Uhr Zahnarzt, danach einkaufen", "Erinnere mich an den Müll", "Plane meinen Samstag: Training, lernen, Oma anrufen"] {
            XCTAssertEqual(Router.intent(for: t), .plan, t)
        }
    }
    func testQuestionsStayChat() {
        for t in ["Was steht morgen um 9 Uhr an?", "Wie wird das Wetter heute?", "Wann ist mein nächster Termin?", "Erklär mir Nebenkosten"] {
            XCTAssertEqual(Router.intent(for: t), .chat, t)
        }
    }
    func testOthers() {
        XCTAssertEqual(Router.intent(for: "Tagebuch: heute war gut"), .journal)
        XCTAssertEqual(Router.intent(for: "Merk dir, dass Lena am Montag um 9 Uhr Dienst hat"), .remember)
        XCTAssertEqual(Router.intent(for: "Habe ich neue Mails?"), .mail)
    }
}
