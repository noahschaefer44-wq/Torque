import SwiftUI
import TorqueCore

// Die Bildsprache der App in klein, für Widgets und Teilen-Menü. Theme.swift hängt am Kern und passt deshalb nicht hierher.

enum Tone {
    static let paper = Color(red: 0.965, green: 0.95, blue: 0.925)
    static let quiet = paper.opacity(0.68)
    static let faint = paper.opacity(0.22)
    static let amber = Color(red: 1, green: 0.72, blue: 0.37)
    static let glut = Color(red: 1, green: 0.42, blue: 0.07)
    static let cold = Color(red: 0.74, green: 0.88, blue: 1)
    static let ink = Color(red: 0.07, green: 0.047, blue: 0.02)
}
extension Font {
    /// Fest geschnittene Saira. Die verstellbare Datei der App kommt in Widgets nicht sicher mit ihrer Breite an.
    static func wide(_ size: CGFloat, _ style: Font.TextStyle = .title2) -> Font { .custom("TorqueWide-SemiBold", size: size, relativeTo: style) }
    static func ui(_ size: CGFloat, _ style: Font.TextStyle = .subheadline) -> Font { .custom("TorqueText-Medium", size: size, relativeTo: style) }
}
/// `WattFigure` fragt danach.
private struct AccentKey: EnvironmentKey { static let defaultValue = Tone.amber }
extension EnvironmentValues { var accent: Color { get { self[AccentKey.self] } set { self[AccentKey.self] = newValue } } }

extension Date {
    private static let de = Locale(identifier: "de_DE")
    var clock: String { formatted(.dateTime.locale(Self.de).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) }
    var weekday: String { formatted(.dateTime.locale(Self.de).weekday(.wide)) }
}

/// Der Kern als Zeichnung: Fäden, die aus der Glut nach außen laufen. Zur Stunde des nächsten Termins hin werden sie lang und hell.
struct CoreSketch: View {
    /// Richtung auf dem 24-Stunden-Ring, 0…1. nil = nichts steht an.
    var aim: Double?
    /// 0 weit weg … 1 gleich
    var heat = 0.4
    var accent = Tone.amber
    var body: some View {
        Canvas { g, size in
            let midX = Double(size.width) / 2, midY = Double(size.height) / 2, full = min(midX, midY), mid = CGPoint(x: midX, y: midY)
            var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
            func roll() -> Double { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Double(seed % 10_000) / 10_000 }
            // Vier Helligkeiten sammeln die Fäden, so bleiben es vier Zeichenbefehle
            var bands = Array(repeating: Path(), count: 4), sparks = Path()
            for i in 0..<150 {
                let turn = (Double(i) + roll() * 0.9) / 150, a = (turn - 0.25) * 2 * .pi
                var near = 0.0
                if let aim { let d = abs(turn - aim), gap = min(d, 1 - d); near = exp(-gap * gap / 0.006) }
                let from = 0.20 + roll() * 0.12, to = min(1, 0.46 + roll() * 0.20 + near * (0.18 + 0.22 * heat))
                let bend = (roll() - 0.5) * 0.34 * (1 - near)
                func at(_ r: Double, _ off: Double) -> CGPoint {
                    let dx: Double = cos(a + off) * r * full, dy: Double = sin(a + off) * r * full
                    return CGPoint(x: midX + dx, y: midY + dy)
                }
                let band = min(3, Int(roll() * 2.2 + near * 2.4))
                bands[band].move(to: at(from, -bend)); bands[band].addQuadCurve(to: at(to, 0), control: at((from + to) / 2, bend))
                if roll() > 0.55 || near > 0.6 { let r: Double = full * (near > 0.6 ? 0.012 : 0.008); sparks.addEllipse(in: Self.square(at(to, 0), r)) }
            }
            let glow = full * 0.62
            g.fill(Path(ellipseIn: Self.square(mid, glow)),
                   with: .radialGradient(Gradient(colors: [accent.opacity(0.42 + 0.25 * heat), Tone.glut.opacity(0.16), .clear]), center: mid, startRadius: 0, endRadius: glow))
            for (i, path) in bands.enumerated() {
                let tint: Color = [Tone.glut, accent, accent, Tone.paper][i], alpha: Double = [0.45, 0.55, 0.85, 0.95][i], width: Double = [0.007, 0.009, 0.012, 0.015][i]
                g.stroke(path, with: .color(tint.opacity(alpha)), style: StrokeStyle(lineWidth: max(0.5, full * width), lineCap: .round))
            }
            g.fill(sparks, with: .color(Tone.cold.opacity(0.9)))
            let core = full * 0.17
            g.fill(Path(ellipseIn: Self.square(mid, core)), with: .radialGradient(Gradient(colors: [.white, accent, accent.opacity(0)]), center: mid, startRadius: 0, endRadius: core))
        }
        .accessibilityHidden(true)
    }
    private static func square(_ c: CGPoint, _ r: Double) -> CGRect { CGRect(x: Double(c.x) - r, y: Double(c.y) - r, width: r * 2, height: r * 2) }
}

/// Watt als Bild. In getönten und klaren Widgets bleibt von Flächen nur die Form übrig, ein Bild behält dort seine Zeichnung.
@MainActor enum WattPicture {
    private static var made: [String: UIImage] = [:]
    static func make(_ pose: WattPose, height: CGFloat, accent: Color, date: Date) -> UIImage? {
        let costume = Festive.today(date)?.costume, key = "\(pose.rawValue) \(Int(height)) \(accent) \(costume?.rawValue ?? "")"
        if let hit = made[key] { return hit }
        let r = ImageRenderer(content: WattStill(pose: pose, tint: accent, costume: costume).frame(width: height * 0.76, height: height))
        r.scale = 2; r.isOpaque = false
        guard let image = r.uiImage else { return nil }
        if made.count > 8 { made = [:] }
        made[key] = image
        return image
    }
}
