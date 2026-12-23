import Foundation

/// Kräftesimulation für den Gedächtnisgraphen. Gleiche Eingaben ergeben immer das gleiche Bild.
public struct GraphLayout: Sendable {
    public struct Bounds: Equatable, Sendable {
        public var min: SIMD2<Float>, max: SIMD2<Float>
        public var size: SIMD2<Float> { max - min }
        public var center: SIMD2<Float> { (min + max) * 0.5 }
    }

    // Kräfte in Punkten je Sekunde im Quadrat
    private static let repulsion: Float = 48_000
    private static let reach: Float = 240
    private static let spring: Float = 90
    private static let springGap: Float = 60
    private static let gravity: Float = 1.6
    private static let damping: Float = 5
    private static let cooling: Float = 0.9
    private static let gap: Float = 8
    private static let rest: Float = 0.004
    private static let topSpeed: Float = 1_500
    private static let limit: Float = 20_000

    private struct Link { var a: Int32, b: Int32; var length: Float, pull: Float, share: Float }

    private var ids: [UUID] = []
    private var slot: [UUID: Int] = [:]
    public private(set) var positions: [SIMD2<Float>] = []
    private var velocities: [SIMD2<Float>] = []
    private var forces: [SIMD2<Float>] = []
    private var radii: [Float] = []
    private var fixed: [Bool] = []
    private var links: [Link] = []
    private var pairs: [SIMD2<Int32>] = []
    private var alpha: Float = 0
    private var crowded = false
    private var pinned: Set<UUID> = []
    // Raster, wird wiederverwendet
    private var cellStart: [Int32] = []
    private var cellOf: [Int32] = []
    private var order: [Int32] = []

    public init() {}

    /// Überschneiden sich noch Knoten, läuft die Simulation etwas länger, aber nie endlos.
    public var isResting: Bool { pinned.isEmpty && alpha < (crowded ? Self.rest / 20 : Self.rest) }
    public func position(of id: UUID) -> SIMD2<Float>? { slot[id].map { positions[$0] } }

    /// Umriss samt Radien. Ohne Knoten ein Punkt in der Mitte.
    public var bounds: Bounds {
        guard !positions.isEmpty else { return Bounds(min: .zero, max: .zero) }
        var lo = SIMD2<Float>(repeating: .infinity), hi = -lo
        for i in positions.indices { lo = pointwiseMin(lo, positions[i] - radii[i]); hi = pointwiseMax(hi, positions[i] + radii[i]) }
        return Bounds(min: lo, max: hi)
    }

    public mutating func reheat() { if !ids.isEmpty { alpha = 1 } }

