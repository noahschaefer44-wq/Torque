import SwiftUI
import UIKit
import simd

/// Drei Lichter je Frequenz: Glut, Faden, kalte Spitze.
struct Palette: Equatable {
    var deep, warm, cold: SIMD3<Float>
    /// Farbe für Schrift und Marken. Aufgehellt, damit sie auf Schwarz lesbar bleibt.
    func accent(for state: CoreState) -> Color {
        if state == .alert { return Color(red: 1, green: 0.42, blue: 0.34) }
        let c = simd_mix(warm, [1, 1, 1], [0.08, 0.08, 0.08])
        return Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
    }
    static let night = Palette(deep: [0.72, 0.10, 0.03], warm: [0.92, 0.36, 0.16], cold: [1, 0.70, 0.52])
    static let focus = Palette(deep: [0.50, 0.56, 0.64], warm: [0.88, 0.92, 0.97], cold: [1, 1, 1])
    static let alarm = Palette(deep: [0.95, 0.07, 0.04], warm: [1, 0.36, 0.26], cold: [1, 0.80, 0.74])
}

enum Theme: String, CaseIterable, Identifiable {
    case bernstein, eis, moos, rubin, titan
    var id: String { rawValue }
    var name: String { switch self { case .bernstein: "Bernstein"; case .eis: "Eis"; case .moos: "Moos"; case .rubin: "Rubin"; case .titan: "Titan" } }
    var palette: Palette {
        switch self {
        case .bernstein: Palette(deep: [1, 0.42, 0.07], warm: [1, 0.70, 0.32], cold: [0.74, 0.88, 1])
        case .eis: Palette(deep: [0.06, 0.40, 1], warm: [0.38, 0.78, 1], cold: [0.92, 0.97, 1])
        case .moos: Palette(deep: [0.12, 0.70, 0.16], warm: [0.56, 0.96, 0.44], cold: [0.88, 1, 0.90])
        case .rubin: Palette(deep: [1, 0.12, 0.14], warm: [1, 0.50, 0.40], cold: [1, 0.88, 0.84])
        case .titan: Palette(deep: [0.36, 0.44, 0.58], warm: [0.76, 0.83, 0.93], cold: [1, 1, 1])
        }
    }
}

/// Alles, was man an Timely einstellen kann, ohne dass es andere Dienste betrifft.
struct Rig: Codable, Equatable {
    var look = Look()
    var nightRed = true, focusWhite = true, emergencyRed = true
    var clicks = 0.6                  // Stärke der Haptik, 0 = aus
    var intro = true                  // Startsequenz
    var watt = true                   // Figur im Chat und im Linux
    var lines = 3                     // Hinweise auf der Startseite
    var weather = true
    var startPage = "home"
    var tubeCurve = 1.0, tubeText = 1 // Wölbung, Schriftgröße 0…2
    var icon = "AppIcon"
    var lock = 0                      // Face ID: 0 aus, 1 Privates, 2 alles
    var greet = true
    var birthday = ""                 // MM-TT, damit Slimely daran denkt
    /// Was Slimely ohne Nachfrage darf. Mails senden und Löschen gibt es bewusst nicht.
    var maySort = true                // Post von selbst einordnen
    var mayRemind = true, mayPlan = true, mayScript = true
    init() {}
    /// Fehlende Felder aus älteren Fassungen behalten ihren Standard.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ into: inout T) { if let v = try? c.decodeIfPresent(T.self, forKey: k) { into = v } }
        get(.look, &look); get(.nightRed, &nightRed); get(.focusWhite, &focusWhite); get(.emergencyRed, &emergencyRed)
        get(.clicks, &clicks); get(.intro, &intro); get(.watt, &watt); get(.lines, &lines); get(.weather, &weather); get(.startPage, &startPage)
        get(.tubeCurve, &tubeCurve); get(.tubeText, &tubeText); get(.icon, &icon); get(.lock, &lock); get(.greet, &greet); get(.birthday, &birthday)
        get(.maySort, &maySort); get(.mayRemind, &mayRemind); get(.mayPlan, &mayPlan); get(.mayScript, &mayScript)
    }
}
enum Store {
    static func load<T: Decodable>(_ key: String, _ fallback: T) -> T {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } ?? fallback
    }
    static func save<T: Encodable>(_ key: String, _ value: T) { if let d = try? JSONEncoder().encode(value) { UserDefaults.standard.set(d, forKey: key) } }
}

/// Welches Design gerade gilt. „Ruhig“ folgt Hell und Dunkel von iOS, „Kern“ ist immer dunkel.
enum AppDesign {
    nonisolated(unsafe) static var calm = UserDefaults.standard.object(forKey: "look.calm") == nil || UserDefaults.standard.bool(forKey: "look.calm")
    static func pair(_ light: UInt32, _ dark: UInt32, _ a: CGFloat = 1, _ b: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { t in
            let night = t.userInterfaceStyle == .dark, hex = night ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: night ? b : a)
        })
    }
}
enum Ink {
    private static let amberWhite = Color(red: 0.965, green: 0.95, blue: 0.925)
    private static let calmPrimary = AppDesign.pair(0x1B1B1D, 0xF2F2F4), calmSecondary = AppDesign.pair(0x66666C, 0xA2A2A9), calmMuted = AppDesign.pair(0x707076, 0x96969D), calmLine = AppDesign.pair(0xE4E4E7, 0x2A2A2D)
    private static let calmPlate = AppDesign.pair(0xF2F2F5, 0x1C1C1F), calmField = AppDesign.pair(0xE8E8EC, 0x2C2C30), calmOn = AppDesign.pair(0xFFFFFF, 0x121214), calmWarn = AppDesign.pair(0xB3372B, 0xFF8D78), calmGround = AppDesign.pair(0xFFFFFF, 0x000000)
    static var primary: Color { AppDesign.calm ? calmPrimary : amberWhite }
    static var secondary: Color { AppDesign.calm ? calmSecondary : amberWhite.opacity(0.68) }
    static var muted: Color { AppDesign.calm ? calmMuted : amberWhite.opacity(0.54) }
    static var line: Color { AppDesign.calm ? calmLine : Color.white.opacity(0.10) }
    static var plate: Color { AppDesign.calm ? calmPlate : Color(red: 0.075, green: 0.063, blue: 0.05).opacity(0.94) }
    static var field: Color { AppDesign.calm ? calmField : Color.white.opacity(0.07) }
    static var onLight: Color { AppDesign.calm ? calmOn : Color(red: 0.07, green: 0.047, blue: 0.02) }
    static var warn: Color { AppDesign.calm ? calmWarn : Color(red: 1, green: 0.55, blue: 0.42) }
    /// Grund der ganzen Seite und der Fenster davor
    static var ground: Color { AppDesign.calm ? calmGround : .black }
    static var sheet: Color { AppDesign.calm ? calmGround : Color(red: 0.05, green: 0.043, blue: 0.035) }
}

/// Saira für alles, breit gestellt für Titel und Zahlen. Departure Mono nur für Linux und Code.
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
    static func wide(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font { Face.saira(scaled(size), weight, width: AppDesign.calm ? 100 : size >= 20 ? 125 : 112) }
    static func pixel(_ size: CGFloat) -> Font { .custom("DepartureMono-Regular", fixedSize: scaled(size)) }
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
private struct AccentKey: EnvironmentKey { static let defaultValue = Color(red: 1, green: 0.71, blue: 0.36) }
extension EnvironmentValues { var accent: Color { get { self[AccentKey.self] } set { self[AccentKey.self] = newValue } } }
