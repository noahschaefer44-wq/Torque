import SwiftUI
import TorqueCore

/// Watt, der Funker. Eigene Figur, komplett gezeichnet: Tusche, Papier und ein Halbton in der Farbe des Bereichs.
struct WattFigure: View {
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.accent) private var accent
    var pose: WattPose
    var tint: Color?
    /// Echter Pegel der Stimme. Ohne ihn bewegt sich der Mund im Takt.
    var level: (() -> Float)?
    var facingLeft = false
    /// Verkleidung des Tages. Von selbst an Feiertagen, sonst von außen.
    var costume: Costume? = Festive.today(Date())?.costume
    @State private var since = Date()
    @State private var last: WattPose = .idle

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: calm)) { t in
            let pose = motion(t.date), base = tint ?? accent
            Canvas { g, size in
                let k = min(size.width / 400, size.height / (costume == nil && pose.cans > 0.99 ? 520 : 575))
                g.translateBy(x: (size.width - 400 * k) / 2, y: size.height - 520 * k)
                g.scaleBy(x: k, y: k)
                WattDrawing(ink: Color(red: 0.08, green: 0.045, blue: 0.02), paper: base.mix(with: .white, by: 0.38), half: base.mix(with: .black, by: 0.28), linen: base.mix(with: .white, by: 0.78),
                            m: pose, costume: costume).draw(&g)
            }
        }
        .scaleEffect(x: facingLeft ? -1 : 1)
        .animation(calm ? nil : .spring(duration: 0.5, bounce: 0.15), value: facingLeft)
        .onChange(of: pose, initial: true) { old, _ in last = old; since = Date() }
        .accessibilityElement().accessibilityLabel("Watt")
    }

    /// Mischt alte und neue Haltung, dazu Atmen, Blinzeln und Mundbewegung.
    private func motion(_ now: Date) -> WattMotion {
        let t = now.timeIntervalSinceReferenceDate, x = calm ? 1 : min(1, now.timeIntervalSince(since) / 0.45), f = x * x * (3 - 2 * x)
        var m = WattMotion.of(last).mixed(WattMotion.of(pose), f)
        guard !calm else { return m }
        m.breath = sin(t * 1.5) * 2.2
        let blink = t.truncatingRemainder(dividingBy: 4.7)
        if blink < 0.16 { m.lid = max(m.lid, sin(blink / 0.16 * .pi)) }
        m.look += sin(t * 0.37) > 0.82 ? 0.9 : 0
        if pose == .talk || pose == .point {
            let own = level.map { Double($0()) } ?? max(0, 0.35 + 0.35 * sin(t * 17) + 0.25 * sin(t * 29))
            m.open = min(1, own * 1.5); m.tilt += sin(t * 2.3) * 1.6
        }
        if pose == .suitUp {
            // Kopfhörer aufsetzen: greifen, aufsetzen, einmal nachfedern
            let s = now.timeIntervalSince(since), f = min(1, max(0, (s - 0.35) / 0.55))
            m.cans = f * f * (3 - 2 * f); m.lid = s < 0.9 ? 0.7 : 0.3; m.tilt = s > 0.9 ? sin((s - 0.9) * 14) * exp(-(s - 0.9) * 5) * 6 : 0
        }
        if pose == .wave { m.tilt += sin(t * 5) * 1.5 }
        if pose == .sleepy { m.lid = 0.9 + sin(t * 0.8) * 0.08; m.tilt = 4 + sin(t * 0.8) * 3 }
        if pose == .listen { m.tilt += sin(t * 1.1) * 0.8 }
        if pose == .think { m.tap = max(0, sin(t * 8)) }
        // Im Leerlauf trinkt er ab und zu
        if pose == .idle || pose == .sip {
            let c = pose == .sip ? min(1, now.timeIntervalSince(since) / 3) : (t.truncatingRemainder(dividingBy: 23) - 19) / 3
            if c > 0, c < 1 { m.sip = min(1, sin(c * .pi) * 1.35); m.lid = max(m.lid, m.sip * 0.75) }
        }
        m.steam = t
        return m
    }
}

