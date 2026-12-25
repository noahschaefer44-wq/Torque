import SwiftUI
import TorqueCore
import UIKit

// Die Bildsprache der App in klein, für Widgets und Teilen-Menü. Theme.swift hängt am Kern und passt deshalb nicht hierher.

enum Tone {
    /// Folgt Hell und Dunkel. Das Teilen-Menü bleibt dunkel und bekommt so weiter Hell auf Schwarz.
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { t in
            let hex = t.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
    static let paper = pair(0x1B1B1D, 0xF2F2F4)
    static let quiet = pair(0x66666C, 0xA2A2A9)
    static let faint = pair(0xE4E4E7, 0x2A2A2D)
    static let ground = pair(0xFFFFFF, 0x000000)
    static func of(_ area: PlanArea) -> Color {
        switch area { case .haut: pair(0x2B5FD0, 0x8AAEFF); case .gym: pair(0x1B7F4B, 0x53C98A); case .haus, .arbeit: pair(0x5C5C62, 0xB4B4BB); case .bett: pair(0x24407F, 0x9DB4E8); case .familie: pair(0x8A5A0B, 0xF0C88A); case .log: pair(0xA04E00, 0xFFB45C) }
    }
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

/// Slimely als Bild. In getönten und klaren Widgets bleibt von Flächen nur die Form übrig, ein Bild behält dort seine Zeichnung.
@MainActor enum WattPicture {
    private static var made: [String: UIImage] = [:]
    static func make(_ pose: WattPose, height: CGFloat, accent: Color, date: Date) -> UIImage? {
        let look = SlimeWardrobe.shared.look, key = "\(pose.mood.rawValue) \(Int(height)) \(look.color) \(look.gear.rawValue)"
        if let hit = made[key] { return hit }
        let r = ImageRenderer(content: SlimeStill(mood: pose.mood, look: look).frame(width: height * 0.92, height: height))
        r.scale = 2; r.isOpaque = false
        guard let image = r.uiImage else { return nil }
        if made.count > 8 { made = [:] }
        made[key] = image
        return image
    }
}
