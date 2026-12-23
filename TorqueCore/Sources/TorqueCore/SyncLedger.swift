import Foundation

public enum SyncKind: String, Codable, Sendable { case journal, memory, settings, chat, habit, document }

public struct SyncKey: Hashable, Codable, Comparable, Sendable {
    public var kind: SyncKind; public var id: UUID
    public init(_ kind: SyncKind, _ id: UUID) { self.kind = kind; self.id = id }
    public static func < (a: SyncKey, b: SyncKey) -> Bool { (a.kind.rawValue, a.id.uuidString) < (b.kind.rawValue, b.id.uuidString) }
}

/// Fassung eines Datensatzes. Ohne `hash` ist er gelöscht. `modified` in Sekunden seit 2001.
public struct SyncMark: Codable, Equatable, Sendable {
    public var hash: String?; public var modified: Double
    public init(hash: String?, modified: Double) { self.hash = hash; self.modified = modified }
    /// Jüngere Fassung gewinnt. Bei gleicher Zeit entscheidet der Hash, damit alle Geräte dasselbe wählen.
    func beats(_ other: SyncMark) -> Bool {
        modified != other.modified ? modified > other.modified : (hash ?? "") > (other.hash ?? "")
    }
}

/// Merkt sich je Datensatz die Fassung auf dem Gerät und die zuletzt bekannte auf dem Server.
/// Was sich unterscheidet, muss hochgeladen werden. Enthält nur Prüfsummen, keine Inhalte.
public struct SyncLedger: Codable, Equatable, Sendable {
    /// Konto, zu dem die Daten auf dem Gerät gehören.
    public var owner: String?
    /// Höchste abgeholte Folgenummer.
    public var cursor: Int64 = 0
    /// Einstellungen eines anderen Kontos, die nicht hochgeladen werden, solange sie unverändert sind.
    public var mutedSettings: String?
    /// Fassung 2 kennt Chats, Serien und Dokumente. Ältere Fassungen haben sie beim Abholen übergangen.
    public var version: Int?
    /// Ab hier abholen. Nach dem Update einmal von vorn, sonst fehlten die neuen Arten für immer.
    public var start: Int64 { version == 2 ? cursor : 0 }
    private var local: [String: SyncMark] = [:]
    private var remote: [String: SyncMark] = [:]

    public init() {}

    private static func name(_ k: SyncKey) -> String { k.kind.rawValue + "/" + k.id.uuidString }
    private static func key(_ s: String) -> SyncKey? {
        let p = s.split(separator: "/")
        guard p.count == 2, let kind = SyncKind(rawValue: String(p[0])), let id = UUID(uuidString: String(p[1])) else { return nil }
        return SyncKey(kind, id)
    }

    public func mark(_ key: SyncKey) -> SyncMark? { local[Self.name(key)] }

    /// Gleicht mit dem Bestand auf dem Gerät ab. Neues bekommt sein Alter aus `age`, Geändertes die aktuelle Zeit.
    /// Fehlt etwas ohne ausdrückliches Löschen, gilt es als verloren und wird vergessen, nie als gelöscht gemeldet.
    /// Gibt true zurück, wenn deshalb alles neu geholt werden muss.
    public mutating func note(_ current: [SyncKey: String], age: [SyncKey: Double], now: Double) -> Bool {
        var names = Set<String>()
        for (key, hash) in current {
            let n = Self.name(key)
            names.insert(n)
            guard let old = local[n] else { local[n] = SyncMark(hash: hash, modified: min(age[key] ?? now, now)); continue }
            if old.hash != hash { local[n] = SyncMark(hash: hash, modified: max(now, old.modified + 0.001)) }
        }
        var lost = false
        for (n, mark) in local where mark.hash != nil && !names.contains(n) {
            local[n] = nil
            // Nur holen, was der Server überhaupt haben kann.
            if remote[n]?.hash != nil { lost = true }
            remote[n] = nil
        }
        if lost { cursor = 0 }
        return lost
    }

    /// Ausdrücklich vom Nutzer gelöscht.
    public mutating func delete(_ key: SyncKey, now: Double) {
        let n = Self.name(key)
        guard local[n] != nil || remote[n] != nil else { return }
        local[n] = SyncMark(hash: nil, modified: max(now, max(local[n]?.modified ?? 0, remote[n]?.modified ?? 0) + 0.001))
    }

    /// Fassung vom Server. true heißt: auf dem Gerät übernehmen (oder löschen, wenn `mark.hash` fehlt).
    public mutating func receive(_ key: SyncKey, _ mark: SyncMark) -> Bool {
        let n = Self.name(key)
        remote[n] = mark
        guard let mine = local[n] else { local[n] = mark; return mark.hash != nil }
        if mine.hash == mark.hash { if mark.modified > mine.modified { local[n] = mark }; return false }
        guard mark.beats(mine) else { return false }
        local[n] = mark
        return true
    }

    /// Was hochgeladen werden muss, mit der dabei gültigen Fassung.
    public var pending: [(key: SyncKey, mark: SyncMark)] {
        local.compactMap { n, mark in
            guard mark.hash != remote[n]?.hash, mark.hash != nil || remote[n] != nil, let key = Self.key(n) else { return nil }
            return (key, mark)
        }.sorted { $0.key < $1.key }
    }

    /// Bestätigung für genau die gesendete Fassung. Spätere Änderungen bleiben offen.
    public mutating func pushed(_ key: SyncKey, _ mark: SyncMark) { remote[Self.name(key)] = mark }

    /// Neuer Abgleich von vorn, der beide Seiten zusammenführt. Offene Löschungen bleiben gemerkt.
    public mutating func restart() {
        cursor = 0
        remote = [:]
        local = local.filter { $0.value.hash == nil }
    }