    /// Reihenfolge von `positions` entspricht danach `ids`.
    public mutating func sync(ids newIDs: [UUID], edges: [MemoryEdge], radii newRadii: [Float]) {
        var list: [UUID] = [], sizes: [Float] = [], index: [UUID: Int] = [:]
        for (i, id) in newIDs.enumerated() where index[id] == nil {
            index[id] = list.count
            list.append(id)
            let r = i < newRadii.count ? newRadii[i] : 8
            sizes.append(r.isFinite ? Swift.min(Swift.max(r, 1), 200) : 8)
        }
        // Sortiert, weil die Reihenfolge eines Set bei jedem Start anders ist.
        let pairList = Set(edges.compactMap { e -> SIMD2<Int32>? in
            guard let a = index[e.a], let b = index[e.b], a != b else { return nil }
            return SIMD2(Int32(Swift.min(a, b)), Int32(Swift.max(a, b)))
        }).sorted { ($0.x, $0.y) < ($1.x, $1.y) }

        let sameShape = list == ids && pairList == pairs
        if sameShape && sizes == radii { return }

        let count = list.count
        var pos = [SIMD2<Float>](repeating: .zero, count: count), vel = pos
        var placed = [Bool](repeating: false, count: count)
        for (i, id) in list.enumerated() {
            if let old = slot[id] { pos[i] = positions[old]; vel[i] = velocities[old]; placed[i] = true }
        }
        var degree = [Int](repeating: 0, count: count)
        var near = [[Int]](repeating: [], count: count)
        for p in pairList {
            degree[Int(p.x)] += 1; degree[Int(p.y)] += 1
            near[Int(p.x)].append(Int(p.y)); near[Int(p.y)].append(Int(p.x))
        }
        func turn(_ angle: Float) -> SIMD2<Float> { SIMD2(cos(angle), sin(angle)) }
        func seed(_ start: Int) {
            // Von einem gesetzten Knoten aus alle verbundenen neuen daneben setzen.
            var queue = [start], head = 0
            while head < queue.count {
                let i = queue[head]; head += 1
                for (k, j) in near[i].enumerated() where !placed[j] {
                    let u = list[j].uuid
                    let angle = Float(k) * 2.399963 + Float(u.0 ^ u.7 ^ u.15) / 256
                    let distance = (sizes[i] + sizes[j] + Self.springGap * 0.6) * (1 + Float(k) * 0.03)
                    pos[j] = pos[i] + turn(angle) * distance
                    placed[j] = true
                    queue.append(j)
                }
            }
        }
        for i in 0..<count where placed[i] { seed(i) }
        // Rest ohne Anschluss auf einer Spirale um die Mitte, stark verbundene zuerst.
        let loose = (0..<count).filter { !placed[$0] }.sorted { (-degree[$0], $0) < (-degree[$1], $1) }
        for i in loose where !placed[i] {
            pos[i] = turn(Float(i) * 2.399963) * (22 * (Float(i) + 0.5).squareRoot())
            placed[i] = true
            seed(i)
        }

        ids = list; slot = index; radii = sizes; positions = pos; velocities = vel; pairs = pairList
        forces = [SIMD2<Float>](repeating: .zero, count: count)
        cellOf = [Int32](repeating: 0, count: count)
        order = cellOf
        pinned = pinned.filter { index[$0] != nil }
        fixed = list.map { pinned.contains($0) }
        links = pairList.map { p in
            let a = Int(p.x), b = Int(p.y)
            let da = Float(degree[a]), db = Float(degree[b])
            // Knoten mit vielen Kanten bewegen sich weniger, das hält Sterne stabil.
            return Link(a: p.x, b: p.y, length: sizes[a] + sizes[b] + Self.springGap, pull: Self.spring / Swift.min(da, db), share: db / (da + db))
        }
        alpha = count == 0 ? 0 : Swift.max(alpha, sameShape ? 0.15 : 0.7)
    }

    public mutating func pin(_ id: UUID, at p: SIMD2<Float>) {
        guard let i = slot[id], p.x.isFinite, p.y.isFinite else { return }
        pinned.insert(id)
        fixed[i] = true
        positions[i] = p.clamped(lowerBound: SIMD2(repeating: -Self.limit), upperBound: SIMD2(repeating: Self.limit))
        velocities[i] = .zero
        alpha = Swift.max(alpha, 0.35)
    }

    public mutating func release(_ id: UUID) {
        guard pinned.remove(id) != nil else { return }
        if let i = slot[id] { fixed[i] = false }
        alpha = Swift.max(alpha, 0.35)
    }

    /// Ein Bild weiter. Lange Pausen werden gekappt, damit nichts springt.
    public mutating func step(_ dt: Float) {
        guard dt.isFinite, dt > 0, !isResting, !ids.isEmpty else { return }
        let total = Swift.min(dt, 1.0 / 15)
        let parts = Int((total * 60).rounded(.up))
        for _ in 0..<Swift.max(parts, 1) { advance(total / Float(Swift.max(parts, 1))) }
    }

    private mutating func advance(_ dt: Float) {
        if pinned.isEmpty { alpha *= exp(-Self.cooling * dt) } else { alpha = Swift.max(alpha * exp(-Self.cooling * dt), 0.35) }
        if isResting {
            for i in velocities.indices { velocities[i] = .zero }
            return
        }
        let count = positions.count
        for i in 0..<count { forces[i] = positions[i] * -Self.gravity }
        for l in links {
            let a = Int(l.a), b = Int(l.b)
            let d = positions[b] - positions[a]
            let length = Swift.max((d * d).sum().squareRoot(), 0.01)
            let f = d * (l.pull * (length - l.length) / length)
            forces[a] += f * l.share * 2
            forces[b] -= f * (1 - l.share) * 2
        }
        repel(push: 1 - exp(-40 * dt))

        let keep = exp(-Self.damping * dt)
        let bound = SIMD2<Float>(repeating: Self.limit)
        for i in 0..<count {
            if fixed[i] { velocities[i] = .zero; continue }
            var v = (velocities[i] + forces[i] * (alpha * dt)) * keep
            let speed = (v * v).sum().squareRoot()
            if speed > Self.topSpeed { v *= Self.topSpeed / speed }
            velocities[i] = v
            positions[i] = (positions[i] + v * dt).clamped(lowerBound: -bound, upperBound: bound)
        }
    }

