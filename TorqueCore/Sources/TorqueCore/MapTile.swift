import Foundation

/// Kacheladresse im üblichen Web-Mercator-Raster.
public struct TileID: Hashable, Codable, Sendable {
    public var z: Int; public var x: Int; public var y: Int
    public init(z: Int, x: Int, y: Int) { self.z = z; self.x = x; self.y = y }
    public var parent: TileID? { z > 0 ? TileID(z: z - 1, x: x >> 1, y: y >> 1) : nil }
}

public enum TileMath {
    /// Lage in Kacheln der Stufe `z`, mit Nachkommastellen.
    public static func position(lat: Double, lon: Double, z: Int) -> (x: Double, y: Double) {
        let n = Double(1 << z), r = min(max(lat, -85.0511), 85.0511) * .pi / 180
        return ((lon + 180) / 360 * n, (1 - asinh(tan(r)) / .pi) / 2 * n)
    }
    public static func coordinate(x: Double, y: Double, z: Int) -> (lat: Double, lon: Double) {
        let n = Double(1 << z)
        return (atan(sinh(.pi * (1 - 2 * y / n))) * 180 / .pi, x / n * 360 - 180)
    }

    /// Alle Kacheln, die den Kreis berühren, von der Mitte nach außen.
    public static func tiles(lat: Double, lon: Double, radiusKm: Double, z: Int) -> [TileID] {
        guard (-85...85).contains(lat), (-180...180).contains(lon), (0...1000).contains(radiusKm) else { return [] }
        let n = 1 << z, c = position(lat: lat, lon: lon, z: z)
        let r = radiusKm / (40_075.017 * cos(lat * .pi / 180) / Double(n))
        var out: [TileID: Double] = [:]
        for y in max(0, Int((c.y - r).rounded(.down)))...max(0, min(n - 1, Int((c.y + r).rounded(.down)))) {
            for x in Int((c.x - r).rounded(.down))...Int((c.x + r).rounded(.down)) {
                let dx = max(Double(x) - c.x, 0, c.x - Double(x + 1)), dy = max(Double(y) - c.y, 0, c.y - Double(y + 1))
                let d = dx * dx + dy * dy
                guard d <= r * r else { continue }
                let id = TileID(z: z, x: ((x % n) + n) % n, y: y)
                out[id] = min(out[id] ?? .infinity, d)
            }
        }
        return out.sorted { ($0.value, $0.key.y, $0.key.x) < ($1.value, $1.key.y, $1.key.x) }.map(\.key)
    }
}

/// Was für einen Umkreis geladen wird. OpenFreeMap erlaubt je Download höchstens 3000 Kacheln und 50 MB.
public struct MapPlan: Equatable, Sendable {
    public static let maxTiles = 3000, maxMegabytes = 50.0, minZoom = 8
    /// Feinste Stufe. 14 zeigt einzelne Gebäude, 12 nur noch größere Straßen.
    public private(set) var maxZoom = 0
    public private(set) var tiles: [TileID] = []
    /// Erwartete Größe. In Städten kann es doppelt so viel sein, auf dem Land halb so viel.
    public private(set) var megabytes = 0.0

    /// Mittlere Kilobyte je Kachel, geschätzt aus wenigen Proben in Stadt, Land und Alpen (Dezember 2026).
    private static let weight = [8: 175.0, 9: 185, 10: 100, 11: 65, 12: 60, 13: 60, 14: 120]

    /// nil, wenn der Umkreis selbst mit wenig Einzelheiten zu groß ist.
    public init?(lat: Double, lon: Double, radiusKm: Double) {
        guard radiusKm > 0, radiusKm <= 400 else { return nil }
        for z in Self.minZoom...14 {
            let level = TileMath.tiles(lat: lat, lon: lon, radiusKm: radiusKm, z: z), more = Double(level.count) * (Self.weight[z] ?? 100) / 1000
            // Etwas Luft bis zur Grenze, weil die Größe nur geschätzt ist.
            guard !level.isEmpty, tiles.count + level.count <= Self.maxTiles, megabytes + more <= Self.maxMegabytes * 0.9 else { break }
            tiles += level; megabytes += more; maxZoom = z
        }
        guard maxZoom >= 10 else { return nil }
    }
}