    /// Alles vergessen und die Daten einem anderen Konto zuordnen.
    public mutating func reset(owner: String?) { self = SyncLedger(); self.owner = owner }
}

// MARK: Gedächtnis

public struct SyncedNode: Codable, Equatable, Sendable {
    public var node: MemoryNode; public var links: [UUID]
    public init(node: MemoryNode, links: [UUID]) { self.node = node; self.links = links }
}

extension MemoryGraph {
    /// Jeder Knoten mit seinen sortierten Nachbarn.
    public var synced: [SyncedNode] {
        var near: [UUID: [UUID]] = [:]
        for e in edges { near[e.a, default: []].append(e.b); near[e.b, default: []].append(e.a) }
        return nodes.map { SyncedNode(node: $0, links: (near[$0.id] ?? []).sorted { $0.uuidString < $1.uuidString }) }
    }

    /// Übernimmt Fassungen vom Server unverändert. Sind sich zwei Knoten über ihre Kante uneinig, gilt der jüngere.
    public mutating func apply(_ incoming: [(node: SyncedNode, modified: Double)], deleting gone: Set<UUID>) {
        var place = Dictionary(nodes.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        for item in incoming {
            if let i = place[item.node.node.id] { nodes[i] = item.node.node } else { place[item.node.node.id] = nodes.count; nodes.append(item.node.node) }
        }
        // Ältere zuerst, damit die jüngere Fassung das letzte Wort über ihre Kanten hat.
        for item in incoming.sorted(by: { ($0.modified, $0.node.node.id.uuidString) < ($1.modified, $1.node.node.id.uuidString) }) {
            let id = item.node.node.id
            edges = edges.filter { $0.a != id && $0.b != id }
            for other in item.node.links where other != id && place[other] != nil { edges.insert(MemoryEdge(id, other)) }
        }
        guard !gone.isEmpty else { return }
        nodes.removeAll { gone.contains($0.id) }
        edges = edges.filter { !gone.contains($0.a) && !gone.contains($0.b) }
    }

    /// Führt Knoten mit gleichem Titel zusammen, die auf zwei Geräten getrennt entstanden sind.
    /// Hängt nur vom Inhalt ab, damit alle Geräte zum selben Ergebnis kommen. Gibt die entfernten IDs zurück.
    public mutating func mergeDuplicates() -> [UUID] {
        let groups = Dictionary(grouping: nodes, by: { MemoryText.key($0.title) }).filter { $0.value.count > 1 }
        guard !groups.isEmpty else { return [] }
        var into: [UUID: UUID] = [:], merged: [UUID: MemoryNode] = [:]
        for group in groups.values.map({ $0.sorted { $0.id.uuidString < $1.id.uuidString } }) {
            var keep = group[0]
            for other in group.dropFirst() {
                into[other.id] = keep.id
                keep.text = MemoryText.adding(other.text, to: keep.text)
                keep.created = min(keep.created, other.created)
                keep.touched = max(keep.touched, other.touched)
                keep.uses = max(keep.uses, other.uses)
                if keep.source.isEmpty { keep.source = other.source }
            }
            merged[keep.id] = keep
        }
        nodes = nodes.compactMap { into[$0.id] == nil ? (merged[$0.id] ?? $0) : nil }
        edges = Set(edges.compactMap { e in
            let a = into[e.a] ?? e.a, b = into[e.b] ?? e.b
            return a == b ? nil : MemoryEdge(a, b)
        })
        return into.keys.sorted { $0.uuidString < $1.uuidString }
    }
}

// MARK: Wiederherstellungscode

/// 256-Bit-Schlüssel als abschreibbarer Text (Crockford-Base32 mit Prüfsumme).
public enum RecoveryCode {
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    public static func text(for key: Data) -> String {
        let sum = checksum(key)
        let bytes = Array(key) + [UInt8(sum >> 8), UInt8(sum & 0xff)]
        var out = "", buffer = 0, bits = 0
        for b in bytes {
            buffer = (buffer << 8) | Int(b); bits += 8
            while bits >= 5 { bits -= 5; out.append(alphabet[(buffer >> bits) & 31]) }
            buffer &= (1 << bits) - 1
        }
        if bits > 0 { out.append(alphabet[(buffer << (5 - bits)) & 31]) }
        return stride(from: 0, to: out.count, by: 5).map { String(out.dropFirst($0).prefix(5)) }.joined(separator: "-")
    }

    /// Verzeiht Kleinschreibung, Trennzeichen und O/0, I/L/1. nil bei Tippfehlern.
    public static func key(from text: String) -> Data? {
        var bytes: [UInt8] = [], buffer = 0, bits = 0, count = 0
        for c in text.uppercased() where !c.isWhitespace && !"-–—_.".contains(c) {
            let d: Character = c == "O" ? "0" : c == "I" || c == "L" ? "1" : c
            guard let v = alphabet.firstIndex(of: d) else { return nil }
            buffer = (buffer << 5) | v; bits += 5; count += 1
            if bits >= 8 { bits -= 8; bytes.append(UInt8((buffer >> bits) & 0xff)) }
            buffer &= (1 << bits) - 1
        }
        guard count == 55, bytes.count == 34, buffer == 0 else { return nil }
        let key = Data(bytes[0..<32])
        return checksum(key) == UInt16(bytes[32]) << 8 | UInt16(bytes[33]) ? key : nil
    }

    /// CRC-16/CCITT
    private static func checksum(_ d: Data) -> UInt16 {
        d.reduce(0xffff) { crc, byte in
            (0..<8).reduce(crc ^ UInt16(byte) << 8) { c, _ in c & 0x8000 != 0 ? c << 1 ^ 0x1021 : c << 1 }
        }
    }
}