/// Standbild ohne Bewegung, für Widgets.
struct WattStill: View {
    var pose: WattPose
    var tint: Color
    var costume: Costume?
    var body: some View {
        Canvas { g, size in
            let k = min(size.width / 400, size.height / (costume == nil ? 520 : 575))
            g.translateBy(x: (size.width - 400 * k) / 2, y: size.height - 520 * k)
            g.scaleBy(x: k, y: k)
            WattDrawing(ink: Color(red: 0.08, green: 0.045, blue: 0.02), paper: tint.mix(with: .white, by: 0.38), half: tint.mix(with: .black, by: 0.28), linen: tint.mix(with: .white, by: 0.78),
                        m: .of(pose), costume: costume).draw(&g)
        }
    }
}

struct WattMotion {
    enum Arm { case mug, key, point, none }
    enum Mouth { case flat, smirk, o }
    var brow = 0.0, lid = 0.5, look = 0.0, tilt = 0.0, open = 0.0, tap = 0.0, sip = 0.0, breath = 0.0, steam = 0.0, cover = 0.0, peek = 0.0, cans = 1.0
    var arm = Arm.mug, mouth = Mouth.flat
    static func of(_ p: WattPose) -> WattMotion {
        switch p {
        case .idle: WattMotion(brow: 0.9, lid: 0.55, look: -0.2)
        case .sip: WattMotion(brow: 0.6, lid: 0.6)
        case .listen: WattMotion(brow: 0.5, lid: 0.25, look: 0.6, tilt: 5)
        case .think: WattMotion(brow: 1.1, lid: 0.62, look: -1, tilt: -2, arm: .key)
        case .talk: WattMotion(brow: 0.6, lid: 0.42)
        case .smirk: WattMotion(brow: 1.35, lid: 0.5, tilt: 2, mouth: .smirk)
        case .point: WattMotion(brow: 1.25, lid: 0.46, arm: .point, mouth: .smirk)
        case .hide: WattMotion(brow: 0.3, lid: 1, tilt: 3, cover: 1, arm: .none)
        case .peek: WattMotion(brow: 1.3, lid: 0.3, look: 1, tilt: -2, cover: 1, peek: 1, arm: .none, mouth: .smirk)
        case .suitUp: WattMotion(brow: 0.8, lid: 0.6, cans: 0)
        case .sleepy: WattMotion(brow: 0, lid: 0.9, tilt: 4)
        case .wave: WattMotion(brow: 0.9, lid: 0.35, arm: .point, mouth: .smirk)
        case .worry: WattMotion(brow: -0.5, lid: 0.2, tilt: 3, mouth: .o)
        }
    }
    func mixed(_ b: WattMotion, _ f: Double) -> WattMotion {
        func l(_ x: Double, _ y: Double) -> Double { x + (y - x) * f }
        return WattMotion(brow: l(brow, b.brow), lid: l(lid, b.lid), look: l(look, b.look), tilt: l(tilt, b.tilt), cover: l(cover, b.cover), peek: l(peek, b.peek), cans: l(cans, b.cans), arm: f < 0.5 ? arm : b.arm, mouth: f < 0.5 ? mouth : b.mouth)
    }
}

private struct WattDrawing {
    var ink, paper, half, linen: Color
    var m: WattMotion
    var costume: Costume?

