import XCTest
@testable import TorqueCore

final class MapTests: XCTestCase {
    // Kleiner Protobuf-Schreiber für Testkacheln
    func v(_ n: Int) -> [UInt8] { var n = UInt64(n), o: [UInt8] = []; repeat { o.append(UInt8(n & 127) | (n > 127 ? 128 : 0)); n >>= 7 } while n > 0; return o }
    func b(_ f: Int, _ d: [UInt8]) -> [UInt8] { v(f << 3 | 2) + v(d.count) + d }
    func s(_ f: Int, _ t: String) -> [UInt8] { b(f, Array(t.utf8)) }
    func z(_ n: Int) -> Int { n < 0 ? -n * 2 - 1 : n * 2 }
    func feature(_ type: Int, _ tags: [Int], _ g: [Int]) -> [UInt8] { b(2, b(2, tags.flatMap(v)) + v(3 << 3) + v(type) + b(4, g.flatMap(v))) }
    func layer(_ name: String, _ features: [UInt8], keys: [String], values: [[UInt8]]) -> [UInt8] {
        b(3, v(15 << 3) + v(2) + s(1, name) + features + keys.flatMap { s(3, $0) } + values.flatMap { b(4, $0) } + v(5 << 3) + v(4096))
    }

    func testDecode() throws {
        let line = [9, z(0), z(2048), 10, z(4096), z(-2048)]
        let square = [9, z(0), z(0), 26, z(4096), z(0), z(0), z(4096), z(-4096), z(0), 15]
        var d = layer("transportation", feature(2, [0, 0], line) + feature(2, [0, 1], line), keys: ["class"], values: [s(1, "motorway"), s(1, "ferry")])
        d += layer("landcover", feature(3, [0, 0], square) + feature(3, [0, 1], square), keys: ["class"], values: [s(1, "wood"), s(1, "grass")])
        d += layer("water", feature(3, [], square), keys: [], values: []) + layer("building", feature(3, [], square), keys: [], values: []) + layer("waterway", feature(2, [], line), keys: [], values: [])
        d += layer("place", feature(1, [0, 0, 1, 1, 2, 2, 3, 3], [9, z(1024), z(1024)]), keys: ["name", "name:de", "class", "rank"], values: [s(1, "Munich"), s(1, "München"), s(1, "city"), v(4 << 3) + v(3)])
        d += layer("poi", feature(1, [], [9, 2, 2]), keys: [], values: [])
        let t = try XCTUnwrap(VectorTile.decode(Data(d)))
        XCTAssertEqual(t.lines, [.init(road: .motorway, points: [SIMD2(0, 0.5), SIMD2(1, 0)]), .init(road: nil, points: [SIMD2(0, 0.5), SIMD2(1, 0)])])
        XCTAssertEqual(t.areas.map(\.kind), [.forest, .water, .building]); XCTAssertEqual(t.areas[0].rings, [[SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]])
        XCTAssertEqual(t.places, [.init(name: "München", kind: "city", rank: 3, point: SIMD2(0.25, 0.25))])
        // Abgeschnitten oder verfälscht: kein Absturz
        for n in 0..<d.count { _ = VectorTile.decode(Data(d.prefix(n))) }
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<3000 { var x = d; for _ in 0..<4 { x[Int.random(in: 0..<x.count, using: &rng)] = .random(in: 0...255, using: &rng) }; _ = VectorTile.decode(Data(x)) }
        XCTAssertEqual(VectorTile.decode(Data()), MapTile()); XCTAssertNil(VectorTile.decode(Data([0xff, 0xff])))
    }
    func testTileMath() {
        let p = TileMath.position(lat: 48.366, lon: 10.89, z: 14); XCTAssertEqual(Int(p.x), 8687); XCTAssertEqual(Int(p.y), 5670)
        let c = TileMath.coordinate(x: p.x, y: p.y, z: 14); XCTAssertEqual(c.lat, 48.366, accuracy: 1e-9); XCTAssertEqual(c.lon, 10.89, accuracy: 1e-9)
        XCTAssertEqual(TileMath.tiles(lat: 48.366, lon: 10.89, radiusKm: 0, z: 14), [TileID(z: 14, x: 8687, y: 5670)])
        let t = TileMath.tiles(lat: 48.366, lon: 10.89, radiusKm: 10, z: 14); XCTAssertEqual(t[0], TileID(z: 14, x: 8687, y: 5670)); XCTAssertEqual(Set(t).count, t.count)
        XCTAssertEqual(Double(t.count), 140, accuracy: 40)
        XCTAssertTrue(TileMath.tiles(lat: 0, lon: 179.99, radiusKm: 50, z: 8).allSatisfy { (0..<256).contains($0.x) }); XCTAssertEqual(TileMath.tiles(lat: .nan, lon: 0, radiusKm: 1, z: 3), [])
        XCTAssertEqual(TileID(z: 3, x: 5, y: 7).parent, TileID(z: 2, x: 2, y: 3)); XCTAssertNil(TileID(z: 0, x: 0, y: 0).parent)
    }
    func testPlanKeepsProviderLimits() {
        var last = 15
        for r in [1.0, 5, 10, 25, 50, 100, 200] {
            guard let p = MapPlan(lat: 48.366, lon: 10.89, radiusKm: r) else { return XCTFail("\(r)") }
            XCTAssertLessThanOrEqual(p.tiles.count, 3000); XCTAssertLessThanOrEqual(p.megabytes, 45); XCTAssertLessThanOrEqual(p.maxZoom, last); last = p.maxZoom
        }
        XCTAssertEqual(MapPlan(lat: 48, lon: 11, radiusKm: 10)?.maxZoom, 14); XCTAssertNil(MapPlan(lat: 48, lon: 11, radiusKm: 0)); XCTAssertNil(MapPlan(lat: 48, lon: 11, radiusKm: 5000)); XCTAssertNil(MapPlan(lat: 89, lon: 11, radiusKm: 5))
    }
    func testWikipedia() throws {
        XCTAssertTrue(Wikipedia.request("A+B & C")!.absoluteString.contains("titles=A%2BB%20%26%20C")); XCTAssertEqual(Set(Wikipedia.essentials).count, Wikipedia.essentials.count)
        let ok = #"{"batchcomplete":true,"query":{"pages":[{"pageid":1,"ns":0,"title":"Trinkwasser","extract":"Wasser.\n\n\n\nHerkunft\nBrunnen","fullurl":"https://de.wikipedia.org/wiki/Trinkwasser"}]}}"#
        XCTAssertEqual(Wikipedia.page(from: Data(ok.utf8)), WikiPage(title: "Trinkwasser", text: "Wasser.\n\nHerkunft\nBrunnen", url: "https://de.wikipedia.org/wiki/Trinkwasser"))
        XCTAssertNil(Wikipedia.page(from: Data(#"{"query":{"pages":[{"title":"X","missing":true,"fullurl":"https://de.wikipedia.org/wiki/X"}]}}"#.utf8))); XCTAssertNil(Wikipedia.page(from: Data("<html>".utf8)))
    }
    /// Echte Kacheln nur auf Wunsch: TILE_SAMPLES=/ordner swift test
    func testRealTiles() throws {
        guard let dir = ProcessInfo.processInfo.environment["TILE_SAMPLES"] else { throw XCTSkip("TILE_SAMPLES nicht gesetzt") }
        for f in try FileManager.default.contentsOfDirectory(atPath: dir).sorted() where f.hasSuffix(".pbf") {
            let d = try Data(contentsOf: URL(fileURLWithPath: dir + "/" + f)), start = Date(), t = try XCTUnwrap(VectorTile.decode(d), f)
            print(f, "Linien", t.lines.count, "Flächen", t.areas.count, "Orte", t.places.prefix(4).map(\.name), Int(Date().timeIntervalSince(start) * 1000), "ms")
        }
    }
}
