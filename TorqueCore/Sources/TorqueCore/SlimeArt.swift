import Foundation

public enum SlimeMood: String, Codable, Sendable { case calm, sulky, happy, asleep }
/// Was Slimely mit jedem Level dazubekommt.
public enum SlimeGear: String, Codable, CaseIterable, Sendable {
    case none, beanie, glasses, headphones, bow, party, crown
    public var name: String { switch self { case .none: "Nichts"; case .beanie: "Mütze"; case .glasses: "Brille"; case .headphones: "Kopfhörer"; case .bow: "Fliege"; case .party: "Partyhut"; case .crown: "Krone" } }
    public var level: Int { switch self { case .none: 1; case .beanie: 2; case .glasses: 3; case .headphones: 5; case .bow: 7; case .party: 9; case .crown: 12 } }
}
public enum SlimeTint: String, Codable, CaseIterable, Sendable {
    case blue, mint, peach, rose, honey, grape
    public var name: String { switch self { case .blue: "Blau"; case .mint: "Minze"; case .peach: "Pfirsich"; case .rose: "Rosa"; case .honey: "Honig"; case .grape: "Traube" } }
    public var level: Int { switch self { case .blue: 1; case .mint: 4; case .peach: 6; case .rose: 8; case .honey: 10; case .grape: 11 } }
    public var color: UInt32 { switch self { case .blue: 0x5B8DEF; case .mint: 0x5CC08A; case .peach: 0xF0A07A; case .rose: 0xE98BB0; case .honey: 0xF0B45B; case .grape: 0x9A82D9 } }
}

/// Slimely als Vielecke auf 200 × 200. App, Widgets und Symbol zeichnen dasselbe.
public enum SlimeArt {
    public static func mix(_ a: UInt32, _ b: UInt32, _ p: Double) -> UInt32 {
        func part(_ shift: UInt32) -> UInt32 { let x = Double((a >> shift) & 255), y = Double((b >> shift) & 255); return UInt32((x * (1 - p) + y * p).rounded()) << shift }
        return part(16) | part(8) | part(0)
    }
    private static func p(_ v: [(Double, Double)]) -> [InkPoint] { v.map { InkPoint($0.0, $0.1) } }
    private static let calm = p([(100, 46), (134, 54), (160, 82), (172, 118), (184, 146), (180, 166), (160, 170), (142, 164), (124, 172), (100, 168), (78, 173), (58, 165), (38, 171), (20, 164), (16, 146), (28, 118), (40, 82), (66, 54)])
    private static let sulky = p([(100, 92), (136, 96), (166, 112), (184, 136), (196, 154), (190, 170), (166, 172), (142, 168), (122, 174), (100, 170), (76, 175), (54, 168), (32, 173), (10, 168), (4, 154), (16, 136), (34, 112), (64, 96)])
    private static let happy = p([(100, 14), (130, 22), (150, 48), (156, 84), (160, 116), (156, 138), (140, 142), (126, 136), (112, 146), (98, 138), (84, 147), (70, 137), (56, 142), (44, 136), (40, 114), (44, 84), (50, 48), (70, 22)])
    private static let asleep = p([(100, 84), (138, 88), (166, 106), (182, 132), (192, 152), (186, 169), (162, 172), (140, 167), (120, 174), (98, 169), (76, 175), (54, 167), (32, 172), (12, 166), (8, 150), (18, 130), (34, 106), (62, 88)])

