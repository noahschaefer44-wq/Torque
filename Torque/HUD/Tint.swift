import SwiftUI
import TorqueCore

/// Farben des ruhigen Designs. Jede gehört zu einem Bereich, nie zur Zierde.
enum Tint {
    static let green = AppDesign.pair(0x1B7F4B, 0x53C98A), blue = AppDesign.pair(0x2B5FD0, 0x8AAEFF), grey = AppDesign.pair(0x5C5C62, 0xB4B4BB), night = AppDesign.pair(0x24407F, 0x9DB4E8)
    static let orange = AppDesign.pair(0xA04E00, 0xFFB45C), red = AppDesign.pair(0xC8322B, 0xFF7D73), sand = AppDesign.pair(0x8A5A0B, 0xF0C88A)
    static let pencil = AppDesign.pair(0xD07A1C, 0xFFB45C)       // Joker und Lücken
    static let today = AppDesign.pair(0xF3F3F5, 0x17171A)
    static func of(_ a: PlanArea) -> Color {
        switch a { case .haut: blue; case .gym: green; case .haus, .arbeit: grey; case .bett: night; case .familie: sand; case .log: orange }
    }
    /// Farbiger Block im Kalender mit der Schrift darauf
    static func block(_ a: PlanArea) -> (fill: Color, text: Color) {
        switch a {
        case .haut: (Color(hex: 0x2B5FD0), .white)
        case .gym: (Color(hex: 0x1B7F4B), .white)
        case .haus: (AppDesign.pair(0x5C5C62, 0x4A4A50), .white)
        case .bett: (Color(hex: 0x24407F), .white)
        case .arbeit: (AppDesign.pair(0xE6E6E9, 0x2A2A2E), Ink.primary)
        case .familie: (Color(hex: 0xF7DDB4), Color(hex: 0x3A2206))
        case .log: (Color(hex: 0xA04E00), .white)
        }
    }
}
