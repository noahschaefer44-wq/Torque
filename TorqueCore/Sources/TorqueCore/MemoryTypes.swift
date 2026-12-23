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
public struct MemoryGraph: Codable, Equatable, Sendable {
    public var nodes: [MemoryNode] = []; public var edges: Set<MemoryEdge> = []
    public init() {}
}
/// Was die KI aus einem Text herausliest.
public struct MemoryDraft: Codable, Hashable, Sendable {
    public var title: String; public var kind: MemoryKind; public var text: String; public var links: [String]
    public init(title: String, kind: MemoryKind, text: String, links: [String]) { self.title = title; self.kind = kind; self.text = text; self.links = links }
}
