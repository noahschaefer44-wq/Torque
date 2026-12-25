import Foundation

/// Macht aus einer Menschenstimme eine kleine, weiche und etwas feuchte. Reine Rechnung auf Abtastwerten, deshalb auf jedem Rechner prüfbar.
public enum SlimeVoice {
    /// So viel höher klingt er. Das Modell muss um denselben Faktor langsamer sprechen, sonst wird er zu schnell.
    public static let lift = 1.3

    public static func shape(_ x: [Float], rate: Double) -> [Float] {
        guard x.count > 64 else { return x }
        // 1. Höher lesen, dabei wabbelt die Tonhöhe wie Gelee
        var out: [Float] = []; out.reserveCapacity(Int(Double(x.count) / lift) + 8)
        var at = 0.0, n = 0
        while at < Double(x.count - 2) {
            let t = Double(n) / rate, i = Int(at), f = Float(at - Double(i))
            out.append(x[i] * (1 - f) + x[i + 1] * f)
            let wobble: Double = 0.035 * sin(2 * .pi * 5.6 * t + 1.4 * sin(2 * .pi * 0.7 * t))
            at += lift * (1 + wobble); n += 1
        }
        // 2. Allpässe mit wanderndem Eck: das klingt nach Flüssigkeit im Mund
        var low = [Float](repeating: 0, count: 6), last = [Float](repeating: 0, count: 6), back: Float = 0
        var line = [Float](repeating: 0, count: Int(rate * 0.04)), head = 0
        for i in out.indices {
            let t = Double(i) / rate, sweep = 700 * pow(2, 1.3 * sin(2 * .pi * 1.9 * t) + 0.5 * sin(2 * .pi * 4.3 * t)), g = tan(.pi * sweep / rate), a = Float((g - 1) / (g + 1))
            var v = out[i] + back * 0.35
            for k in 0..<6 { let y = a * v + low[k] - a * last[k]; low[k] = v; last[k] = y; v = y }
            back = v
            // 3. Ein weicher Doppelgänger, 17 Millisekunden später
            line[head] = out[i]
            let delay = rate * (0.017 + 0.0035 * sin(2 * .pi * 0.9 * t)), from = (head - Int(delay) + line.count * 2) % line.count
            out[i] = out[i] * 0.62 + v * 0.47 + line[from] * 0.22
            head = (head + 1) % line.count
        }
        // 4. In den Pausen blubbert es leise
        let step = Int(rate * 0.01); var quiet = 0, spoken = false, seed = x.count
        for k in 0..<(out.count / step) {
            var e: Float = 0; for i in k * step..<(k + 1) * step { e += abs(out[i]) }
            if e / Float(step) < 0.004 { quiet += 1 } else { quiet = 0; spoken = true }
            if quiet == 9, spoken { seed = seed &* 31 &+ k; mix(blub(rate: rate, low: 260 + Double(abs(seed) % 160), seconds: 0.055), into: &out, at: k * step, gain: 0.22) }
        }
        return out
    }
    private static func mix(_ s: [Float], into o: inout [Float], at: Int, gain: Float) { for i in s.indices where at + i < o.count { o[at + i] += s[i] * gain } }

    /// Eine Blase, die platzt: Ton, der schnell steigt und abklingt.
    public static func blub(rate: Double, low: Double = 220, seconds: Double = 0.09) -> [Float] {
        let n = Int(rate * seconds); var phase = 0.0
        return (0..<n).map { i in
            let p = Double(i) / Double(n)
            phase += 2 * .pi * low * (1 + 2.6 * p * p) / rate
            let body = sin(phase) + 0.25 * sin(2 * phase)
            return Float(body * min(1, p * 14) * pow(1 - p, 1.5) * 0.8)
        }
    }
    /// Kurz vor dem ersten und nach dem letzten Wort: zwei Blasen, die zweite höher oder tiefer.
    public static func plop(rate: Double, opening: Bool) -> [Float] {
        let a = blub(rate: rate, low: opening ? 190 : 330, seconds: 0.08), b = blub(rate: rate, low: opening ? 320 : 180, seconds: 0.07)
        return a + [Float](repeating: 0, count: Int(rate * 0.025)) + b + [Float](repeating: 0, count: Int(rate * 0.05))
    }
    /// Drücken: „Sqwb“
    public static func squish(rate: Double) -> [Float] {
        let n = Int(rate * 0.2); var phase = 0.0, noise: UInt64 = 88172645463325252, smooth = 0.0
        return (0..<n).map { i in
            let p = Double(i) / Double(n)
            noise ^= noise << 13; noise ^= noise >> 7; noise ^= noise << 17
            smooth += (Double(noise % 2000) / 1000 - 1 - smooth) * 0.10
            phase += 2 * .pi * (330 - 210 * sin(.pi * p)) / rate
            return Float((sin(phase) * 0.55 + smooth * 1.5 * (0.5 + 0.5 * sin(phase * 0.25))) * sin(.pi * p) * 0.8)
        }
    }
}
