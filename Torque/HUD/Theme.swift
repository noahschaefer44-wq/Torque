import SwiftUI
import UIKit

/// Alles, was man an Timely einstellen kann, ohne dass es andere Dienste betrifft.
struct Rig: Codable, Equatable {
    var clicks = 0.6                  // Stärke der Haptik, 0 = aus
    var icon = "AppIcon"
    var lock = 0                      // Face ID: 0 aus, 1 Privates, 2 alles
    var birthday = ""                 // MM-TT, damit Slimely daran denkt
    /// Was Slimely ohne Nachfrage darf. Mails senden und Löschen gibt es bewusst nicht.
    var maySort = true                // Post von selbst einordnen
    var mayRemind = true, mayPlan = true
    init() {}
    /// Fehlende Felder aus älteren Fassungen behalten ihren Standard.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ into: inout T) { if let v = try? c.decodeIfPresent(T.self, forKey: k) { into = v } }
        get(.clicks, &clicks); get(.icon, &icon); get(.lock, &lock); get(.birthday, &birthday)
        get(.maySort, &maySort); get(.mayRemind, &mayRemind); get(.mayPlan, &mayPlan)
    }
}
enum Store {
    static func load<T: Decodable>(_ key: String, _ fallback: T) -> T {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } ?? fallback
    }
    static func save<T: Encodable>(_ key: String, _ value: T) { if let d = try? JSONEncoder().encode(value) { UserDefaults.standard.set(d, forKey: key) } }
}

/// Hell, dunkel oder wie das iPhone. Gilt für alle Fenster der App.
enum Look: String, CaseIterable {
    case system, light, dark
    var name: String { switch self { case .system: "Wie iPhone"; case .light: "Hell"; case .dark: "Dunkel" } }
    /// Am Fenster statt je Ansicht: So wechseln auch offene Blätter mit.
    @MainActor func apply() {
        let style: UIUserInterfaceStyle = switch self { case .system: .unspecified; case .light: .light; case .dark: .dark }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for w in scene.windows where w.overrideUserInterfaceStyle != style { w.overrideUserInterfaceStyle = style }
        }
    }
}
enum AppDesign {
    static func pair(_ light: UInt32, _ dark: UInt32, _ a: CGFloat = 1, _ b: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { t in
            let night = t.userInterfaceStyle == .dark, hex = night ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: night ? b : a)
        })
    }
}
enum Ink {
    static let primary = AppDesign.pair(0x1B1B1D, 0xF2F2F4), secondary = AppDesign.pair(0x66666C, 0xA2A2A9), muted = AppDesign.pair(0x707076, 0x96969D), line = AppDesign.pair(0xE4E4E7, 0x2A2A2D)
    static let plate = AppDesign.pair(0xF2F2F5, 0x1C1C1F), field = AppDesign.pair(0xE8E8EC, 0x2C2C30), onLight = AppDesign.pair(0xFFFFFF, 0x121214), warn = AppDesign.pair(0xB3372B, 0xFF8D78)
    /// Grund der ganzen Seite und der Fenster davor
    static let ground = AppDesign.pair(0xFFFFFF, 0x000000), sheet = AppDesign.pair(0xFFFFFF, 0x000000)
}

/// Saira für alles
enum Face {
    private static func tag(_ s: String) -> Int { s.unicodeScalars.reduce(0) { $0 << 8 | Int($1.value) } }
    private static var cache: [String: Font] = [:]
    static func saira(_ size: CGFloat, _ weight: Font.Weight, width: CGFloat) -> Font {
        let w: CGFloat = switch weight { case .medium: 520; case .semibold: 600; case .bold: 660; default: 400 }
        let key = "\(size)-\(w)-\(width)"
        if let hit = cache[key] { return hit }
        let axes: [NSNumber: NSNumber] = [NSNumber(value: tag("wght")): NSNumber(value: Double(w)), NSNumber(value: tag("wdth")): NSNumber(value: Double(width))]
        let d = UIFontDescriptor(fontAttributes: [.name: "Saira-Thin", UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes])
        let f = Font(UIFont(descriptor: d, size: size))
        if cache.count > 200 { cache = [:] }
        cache[key] = f
        return f
    }
}
extension Font {
    /// Folgt der in iOS eingestellten Textgröße, bis zu einer Grenze, die das Layout noch trägt.
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { Face.saira(scaled(size), weight, width: 100) }
    static func wide(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font { Face.saira(scaled(size), weight, width: 100) }
    static func code(_ size: CGFloat) -> Font { .system(size: scaled(size), design: .monospaced) }
    static var read: Font { ui(17) }
    static var small: Font { ui(15) }
    private static func scaled(_ size: CGFloat) -> CGFloat { min(size * 1.35, UIFontMetrics.default.scaledValue(for: size)) }
}

extension Animation {
    static let torque = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.55)
    static let quick = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.22)
}
extension Color {
    init(hex: UInt32) { self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255) }
}
private struct AccentKey: EnvironmentKey { static let defaultValue = AppDesign.pair(0x2B5FD0, 0x8AAEFF) }
extension EnvironmentValues { var accent: Color { get { self[AccentKey.self] } set { self[AccentKey.self] = newValue } } }