// MARK: Inhalt

public enum MapRoad: Int, Codable, Sendable { case path, minor, secondary, primary, motorway, rail }
public enum MapAreaKind: Int, Codable, Sendable { case water, forest, building }

/// Alle Punkte in Anteilen der Kachel: 0…1, links oben ist (0, 0). Ränder ragen etwas darüber hinaus.
public struct MapTile: Equatable, Sendable {
    /// Ohne `road` ist es ein Bach oder Fluss.
    public struct Line: Equatable, Sendable { public var road: MapRoad?; public var points: [SIMD2<Float>] }
    /// Mit der Even-Odd-Regel füllen, dann bleiben Inseln und Innenhöfe frei.
    public struct Area: Equatable, Sendable { public var kind: MapAreaKind; public var rings: [[SIMD2<Float>]] }
    /// `kind` ist city, town, village, suburb und so weiter. Kleiner `rank` heißt wichtiger.
    public struct Place: Equatable, Sendable { public var name: String; public var kind: String; public var rank: Int; public var point: SIMD2<Float> }
    public var lines: [Line] = []; public var areas: [Area] = []; public var places: [Place] = []
    public init() {}
}

/// Liest Mapbox-Vektorkacheln (MVT 2) im OpenMapTiles-Schema. Fehlerhafte Daten ergeben nil und nie einen Absturz.
public enum VectorTile {
    public static func decode(_ data: Data) -> MapTile? {
        var tile = MapTile(), r = Reader(bytes: [UInt8](data))
        while !r.done {
            guard let f = r.field() else { return nil }
            if f.number == 3, case .bytes(let range) = f.value { guard layer(r.part(range), into: &tile) else { return nil } }
        }
        return tile
    }

    private enum Value { case number(UInt64), bytes(Range<Int>), other }

    private struct Reader {
        let bytes: [UInt8]; var at: Int; let end: Int
        init(bytes: [UInt8], range: Range<Int>? = nil) { self.bytes = bytes; at = range?.lowerBound ?? 0; end = range?.upperBound ?? bytes.count }
        var done: Bool { at >= end }
        func part(_ r: Range<Int>) -> Reader { Reader(bytes: bytes, range: r) }
        func text(_ r: Range<Int>) -> String { String(decoding: bytes[r], as: UTF8.self) }

        mutating func varint() -> UInt64? {
            var v: UInt64 = 0, shift: UInt64 = 0
            while at < end, shift < 64 {
                let b = bytes[at]; at += 1
                v |= UInt64(b & 0x7f) << shift
                if b < 0x80 { return v }
                shift += 7
            }
            return nil
        }
        mutating func field() -> (number: Int, value: Value)? {
            guard let key = varint(), key >> 3 > 0, key >> 3 < 1 << 29 else { return nil }
            let number = Int(key >> 3)
            switch key & 7 {
            case 0: return varint().map { (number, .number($0)) }
            case 1, 5:
                let n = key & 7 == 1 ? 8 : 4
                guard end - at >= n else { return nil }
                at += n
                return (number, .other)
            case 2:
                guard let n = varint(), n <= UInt64(end - at) else { return nil }
                let from = at
                at += Int(n)
                return (number, .bytes(from..<at))
            default: return nil
            }
        }
        mutating func list() -> [UInt32]? {
            var out: [UInt32] = []
            while !done { guard let v = varint() else { return nil }; out.append(UInt32(truncatingIfNeeded: v)) }
            return out
        }
    }

    private static let wanted: Set<String> = ["transportation", "water", "waterway", "landcover", "building", "place"]

