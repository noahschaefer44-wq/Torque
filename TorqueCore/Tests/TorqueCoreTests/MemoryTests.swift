import XCTest
@testable import TorqueCore

final class MemoryTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func n(_ t: String, _ x: String = "", kind: MemoryKind = .topic, ago days: Double = 0) -> MemoryNode {
        MemoryNode(title: t, kind: kind, text: x, created: t0, touched: t0.addingTimeInterval(-days * 86400))
    }
    func graph(_ list: MemoryNode...) -> MemoryGraph { var g = MemoryGraph(); list.forEach { g.upsert($0) }; return g }
    func d(_ t: String, _ x: String = "", _ l: [String] = []) -> MemoryDraft { MemoryDraft(title: t, kind: .person, text: x, links: l) }

    func testLookup() {
        let g = graph(n("Café  Müller"), n("Straße"))
        XCTAssertNotNil(g.node(titled: " cafe MULLER ")); XCTAssertNotNil(g.node(titled: "strasse")); XCTAssertNil(g.node(titled: "Cafe"))
    }
    func testLinksBecomeEdgesInBothOrders() {
        let a = n("A", "kennt [[b]] und [[Fehlt]] und [[A]]"), b = n("B")
        XCTAssertEqual(graph(a, b).edges, [MemoryEdge(a.id, b.id)]); XCTAssertEqual(graph(b, a).edges, [MemoryEdge(a.id, b.id)])
        let g = graph(a, b)
        XCTAssertEqual(g.neighbors(of: a.id).map(\.title), ["B"]); XCTAssertEqual(g.degree(of: b.id), 1)
    }
    func testRenameUpdatesLinks() {
        let a = n("A", "mit [[Boot]], [[boot|dem Kahn]] und [[Bootshaus]]"); var b = n("Boot")
        var g = graph(a, b); b.title = "Schiff"; g.upsert(b)
        XCTAssertEqual(g.node(titled: "A")?.text, "mit [[Schiff]], [[Schiff|dem Kahn]] und [[Bootshaus]]")
        XCTAssertEqual(g.edges.count, 1); XCTAssertEqual(g.nodes.count, 2)
    }
    func testRemovedLinkRemovesEdgeButManualStays() {
        var a = n("A", "[[B]]"); let b = n("B"), c = n("C")
        var g = graph(a, b, c); g.link(a.id, c.id); a.text = "nichts"; g.upsert(a)
        XCTAssertEqual(g.edges, [MemoryEdge(a.id, c.id)])
    }
    func testUnlinkStaysUnlinked() {
        let a = n("A", "[[B|bee]] x"), b = n("B", "[[A]]")
        var g = graph(a, b); g.unlink(a.id, b.id)
        XCTAssertEqual(g.nodes.map(\.text), ["bee x", "A"]); g.upsert(g.nodes[0]); XCTAssertTrue(g.edges.isEmpty)
    }
    func testDuplicateAndOddTitles() {
        let g = graph(n("A"), n("a"), n("A"), n(" [[x|y]] "), n(""))
        XCTAssertEqual(g.nodes.map(\.title), ["A", "a 2", "A 3", "xy", "Ohne Titel"])
    }
    func testDeleteAndGuards() {
        let a = n("A", "[[B]]"), b = n("B"); var g = graph(a, b)
        g.link(a.id, a.id); g.link(a.id, UUID()); XCTAssertEqual(g.edges.count, 1)
        g.delete(b.id); XCTAssertTrue(g.edges.isEmpty); XCTAssertEqual(g.nodes.count, 1)
    }
    func testMergeAppendsOnlyNew() {
        var g = graph(n("Jule", "Sie segelt seit Jahren"))
        let id = g.nodes[0].id, later = t0.addingTimeInterval(99)
        let ids = g.merge([d("jule", "Sie segelt seit Jahren. Sie wohnt nebenan.", ["Boot", "Fehlt"]), d("Boot", "Wird im Mai fertig."), d("JULE", "Sie wohnt nebenan!")], source: "Tagebuch", now: later)
        XCTAssertEqual(g.nodes.map(\.title), ["Jule", "Boot"]); XCTAssertEqual(ids, g.nodes.map(\.id)); XCTAssertEqual(ids[0], id)
        XCTAssertEqual(g.nodes[0].text, "Sie segelt seit Jahren. Sie wohnt nebenan.")
        XCTAssertEqual(g.nodes[0].uses, 1); XCTAssertEqual(g.nodes[0].touched, later); XCTAssertEqual(g.nodes[1].source, "Tagebuch"); XCTAssertEqual(g.edges.count, 1)
        let before = g.nodes.map(\.text); g.merge([d("Boot", "Wird im Mai fertig"), d("  ")], source: "x", now: later)
        XCTAssertEqual(g.nodes.map(\.text), before)
    }
    func testMergeKeepsCorrections() {
        var g = graph(n("Job", "Beginnt im Jahr 2026.")); g.merge([d("Job", "Beginnt im Jahr 2027.")], source: "", now: t0)
        XCTAssertEqual(g.nodes[0].text, "Beginnt im Jahr 2026. Beginnt im Jahr 2027.")
    }
    func testSentences() {
        XCTAssertEqual(MemoryText.sentences("Treffen am 3. Mai bei Dr. Kern. Danach z. B. Eis! Ok\nNeu"), ["Treffen am 3. Mai bei Dr. Kern.", "Danach z. B. Eis!", "Ok", "Neu"])
    }
    func testRelevant() {
        let g = graph(n("Zahnärztin Kern", "Praxis in Neusäß."), n("Neusäß", "Ort bei Augsburg"), n("Boot", "Reparatur mit [[Jule]], hohe Kosten"), n("Jule", "Nachbarin"), n("Heizkosten", "Abrechnung kommt im März"))
        func r(_ q: String, _ l: Int = 5) -> [String] { g.relevant(to: q, limit: l).map(\.title) }
        XCTAssertEqual(r("Wann war ich bei der Zahnaerztin?").first, "Zahnärztin Kern"); XCTAssertEqual(r("Zahnarzttermin").first, "Zahnärztin Kern")
        XCTAssertEqual(r("Was weißt du über Neusäß").first, "Neusäß"); XCTAssertEqual(Set(r("Neusaess")), ["Neusäß", "Zahnärztin Kern"])
        XCTAssertEqual(r("Boote"), ["Boot", "Jule"]); XCTAssertEqual(r("Boote", 1), ["Boot"]); XCTAssertEqual(r("Boot", 0), [])
        XCTAssertEqual(Set(r("Kosten").prefix(2)), ["Heizkosten", "Boot"])
        for q in ["", "Was ist das?", "Wie hoch ist der Mount Everest", "??? 😀"] { XCTAssertEqual(r(q), [], q) }
    }
    func testRecencyBreaksTies() {
        XCTAssertEqual(graph(n("Garten alt", ago: 300), n("Garten neu")).relevant(to: "Garten", limit: 2).first?.title, "Garten neu")
    }
    func testPromptExampleParses() {
        let p = MemoryPrompt.system(); let r = MemoryPrompt.parse(String(p[p.range(of: "Antwort: [")!.lowerBound...]))
        XCTAssertEqual(r.map(\.title), ["Jule", "Boot"]); XCTAssertEqual(r[0].kind, .person); XCTAssertEqual(r[0].links, ["Boot"])
    }
    func testParseTolerant() {
        let r = MemoryPrompt.parse("```json\n{\"name\":\"Fakten\",\"facts\":[{\"titel\":\"Jule\",\"type\":\"Person\",\"text\":\"Nachbarin\",\"links\":\"Boot, jule\"},{\"title\":\"Boot\",\"kind\":\"quatsch\",\"text\":null,\"links\":[1,null]},{\"title\":\"leer\"},{\"title\":\"[[]]\",\"text\":\"x\"},]}\n```")
        XCTAssertEqual(r, [MemoryDraft(title: "Jule", kind: .person, text: "Nachbarin", links: ["Boot"]), MemoryDraft(title: "Boot", kind: .topic, text: "", links: ["1"])])
        XCTAssertEqual(MemoryPrompt.parse("[]"), []); XCTAssertEqual(MemoryPrompt.parse("quatsch"), [])
    }
    func testSecrets() {
        for s in ["Das WLAN-Passwort ist hunter2", "Password: x", "PIN der Karte: 4711", "IBAN DE89 3704 0044 0532 0130 00", "Konto DE89370400440532013000", "Zahlt mit 4111 1111 1111 1111", "4111-1111-1111-1111",
                  "Personalausweis L01X00T47", "Die Steuer-ID ist 12 345 678 901", "Kontonummer 1234567", "Sozialversicherungsnummer 65 070803 M 123", "Reisepass Nr. C01X00T47", "Schlüssel sk-abcdefghij0123456789xyz", "Kennwort neu", "Führerscheinnummer B072RRE2I55"] {
            XCTAssertTrue(MemoryPrompt.containsSecret(s), s)
        }
        for s in ["Der Personalausweis läuft am 12.05.2027 ab", "Eröffnet 2027 ein Konto bei der Sparkasse", "Mag Pinguine und Tango", "Telefon +49 821 1234567890", "Geboren am 2001-04-03", "Wohnt in 86154 Augsburg, Stadtberger Str. 64", "Tanja lernt seit 2024 Segeln", "Krankenkasse wechselt zum 01.01.2027"] {
            XCTAssertFalse(MemoryPrompt.containsSecret(s), s)
        }
        XCTAssertEqual(MemoryPrompt.parse(#"[{"title":"Bank","text":"Kontonummer 1234567"},{"title":"Jule","text":"Nachbarin"}]"#).map(\.title), ["Jule"])
    }
}

final class GraphLayoutTests: XCTestCase {
    func id(_ i: Int) -> UUID { UUID(uuidString: "00000000-0000-4000-8000-" + String(format: "%012x", i * 7919))! }
    func make(_ n: Int, extra: Int = 0) -> ([UUID], [MemoryEdge], [Float]) {
        let ids = (0..<n).map(id)
        var e = (1..<max(n, 1)).filter { $0 % 9 != 0 }.map { MemoryEdge(ids[$0], ids[($0 * 37 + 11) % $0]) }
        for k in 0..<extra { let a = (k * 53) % n, b = (k * 97 + 5) % n; if a != b { e.append(MemoryEdge(ids[a], ids[b])) } }
        return (ids, e, (0..<n).map { 6 + Float($0 % 7) * 2 })
    }
    func run(_ l: inout GraphLayout, _ seconds: Float, fps: Float = 60) { for _ in 0..<Int(seconds * fps) { l.step(1 / fps) } }
    func finite(_ l: GraphLayout) -> Bool { l.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite } }
    func worstOverlap(_ l: GraphLayout, _ r: [Float]) -> Float {
        var w: Float = 0
        for i in r.indices { for j in r.indices where j > i { let d = l.positions[i] - l.positions[j]; w = max(w, r[i] + r[j] - (d * d).sum().squareRoot()) } }
        return w
    }

    func testEmptyAndSingle() {
        var l = GraphLayout(); l.step(1); l.reheat(); XCTAssertTrue(l.isResting); XCTAssertEqual(l.bounds.size, .zero); XCTAssertNil(l.position(of: id(1)))
        l.sync(ids: [id(1), id(1)], edges: [MemoryEdge(id(1), id(1)), MemoryEdge(id(1), id(9))], radii: []); run(&l, 8)
        XCTAssertEqual(l.positions.count, 1); XCTAssertTrue(finite(l)); XCTAssertTrue(l.isResting)
    }
    func testRestsSeparatedAndCompact() {
        let (i, e, r) = make(400, extra: 150); var l = GraphLayout(); l.sync(ids: i, edges: e, radii: r); run(&l, 8)
        XCTAssertTrue(l.isResting); XCTAssertTrue(finite(l)); XCTAssertLessThan(worstOverlap(l, r), 1)
        print("400 Knoten Größe", l.bounds.size, "Mitte", l.bounds.center)
        XCTAssertLessThan(max(l.bounds.size.x, l.bounds.size.y), 4000); XCTAssertLessThan(abs(l.bounds.center.x), 250)
        let p = l.positions; l.step(1 / 60); XCTAssertEqual(p, l.positions)
        // Verbundene liegen näher als beliebige
        func dist(_ a: UUID, _ b: UUID) -> Float { let d = l.position(of: a)! - l.position(of: b)!; return (d * d).sum().squareRoot() }
        let linked = e.map { dist($0.a, $0.b) }.reduce(0, +) / Float(e.count), any = (0..<400).map { dist(i[$0], i[($0 + 200) % 400]) }.reduce(0, +) / 400
        print("Abstand verbunden/beliebig", linked, any)
        XCTAssertLessThan(linked, any * 0.7)   // Rundung unterscheidet sich je Plattform
    }
    func testDeterministicIgnoringEdgeOrder() {
        let (i, e, r) = make(120, extra: 40); var a = GraphLayout(), b = GraphLayout()
        a.sync(ids: i, edges: e, radii: r); b.sync(ids: i, edges: e.reversed(), radii: r); run(&a, 3); run(&b, 3)
        XCTAssertEqual(a.positions, b.positions)
    }
    func testFrameRate() {
        let (i, e, r) = make(80, extra: 10); var a = GraphLayout(), b = GraphLayout(), c = GraphLayout()
        a.sync(ids: i, edges: e, radii: r); b = a; c = a; run(&a, 8, fps: 60); run(&b, 8, fps: 120); run(&c, 8, fps: 24)
        for x in [b, c] {
            let s = x.bounds.size, t = a.bounds.size
            XCTAssertLessThan(abs(s.x * s.y - t.x * t.y) / (t.x * t.y), 0.3); XCTAssertTrue(x.isResting)
        }
    }
    func testSyncKeepsAndSeedsNear() {
        let (i, e, r) = make(50); var l = GraphLayout(); l.sync(ids: i, edges: e, radii: r); run(&l, 8)
        let old = l.positions
        l.sync(ids: i, edges: e, radii: r); XCTAssertTrue(l.isResting)
        let new = id(999); l.sync(ids: [new] + i, edges: e + [MemoryEdge(new, i[20])], radii: [8] + r)
        XCTAssertFalse(l.isResting); XCTAssertEqual(Array(l.positions.dropFirst()), old)
        let d = l.position(of: new)! - old[20]; XCTAssertLessThan((d * d).sum().squareRoot(), 120)
        l.sync(ids: Array(i.prefix(10)), edges: e, radii: r); XCTAssertEqual(l.positions, Array(old.prefix(10))); run(&l, 1); XCTAssertTrue(finite(l))
    }
    func testPin() {
        let (i, e, r) = make(30); var l = GraphLayout(); l.sync(ids: i, edges: e, radii: r); run(&l, 8)
        let p = SIMD2<Float>(300, -200); l.pin(i[3], at: p); run(&l, 10); XCTAssertEqual(l.position(of: i[3]), p); XCTAssertFalse(l.isResting)
        l.pin(i[3], at: SIMD2(.nan, 0)); l.pin(UUID(), at: p); XCTAssertEqual(l.position(of: i[3]), p)
        l.release(i[3]); run(&l, 8); XCTAssertNotEqual(l.position(of: i[3]), p); XCTAssertTrue(l.isResting)
    }
    func testHostileInput() {
        // Stern, vollständiger Graph, alle auf einem Punkt, wilde Zeitschritte
        let ids = (0..<120).map(id); var l = GraphLayout()
        var full: [MemoryEdge] = []; for a in 0..<120 { for b in 0..<a { full.append(MemoryEdge(ids[a], ids[b])) } }
        for e in [ids.dropFirst().map { MemoryEdge($0, ids[0]) }, full, []] {
            l.sync(ids: ids, edges: e, radii: [.nan, .infinity, -4, 1e9] + [Float](repeating: 12, count: 90))
            for x in ids { l.pin(x, at: SIMD2(5, 5)) }; l.step(0.016); for x in ids { l.release(x) }
            for dt in [0, -1, .nan, .infinity, 1e-9, 5, 0.3, 1.0 / 30] as [Float] { l.reheat(); for _ in 0..<40 { l.step(dt) } }
            XCTAssertTrue(finite(l)); run(&l, 9); XCTAssertTrue(l.isResting); XCTAssertTrue(finite(l)); XCTAssertLessThan(l.bounds.size.x, 6000)
        }
        l.pin(ids[0], at: SIMD2(1e30, -1e30)); run(&l, 1); XCTAssertTrue(finite(l))
    }
    func testSettlesWithoutJitter() {
        let (i, e, r) = make(100, extra: 30); var l = GraphLayout(); l.sync(ids: i, edges: e, radii: r); run(&l, 4)
        let p = l.positions; l.step(1 / 60)
        XCTAssertLessThan(zip(p, l.positions).map { pair -> Float in let d = pair.0 - pair.1; return (d * d).sum().squareRoot() }.max()!, 1.5)
    }
    func testSpeed() {
        let (i, e, r) = make(400, extra: 150); var l = GraphLayout(); l.sync(ids: i, edges: e, radii: r)
        let c = ContinuousClock(); let t = c.measure { for _ in 0..<300 { l.reheat(); l.step(1 / 60) } }
        print("400 Knoten je Schritt:", t / 300)
        XCTAssertLessThan(t / 300, .milliseconds(400))      // ohne Optimierung und auf langsamen Rechnern
    }
}
