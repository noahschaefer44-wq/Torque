import Foundation

/// Rechnet die Formeln einer erzeugten Tabelle aus, damit auch die Vorschau auf dem iPhone Zahlen zeigt.
/// Kennt bewusst nur harmlose Funktionen. Alles andere wird abgelehnt und landet nie in der Datei.
public struct SheetMath {
    public enum Value: Equatable, Sendable {
        case number(Double), text(String), bool(Bool), empty
        var number: Double? {
            switch self { case .number(let n): n; case .bool(let b): b ? 1 : 0; case .empty: 0; case .text(let t): Double(t) }
        }
        var string: String {
            switch self { case .number(let n): n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n); case .text(let t): t; case .bool(let b): b ? "WAHR" : "FALSCH"; case .empty: "" }
        }
    }
    public enum Cell: Equatable, Sendable { case value(Value), formula(String) }
    public struct Fault: LocalizedError, Equatable { public var text: String; public var errorDescription: String? { text } }

    static let functions: Set<String> = ["SUM", "AVERAGE", "MIN", "MAX", "COUNT", "COUNTA", "PRODUCT", "ROUND", "IF", "IFERROR", "ABS", "AND", "OR", "NOT", "SUMIF", "COUNTIF"]
    private static let german = ["SUMME": "SUM", "MITTELWERT": "AVERAGE", "ANZAHL": "COUNT", "ANZAHL2": "COUNTA", "PRODUKT": "PRODUCT", "RUNDEN": "ROUND", "WENN": "IF", "WENNFEHLER": "IFERROR", "UND": "AND", "ODER": "OR", "NICHT": "NOT", "SUMMEWENN": "SUMIF", "ZÄHLENWENN": "COUNTIF"]

    /// Blätter in Reihenfolge, Zellen als [Zeile][Spalte] ab 0.
    private let sheets: [(name: String, rows: [[Cell]])]
    private var busy: Set<String> = [], done: [String: Value] = [:]

    public init(_ sheets: [(name: String, rows: [[Cell]])]) { self.sheets = sheets }

    public mutating func value(sheet: Int, row: Int, column: Int) throws -> Value {
        guard sheets.indices.contains(sheet), sheets[sheet].rows.indices.contains(row), sheets[sheet].rows[row].indices.contains(column) else { return .empty }
        switch sheets[sheet].rows[row][column] {
        case .value(let v): return v
        case .formula(let f):
            let key = "\(sheet)/\(row)/\(column)"
            if let v = done[key] { return v }
            guard busy.insert(key).inserted else { throw Fault(text: "\(Self.name(row: row, column: column)) verweist auf sich selbst.") }
            defer { busy.remove(key) }
            var p = try Parser(Self.normalized(f), sheet: sheet)
            let v = try p.run(&self)
            done[key] = v
            return v
        }
    }

    /// Englische Funktionsnamen und Kommas, wie sie in der Datei stehen müssen.
    public static func normalized(_ formula: String) throws -> String {
        var body = formula.trimmingCharacters(in: .whitespaces)
        if body.hasPrefix("=") { body.removeFirst() }
        guard !body.isEmpty, body.count <= 400 else { throw Fault(text: "Die Formel „\(formula.prefix(40))“ ist leer oder zu lang.") }
        var out = "", word = "", quoted: Character?
        func flush(_ next: Character?) throws {
            if next == "(", !word.isEmpty {
                let up = word.uppercased(), known = german[up] ?? up
                guard functions.contains(known) else { throw Fault(text: "Die Funktion \(up.prefix(30)) ist nicht erlaubt. Es gehen: \(functions.sorted().joined(separator: ", ")).") }
                out += known
            } else { out += word }
            word = ""
        }
        for ch in body {
            if let q = quoted { out.append(ch); if ch == q { quoted = nil }; continue }
            if ch.isLetter || ch.isNumber || ch == "." || ch == "_" || ch == "$" { word.append(ch); continue }
            try flush(ch)
            if ch == "\"" || ch == "'" { quoted = ch; out.append(ch) } else if ch == ";" { out.append(",") }
            else if " +-*/^&=<>(),:!%".contains(ch) { out.append(ch) } else { throw Fault(text: "Das Zeichen „\(ch)“ gehört in keine Formel.") }
        }
        guard quoted == nil else { throw Fault(text: "In „\(formula.prefix(40))“ fehlt ein Anführungszeichen.") }
        try flush(nil)
        return out
    }

    public static func column(_ i: Int) -> String { var n = i + 1, s = ""; while n > 0 { s = String(UnicodeScalar(UInt8(65 + (n - 1) % 26))) + s; n = (n - 1) / 26 }; return s }
    public static func name(row: Int, column c: Int) -> String { column(c) + String(row + 1) }
    static func position(_ ref: some StringProtocol) -> (row: Int, column: Int)? {
        let r = ref.replacingOccurrences(of: "$", with: "").uppercased(), letters = r.prefix { $0.isASCII && $0.isLetter }
        guard (1...3).contains(letters.count), let row = Int(r.dropFirst(letters.count)), (1...1_048_576).contains(row) else { return nil }
        return (row - 1, letters.unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1)
    }

    private struct Parser {
        enum Token: Equatable { case number(Double), text(String), word(String), op(String), end }
        private var tokens: [Token] = [], at = 0
        private let sheet: Int
        private var depth = 0

        init(_ s: String, sheet: Int) throws {
            self.sheet = sheet
            let c = Array(s); var i = 0
            while i < c.count {
                if c[i] == " " { i += 1; continue }
                if c[i] == "\"" { var t = ""; i += 1; while i < c.count { if c[i] == "\"" { if i + 1 < c.count, c[i + 1] == "\"" { i += 1 } else { break } }; t.append(c[i]); i += 1 }; i += 1; tokens.append(.text(t)); continue }
                if c[i] == "'" { var t = ""; i += 1; while i < c.count, c[i] != "'" { t.append(c[i]); i += 1 }; i += 1; tokens.append(.word(t)); continue }
                if c[i].isNumber || c[i] == "." { var t = ""; while i < c.count, c[i].isNumber || c[i] == "." { t.append(c[i]); i += 1 }; guard let n = Double(t) else { throw Fault(text: "„\(t)“ ist keine Zahl.") }; tokens.append(.number(n)); continue }
                if c[i].isLetter || "$_".contains(c[i]) { var t = ""; while i < c.count, c[i].isLetter || c[i].isNumber || "$_.".contains(c[i]) { t.append(c[i]); i += 1 }; tokens.append(.word(t)); continue }
                if i + 1 < c.count, ["<=", ">=", "<>"].contains(String(c[i...(i + 1)])) { tokens.append(.op(String(c[i...(i + 1)]))); i += 2; continue }
                tokens.append(.op(String(c[i]))); i += 1
            }
            tokens.append(.end)
        }
        private var next: Token { tokens[min(at, tokens.count - 1)] }
        private mutating func take(_ s: String) -> Bool { if next == .op(s) { at += 1; return true }; return false }
        private mutating func need(_ s: String) throws { guard take(s) else { throw Fault(text: "In einer Formel fehlt „\(s)“.") } }

        mutating func run(_ m: inout SheetMath) throws -> Value { let v = try compare(&m); guard next == .end else { throw Fault(text: "Eine Formel ist unvollständig.") }; return v }

        private mutating func compare(_ m: inout SheetMath) throws -> Value {
            depth += 1; defer { depth -= 1 }
            guard depth < 40 else { throw Fault(text: "Eine Formel ist zu tief verschachtelt.") }
            var a = try join(&m)
            while case .op(let o) = next, ["=", "<>", "<", ">", "<=", ">="].contains(o) { at += 1; a = .bool(SheetMath.test(a, o, try join(&m))) }
            return a
        }
        private mutating func join(_ m: inout SheetMath) throws -> Value { var a = try sum(&m); while take("&") { a = .text(a.string + (try sum(&m)).string) }; return a }
        private mutating func sum(_ m: inout SheetMath) throws -> Value {
            var a = try product(&m)
            while true { if take("+") { a = .number(try num(a) + num(product(&m))) } else if take("-") { a = .number(try num(a) - num(product(&m))) } else { return a } }
        }
        private mutating func product(_ m: inout SheetMath) throws -> Value {
            var a = try power(&m)
            while true {
                if take("*") { a = .number(try num(a) * num(power(&m))) }
                else if take("/") { let d = try num(power(&m)); guard d != 0 else { throw Fault(text: "Eine Formel teilt durch null.") }; a = .number(try num(a) / d) } else { return a }
            }
        }
        private mutating func power(_ m: inout SheetMath) throws -> Value { var a = try unary(&m); while take("^") { a = .number(pow(try num(a), try num(unary(&m)))) }; return a }
        private mutating func unary(_ m: inout SheetMath) throws -> Value {
            if take("-") { return .number(-(try num(unary(&m)))) }
            if take("+") { return try unary(&m) }
            var v = try primary(&m)
            while take("%") { v = .number(try num(v) / 100) }
            return v
        }
        private func num(_ v: Value) throws -> Double { guard let n = v.number, n.isFinite else { throw Fault(text: "Eine Formel rechnet mit dem Text „\(v.string.prefix(30))“.") }; return n }

        private mutating func primary(_ m: inout SheetMath) throws -> Value {
            switch next {
            case .number(let n): at += 1; return .number(n)
            case .text(let t): at += 1; return .text(t)
            case .op("("): at += 1; let v = try compare(&m); try need(")"); return v
            case .word(let w):
                at += 1
                if next == .op("(") { at += 1; return try call(w, &m) }
                if ["TRUE", "WAHR"].contains(w.uppercased()) { return .bool(true) }
                if ["FALSE", "FALSCH"].contains(w.uppercased()) { return .bool(false) }
                at -= 1
                let r = try range(&m)
                guard r.count == 1 else { throw Fault(text: "Ein Bereich steht dort, wo ein einzelner Wert hingehört.") }
                return r[0]
            default: throw Fault(text: "Eine Formel ist unvollständig.")
            }
        }
        private mutating func range(_ m: inout SheetMath) throws -> [Value] {
            guard case .word(var w) = next else { throw Fault(text: "In einer Formel fehlt ein Bereich.") }
            at += 1
            var s = sheet
            if take("!") {
                guard let i = m.sheets.firstIndex(where: { $0.name.lowercased() == w.lowercased() }) else { throw Fault(text: "Das Blatt „\(w)“ gibt es nicht.") }
                s = i
                guard case .word(let cell) = next else { throw Fault(text: "Nach dem Blattnamen fehlt eine Zelle.") }
                at += 1; w = cell
            }
            guard let a = SheetMath.position(w) else { throw Fault(text: "„\(w)“ ist keine Zelle.") }
            var b = a
            if take(":") { guard case .word(let e) = next, let p = SheetMath.position(e) else { throw Fault(text: "Ein Bereich endet nicht mit einer Zelle.") }; at += 1; b = p }
            let rows = min(a.row, b.row)...max(a.row, b.row), columns = min(a.column, b.column)...max(a.column, b.column)
            guard rows.count * columns.count <= 100_000 else { throw Fault(text: "Ein Bereich ist zu groß.") }
            guard rows.lowerBound < m.sheets[s].rows.count else { throw Fault(text: "\(w) liegt außerhalb der Tabelle.") }
            var out: [Value] = []
            for r in rows { for c in columns { out.append(try m.value(sheet: s, row: r, column: c)) } }
            return out
        }
        /// Argument als Liste: Bereich oder einzelner Wert
        private mutating func list(_ m: inout SheetMath) throws -> [Value] {
            let mark = at
            if case .word = next, let r = try? range(&m), next == .op(",") || next == .op(")") { return r }
            at = mark
            return [try compare(&m)]
        }
        private mutating func call(_ name: String, _ m: inout SheetMath) throws -> Value {
            if name == "IFERROR" {
                let mark = at
                do { let v = try compare(&m); try need(","); _ = try compare(&m); try need(")"); return v } catch {
                    at = mark; try skip(); try need(","); let v = try compare(&m); try need(")"); return v
                }
            }
            if name == "IF" {
                let test = try compare(&m); try need(",")
                let yes: Bool = if case .bool(let b) = test { b } else { try num(test) != 0 }
                if yes { let v = try compare(&m); if take(",") { try skip() }; try need(")"); return v }
                try skip()
                guard take(",") else { try need(")"); return .bool(false) }
                let v = try compare(&m); try need(")"); return v
            }
            var args: [[Value]] = []
            if !take(")") { repeat { args.append(try list(&m)) } while take(","); try need(")") }
            let flat = args.flatMap { $0 }, numbers = flat.compactMap { v -> Double? in if case .number(let n) = v { n } else { nil } }
            switch name {
            case "SUM": return .number(numbers.reduce(0, +))
            case "PRODUCT": return .number(numbers.reduce(1, *))
            case "AVERAGE": guard !numbers.isEmpty else { throw Fault(text: "Ein Mittelwert hat keine Zahlen.") }; return .number(numbers.reduce(0, +) / Double(numbers.count))
            case "MIN": return .number(numbers.min() ?? 0)
            case "MAX": return .number(numbers.max() ?? 0)
            case "COUNT": return .number(Double(numbers.count))
            case "COUNTA": return .number(Double(flat.filter { $0 != .empty }.count))
            case "ABS": return .number(abs(try num(flat.first ?? .empty)))
            case "NOT": return .bool(try num(flat.first ?? .empty) == 0)
            case "AND": return .bool(try flat.allSatisfy { try num($0) != 0 })
            case "OR": return .bool(try flat.contains { try num($0) != 0 })
            case "ROUND":
                let f = pow(10, flat.count > 1 ? try num(flat[1]) : 0), v = try num(flat.first ?? .empty) * f
                // 2,675 liegt binär knapp darunter, Excel rundet trotzdem auf
                return .number((v + (v < 0 ? -1e-9 : 1e-9)).rounded(.toNearestOrAwayFromZero) / f)
            case "SUMIF", "COUNTIF":
                guard args.count >= 2, let rule = args[1].first else { throw Fault(text: "\(name) braucht Bereich und Bedingung.") }
                let text = rule.string, o = ["<=", ">=", "<>", "<", ">", "="].first { text.hasPrefix($0) } ?? "=", rest = String(text.dropFirst(text.hasPrefix(o) ? o.count : 0))
                let goal: Value = Double(rest.replacingOccurrences(of: ",", with: ".")).map { .number($0) } ?? .text(rest)
                let hits = args[0].indices.filter { SheetMath.test(args[0][$0], o, goal) }
                if name == "COUNTIF" { return .number(Double(hits.count)) }
                let from = args.count > 2 ? args[2] : args[0]
                return .number(hits.reduce(0) { if from.indices.contains($1), case .number(let n) = from[$1] { $0 + n } else { $0 } })
            default: throw Fault(text: "\(name) ist nicht erlaubt.")
            }
        }
        /// Überspringt ein Argument, ohne es auszurechnen
        private mutating func skip() throws {
            var level = 0
            while true {
                switch next {
                case .end: throw Fault(text: "Eine Formel ist unvollständig.")
                case .op("("): level += 1
                case .op(")"): if level == 0 { return }; level -= 1
                case .op(","): if level == 0 { return }
                default: break
                }
                at += 1
            }
        }
    }

    private static func test(_ a: Value, _ o: String, _ b: Value) -> Bool {
        let order: Int
        if case .text(let x) = a, case .text(let y) = b { let r = x.lowercased().compare(y.lowercased()); order = r.rawValue }
        else if case .text(let x) = a, b != .empty { order = x.isEmpty ? -1 : 1 } else if case .text = b, a != .empty { order = -1 }
        else if case .text(let x) = a { order = x.isEmpty ? 0 : 1 } else if case .text(let y) = b { order = y.isEmpty ? 0 : -1 }
        else { let x = a.number ?? 0, y = b.number ?? 0; order = x < y ? -1 : x > y ? 1 : 0 }
        return switch o { case "=": order == 0; case "<>": order != 0; case "<": order < 0; case ">": order > 0; case "<=": order <= 0; default: order >= 0 }
    }
}