    func draw(_ g: inout GraphicsContext) {
        // Heller Saum, damit die Tusche auf Schwarz stehen bleibt
        // Unten rund abgeschlossen wie ein Aufkleber. Am Tisch schließt ihn die Tischkante ab.
        let desk = m.arm == .key, l = m.cover > 0.01 ? 62.0 : 69.0, r = m.cover > 0.01 ? 370.0 : 348.0
        let hem = Ink2D.path("M\(l) 481Q\((l + r) / 2) 527 \(r) 480")
        var cut = hem
        cut.addLine(to: CGPoint(x: 480, y: 470)); cut.addLine(to: CGPoint(x: 480, y: -120)); cut.addLine(to: CGPoint(x: -80, y: -120)); cut.addLine(to: CGPoint(x: -80, y: 470)); cut.closeSubpath()
        func pass(_ outline: Color?, _ color: Color, _ width: CGFloat) {
            var inner = g
            if !desk { inner.clip(to: cut) }
            var pen = Pen(g: inner, outline: outline); parts(&pen)
            if !desk { g.stroke(hem, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round)) }
        }
        pass(paper, paper, 16); pass(nil, ink, 6)
    }

    /// Ein Stift, der alles entweder als Saum oder richtig zeichnet.
    struct Pen {
        var g: GraphicsContext
        var outline: Color?
        func line(_ d: String, _ ink: Color, _ w: CGFloat = 6, opacity: Double = 1) {
            if outline != nil, opacity < 1 { return }
            g.stroke(Ink2D.path(d), with: .color((outline ?? ink).opacity(opacity)), style: StrokeStyle(lineWidth: outline == nil ? w : w + 10, lineCap: .round, lineJoin: .round))
        }
        func shape(_ d: String, _ fill: Color, _ ink: Color, _ w: CGFloat = 6) {
            if outline == nil { g.fill(Ink2D.path(d), with: .color(fill)) }
            line(d, ink, w)
        }
        func fill(_ d: String, _ c: Color) { if outline == nil { g.fill(Ink2D.path(d), with: .color(c)) } }
        func dots(_ d: String, _ c: Color, _ opacity: Double) {
            guard outline == nil else { return }
            var h = g; let p = Ink2D.path(d); h.clip(to: p); h.opacity = opacity
            let b = p.boundingRect, a = 35.0 * .pi / 180
            var all = Path()
            for i in -60...60 { for j in 0...70 {
                let x = Double(i) * 9, y = Double(j) * 9, q = CGPoint(x: x * cos(a) - y * sin(a) + 200, y: x * sin(a) + y * cos(a) + 60)
                if b.contains(q) { all.addEllipse(in: CGRect(x: q.x - 2.3, y: q.y - 2.3, width: 4.6, height: 4.6)) }
            } }
            h.fill(all, with: .color(c))
        }
        func turned(_ degrees: Double, around c: CGPoint, scale: Double = 1, up: Double = 0) -> Pen {
            var p = self
            p.g.translateBy(x: c.x, y: c.y + up); p.g.rotate(by: .degrees(degrees)); p.g.scaleBy(x: scale, y: scale); p.g.translateBy(x: -c.x, y: -c.y)
            return p
        }
    }

    private func parts(_ p: inout Pen) {
        let body = p.turned(0, around: .zero, up: m.breath * 0.5)
        body.shape("M66 540C64 446 78 392 118 366C142 352 164 346 176 334L246 332C258 346 286 352 306 368C338 394 346 448 344 540Z", paper, ink)
        body.shape("M112 372C126 362 146 354 160 348L210 442L256 346C272 352 288 358 300 366C312 410 314 470 312 540L98 540C96 466 100 412 112 372Z", half, ink)
        body.dots("M112 372C100 412 96 466 98 540L150 540C138 470 132 410 140 358Z", ink, 0.55)
        for i in 0..<3 { body.line("M170 \(468 + i * 18)l10 8l10 -8l10 8l10 -8l10 8l10 -8l10 8l10 -8", ink, 3) }
        body.shape("M178 286L174 340Q208 366 246 338L244 286Z", paper, ink)
        body.dots("M178 300Q210 326 244 302L245 322Q212 344 176 324Z", ink, 0.7)
        body.shape("M174 330L150 346L186 392L210 362Z", linen, ink); body.shape("M246 328L268 344L236 390L210 362Z", linen, ink)
        body.shape("M210 362L198 380L206 392L196 448L212 466L226 446L216 392L224 380Z", ink, ink, 4)
        head(p.turned(m.tilt, around: CGPoint(x: 210, y: 326), up: m.breath * 0.9))
        switch m.arm {
        case .mug: mug(p.turned(-17.7 * m.sip, around: CGPoint(x: 320, y: 540), scale: 1 + 0.245 * m.sip, up: m.breath * 0.4))
        case .key: key(p)
        case .point: point(p.turned(sin(m.steam * 3) * 1.5, around: CGPoint(x: 320, y: 520)))
        case .none: break
        }
        if m.cover > 0.01 { hands(p) }
    }

    private func head(_ p: Pen) {
        p.shape("M140 176C128 128 158 84 212 82C262 80 284 112 276 160L262 168L258 134L150 142L150 182Z", ink, ink)
        p.shape("M148 152C143 204 150 258 172 292C186 313 220 319 240 302C262 280 272 222 268 150C266 118 240 108 206 108C170 108 150 122 148 152Z", paper, ink)
        p.dots("M148 160C143 210 152 262 174 294C184 308 200 313 212 313C186 288 170 240 172 176Z", ink, 0.5)
        p.shape("M144 158C140 112 172 82 216 80C258 78 284 104 274 150C268 134 256 126 238 124C214 122 196 130 176 128C164 128 154 138 150 160Z", ink, ink)
        if p.outline == nil { p.line("M168 108C186 94 214 90 238 96M182 116C198 106 222 104 246 110", half, 4) }
        eye(p, 188, 194, 15); eye(p, 246, 192, 12)
        let b = m.brow
        p.line("M166 \(170 + b * 3)Q184 \(160 + b * 5) 206 \(170 + b * 2)", ink, 9)
        p.line("M230 \(164 - b * 13)Q246 \(150 - b * 17) 264 \(163 - b * 9)", ink, 9)
        p.shape("M216 184C222 206 246 224 246 240C245 254 224 256 212 248", paper, ink); p.line("M214 247Q208 243 210 236", ink, 4)
        p.shape("M186 270C196 256 214 254 228 260C240 253 256 256 264 268C250 272 240 270 229 268C216 274 200 274 186 270Z", ink, ink, 3)
        if m.open > 0.12 {
            let h = 6 + 18 * m.open
            p.shape("M200 280Q222 276 244 278Q242 \(280 + h) 222 \(282 + h)Q204 \(280 + h) 200 280Z", ink, ink, 4)
            p.fill("M206 \(275 + h)Q222 \(268 + h) 238 \(274 + h)Q232 \(281 + h) 222 \(281 + h)Q211 \(281 + h) 206 \(275 + h)Z", half)
        } else {
            switch m.mouth {
            case .flat: p.line("M196 283Q218 289 244 279", ink, 5); p.line("M244 279Q250 275 251 270", ink, 3.5)
            case .smirk: p.line("M194 286Q222 294 246 274", ink, 5); p.line("M246 274Q253 270 251 262", ink, 4)
            case .o: p.shape("M212 282Q224 276 234 283Q236 297 223 299Q210 297 212 282Z", ink, ink, 4)
            }
        }
        p.line("M206 306Q216 310 228 305", ink, 3)
        let on = p.turned(-8 * (1 - m.cans), around: CGPoint(x: 212, y: 180), up: -105 * (1 - m.cans))
        on.line("M144 190C128 112 156 60 212 58C264 56 292 92 284 168", ink, 17)
        if on.outline == nil { on.line("M144 186C130 112 160 63 212 62C260 61 286 92 280 160", half, 6) }
        on.shape("M124 176C112 178 106 192 107 208C108 226 116 240 130 240L156 238C162 238 164 232 163 222L160 184C159 176 154 173 146 174Z", ink, ink)
        on.fill("M122 190C117 198 118 220 126 228L142 226L138 188Z", half)
        on.shape("M276 166L288 168C294 174 295 206 288 216L274 214Z", ink, ink)
        let pencil = p.turned(-24, around: CGPoint(x: 150, y: 160))
        pencil.shape("M104 150L166 150L166 160L104 160Z", paper, ink, 4); pencil.shape("M104 150L90 155L104 160Z", ink, ink, 2)
        if let costume { wear(costume, p) }
    }

    /// Beide Hände vor den Augen. Beim Spicken rutscht eine zur Seite.
    private func hands(_ p: Pen) {
        let low = 330 * (1 - m.cover)
        let left = p.turned(0, around: .zero, up: low)
        left.shape("M60 560C66 470 84 380 128 300L182 322C152 390 138 470 140 560Z", linen, ink); left.shape("M130 280C122 250 130 222 142 206C146 190 156 172 166 168C172 164 180 168 180 176C186 164 196 162 200 170C208 164 216 168 216 178C224 176 230 184 226 194L206 250C204 276 200 292 192 306Z", paper, ink); left.line("M180 176L170 208M200 170L190 206M216 178L206 212", ink, 4); left.shape("M118 296L186 324L194 304L128 274Z", linen, ink)
        var right = p.turned(10 * m.peek, around: CGPoint(x: 280, y: 300), up: low + 34 * m.peek)
        right.g.translateBy(x: 26 * m.peek, y: 0)
        right.shape("M372 560C366 470 350 384 312 304L258 322C286 390 296 470 296 560Z", linen, ink); right.shape("M310 282C318 252 308 224 296 208C292 192 284 176 274 170C268 166 260 170 260 178C254 166 244 164 240 172C232 166 226 172 226 182C220 182 216 190 220 198L236 252C238 278 242 294 250 306Z", paper, ink); right.line("M260 178L268 210M240 172L250 208M226 182L236 212", ink, 4); right.shape("M322 298L254 324L246 306L312 276Z", linen, ink)
    }

    private func ball(_ p: Pen, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: Color, _ w: CGFloat = 6) {
        p.shape("M\(x - r) \(y)C\(x - r) \(y - r * 1.33) \(x + r) \(y - r * 1.33) \(x + r) \(y)C\(x + r) \(y + r * 1.33) \(x - r) \(y + r * 1.33) \(x - r) \(y)Z", c, ink, w)
    }
    private func wear(_ c: Costume, _ p: Pen) {
        let red = Color(red: 0.84, green: 0.2, blue: 0.12), snow = Color(red: 1, green: 0.965, blue: 0.91)
        switch c {
        case .santa:
            p.shape("M138 128C150 70 190 28 250 22C300 22 330 62 340 112C322 92 306 88 292 96L286 134Z", red, ink)
            p.shape("M128 142C126 122 140 112 160 112L270 104C290 104 298 116 294 132C290 146 280 148 264 146L150 156C138 156 130 152 128 142Z", snow, ink); ball(p, 342, 124, 19, snow)
        case .party:
            p.shape("M160 108L222 -6L262 96Q212 118 160 108Z", half, ink)
            if p.outline == nil { p.line("M178 76L246 58M192 48L236 36M168 96L256 82", linen, 7) }
            ball(p, 222, -4, 13, linen, 5)
        case .ears:
            p.shape("M168 96C142 40 140 -20 160 -34C184 -34 200 30 202 88Z", paper, ink); p.shape("M172 80C158 40 154 0 162 -12C176 -6 186 40 190 78Z", half, ink, 3)
            p.shape("M226 86C230 30 252 -26 274 -30C292 -12 280 48 258 94Z", paper, ink); p.shape("M236 78C242 40 258 0 270 -8C276 8 266 48 250 82Z", half, ink, 3)
        case .crown:
            p.shape("M146 112L138 40L176 74L208 24L242 70L282 32L276 104Q210 122 146 112Z", Color(red: 1, green: 0.71, blue: 0.25), ink)
            ball(p, 172, 94, 8, red, 4); ball(p, 210, 92, 8, red, 4); ball(p, 250, 88, 8, red, 4)
        case .nose:
            ball(p, 238, 240, 21, red); if p.outline == nil { p.fill("M225 233C225 225 237 225 237 233C237 241 225 241 225 233Z", snow) }
        case .witch:
            p.shape("M96 128C140 104 290 88 330 110C340 122 300 138 210 142C140 146 90 142 96 128Z", ink, ink)
            p.shape("M150 116C166 70 176 20 214 -30C228 -20 244 -14 262 -12C250 30 262 70 272 104Q214 124 150 116Z", ink, ink)
            if p.outline == nil { p.line("M152 106Q212 116 270 96", half, 11) }
        case .wreath:
            for (x, y, r) in [(142.0, 136.0, -60.0), (156, 108, -40), (180, 88, -22), (208, 80, 0), (236, 84, 18), (260, 100, 38), (276, 126, 60)] {
                p.turned(r, around: CGPoint(x: x, y: y)).shape("M\(x - 19) \(y)C\(x - 19) \(y - 12) \(x + 19) \(y - 12) \(x + 19) \(y)C\(x + 19) \(y + 12) \(x - 19) \(y + 12) \(x - 19) \(y)Z", Color(red: 0.5, green: 0.6, blue: 0.23), ink, 4)
            }
        case .nightcap:
            p.shape("M140 132C150 74 190 40 246 46C300 54 336 100 352 176C330 150 304 134 288 132Z", half, ink)
            p.shape("M128 142C126 124 140 114 160 114L270 106C290 106 298 118 294 134C290 148 280 150 264 148L150 158C138 158 130 152 128 142Z", linen, ink); ball(p, 354, 190, 17, linen)
        }
    }

    private func eye(_ p: Pen, _ x: CGFloat, _ y: CGFloat, _ rx: CGFloat) {
        guard p.outline == nil else { return }
        let ry: CGFloat = 12, top = y - ry + CGFloat(m.lid) * ry * 2, ball = Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
        p.g.fill(ball, with: .color(Color(red: 1, green: 0.96, blue: 0.89)))
        var c = p.g; c.clip(to: ball)
        c.fill(Path(ellipseIn: CGRect(x: x + 2 + m.look * 5 - 5.5, y: y - 2.5, width: 11, height: 11)), with: .color(ink))
        c.fill(Path(CGRect(x: x - 20, y: y - 20, width: 40, height: max(0, top - y + 20))), with: .color(paper))
        p.line("M\(x - rx - 2) \(top + 1)Q\(x) \(top - 5) \(x + rx + 3) \(top)", ink, 5)
        p.line("M\(x - rx + 3) \(y + ry)Q\(x) \(y + ry + 4) \(x + rx - 3) \(y + ry - 1)", ink, 2.5)
    }

    private func mug(_ p: Pen) {
        p.shape("M346 560C352 476 350 440 336 414L296 420C300 456 296 500 288 560Z", linen, ink)
        p.shape("M292 414L342 408L346 430L295 437Z", paper, ink, 5)
        p.line("M286 336Q262 336 264 360Q266 382 288 380", ink, 8)
        p.shape("M282 318L348 318L341 398Q314 408 289 398Z", linen, ink)
        p.shape("M282 318Q315 330 348 318Q315 307 282 318Z", ink, ink, 5)
        // Handrücken außen, vier Finger greifen von dort nach vorn
        p.shape("M296 416C304 406 318 402 330 397C338 380 338 356 344 342C352 332 366 336 368 350C372 372 366 396 352 408C346 414 342 414 341 412Z", paper, ink)
        for (x, y, w) in [(308.0, 340.0, 52.0), (302, 355, 60), (304, 370, 58), (312, 385, 46)] {
            p.shape("M\(x + 7.5) \(y - 7.5)L\(x + w - 7.5) \(y - 8.5)Q\(x + w + 3) \(y) \(x + w - 7.5) \(y + 7.5)L\(x + 7.5) \(y + 7.5)Q\(x - 3) \(y) \(x + 7.5) \(y - 7.5)Z", paper, ink, 4)
        }
        if m.sip < 0.2, p.outline == nil {
            let s = sin(m.steam * 1.7) * 3
            p.line("M\(306 + s) 306q-8 -12 0 -24q8 -12 0 -24", paper, 4, opacity: 0.45); p.line("M\(328 - s) 302q-8 -12 0 -24q8 -12 0 -24", paper, 4, opacity: 0.35)
        }
    }
    private func key(_ p: Pen) {
        p.shape("M352 560C362 470 356 420 324 386L300 412C318 440 322 478 312 560Z", linen, ink)
        p.shape("M60 509L352 509L352 490L60 490Z", ink, ink); p.shape("M230 486L330 486L326 470L236 470Z", half, ink)
        let lever = p.turned(m.tap * 5, around: CGPoint(x: 250, y: 462))
        lever.line("M246 460L322 456", ink, 9); lever.shape("M301 448C301 436 335 436 335 448C335 460 301 460 301 448Z", ink, ink, 1)
        let hand = p.turned(0, around: .zero, up: m.tap * 6)
        hand.shape("M344 450C352 420 342 392 322 380C306 382 298 396 304 416L300 432C292 432 286 440 296 446L344 456Z", paper, ink)
        hand.line("M304 436L330 438M306 426L334 428", ink, 3.5)
        // Funken beim Tasten: man sieht, dass er gerade sendet
        if p.outline == nil, m.tap > 0.4 { p.line("M236 452l-12 -9M244 444l-5 -14M230 462l-15 0", paper, 4) }
    }
    private func point(_ p: Pen) {
        p.shape("M350 560C360 480 352 432 332 402L294 420C306 450 300 500 296 560Z", linen, ink)
        p.shape("M290 416L334 394L341 411L298 434Z", paper, ink, 5)
        p.shape("M288 366C286 384 288 398 294 410L332 398C346 388 352 374 350 358C350 348 344 344 338 347C336 339 326 338 322 344C319 338 311 339 309 345L288 352Z", paper, ink)
        p.line("M322 345L323 362M338 348L338 363", ink, 4)
        p.shape("M287 372L284 300C284 284 306 283 307 299L310 360", paper, ink)
        p.shape("M290 380C300 368 316 364 332 366C342 368 341 380 331 380C322 380 314 384 308 392", paper, ink, 5)
    }
}

