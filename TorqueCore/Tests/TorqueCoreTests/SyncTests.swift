import XCTest
@testable import TorqueCore

final class SyncTests: XCTestCase {
    let k = SyncKey(.journal, UUID())
    func m(_ h: String?, _ t: Double) -> SyncMark { SyncMark(hash: h, modified: t) }

    func testNewLocalIsPendingOnce() {
        var l = SyncLedger(); XCTAssertFalse(l.note([k: "a"], age: [k: 5], now: 10))
        XCTAssertEqual(l.pending.map(\.mark), [m("a", 5)]); l.pushed(k, l.pending[0].mark); XCTAssertTrue(l.pending.isEmpty)
        XCTAssertFalse(l.note([k: "a"], age: [k: 5], now: 20)); XCTAssertTrue(l.pending.isEmpty)
        XCTAssertFalse(l.receive(k, m("a", 5))); XCTAssertTrue(l.pending.isEmpty)
    }
    func testEditDuringPushStaysPending() {
        var l = SyncLedger(); _ = l.note([k: "a"], age: [:], now: 1); let sent = l.pending[0].mark
        _ = l.note([k: "b"], age: [:], now: 2); l.pushed(k, sent); XCTAssertEqual(l.pending.map(\.mark.hash), ["b"])
    }
    func testNewerWinsBothWays() {
        var l = SyncLedger(); _ = l.note([k: "a"], age: [k: 5], now: 9)
        XCTAssertTrue(l.receive(k, m("b", 6))); XCTAssertTrue(l.pending.isEmpty)
        XCTAssertFalse(l.receive(k, m("c", 4))); XCTAssertEqual(l.pending.map(\.mark.hash), ["b"])
    }
    func testSlowClockStillCountsAsNewer() {
        var l = SyncLedger(); _ = l.receive(k, m("a", 100)); _ = l.note([k: "b"], age: [:], now: 50)
        XCTAssertGreaterThan(l.pending[0].mark.modified, 100)
    }
    func testDeleteAndTombstones() {
        var l = SyncLedger(); l.delete(k, now: 1); XCTAssertTrue(l.pending.isEmpty)
        _ = l.note([k: "a"], age: [k: 1], now: 1); l.pushed(k, m("a", 1)); l.delete(k, now: 2)
        XCTAssertNil(l.pending[0].mark.hash); XCTAssertFalse(l.note([:], age: [:], now: 3)); XCTAssertEqual(l.pending.count, 1)
        l.pushed(k, l.pending[0].mark); XCTAssertTrue(l.pending.isEmpty)
        var other = SyncLedger(); XCTAssertFalse(other.receive(k, m(nil, 5))); XCTAssertTrue(other.pending.isEmpty)
        var editor = SyncLedger(); _ = editor.note([k: "neu"], age: [k: 9], now: 9); XCTAssertFalse(editor.receive(k, m(nil, 5))); XCTAssertEqual(editor.pending.count, 1)
    }
    func testMissingIsLostNotDeleted() {
        var l = SyncLedger(); _ = l.receive(k, m("a", 1)); l.cursor = 7
        XCTAssertTrue(l.note([:], age: [:], now: 2)); XCTAssertEqual(l.cursor, 0); XCTAssertTrue(l.pending.isEmpty)
        XCTAssertFalse(l.note([:], age: [:], now: 3)); XCTAssertTrue(l.receive(k, m("a", 1)))
        var never = SyncLedger(); _ = never.note([k: "a"], age: [:], now: 1); XCTAssertFalse(never.note([:], age: [:], now: 2)); XCTAssertTrue(never.pending.isEmpty)
    }
    func testRestartKeepsDeletions() {
        var l = SyncLedger(); let j = SyncKey(.memory, UUID())
        _ = l.receive(k, m("a", 1)); _ = l.receive(j, m("b", 1)); l.delete(k, now: 5); l.restart()
        XCTAssertFalse(l.receive(k, m("a", 1))); XCTAssertEqual(l.pending.map(\.key), [k]); XCTAssertFalse(l.note([:], age: [:], now: 6))
    }
    func testLedgerCodable() throws {
        var l = SyncLedger(); l.owner = "x"; _ = l.note([k: "a"], age: [k: 0.1 + 0.2], now: 1); l.delete(k, now: 1.7)
        XCTAssertEqual(try JSONDecoder().decode(SyncLedger.self, from: JSONEncoder().encode(l)), l)
    }
    func testOldLedgerFetchesFromStartOnce() throws {
        var l = SyncLedger(); l.cursor = 9; XCTAssertEqual(l.start, 0)
        let old = try JSONDecoder().decode(SyncLedger.self, from: JSONEncoder().encode(l)); XCTAssertNil(old.version); XCTAssertEqual(old.start, 0)
        l.version = 2; XCTAssertEqual(l.start, 9); l.reset(owner: "x"); XCTAssertEqual(l.start, 0)
    }
    func testRecoveryCode() {
        for i in 0..<60 {
            let d = Data((0..<32).map { _ in i == 0 ? 0 : i == 1 ? 255 : UInt8.random(in: 0...255) }), t = RecoveryCode.text(for: d)
            XCTAssertEqual(t.filter { $0 != "-" }.count, 55); XCTAssertEqual(RecoveryCode.key(from: t), d)
            XCTAssertEqual(RecoveryCode.key(from: " " + t.lowercased().replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "0", with: "o").replacingOccurrences(of: "1", with: "l")), d)
            var c = Array(t); let p = c.indices.filter { c[$0] != "-" }.randomElement()!; c[p] = c[p] == "7" ? "8" : "7"
            XCTAssertNil(RecoveryCode.key(from: String(c))); XCTAssertNil(RecoveryCode.key(from: String(t.dropLast())))
        }
        XCTAssertNil(RecoveryCode.key(from: "")); XCTAssertNil(RecoveryCode.key(from: "Ü"))
    }
    func testMergeDuplicates() {
        var g = MemoryGraph(); let a = MemoryNode(title: "Jule", kind: .person, text: "Segelt gern."), b = MemoryNode(title: "jule", kind: .person, text: "Segelt gern. Wohnt nebenan."), c = MemoryNode(title: "Boot", kind: .project)
        g.nodes = [b, c, a]; g.edges = [MemoryEdge(b.id, c.id), MemoryEdge(a.id, b.id)]
        var h = g; h.nodes.reverse(); let r = g.mergeDuplicates()
        XCTAssertEqual(r, h.mergeDuplicates()); XCTAssertEqual(r.count, 1); XCTAssertEqual(g.nodes.count, 2); XCTAssertEqual(g.edges.count, 1)
        XCTAssertEqual(Set(g.nodes), Set(h.nodes)); XCTAssertTrue(g.node(titled: "Jule")!.text.contains("Wohnt nebenan")); XCTAssertEqual(g.mergeDuplicates(), [])
    }

    // MARK: Mehrere Geräte gegen einen Server im Speicher

    final class Server { var rows: [SyncKey: (seq: Int64, mark: SyncMark, node: SyncedNode?)] = [:]; var seq: Int64 = 0; var writes = 0 }
    struct Device {
        var graph = MemoryGraph(), ledger = SyncLedger(), skew = 0.0
        func hash(_ n: SyncedNode) -> String { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return String(decoding: try! e.encode(n), as: UTF8.self) }
        mutating func note(_ now: Double) -> Bool {
            let s = graph.synced
            return ledger.note(Dictionary(uniqueKeysWithValues: s.map { (SyncKey(.memory, $0.node.id), hash($0)) }), age: Dictionary(uniqueKeysWithValues: s.map { (SyncKey(.memory, $0.node.id), $0.node.touched.timeIntervalSinceReferenceDate) }), now: now + skew)
        }
        mutating func remove(_ id: UUID, _ now: Double) { graph.delete(id); ledger.delete(SyncKey(.memory, id), now: now + skew) }
        mutating func sync(_ server: Server, _ now: Double, failPush: Bool = false) {
            _ = note(now)
            let rows = server.rows.filter { $0.value.seq > ledger.cursor }.sorted { $0.value.seq < $1.value.seq }
            var take: [(node: SyncedNode, modified: Double)] = [], gone = Set<UUID>()
            for r in rows where ledger.receive(r.key, r.value.mark) { if let n = r.value.node { take.append((n, r.value.mark.modified)) } else { gone.insert(r.key.id) } }
            graph.apply(take, deleting: gone)
            if !take.isEmpty { for id in graph.mergeDuplicates() { ledger.delete(SyncKey(.memory, id), now: now + skew) } }
            ledger.cursor = rows.last?.value.seq ?? ledger.cursor
            _ = note(now)
            for p in ledger.pending {
                if failPush && Bool.random() { continue }
                server.seq += 1; server.writes += 1
                server.rows[p.key] = (server.seq, p.mark, p.mark.hash == nil ? nil : graph.synced.first { $0.node.id == p.key.id })
                if !failPush || Bool.random() { ledger.pushed(p.key, p.mark) }   // sonst: Antwort verloren
            }
        }
    }

    func testThreeDevicesConvergeWithoutLoops() {
        for round in 0..<60 {
            let server = Server(); var now = 1000.0
            var devices = [Device(), Device(skew: -300), Device(skew: 200)]
            for step in 0..<40 {
                now += 10
                let i = Int.random(in: 0..<3)
                let ids = devices[i].graph.nodes.map(\.id)
                let date = Date(timeIntervalSinceReferenceDate: now)
                switch Int.random(in: 0..<7) {
                case 0, 1, 2: devices[i].graph.upsert(MemoryNode(title: "T\(Int.random(in: 0..<12))", kind: .topic, text: "Satz \(round) \(step).", created: date, touched: date))
                case 3: if let id = ids.randomElement(), var n = devices[i].graph.nodes.first(where: { $0.id == id }) { n.text += " Mehr [[T\(Int.random(in: 0..<12))]]."; devices[i].graph.upsert(n) }
                case 4: if let id = ids.randomElement() { devices[i].remove(id, now) }
                case 5: if let a = ids.randomElement(), let b = ids.randomElement() { Bool.random() ? devices[i].graph.link(a, b) : devices[i].graph.unlink(a, b) }
                default: devices[i].sync(server, now, failPush: Int.random(in: 0..<4) == 0)
                }
            }
            for _ in 0..<12 { for i in 0..<3 { now += 10; devices[i].sync(server, now) } }
            let writes = server.writes
            for _ in 0..<3 { for i in 0..<3 { now += 10; devices[i].sync(server, now) } }
            XCTAssertEqual(server.writes, writes, "Sync kommt nicht zur Ruhe")
            for d in devices {
                XCTAssertEqual(Set(d.graph.nodes), Set(devices[0].graph.nodes)); XCTAssertEqual(d.graph.edges, devices[0].graph.edges)
                XCTAssertEqual(Set(d.graph.nodes.map(\.id)), Set(server.rows.filter { $0.value.mark.hash != nil }.map(\.key.id)))
            }
        }
    }
    func testFirstSignInKeepsBothSidesAndEmptyServerKeepsAll() {
        let server = Server(); var a = Device(), b = Device()
        a.graph.upsert(MemoryNode(title: "A", kind: .fact, text: "eins")); b.graph.upsert(MemoryNode(title: "B", kind: .fact, text: "zwei"))
        a.sync(server, 1e9); b.sync(server, 1e9 + 1); a.sync(server, 1e9 + 2)
        XCTAssertEqual(Set(a.graph.nodes.map(\.title)), ["A", "B"]); XCTAssertEqual(Set(b.graph.nodes), Set(a.graph.nodes))
        a.sync(Server(), 1e9 + 3); XCTAssertEqual(a.graph.nodes.count, 2)
        // Datenverlust auf dem Gerät holt alles zurück, statt es überall zu löschen.
        a.graph = MemoryGraph(); a.sync(server, 1e9 + 4); a.sync(server, 1e9 + 5); XCTAssertEqual(a.graph.nodes.count, 2)
    }
}
