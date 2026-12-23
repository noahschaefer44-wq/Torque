import XCTest
@testable import TorqueCore

final class ScriptTests: XCTestCase {
    func testReadsFencedCodeWithProse() {
        let r = ScriptReader.read("Klar! Hier dein Rechner:\n\n```python\n# taschenrechner.py\nprint(1)\n```\nSo startest du ihn:\n```bash\npython3 taschenrechner.py\n```\nViel Spaß!")
        XCTAssertEqual(r, ScriptFile(language: .python, code: "# taschenrechner.py\nprint(1)", name: "taschenrechner.py"))
    }
    func testUnwrapsHeredoc() {
        let r = ScriptReader.read("```bash\n#!/bin/bash\napk add pip3\ncat > /ablage/rechner.py <<'EOF'\na = input('Zahl: ')\nprint(a)\nEOF\npython3 rechner.py\n```")
        XCTAssertEqual(r?.language, .python); XCTAssertEqual(r?.code, "a = input('Zahl: ')\nprint(a)"); XCTAssertEqual(r?.name, "rechner.py")
        XCTAssertEqual(ScriptReader.read("```\ncat <<EOF > x.py\nprint(2)\n```")?.code, "print(2)")
    }
    func testCutOffAndThinking() {
        let r = ScriptReader.read("<think>```python\nfalsch\n```</think>```python\ndef f():\n    return (1,")
        XCTAssertEqual(r?.cutOff, true); XCTAssertEqual(r?.code, "def f():\n    return (1,")
        XCTAssertNil(ScriptReader.read("<think>ich überlege noch"))
    }
    func testBareCodeAndRefusal() {
        XCTAssertEqual(ScriptReader.read("Hier ist es:\nimport math\nprint(math.pi)\n\nDas Programm gibt Pi aus.")?.code, "import math\nprint(math.pi)")
        XCTAssertNil(ScriptReader.read("Das kann ich leider nicht machen."))
        XCTAssertEqual(ScriptReader.read("1. So:\n   ```python\n   if 1:\n       print(1)\n   ```")?.code, "if 1:\n    print(1)")
        XCTAssertEqual(ScriptReader.read("```\nls -la\necho fertig\n```")?.language, .shell)
    }
    func testNames() {
        XCTAssertEqual(ScriptReader.name(for: "Er soll einen Taschenrechner coden"), "taschenrechner.py")
        XCTAssertEqual(ScriptReader.name(for: "Schreib mir bitte ein Programm für Größen!"), "groessen.py")
        XCTAssertEqual(ScriptReader.name(for: "mach mal"), "programm.py")
        XCTAssertEqual(ScriptReader.free("a.py", taken: ["A.py", "a-2.py"]), "a-3.py")
        XCTAssertEqual(ScriptReader.mentioned(in: "Ändere taschenrechner.py bitte", files: ["rechner.py", "taschenrechner.py"]), "taschenrechner.py")
        XCTAssertNil(ScriptReader.mentioned(in: "Ändere taschenrechner.py", files: ["rechner.py"]))
    }
    func testRules() {
        XCTAssertNil(ScriptReader.risk("rm = 3\nprint(rm)")); XCTAssertNotNil(ScriptReader.risk("os.remove('a')")); XCTAssertNotNil(ScriptReader.risk("rm -rf x"))
        XCTAssertNotNil(ScriptReader.risk("mv a b")); XCTAssertNotNil(ScriptReader.risk("with open('liste.txt', 'w') as f: pass", files: ["liste.txt"]))
        XCTAssertNil(ScriptReader.risk("open('neu.txt', 'w')", files: ["liste.txt"])); XCTAssertNil(ScriptReader.risk("open('liste.txt')", files: ["liste.txt"]))
        XCTAssertNotNil(ScriptReader.risk("echo hi > liste.txt", files: ["liste.txt"]))
        XCTAssertTrue(ScriptReader.installs("os.system('pip install x')")); XCTAssertTrue(ScriptReader.installs("[sys.executable, '-m', 'pip', 'install']")); XCTAssertFalse(ScriptReader.installs("print('hallo')"))
    }
    func testCheck() {
        let c = ScriptCheck(python: "zeilen\t4\neingabe\nfehlt\trequests\nfehlt\tnumpy\n")
        XCTAssertTrue(c.asks); XCTAssertEqual(c.packages, ["py3-numpy", "py3-requests"]); XCTAssertNil(ScriptCheck(python: "fehlt\tpip3").packages); XCTAssertNil(ScriptCheck(python: "").packages)
        XCTAssertTrue(ScriptCheck(python: "syntax\t9\t'(' was never closed").cutOff(lines: 9)); XCTAssertFalse(ScriptCheck(python: "syntax\t2\t'(' was never closed").cutOff(lines: 9))
        let s = ScriptCheck(shell: "/ablage/x.sh: line 3: syntax error: unexpected end of file", code: 2, source: "read x")
        XCTAssertEqual(s.syntax?.line, 3); XCTAssertTrue(s.asks); XCTAssertTrue(s.cutOff(lines: 9))
    }
    func testFaults() {
        let f = ScriptFault(output: "Name: Noah\nTraceback (most recent call last):\n  File \"/ablage/x.py\", line 2, in <module>\n    print(wert)\n          ^^^^\nNameError: name 'wert' is not defined\n", code: 1, file: "x.py")
        XCTAssertEqual(f.sentence, "Zeile 2: „wert“ gibt es dort nicht."); XCTAssertFalse(f.excerpt.contains("Noah"))
        XCTAssertEqual(ScriptFault(output: "hallo\n", code: 3, file: "x.py").sentence, "Beendet mit Exit 3. Letzte Zeile: hallo")
        XCTAssertEqual(ScriptFault(output: "x.sh: line 42: EOF: command not found", code: 127, file: "x.sh").line, 42)
    }
    func testTalkStaysHonest() {
        XCTAssertEqual(ScriptTalk.fair("Pi ist 3,14159.", output: "3.14159265", wish: "pi"), "Pi ist 3,14159.")
        XCTAssertNil(ScriptTalk.fair("Es sind 12 Dateien.", output: "a\nb", wish: "liste"))
        XCTAssertNil(ScriptTalk.fair("Ach, du fauler Sack, das läuft.", output: "ok", wish: "x")); XCTAssertNil(ScriptTalk.fair("Der Fehler liegt an fehlenden Paketen.", output: "x", wish: "x"))
    }
}
