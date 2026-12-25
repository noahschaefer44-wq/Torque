import XCTest
@testable import TorqueCore
/// ICON_OUT=Ordner schreibt das App-Symbol als SVG
final class IconTests: XCTestCase {
    func testIcon() throws {
        guard let out = ProcessInfo.processInfo.environment["ICON_OUT"] else { return }
        func svg(_ s: [InkShape], _ back: String, _ frame: String) -> String {
            let p = s.map { "<path fill=\"#\(String(format: "%06x", Int($0.color)))\" fill-opacity=\"\($0.alpha)\" d=\"M" + $0.points.map { String(format: "%.2f %.2f", $0.x, $0.y) }.joined(separator: "L") + "Z\"/>" }.joined()
            return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1024\" height=\"1024\" viewBox=\"\(frame)\"><rect x=\"-200\" y=\"-200\" width=\"700\" height=\"700\" fill=\"\(back)\"/>\(p)</svg>"
        }
        let a = SlimeArt.shapes(.calm, shadow: true, plain: true), b = SlimeArt.shapes(.asleep, shadow: false), c = SlimeArt.shapes(.calm, gear: .beanie, shadow: true, plain: true)
        try svg(a, "#FFFFFF", "-25 -14 250 250").write(toFile: out + "/AppIcon.svg", atomically: true, encoding: .utf8)
        try svg(b, "#0B1330", "-25 5 250 250").write(toFile: out + "/IconNacht.svg", atomically: true, encoding: .utf8)
        try svg(c, "#FFE08A", "-32 -34 264 264").write(toFile: out + "/IconMuetze.svg", atomically: true, encoding: .utf8)
    }
}
