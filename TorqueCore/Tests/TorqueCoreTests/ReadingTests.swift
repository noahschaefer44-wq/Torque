import XCTest
@testable import TorqueCore

final class ReadingTests: XCTestCase {
    func testScope() {
        XCTAssertEqual(Reading.scope(question: "Fass das zusammen", length: 100, room: 6000), .all)
        for q in ["Fass den Vertrag bitte zusammen", "Liste alle Fristen auf", "Worum geht es?", "Welche Kosten kommen insgesamt auf mich zu?", ""] { XCTAssertEqual(Reading.scope(question: q, length: 50_000, room: 6000), .sections, q) }
        for q in ["Wie hoch ist die Kaution?", "Wo ist die Halle 3?", "Wann falle ich raus?"] { XCTAssertEqual(Reading.scope(question: q, length: 50_000, room: 6000), .passages, q) }
    }
    func testPlainSummary() {
        XCTAssertTrue(Reading.isPlainSummary("Fass dieses Dokument in wenigen Sätzen zusammen und nenne Fristen und Beträge."))
        XCTAssertFalse(Reading.isPlainSummary("Liste alle Fristen auf"))
    }
    func testSectionsKeepEverything() {
        let words = (0..<4000).map { "Wort\($0)" }
        let text = stride(from: 0, to: 4000, by: 40).map { words[$0..<$0 + 40].joined(separator: " ") + "." }.joined(separator: "\n\n")
        let parts = Reading.sections(text)
        XCTAssertGreaterThan(parts.count, 4); XCTAssertTrue(parts.allSatisfy { $0.count <= Reading.sectionSize })
        XCTAssertEqual(parts.joined(separator: "\n\n").split { !$0.isLetter && !$0.isNumber }.map(String.init), words)
        XCTAssertEqual(Reading.sections(String(repeating: "x", count: 13_000)).map(\.count), [6000, 6000, 1000])
        XCTAssertEqual(Reading.sections("  \n\n "), [])
    }
    func testBundles() {
        XCTAssertEqual(Reading.bundles(["aaa", "bbb", "ccc"], size: 7), [["aaa"], ["bbb"], ["ccc"]])
        XCTAssertEqual(Reading.bundles(["aaa", "bbb", "ccc"], size: 9), [["aaa", "bbb"], ["ccc"]])
    }
    func testFingerprint() { XCTAssertEqual(Reading.fingerprint("a"), Reading.fingerprint("a")); XCTAssertNotEqual(Reading.fingerprint("a"), Reading.fingerprint("b")) }
    func testReadingSurvivesCoding() throws {
        var r = DocumentReading(question: nil, fingerprint: "f", total: 3); r.notes = ["x"]
        XCTAssertEqual(try JSONDecoder().decode(DocumentReading.self, from: JSONEncoder().encode(r)).notes, ["x"]); XCTAssertFalse(r.isDone)
    }
    func testGeneralFile() {
        let repo = "litert-community/gemma-4-E2B-it-litert-lm"
        let files = ["README.md", "gemma-4-E2B-it-gpu.litertlm", "gemma-4-E2B-it-web.litertlm", "gemma-4-E2B-it-web.task", "gemma-4-E2B-it.litertlm", "gemma-4-E2B-it_Google_Tensor_G5.litertlm", "gemma-4-E2B-it_NPU_Uncompiled.litertlm",
                     "gemma-4-E2B-it_Qualcomm_QCS8275.litertlm", "gemma-4-E2B-it_coreai_4k.litertlm", "gemma-4-E2B-it_intel_LNL.litertlm"]
        XCTAssertEqual(LiteFile.pick(repo: repo, files: files), "gemma-4-E2B-it.litertlm")
        XCTAssertNil(LiteFile.pick(repo: repo, files: files.filter { $0 != "gemma-4-E2B-it.litertlm" }))
        XCTAssertEqual(LiteFile.pick(repo: "a/b", files: ["model.litertlm", "model_web.litertlm"]), "model.litertlm")
        XCTAssertNil(LiteFile.pick(repo: "a/b", files: ["model.safetensors"]))
    }
}