/// Zahlen und Tage, wie man sie hier schreibt.
public enum OfficeNumber {
    /// „1.234,50 €“, „12,5“, „1234.5“, „-3“. Führende Nullen, Telefonnummern und Daten bleiben Text.
    public static func parse(_ text: String) -> Double? {
        var t = text.replacingOccurrences(of: "\u{a0}", with: " ").trimmingCharacters(in: .whitespaces)
        for unit in ["€", "EUR", "Euro"] where t.hasSuffix(unit) { t = String(t.dropLast(unit.count)).trimmingCharacters(in: .whitespaces) }
        let percent = t.hasSuffix("%")
        if percent { t = String(t.dropLast()).trimmingCharacters(in: .whitespaces) }
        let plain = "^-?(0|[1-9][0-9]*)([.,][0-9]+)?$", grouped = "^-?[1-9][0-9]{0,2}(\\.[0-9]{3})+(,[0-9]+)?$"
        if t.range(of: grouped, options: .regularExpression) != nil { t = t.replacingOccurrences(of: ".", with: "") }
        else if t.range(of: plain, options: .regularExpression) == nil { return nil }
        guard let n = Double(t.replacingOccurrences(of: ",", with: ".")), n.isFinite else { return nil }
        return percent ? n / 100 : n
    }
    /// Tageszahl für Excel aus 24.12.2026 oder 2026-12-24
    public static func day(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces), parts: [Int]
        if t.range(of: "^[0-9]{1,2}\\.[0-9]{1,2}\\.[0-9]{4}$", options: .regularExpression) != nil { parts = t.split(separator: ".").compactMap { Int($0) }.reversed() }
        else if t.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$", options: .regularExpression) != nil { parts = t.split(separator: "-").compactMap { Int($0) } }
        else { return nil }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let c = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard c.isValidDate(in: cal), let d = cal.date(from: c), let zero = cal.date(from: DateComponents(year: 1899, month: 12, day: 30)) else { return nil }
        let n = (d.timeIntervalSince(zero) / 86_400).rounded()
        return n >= 61 ? n : nil      // davor rechnet Excel mit einem Schalttag, den es nie gab
    }
}