    /// `plain`: gerader Mund, so schaut er vom App-Symbol.
    /// `inside`: Zeichnung aus dem Katalog, die er gerade verschluckt hat. `blink` schließt die Augen, `look` verschiebt den Blick, `talk` öffnet den Mund (0…1).
    public static func shapes(_ mood: SlimeMood, color c: UInt32 = 0x5B8DEF, inside: String? = nil, gear: SlimeGear = .none, blink: Bool = false, look: Double = 0, talk: Double = 0, shadow: Bool = true, plain: Bool = false) -> [InkShape] {
        let ink = mix(c, 0x0A1230, 0.72), low = mix(c, 0x0A1230, 0.16), cheek = mix(c, 0xFF7FA0, 0.62)
        let body: [InkPoint], top: Double, eye: Double, gap: Double
        switch mood {
        case .calm: (body, top, eye, gap) = (calm, 46, 112, 32)
        case .sulky: (body, top, eye, gap) = (sulky, 92, 134, 32)
        case .happy: (body, top, eye, gap) = (happy, 14, 78, 27)
        case .asleep: (body, top, eye, gap) = (asleep, 84, 130, 32)
        }
        func fill(_ v: [(Double, Double)], _ color: UInt32, _ alpha: Double = 1) -> InkShape { InkShape(InkEngine.smooth(p(v + [v[0]])), color, alpha: alpha) }
        func line(_ v: [(Double, Double)], _ w: Double, _ seed: Int, _ color: UInt32) -> InkShape { InkShape(InkEngine.stroke(p(v), width: w, seed: seed), color) }
        func dot(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ color: UInt32) -> InkShape { InkEngine.dot(x, y, rx, ry, color) }
        let ring = InkEngine.smooth(body + [body[0]])
        var out: [InkShape] = []
        if shadow { out.append(mood == .happy ? fill([(60, 178), (100, 174), (140, 178), (100, 184)], 0, 0.10) : fill([(20, 176), (100, 170), (180, 176), (100, 184)], 0, 0.09)) }
        out.append(InkShape(ring, c))
        if mood == .happy { out.append(fill([(48, 110), (70, 124), (100, 128), (132, 122), (154, 106), (158, 132), (140, 140), (112, 143), (84, 144), (56, 140), (44, 130)], low)) }
        else { out.append(fill([(22, 146), (58, 156), (100, 160), (144, 156), (180, 146), (180, 164), (160, 168), (124, 170), (100, 166), (78, 171), (38, 169), (20, 162)], low)) }
        if let inside {
            let side = mood == .sulky || mood == .asleep ? 32.0 : 56.0, x0 = 100 - side / 2, y0 = top + 6
            for s in InkEngine.draw(inside) { out.append(InkShape(s.points.map { InkPoint(x0 + $0.x / 100 * side, y0 + $0.y / 100 * side) }, s.color)) }
            out.append(InkShape(ring, c, alpha: 0.28))
        }
        let hx = mood == .happy ? 64.0 : mood == .calm ? 62 : 58, hy = top + (mood == .calm || mood == .happy ? 24 : 16)
        out.append(fill([(hx - 8, hy + 12), (hx - 3, hy - 3), (hx + 14, hy - 13), (hx + 16, hy - 7), (hx + 5, hy + 2), (hx, hy + 14)], 0xFFFFFF)); out.append(dot(hx - 8, hy + 23, 3.6, 4.4, 0xFFFFFF))
        out.append(InkShape(InkEngine.stroke(body + [body[0]], width: 5, seed: 3), ink))
        for (i, x) in [100 - gap, 100 + gap].enumerated() {
            if mood == .asleep { out.append(line([(x - 9, eye), (x, eye + 5), (x + 9, eye)], 4.4, 30 + i, ink)) }
            else if mood == .happy { out.append(line([(x - 10, eye + 4), (x, eye - 7), (x + 10, eye + 4)], 5, 30 + i, ink)) }
            else if blink { out.append(line([(x - 9, eye + 1), (x, eye + 4), (x + 9, eye + 1)], 4.4, 30 + i, ink)) }
            else {
                let e = x + look
                out += [dot(e, eye, 9, mood == .calm ? 11.5 : 8, ink), dot(e - 3, eye - 4, 3.4, 4, 0xFFFFFF), dot(e + 3, eye + 5, 1.7, 1.7, 0xFFFFFF)]
            }
            if mood == .sulky { out.append(i == 0 ? line([(x - 13, eye - 16), (x + 12, eye - 9)], 4.6, 40, ink) : line([(x - 12, eye - 9), (x + 13, eye - 16)], 4.6, 41, ink)) }
            out.append(dot(x + (i == 0 ? -13 : 13), eye + 15, 8, 4.6, cheek))
        }
        let mouth = mix(c, 0x5A1030, 0.75)
        if talk > 0.08, mood != .asleep { out += [dot(100, eye + 13, 5 + 3 * talk, 3 + 7 * talk, mouth)] }
        else {
            switch mood {
            case .calm: out.append(plain ? line([(92, eye + 10), (100, eye + 10.5), (108, eye + 10)], 3.6, 50, ink) : line([(91, eye + 7), (95, eye + 13), (100, eye + 8), (105, eye + 13), (109, eye + 7)], 3.6, 50, ink))
            case .sulky: out.append(line([(92, eye + 12), (100, eye + 8), (108, eye + 12)], 3.8, 50, ink))
            case .asleep: out += [dot(100, eye + 11, 4, 3.4, ink), dot(112, eye + 14, 9, 9, ink), dot(112, eye + 14, 7, 7, 0xE8F0FF)]
            case .happy: out += InkEngine.blob(p([(88, eye + 6), (100, eye + 9), (112, eye + 6), (106, eye + 20), (94, eye + 20)]), mouth, width: 3, seed: 50, ink: ink) + [dot(100, eye + 17, 5, 3, 0xFF8FA8)]
            }
        }
        if mood == .happy { out += [dot(26, 120, 5, 6, c), dot(176, 108, 6, 7, c), dot(168, 150, 4, 4, c)] }
        // Accessoires hängen am Scheitel oder an den Augen
        func b(_ v: [(Double, Double)], _ color: UInt32, _ seed: Int, _ w: Double = 4) { out += InkEngine.blob(p(v), color, width: w, seed: seed) }
        let t = top
        switch gear {
        case .none: break
        case .beanie: b([(58, t + 20), (64, t - 8), (100, t - 24), (136, t - 8), (142, t + 20), (100, t + 10)], 0xE2503F, 60); b([(52, t + 14), (100, t + 3), (148, t + 14), (148, t + 28), (100, t + 17), (52, t + 28)], 0xFFF3DE, 61); b([(90, t - 24), (100, t - 38), (112, t - 26), (101, t - 16)], 0xFFF3DE, 62, 3)
        case .glasses:
            for x in [100 - gap, 100 + gap] { out.append(InkShape(InkEngine.stroke(InkEngine.oval(x, eye, 18, 17) + [InkPoint(x + 18, eye)], width: 4.4, seed: 63), InkEngine.black)) }
            out.append(line([(100 - gap + 18, eye - 2), (100, eye - 6), (100 + gap - 18, eye - 2)], 4, 64, InkEngine.black))
        case .headphones: out.append(line([(100 - gap - 24, eye), (100 - gap - 14, t + 4), (100, t - 12), (100 + gap + 14, t + 4), (100 + gap + 24, eye)], 9, 65, InkEngine.black)); b([(34, eye - 16), (50, eye - 18), (54, eye + 6), (40, eye + 14), (30, eye)], 0xE2503F, 66); b([(166, eye - 16), (150, eye - 18), (146, eye + 6), (160, eye + 14), (170, eye)], 0xE2503F, 67)
        case .bow: b([(100, eye + 30), (76, eye + 20), (72, eye + 42), (100, eye + 34)], 0xE2503F, 68); b([(100, eye + 30), (124, eye + 20), (128, eye + 42), (100, eye + 34)], 0xE2503F, 69); b([(94, eye + 27), (106, eye + 27), (107, eye + 38), (93, eye + 38)], 0xE2503F, 70, 3)
        case .party: b([(76, t + 12), (102, t - 42), (126, t + 10), (100, t + 6)], 0xFFE38A, 71); out.append(line([(86, t - 8), (116, t - 12)], 5, 72, 0xE2503F)); out.append(dot(102, t - 44, 7, 7, 0xE2503F))
        case .crown: b([(64, t + 14), (62, t - 20), (80, t - 6), (100, t - 30), (120, t - 6), (138, t - 20), (136, t + 14), (100, t + 6)], 0xFFC777, 73); out += [dot(100, t - 6, 4, 4, 0xE2503F), dot(78, t + 2, 3, 3, 0x4FB3A5), dot(122, t + 2, 3, 3, 0x4FB3A5)]
        }
        return out
    }
    /// Zeichenfläche, in der auch ein Hut Platz hat
    public static let frame = (x: 0.0, y: -30.0, width: 200.0, height: 218.0)
}
