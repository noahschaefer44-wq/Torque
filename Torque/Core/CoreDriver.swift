import SwiftUI
import simd

/// Verbindet Oberfläche und Renderer: Ziele hinein, gefederte Werte hinaus.
@MainActor final class CoreDriver {
    struct Spring {
        var value: Float, velocity: Float = 0, target: Float, speed: Float
        init(_ v: Float, speed: Float) { value = v; target = v; self.speed = speed }
        /// Kritisch gedämpft, dadurch jederzeit unterbrechbar und ohne Nachwippen.
        mutating func step(_ dt: Float, _ faster: Float = 1) {
            let s = speed * faster, x = value - target, e = exp(-s * dt), j = (velocity + s * x) * dt
            velocity = (velocity - s * j) * e
            value = target + (x + j) * e
        }
    }
    struct Slot { var center: CGPoint; var radius: CGFloat }
    /// Reihenfolge wie w0 und w1 in Core.metal
    enum Shape: Int { case energy, ring, line, letters, net, wave, spring }

    // Ziele
    var state: CoreState = .idle
    var palette = Theme.bernstein.palette
    var levelSource: () -> Float = { 0 }
    var focusLeft: () -> Float = { 1 }
    var reduceMotion = false
    var tiltTarget = SIMD2<Float>(0, 0)
    var emergency = false
    var look = Look()
    /// Seite im Wischbereich, auch dazwischen (1.4 = kurz hinter „Tag“)
    var page: Double = 0
    var swiping = false
    /// Bereich eine Ebene tiefer oder Sprachgespräch. Geht vor `page`.
    var over: Module?
    var slots: [Module: Slot] = [:]        // im Raum der Seite
    var top: CGFloat = 0                   // wo die Seiten auf dem Bildschirm beginnen
    var events: [SIMD4<Float>] = []        // Beginn, Ende (0..1), angefasst
    var screen = CGSize(width: 1, height: 1)
    var brightness: Float = 1
    /// Daten fließen in den Kern (Abgleich)
    var flowing = false
    /// Schläge pro Minute vom Band. 0: Der Kern schlägt nicht.
    var beat: Float = 0

    private var w = (0..<7).map { Spring($0 == 0 ? 1 : 0, speed: 6) }
    private var cx = Spring(0, speed: 7), cy = Spring(0.2, speed: 7), radius = Spring(0.12, speed: 7)
    private var inflow = Spring(0, speed: 3)
    private var level = Spring(0, speed: 26), heat = Spring(0, speed: 4), alarm = Spring(0, speed: 5), dim = Spring(1, speed: 5)
    private var tx = Spring(0, speed: 6), ty = Spring(0, speed: 6)
    private var colors = [Theme.bernstein.palette.deep, Theme.bernstein.palette.warm, Theme.bernstein.palette.cold].flatMap { [$0.x, $0.y, $0.z] }.map { Spring($0, speed: 3.2) }
    private var rot = SIMD2<Float>(0, 0), spin = SIMD2<Float>(0, 0), held = false
    private var kick: Float = 0, grow: Float = 0, growing = false, phase: Float = 0, beatPhase: Float = 0

    func pulse(_ strength: Float = 0.35) { if !reduceMotion { kick = min(1.2, max(kick, strength)) } }
    func ignite() { growing = true; if reduceMotion { grow = 1 } }
    func drag(_ dx: CGFloat, _ dy: CGFloat) { held = true; spin = [Float(dx) * 0.012, Float(dy) * 0.010]; rot += spin; rot.y = max(-1.3, min(1.3, rot.y)) }
    func release() { held = false }

    static func shape(_ m: Module) -> Shape {
        switch m { case .day: .ring; case .terminal: .line; case .mail: .letters; case .memory: .net; case .journal, .recorder, .radio: .wave; case .focus: .spring; default: .energy }
    }
    private func slot(_ m: Module) -> Slot {
        if let s = slots[m] { return Slot(center: CGPoint(x: s.center.x, y: s.center.y + top), radius: s.radius) }
        return Slot(center: CGPoint(x: screen.width / 2, y: screen.height * 0.38), radius: screen.width * 0.38)
    }

    private func aim() {
        var weights = [Float](repeating: 0, count: 7), at: Slot
        if let over {
            weights[Self.shape(over).rawValue] = 1; at = slot(over)
        } else {
            let all = Module.pages, p = max(0, min(Double(all.count - 1), page)), i = min(all.count - 2, Int(p)), x = p - Double(i), f = x * x * (3 - 2 * x)
            let a = slot(all[i]), b = slot(all[i + 1])
            weights[Self.shape(all[i]).rawValue] += Float(1 - f); weights[Self.shape(all[i + 1]).rawValue] += Float(f)
            at = Slot(center: CGPoint(x: a.center.x + (b.center.x - a.center.x) * f, y: a.center.y + (b.center.y - a.center.y) * f), radius: a.radius + (b.radius - a.radius) * f)
        }
        for i in w.indices { w[i].target = weights[i] }
        cx.target = Float(at.center.x / screen.width * 2 - 1)
        cy.target = Float(1 - at.center.y / screen.height * 2)
        radius.target = Float(at.radius / (screen.height / 2))
    }

