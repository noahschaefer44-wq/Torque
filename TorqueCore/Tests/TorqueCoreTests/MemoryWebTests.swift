import XCTest
@testable import TorqueCore

final class MemoryWebTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)      // Freitag, 15. Januar 2027
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }
    func graph(_ list: [(String, String)]) -> MemoryGraph {
        var g = MemoryGraph(); for (t, x) in list { g.upsert(MemoryNode(title: t, kind: .fact, text: x, created: t0, touched: t0, source: "Kennenlernen")) }; return g
    }
    func link(_ w: MemoryWeb, _ a: String, _ b: String) -> WebLink? {
        let i = w.nodes.first { $0.title == a }!.id, j = w.nodes.first { $0.title == b }!.id
        return w.links(of: i).first { $0.other(i) == j }
    }
    func event(_ t: String, _ day: Double, _ place: String = "") -> MemorySources.Event { .init(id: "\(t)\(day)", title: t, start: t0.addingTimeInterval(day * 86_400), allDay: false, location: place) }

    func testOldFileLoads() throws {
        let a = UUID(), b = UUID()
        let old = """
        {"nodes":[{"id":"\(a)","title":"A","kind":"person","text":"x","created":1,"touched":2,"uses":0,"source":""},{"id":"\(b)","title":"B","kind":"fact","text":"","created":1,"touched":2,"uses":0,"source":""}],
        "edges":[{"a":"\(min(a.uuidString, b.uuidString))","b":"\(max(a.uuidString, b.uuidString))"}]}
        """
        var g = try JSONDecoder().decode(MemoryGraph.self, from: Data(old.utf8))
        XCTAssertEqual(g.nodes.count, 2); XCTAssertEqual(g.edges, [MemoryEdge(a, b)]); XCTAssertTrue(g.guesses.isEmpty && g.cuts.isEmpty)
        g.unlink(a, b); g.suggest([MemoryGuess(MemoryEdge(a, UUID()), reason: "Test", made: t0)], checked: [a])
        XCTAssertEqual(try JSONDecoder().decode(MemoryGraph.self, from: JSONEncoder().encode(g)), g)
    }
    func testRules() {
        let g = graph([("Trainingszeit", "Training passt am besten: Spät am Abend."), ("Training pro Woche", "Training pro Woche: Öfter."), ("Humor", "Humor: Trocken."), ("Jonas", "Klettert gern"), ("Schlafenszeit", "Schlafenszeit unter der Woche: Vor 22 Uhr.")])
        let w = MemoryWeb(graph: g, live: MemorySources.appointments([event("Klettern mit Jonas", 1), event("Zahnarzt", 2)], calendar: cal))
        XCTAssertNotNil(link(w, "Trainingszeit", "Training pro Woche"))
        XCTAssertEqual(link(w, "Trainingszeit", "Klettern mit Jonas")?.reason, "Beides gehört zu Sport")
        XCTAssertEqual(link(w, "Jonas", "Klettern mit Jonas")?.reason, "„Klettern mit Jonas“ nennt „Jonas“")
        XCTAssertNil(link(w, "Humor", "Trainingszeit")); XCTAssertNil(link(w, "Schlafenszeit", "Training pro Woche")); XCTAssertNil(link(w, "Zahnarzt", "Jonas"))
    }
    func testCutStaysCut() {
        var g = graph([("Trainingszeit", "Training abends"), ("Training", "")])
        let a = g.nodes[0].id, b = g.nodes[1].id
        XCTAssertEqual(MemoryWeb(graph: g).links.count, 1)
        g.unlink(a, b)
        XCTAssertEqual(g.suggest([MemoryGuess(MemoryEdge(a, b), reason: "Sport", made: t0)], checked: []), 0)
        g.merge([MemoryDraft(title: "Training", kind: .topic, text: "Neu.", links: ["Trainingszeit"])], source: "", now: t0)
        XCTAssertTrue(MemoryWeb(graph: g).links.isEmpty)
        g.edges.insert(MemoryEdge(a, b)); g.enforceCuts(); XCTAssertTrue(g.edges.isEmpty)
        g.link(a, b); XCTAssertEqual(MemoryWeb(graph: g).links.first?.origin, .hand)
    }
    func testCutBetweenLiveNodes() {
        var g = graph([("Klettern", "")]); let live = MemorySources.appointments([event("Klettern", 1)], calendar: cal)
        XCTAssertEqual(MemoryWeb(graph: g, live: live).links.count, 1)
        g.unlink(g.nodes[0].id, live[0].id); XCTAssertTrue(MemoryWeb(graph: g, live: live).links.isEmpty)
    }
    func testAppointmentsGroupAndStableIDs() {
        let n = MemorySources.appointments([event("Klettern", 8, "Halle"), event("Klettern", 1), event("Zahnarzt", 2)], calendar: cal)
        XCTAssertEqual(n.map(\.title), ["Klettern", "Zahnarzt"]); XCTAssertEqual(n[0].dates.count, 2)
        XCTAssertEqual(n[0].text, "Immer Samstag um 9:00 Uhr. Nächster Termin: Samstag, 16.1. Ort: Halle.")
        XCTAssertEqual(n[0].id, MemorySources.appointments([event("klettern", 30)], calendar: cal)[0].id)
    }
    func testDateQuestions() {
        let w = MemoryWeb(graph: graph([("Humor", "Trocken")]), live: MemorySources.appointments([event("Klettern", 1), event("Zahnarzt", 3), event("Konzert", 9)], calendar: cal))
        func r(_ q: String) -> [String] { w.relevant(to: q, limit: 5, now: t0, calendar: cal).map(\.title) }
        XCTAssertEqual(r("Was steht morgen an?"), ["Klettern"]); XCTAssertEqual(r("Was mache ich am Montag"), ["Zahnarzt"]); XCTAssertEqual(r("Welche Termine habe ich?"), ["Klettern", "Zahnarzt", "Konzert"])
        XCTAssertEqual(r("Wann ist der Zahnarzt?").first, "Zahnarzt"); XCTAssertEqual(r("Guten Morgen"), []); XCTAssertEqual(r("Was ist am Wochenende"), ["Klettern"]); XCTAssertEqual(r("Und nächste Woche?"), ["Zahnarzt", "Konzert"])
    }
    func testNeighborsAreFound() {
        var g = graph([("Jule", "Nachbarin"), ("Segelschein", "Im Mai")]); g.suggest([MemoryGuess(MemoryEdge(g.nodes[0].id, g.nodes[1].id), reason: "Jule macht den Schein", made: t0)], checked: [])
        XCTAssertEqual(g.relevant(to: "Jule", limit: 5).map(\.title), ["Jule", "Segelschein"])
    }
    func testPromptAndParser() {
        let nodes = graph([("A1", ""), ("B1", ""), ("C1", "")]).nodes.map(WebNode.init)
        let good = LinkPrompt.parse("```json\n[{\"a\":1,\"b\":3,\"grund\":\"Beide am Boot\"},{\"a\":3,\"b\":1,\"grund\":\"nochmal das\"},{\"a\":2,\"b\":2,\"grund\":\"selbst\"},{\"a\":1,\"b\":9,\"grund\":\"weg damit\"},{\"a\":1,\"b\":2,\"grund\":\"\"}]\n```", nodes: nodes, now: t0)
        XCTAssertEqual(good.map(\.edge), [MemoryEdge(nodes[0].id, nodes[2].id)]); XCTAssertTrue(LinkPrompt.parse("Keine Ahnung", nodes: nodes, now: t0).isEmpty)
        XCTAssertTrue(LinkPrompt.make(nodes).prompt.contains("3. Fakt C1"))
        for (fresh, all) in [(1, 40), (40, 40), (3, 5), (20, 60), (1, 1)] {
            let list = (0..<all).map { WebNode(MemoryNode(title: "N\($0)", kind: .topic)) }, b = LinkPrompt.batches(fresh: Array(list.prefix(fresh)), all: list)
            XCTAssertTrue(b.allSatisfy { $0.count <= LinkPrompt.batch && Set($0.map(\.id)).count == $0.count })
            if all > 1 { XCTAssertTrue(Set(list.prefix(fresh).map(\.id)).isSubset(of: Set(b.joined().map(\.id))), "\(fresh)/\(all)") }
        }
    }
    func testSettleReplaces() {
        var g = graph([("Humor", "Humor: Trocken. Humor: Schwarz. Lacht über z. B. Loriot.")])
        g.settle(MemoryDraft(title: "Humor", kind: .fact, text: "Humor: Albern.", links: []), source: "Kennenlernen", now: t0)
        XCTAssertEqual(g.nodes.map(\.text), ["Lacht über z. B. Loriot. Humor: Albern."])
        let q = { (a: String) in MemoryDraft(title: "Kaffee oder Tee", kind: .fact, text: "Kaffee oder Tee? \(a).", links: []) }
        g.settle(q("Kaffee"), source: "Kennenlernen", now: t0); g.settle(q("Tee"), source: "Kennenlernen", now: t0)
        XCTAssertEqual(g.nodes.last?.text, "Kaffee oder Tee? Tee."); XCTAssertEqual(g.nodes.count, 2)
    }
    func testInterviewHangsOnMe() {
        let me = WebNode(live: .person, key: "ich", target: "ich", title: "Noah", touched: t0), w = MemoryWeb(graph: graph([("Humor", "Humor: Trocken."), ("Lernweise", "Lernt am besten so: Lesen.")]), live: [me], me: me.id)
        XCTAssertEqual(w.degree(me.id), 2); XCTAssertEqual(w.neighbors(of: me.id).first?.link.reason, "Beim Kennenlernen erzählt")
    }
    func testWebSpeed() {
        let live = (0..<200).map { WebNode(live: .task, key: "\($0)", target: "", title: "Aufgabe \($0) Garten", text: String(repeating: "Blumen gießen und Rasen \($0) mähen ", count: 12), touched: t0) }
        let s = Date(); _ = MemoryWeb(graph: MemoryGraph(), live: live); print("Netz mit 200:", Date().timeIntervalSince(s))
    }
}

