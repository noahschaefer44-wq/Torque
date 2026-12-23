import SwiftUI
import simd

/// Verbindet Oberfläche und Renderer: Ziele hinein, gefederte Werte hinaus.
@MainActor final class CoreDriver {
    struct Spring {
        var value: Float; var velocity: Float = 0; var target: Float
        var speed: Float
        init(_ v: Float, speed: Float) { value = v; target = v; self.speed = speed }
        /// Kritisch gedämpft, dadurch jederzeit unterbrechbar und ohne Nachwippen.
        mutating func step(_ dt: Float) {
            let x = value - target
            let e = exp(-speed * dt)
            let j = (velocity + speed * x) * dt
            velocity = (velocity - speed * j) * e
            value = target + (x + j) * e
        }
    }

    // Ziele
    var state: CoreState = .idle { didSet { retarget() } }
    var palette = Theme.eis.palette { didSet { recolor() } }
    var levelSource: () -> Float = { 0 }
    var reduceMotion = false
    var tiltTarget = SIMD2<Float>(0, 0)

    private(set) var weights: [Spring]
    private var cx = Spring(0, speed: 7), cy = Spring(0.12, speed: 7), radius = Spring(0.02, speed: 6)
    private var tx = Spring(0, speed: 6), ty = Spring(0, speed: 6)
    private var level = Spring(0, speed: 26), tempo = Spring(1, speed: 4), dim = Spring(0, speed: 5)
    private var a: [Spring], b: [Spring]
    private(set) var burst: Float = 0
    private(set) var phase: Float = 0

    init() {
        weights = (0..<5).map { Spring($0 == 0 ? 1 : 0, speed: 4.6) }
        let p = Theme.eis.palette
        a = [p.main.x, p.main.y, p.main.z].map { Spring($0, speed: 5) }
        b = [p.second.x, p.second.y, p.second.z].map { Spring($0, speed: 5) }
        dim.target = 1
    }

    /// Mitte in Punkten (Ursprung oben links), Radius in Punkten.
    func place(center: CGPoint, radius r: CGFloat, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        cx.target = Float(center.x / size.width * 2 - 1)
        cy.target = Float(1 - center.y / size.height * 2)
        radius.target = Float(r / (size.height / 2))
    }
    func setBrightness(_ v: Float) { dim.target = v }
    func pulse(_ strength: Float = 0.35) { if !reduceMotion { burst = max(burst, strength) } }

    private func retarget() {
        for i in weights.indices { weights[i].target = i == state.rawValue ? 1 : 0 }
        tempo.target = switch state { case .thinking: 2.1; case .listening: 1.1; case .alert: 1.5; default: 1 }
        recolor()
    }
    private func recolor() {
        let (m, s) = palette.colors(for: state)
        for (i, v) in [m.x, m.y, m.z].enumerated() { a[i].target = v }
        for (i, v) in [s.x, s.y, s.z].enumerated() { b[i].target = v }
    }

    func step(_ rawDt: Float) {
        let dt = min(rawDt, 1 / 20)
        for i in weights.indices { weights[i].step(dt) }
        for i in 0..<3 { a[i].step(dt); b[i].step(dt) }
        level.target = min(1, max(0, levelSource())); level.step(dt)
        tx.target = reduceMotion ? 0 : tiltTarget.x; ty.target = reduceMotion ? 0 : tiltTarget.y
        cx.step(dt); cy.step(dt); radius.step(dt); tx.step(dt); ty.step(dt); tempo.step(dt); dim.step(dt)
        burst *= exp(-dt * 5.5)
        if burst < 0.0005 { burst = 0 }
        phase += dt * tempo.value * (reduceMotion ? 0.25 : 1)
        if phase > 3600 { phase -= 3600 }
    }

    func uniforms(aspect: Float, count: Int, scale: Float) -> CoreUniforms {
        let r = max(0.004, radius.value)
        return CoreUniforms(
            time: [phase, level.value, aspect, burst],
            weights: [weights[0].value, weights[1].value, weights[2].value, weights[3].value],
            place: [cx.value, cy.value, r, max(1, scale * (0.45 + 2.0 * min(1, r / 0.4)))],
            tilt: [tx.value + 0.15, ty.value + 0.2, weights[4].value, Float(count)],
            colorA: [a[0].value, a[1].value, a[2].value, 0.62 * dim.value * min(1, 0.22 + r * 2.6)],
            colorB: [b[0].value, b[1].value, b[2].value, phase.truncatingRemainder(dividingBy: 1)])
    }
}

/// Nur SIMD4, identisch zu CoreUniforms in Core.metal.
struct CoreUniforms {
    var time, weights, place, tilt, colorA, colorB: SIMD4<Float>
}
