import Foundation

public enum MemoryKind: String, Codable, CaseIterable, Sendable { case person, place, project, topic, fact, event }

/// Ein Knoten im Gedächtnis. `text` darf [[Verweise]] auf andere Titel enthalten.
public struct MemoryNode: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID; public var title: String; public var kind: MemoryKind; public var text: String
    public var created: Date; public var touched: Date; public var uses: Int; public var source: String
    public init(id: UUID = UUID(), title: String, kind: MemoryKind, text: String = "", created: Date = Date(), touched: Date = Date(), uses: Int = 0, source: String = "") {
        self.id = id; self.title = title; self.kind = kind; self.text = text; self.created = created; self.touched = touched; self.uses = uses; self.source = source
    }
}
/// Ungerichtet. `a` und `b` sind nach uuidString sortiert, damit es jede Kante nur einmal gibt.
public struct MemoryEdge: Codable, Hashable, Sendable {
    public let a: UUID; public let b: UUID
    public init(_ x: UUID, _ y: UUID) { if x.uuidString < y.uuidString { a = x; b = y } else { a = y; b = x } }
}
/// Eine Verbindung, die Slimely vorgeschlagen hat, mit seinem Grund. Die Enden dürfen auch Termine oder Dokumente sein.
public struct MemoryGuess: Codable, Hashable, Sendable {
    public var edge: MemoryEdge; public var reason: String; public var made: Date
    public init(_ edge: MemoryEdge, reason: String, made: Date = Date()) { self.edge = edge; self.reason = reason; self.made = made }
}
public struct MemoryGraph: Codable, Equatable, Sendable {
    public var nodes: [MemoryNode] = []; public var edges: Set<MemoryEdge> = []
    /// Vorschläge der KI. Bleiben auf dem Gerät, der Abgleich überträgt nur `edges`.
    public internal(set) var guesses: [MemoryGuess] = []
    /// Vom Nutzer getrennt. Kommt weder über Regeln noch über die KI zurück.
    public internal(set) var cuts: Set<MemoryEdge> = []
    /// Einträge, die die KI schon angesehen hat
    public internal(set) var checked: Set<UUID> = []
    public init() {}

    private enum CodingKeys: String, CodingKey { case nodes, edges, guesses, cuts, checked }
    /// Ältere Dateien kennen nur `nodes` und `edges`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nodes = try c.decode([MemoryNode].self, forKey: .nodes)
        edges = try c.decode(Set<MemoryEdge>.self, forKey: .edges)
        guesses = (try? c.decodeIfPresent([MemoryGuess].self, forKey: .guesses)) ?? []
        cuts = (try? c.decodeIfPresent(Set<MemoryEdge>.self, forKey: .cuts)) ?? []
        checked = (try? c.decodeIfPresent(Set<UUID>.self, forKey: .checked)) ?? []
    }
}
/// Was die KI aus einem Text herausliest.
public struct MemoryDraft: Codable, Hashable, Sendable {
    public var title: String; public var kind: MemoryKind; public var text: String; public var links: [String]
    public init(title: String, kind: MemoryKind, text: String, links: [String]) { self.title = title; self.kind = kind; self.text = text; self.links = links }
}