final class DossierTests: XCTestCase {
    func a(_ i: Int, _ t: String) -> KnowMeAnswer { KnowMeAnswer(question: KnowMeLogic.starter[i], answer: t) }
    var answers: [KnowMeAnswer] { [a(0, "Ausbildung"), a(2, "Nach Mitternacht"), a(4, "Im Kopf"), a(12, "Papierkram"), a(6, "Trocken")] }

    func testNameAndLoops() throws {
        let block = "Slimely plant alles im Kopf und wundert sich dann. Slimelys Papierkram wartet seit Monaten. Slimely geht nach Mitternacht ins Bett.\n"
        let out = try XCTUnwrap(DossierLogic.check("**Dienstgrad: Oberschieber Slimely**\n" + String(repeating: block, count: 4), name: "Noah", answers: answers))
        XCTAssertEqual(out.title, "Oberschieber Noah")
        XCTAssertEqual(out.text, "Noah plant alles im Kopf und wundert sich dann. Noahs Papierkram wartet seit Monaten. Noah geht nach Mitternacht ins Bett.")
    }
    func testNearRepeatsInventionAndCutOff() throws {
        let out = try XCTUnwrap(DossierLogic.check("Kopfplaner\nNoah plant den Tag komplett im Kopf. Den Tag plant Noah komplett nur im Kopf. Der Papierkram stapelt sich. Noah besitzt drei Katzen und ein Boot in Kiel. Um 3 Uhr geht das Licht aus. Der Humor ist trocken. Respekt. Und die Ausbildung füllt", name: "Noah", answers: answers))
        XCTAssertEqual(out.text, "Noah plant den Tag komplett im Kopf. Der Papierkram stapelt sich. Der Humor ist trocken. Respekt.")
    }
    func testWeakIsRejectedAndFallbackIsClean() throws {
        XCTAssertNil(DossierLogic.check("Nur eine Zeile", name: "Noah", answers: answers)); XCTAssertNil(DossierLogic.check("Titel\nIch bin Slimely. Ich bin Slimely.", name: "Noah", answers: answers))
        for name in ["Noah", "", "Max"] {
            let f = try XCTUnwrap(DossierLogic.fallback(name: name, answers: answers))
            XCTAssertFalse((f.title + f.text).contains("Slimely")); XCTAssertTrue(f.text.contains("„Papierkram“")); XCTAssertFalse(f.text.contains("{")); XCTAssertFalse(f.text.contains(" Die Zielperson"))
        }
        XCTAssertNil(DossierLogic.fallback(name: "Noah", answers: []))
    }
    func testRename() {
        XCTAssertEqual(DossierLogic.rename("Slimelys Kilowatt und Slimely", name: "Max"), "Max’ Kilowatt und Max"); XCTAssertEqual(DossierLogic.rename("Slimely", name: "Slimely"), "Slimely")
    }
    func testPromptRoles() { let p = DossierLogic.prompt(name: "Noah", answers: answers); XCTAssertTrue(p.system.contains("Dieser Mensch heißt Noah")); XCTAssertTrue(p.prompt.contains("Antwort von Noah: Papierkram")) }
    func testLatestAnswerWins() { XCTAssertEqual(KnowMeLogic.latest([a(0, "Schule"), a(1, "x"), a(0, "Studium")]).map(\.answer), ["x", "Studium"]) }
}