    private static func layer(_ whole: Reader, into tile: inout MapTile) -> Bool {
        var r = whole, name = "", keys: [String] = [], values: [Range<Int>] = [], features: [Range<Int>] = [], extent = 4096.0
        while !r.done {
            guard let f = r.field() else { return false }
            switch (f.number, f.value) {
            case (1, .bytes(let b)): name = r.text(b); if !wanted.contains(name) { return true }
            case (2, .bytes(let b)): features.append(b)
            case (3, .bytes(let b)): keys.append(r.text(b))
            case (4, .bytes(let b)): values.append(b)
            case (5, .number(let n)): extent = Double(n)
            default: break
            }
        }
        guard wanted.contains(name), extent > 0 else { return true }

        func string(_ i: Int) -> String? {
            guard values.indices.contains(i) else { return nil }
            var v = r.part(values[i])
            guard let f = v.field(), f.number == 1, case .bytes(let b) = f.value else { return nil }
            return v.text(b)
        }
        func number(_ i: Int) -> Int? {
            guard values.indices.contains(i) else { return nil }
            var v = r.part(values[i])
            guard let f = v.field(), case .number(let n) = f.value else { return nil }
            return f.number == 6 ? Int(truncatingIfNeeded: (n >> 1) ^ (0 &- (n & 1))) : Int(truncatingIfNeeded: n)
        }
        let classKey = keys.firstIndex(of: "class"), nameKey = keys.firstIndex(of: "name"), germanKey = keys.firstIndex(of: "name:de"), rankKey = keys.firstIndex(of: "rank")

        for range in features {
            var f = r.part(range), tags: [UInt32] = [], type: UInt64 = 0, commands: [UInt32] = []
            while !f.done {
                guard let e = f.field() else { return false }
                switch (e.number, e.value) {
                case (2, .bytes(let b)): var p = f.part(b); guard let l = p.list() else { return false }; tags = l
                case (3, .number(let n)): type = n
                case (4, .bytes(let b)): var p = f.part(b); guard let l = p.list() else { return false }; commands = l
                default: break
                }
            }
            func tag(_ key: Int?) -> Int? {
                guard let key else { return nil }
                return stride(from: 0, to: tags.count - 1, by: 2).first { Int(tags[$0]) == key }.map { Int(tags[$0 + 1]) }
            }
            let kind = tag(classKey).flatMap(string) ?? ""
            var road: MapRoad?, area: MapAreaKind?
            switch (name, type) {
            case ("transportation", 2): road = self.road(kind); if road == nil { continue }
            case ("waterway", 2), ("place", 1): break
            case ("water", 3): area = .water
            case ("building", 3): area = .building
            case ("landcover", 3) where kind == "wood": area = .forest
            default: continue
            }
            let shapes = geometry(commands, extent: extent)
            if name == "place" {
                guard let label = tag(germanKey).flatMap(string) ?? tag(nameKey).flatMap(string), !label.isEmpty, let p = shapes.first?.first else { continue }
                tile.places.append(.init(name: label, kind: kind, rank: tag(rankKey).flatMap(number) ?? 99, point: p))
            } else if let area {
                let rings = shapes.filter { $0.count > 2 }
                if !rings.isEmpty { tile.areas.append(.init(kind: area, rings: rings)) }
            } else {
                for s in shapes where s.count > 1 { tile.lines.append(.init(road: road, points: s)) }
            }
        }
        return true
    }

    private static func road(_ kind: String) -> MapRoad? {
        switch kind {
        case "motorway", "trunk": .motorway
        case "primary": .primary
        case "secondary", "tertiary": .secondary
        case "minor", "service", "busway", "raceway": .minor
        case "path", "track": .path
        case "rail", "transit": .rail
        default: nil      // Fähren, Seilbahnen, Baustellen
        }
    }

    private static func geometry(_ c: [UInt32], extent: Double) -> [[SIMD2<Float>]] {
        var out: [[SIMD2<Float>]] = [], part: [SIMD2<Float>] = [], x: Int32 = 0, y: Int32 = 0, i = 0
        func delta(_ v: UInt32) -> Int32 { Int32(bitPattern: (v >> 1) ^ (0 &- (v & 1))) }
        while i < c.count {
            let command = c[i] & 7, count = Int(c[i] >> 3)
            i += 1
            switch command {
            case 1, 2:
                guard count <= (c.count - i) / 2 else { return out }
                for _ in 0..<count {
                    x = x &+ delta(c[i]); y = y &+ delta(c[i + 1]); i += 2
                    if command == 1 { if !part.isEmpty { out.append(part) }; part = [] }
                    part.append(SIMD2(Float(Double(x) / extent), Float(Double(y) / extent)))
                }
            case 7: break      // Flächen schließen sich beim Füllen von selbst
            default: return out
            }
        }
        if !part.isEmpty { out.append(part) }
        return out
    }
}
