import SwiftUI
import simd

struct Palette: Equatable {
    var main: SIMD3<Float>      // Kern
    var second: SIMD3<Float>    // Ringe und Zuhören
    var hot: SIMD3<Float>       // Denken

    /// Jeder Zustand hat seine eigene Farbe innerhalb des Themas.
    func colors(for state: CoreState) -> (SIMD3<Float>, SIMD3<Float>) {
        switch state {
        case .idle, .speaking: (main, second)
        case .listening: (second, main)
        case .thinking: (hot, second)
        case .alert: ([1, 0.16, 0.12], [1, 0.5, 0.3])
        }
    }
    func accent(for state: CoreState) -> Color {
        let c = colors(for: state).0
        // Für Text aufhellen, damit er auf Schwarz lesbar bleibt
        let m = simd_mix(c, [1, 1, 1], [0.22, 0.22, 0.22])
        return Color(red: Double(m.x), green: Double(m.y), blue: Double(m.z))
    }
}

enum Theme: String, CaseIterable, Identifiable {
    case auto, eis, esse, polar, rubin, titan
    var id: String { rawValue }
    var name: String {
        switch self {
        case .auto: "Tageszeit"; case .eis: "Eis"; case .esse: "Esse"
        case .polar: "Polar"; case .rubin: "Rubin"; case .titan: "Titan"
        }
    }
    var palette: Palette {
        switch self {
        case .auto: Theme.now().palette
        case .eis: Palette(main: [0.16, 0.72, 1.0], second: [0.62, 0.93, 1.0], hot: [1.0, 0.52, 0.14])
        case .esse: Palette(main: [1.0, 0.42, 0.10], second: [1.0, 0.80, 0.45], hot: [0.35, 0.80, 1.0])
        case .polar: Palette(main: [0.14, 0.92, 0.62], second: [0.72, 1.0, 0.86], hot: [0.98, 0.86, 0.25])
        case .rubin: Palette(main: [1.0, 0.18, 0.26], second: [1.0, 0.62, 0.55], hot: [1.0, 0.74, 0.30])
        case .titan: Palette(main: [0.72, 0.78, 0.86], second: [1.0, 1.0, 1.0], hot: [0.35, 0.72, 1.0])
        }
    }
    /// Morgens Polar, tags Eis, abends Esse, nachts gedämpftes Rubin.
    static func now(_ date: Date = Date()) -> Theme {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<10: .polar; case 10..<17: .eis; case 17..<23: .esse; default: .rubin
        }
    }
}

enum Ink {
    static let primary = Color.white.opacity(0.94)
    static let secondary = Color.white.opacity(0.66)
    static let muted = Color.white.opacity(0.52)
    static let line = Color.white.opacity(0.10)
    static let plate = Color(white: 0.09).opacity(0.92)
}

extension Font {
    /// Folgt der in iOS eingestellten Textgröße, bis zu einer Grenze, die das Layout noch trägt.
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: scaled(size), weight: weight) }
    /// Breite Schrift nur für Seitentitel und große Zahlen. Kleiner als 26 bleibt sie normal.
    static func wide(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        size >= 26 ? .system(size: scaled(size), weight: weight).width(.expanded) : .system(size: scaled(size), weight: weight)
    }
    static var read: Font { ui(17) }
    static var small: Font { ui(14) }
    private static func scaled(_ size: CGFloat) -> CGFloat { min(size * 1.35, UIFontMetrics.default.scaledValue(for: size)) }
}

extension Animation {
    static let torque = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.55)
    static let quick = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.22)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

private struct AccentKey: EnvironmentKey { static let defaultValue = Color.cyan }
extension EnvironmentValues { var accent: Color { get { self[AccentKey.self] } set { self[AccentKey.self] = newValue } } }