    func step(_ rawDt: Float) {
        let dt = min(rawDt, 1 / 20), calm: Float = reduceMotion ? 0.25 : 1, fast: Float = swiping && over == nil ? 5 : 1
        aim()
        for i in w.indices { w[i].step(dt, fast) }
        cx.step(dt, fast); cy.step(dt, fast); radius.step(dt, fast)
        heat.target = state == .thinking ? 1 : 0; heat.step(dt)
        alarm.target = state == .alert || emergency ? 1 : 0; alarm.step(dt)
        inflow.target = flowing && !reduceMotion ? 1 : 0; inflow.step(dt)
        dim.target = brightness; dim.step(dt)
        level.target = min(1, max(0, levelSource())); level.step(dt)
        for (i, v) in [palette.deep, palette.warm, palette.cold].enumerated() { for j in 0..<3 { colors[i * 3 + j].target = v[j]; colors[i * 3 + j].step(dt) } }
        tx.target = reduceMotion ? 0 : tiltTarget.x; ty.target = reduceMotion ? 0 : tiltTarget.y
        tx.step(dt); ty.step(dt)
        if !held {
            rot += spin + SIMD2(dt * 0.25 * calm * Float(look.tempo), 0)
            spin *= exp(-dt * 2.2); rot.y *= exp(-dt * 0.9)
        }
        rot.x = rot.x.truncatingRemainder(dividingBy: 2 * .pi)
        kick *= exp(-dt * 3.2)
        if beat > 0 { beatPhase = (beatPhase + dt * beat / 60).truncatingRemainder(dividingBy: 1) }
        if growing { grow = min(1, grow + dt / 1.5) }
        phase += dt * calm * Float(look.tempo) * (1 + heat.value * 0.7)
        if phase > 7200 { phase -= 7200 }
    }

    /// Zwei Töne je Herzschlag: ein kräftiger, kurz darauf ein leiser
    private var thump: Float {
        guard beat > 0, !reduceMotion else { return 0 }
        let t = beatPhase * 60 / beat
        return 0.34 * exp(-t * 7) + (t > 0.22 ? 0.18 * exp(-(t - 0.22) * 9) : 0)
    }

    /// `points` = Pixel je Punkt, `threads` = Zahl der Fäden
    func uniforms(size: CGSize, points: Float, threads: Int) -> CoreUniforms {
        let r = max(0.004, radius.value), rp = r * Float(size.height) / 2            // Radius in Pixeln
        let px = points * (0.60 + 0.55 * min(1, rp / points / 140))
        // Gleiche Dichte bei jeder Größe, sonst brennt der kleine Kern aus
        let gain = min(1.3, 0.42 * 0.0000868 * (rp * rp) / (px * px) * 900 / Float(threads)) * Float(look.glow) * dim.value
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let clock = (Float(now.hour ?? 0) + Float(now.minute ?? 0) / 60) / 24
        let c = colors.map(\.value), lv = min(1.3, level.value + kick * 0.8 + thump)
        return CoreUniforms(
            w0: [w[0].value, w[1].value, w[2].value, w[3].value], w1: [w[4].value, w[5].value, w[6].value, alarm.value],
            live: [phase, lv, grow, heat.value], more: [clock, focusLeft(), Float(look.sparks) * (reduceMotion ? 0 : 1) + kick * 0.6, gain],
            place: [cx.value, cy.value, r, px], view: [Float(size.height / size.width), rot.x + tx.value, rot.y + ty.value, 0.42 * Float(look.glow) * dim.value * min(1, rp / points / 60)],
            flow: [inflow.value, 0, 0, 0],
            deep: [c[0], c[1], c[2], Float(threads)], warm: [c[3], c[4], c[5], Float(min(events.count, 16))], cold: [c[6], c[7], c[8], phase.truncatingRemainder(dividingBy: 1)])
    }
}

/// Nur SIMD4, identisch zu CoreUniforms in Core.metal.
struct CoreUniforms { var w0, w1, live, more, place, view, flow, deep, warm, cold: SIMD4<Float> }

/// Was der Nutzer am Kern einstellen kann.
struct Look: Codable, Equatable {
    var glow = 1.0, sparks = 1.0, tempo = 1.0, density = 1.0
}