    /// Abstoßung und Kollision über ein gleichmäßiges Raster, nur Nachbarzellen zählen.
    private mutating func repel(push: Float) {
        let count = positions.count
        guard count > 1 else { return }
        var lo = positions[0], hi = lo, largest: Float = 0
        for i in 0..<count { lo = pointwiseMin(lo, positions[i]); hi = pointwiseMax(hi, positions[i]); largest = Swift.max(largest, radii[i]) }
        let extent = hi - lo
        let cell = Swift.max(Self.reach, 2 * largest + Self.gap, Swift.max(extent.x, extent.y) / 48)
        let wide = Int(extent.x / cell) + 1, high = Int(extent.y / cell) + 1

        // Zählsortierung der Knoten nach Zelle
        let cells = wide * high
        cellStart.removeAll(keepingCapacity: true)
        cellStart.append(contentsOf: repeatElement(0, count: cells + 1))
        for i in 0..<count {
            let p = (positions[i] - lo) / cell
            let c = Swift.min(Int(p.y), high - 1) * wide + Swift.min(Int(p.x), wide - 1)
            cellOf[i] = Int32(c)
            cellStart[c + 1] += 1
        }
        for c in 0..<cells { cellStart[c + 1] += cellStart[c] }
        for i in stride(from: count - 1, through: 0, by: -1) {
            // Von hinten füllen, das Ende jeder Zelle wandert dabei auf ihren Anfang.
            let c = Int(cellOf[i]) + 1
            cellStart[c] -= 1
            order[Int(cellStart[c])] = Int32(i)
        }
        // cellStart[c + 1] zeigt jetzt auf den Anfang von Zelle c, das Ende ist der Anfang der nächsten.
        func range(_ c: Int) -> Range<Int> { Int(cellStart[c + 1])..<(c + 2 <= cells ? Int(cellStart[c + 2]) : count) }

        let starts = (0..<cells).map(range)
        let radii = radii, fixed = fixed, order = order
        var overlapping = false
        positions.withUnsafeMutableBufferPointer { pos in
            forces.withUnsafeMutableBufferPointer { force in
                func meet(_ i: Int, _ j: Int) {
                    var d = pos[j] - pos[i]
                    var square = (d * d).sum()
                    let touch = radii[i] + radii[j] + Self.gap
                    let far = Swift.max(Self.reach, touch)
                    guard square < far * far else { return }
                    if square < 0.01 {
                        // Gleicher Punkt: feste Richtung aus den Nummern statt Zufall.
                        let angle = Float((i &* 31 &+ j) & 1023) * 2.399963
                        d = SIMD2(cos(angle), sin(angle)) * 0.1
                        square = 0.01
                    }
                    let length = square.squareRoot()
                    if length < Self.reach {
                        let f = d * (Self.repulsion * (1 / Swift.max(length, 12) - 1 / Self.reach) / length)
                        force[i] -= f
                        force[j] += f
                    }
                    if length < touch, !(fixed[i] && fixed[j]) {
                        if touch - length > Self.gap + 0.5 { overlapping = true }
                        let shift = d * ((touch - length) * push / length)
                        if fixed[i] { pos[j] += shift } else if fixed[j] { pos[i] -= shift } else { pos[i] -= shift * 0.5; pos[j] += shift * 0.5 }
                    }
                }
                for y in 0..<high {
                    for x in 0..<wide {
                        let own = starts[y * wide + x]
                        if own.isEmpty { continue }
                        for s in own {
                            let i = Int(order[s])
                            for t in (s + 1)..<Swift.max(own.upperBound, s + 1) { meet(i, Int(order[t])) }
                            // Vier Nachbarn reichen, die anderen vier sehen uns von ihrer Seite.
                            if x + 1 < wide { for t in starts[y * wide + x + 1] { meet(i, Int(order[t])) } }
                            if y + 1 < high {
                                for nx in Swift.max(x - 1, 0)...Swift.min(x + 1, wide - 1) {
                                    for t in starts[(y + 1) * wide + nx] { meet(i, Int(order[t])) }
                                }
                            }
                        }
                    }
                }
            }
        }
        crowded = overlapping
    }
}
