import Foundation

public struct InkPoint: Hashable, Sendable { public var x: Double, y: Double; public init(_ x: Double, _ y: Double) { self.x = x; self.y = y } }
/// Fertige Fläche: Vieleck und Farbe als 0xRRGGBB.
public struct InkShape: Sendable { public var points: [InkPoint]; public var color: UInt32; public var alpha: Double; public init(_ points: [InkPoint], _ color: UInt32, alpha: Double = 1) { self.points = points; self.color = color; self.alpha = alpha } }

/// Tuschestriche mit schwankender Breite. Alle kleinen Bilder und Slimely werden damit gezeichnet.
public enum InkEngine {
    public static let black: UInt32 = 0x1B1206
    /// Fester Zufall: dieselbe Zeichnung sieht immer gleich aus.
    struct Dice { var s: UInt64; init(_ seed: Int) { s = UInt64(bitPattern: Int64(seed)) &* 0x9E3779B97F4A7C15 | 1 }
        mutating func next() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s >> 11) / 9007199254740992 } }

    /// Weiche Kurve durch alle Punkte (Catmull-Rom).
    public static func smooth(_ p: [InkPoint], steps n: Int = 7) -> [InkPoint] {
        guard p.count > 1 else { return p }
        if p.count == 2 { return (0...n).map { let t = Double($0) / Double(n); return InkPoint(p[0].x + (p[1].x - p[0].x) * t, p[0].y + (p[1].y - p[0].y) * t) } }
        let q = [p[0]] + p + [p[p.count - 1]]
        var out: [InkPoint] = []
        func mix(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ t: Double) -> Double {
            let one: Double = 2 * b + (c - a) * t
            let two: Double = (2 * a - 5 * b + 4 * c - d) * t * t
            let three: Double = (3 * b - a - 3 * c + d) * t * t * t
            return 0.5 * (one + two + three)
        }
        for i in 1..<(q.count - 2) {
            let a = q[i - 1], b = q[i], c = q[i + 1], d = q[i + 2]
            for k in 0..<n { let t = Double(k) / Double(n); out.append(InkPoint(mix(a.x, b.x, c.x, d.x, t), mix(a.y, b.y, c.y, d.y, t))) }
        }
        return out + [p[p.count - 1]]
    }

    public static func stroke(_ p: [InkPoint], width: Double, seed: Int = 1) -> [InkPoint] {
        let s = smooth(p); guard s.count > 1 else { return [] }
        var dice = Dice(seed), left: [InkPoint] = [], right: [InkPoint] = []
        let phase = dice.next() * 6
        for i in s.indices {
            let a = s[max(0, i - 1)], b = s[min(s.count - 1, i + 1)], dx = b.x - a.x, dy = b.y - a.y
            let h = max(0.0001, (dx * dx + dy * dy).squareRoot()), t = Double(i) / Double(s.count - 1)
            let swell: Double = 0.72 + 0.3 * sin(phase + t * 5) + 0.16 * dice.next()
            let end: Double = 0.55 + 0.45 * min(1, min(t, 1 - t) * 9 + 0.25)
            let v: Double = width / 2 * swell * end
            let x = s[i].x + (dice.next() - 0.5) * 0.4, y = s[i].y + (dice.next() - 0.5) * 0.4
            left.append(InkPoint(x - dy / h * v, y + dx / h * v)); right.append(InkPoint(x + dy / h * v, y - dx / h * v))
        }
        return left + right.reversed()
    }
    public static func blob(_ p: [InkPoint], _ color: UInt32, width: Double, seed: Int, ink: UInt32 = black) -> [InkShape] {
        guard let first = p.first else { return [] }
        let ring = p + [first]
        return [InkShape(smooth(ring), color)] + (width > 0 ? [InkShape(stroke(ring, width: width, seed: seed), ink)] : [])
    }
    public static func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> [InkPoint] {
        (0..<8).map { let a = Double($0) * .pi / 4; return InkPoint(x + rx * cos(a), y + ry * sin(a)) }
    }
    public static func dot(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ color: UInt32) -> InkShape { let o = oval(x, y, rx, ry); return InkShape(smooth(o + [o[0]]), color) }

    // MARK: Kurzschrift des Katalogs

    public static let colors: [Character: UInt32] = ["A": 0xFFC777, "O": 0xF2A23F, "C": 0xFFF3DE, "W": 0xFFFFFF, "K": 0x1B1206, "B": 0x5B8DEF, "R": 0xE2503F, "G": 0x8CC152, "N": 0xB98A52, "D": 0x8A5A30, "S": 0xD9D6CE,
                                                     "M": 0xD98AC0, "L": 0xCFE0FF, "Y": 0xFFE38A, "Z": 0x5C5C62, "T": 0x4FB3A5, "P": 0xF0C6B4]
    /// Eine Zeichnung auf 100 × 100. b Fläche mit Rand, a Fläche, i Strich, d Oval. Unlesbares wird ausgelassen.
    public static func draw(_ code: String) -> [InkShape] {
        var out: [InkShape] = []
        for (i, part) in code.split(separator: ";").prefix(60).enumerated() {
            let words = part.split(separator: " ")
            guard let head = words.first, head.count >= 3, let color = colors[head[head.index(after: head.startIndex)]], let w = Double(head.dropFirst(2)), (0...30).contains(w) else { continue }
            let p = words.dropFirst().prefix(60).compactMap { s -> InkPoint? in
                let n = s.split(separator: ","); guard n.count == 2, let x = Double(n[0]), let y = Double(n[1]), abs(x) < 200, abs(y) < 200 else { return nil }
                return InkPoint(x, y)
            }
            switch head.first {
            case "b" where p.count > 2: out += blob(p, color, width: w, seed: i + 1)
            case "a" where p.count > 2: out.append(InkShape(smooth(p), color))
            case "i" where p.count > 1:
                if color != black, w >= 5 { out.append(InkShape(stroke(p, width: w + 3, seed: i + 1), black)) }
                out.append(InkShape(stroke(p, width: w, seed: i + 1), color))
            case "d" where p.count == 2: out += blob(oval(p[0].x, p[0].y, p[1].x, p[1].y), color, width: w, seed: i + 1)
            default: continue
            }
        }
        return out
    }
}