/// Kleiner Leser für die Pfadsprache aus SVG: M L C Q Z, klein geschrieben relativ.
enum Ink2D {
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 160; return c }()
    private final class Box { let path: Path; init(_ p: Path) { path = p } }
    static func path(_ d: String) -> Path {
        if let hit = cache.object(forKey: d as NSString) { return hit.path }
        let p = parse(d); cache.setObject(Box(p), forKey: d as NSString); return p
    }
    static func parse(_ d: String) -> Path {
        var path = Path(), at = CGPoint.zero, command: Character = "M", numbers: [CGFloat] = [], word = ""
        func flushWord() { if let v = Double(word) { numbers.append(CGFloat(v)) }; word = "" }
        func run() {
            let relative = command.isLowercase, need: Int
            switch command.uppercased() { case "M", "L": need = 2; case "Q": need = 4; case "C": need = 6; default: need = 0 }
            if command == "Z" || command == "z" { path.closeSubpath(); return }
            guard need > 0 else { return }
            var i = 0
            while i + need <= numbers.count {
                let pts = stride(from: i, to: i + need, by: 2).map { CGPoint(x: numbers[$0] + (relative ? at.x : 0), y: numbers[$0 + 1] + (relative ? at.y : 0)) }
                switch command.uppercased() {
                case "M": if i == 0 { path.move(to: pts[0]) } else { path.addLine(to: pts[0]) }
                case "L": path.addLine(to: pts[0])
                case "Q": path.addQuadCurve(to: pts[1], control: pts[0])
                default: path.addCurve(to: pts[2], control1: pts[0], control2: pts[1])
                }
                at = pts[pts.count - 1]; i += need
            }
            numbers = []
        }
        var first = true
        for ch in d {
            if ch.isLetter, ch != "e" { flushWord(); if !first { run() }; first = false; command = ch; numbers = [] }
            else if ch == " " || ch == "," { flushWord() }
            else if ch == "-", !word.isEmpty, word.last != "e" { flushWord(); word = "-" }
            else { word.append(ch) }
        }
        flushWord(); run()
        return path
    }
}
