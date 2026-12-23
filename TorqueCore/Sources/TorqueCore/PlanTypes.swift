import Foundation

/// Was die KI aus gesprochenem oder getipptem Text herausliest. Noch ohne feste Uhrzeit, wenn keine genannt wurde.
public struct DraftItem: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case event, reminder }
    public enum PartOfDay: String, Codable, Sendable { case morning, noon, afternoon, evening, any }
    public var title: String
    public var kind: Kind
    public var date: String?       // yyyy-MM-dd
    public var time: String?       // HH:mm, nur wenn genannt
    public var minutes: Int?       // Dauer
    public var part: PartOfDay
    public var location: String?
    public init(title: String, kind: Kind, date: String? = nil, time: String? = nil, minutes: Int? = nil, part: PartOfDay = .any, location: String? = nil) {
        self.title = title; self.kind = kind; self.date = date; self.time = time
        self.minutes = minutes; self.part = part; self.location = location
    }
}

/// Belegte Zeit aus dem Kalender.
public struct Busy: Hashable, Sendable {
    public var title: String; public var start: Date; public var end: Date
    public init(title: String, start: Date, end: Date) { self.title = title; self.start = start; self.end = end }
}

/// Fertig eingeplanter Eintrag, den der Nutzer noch bestätigt.
public struct PlacedItem: Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var title: String
    public var kind: DraftItem.Kind
    public var start: Date
    public var end: Date
    public var fixed: Bool              // Uhrzeit vom Nutzer genannt
    public var conflict: String?        // Titel des Termins, mit dem es kollidiert
    public var location: String?
    public var include = true
    public init(title: String, kind: DraftItem.Kind, start: Date, end: Date, fixed: Bool, conflict: String? = nil, location: String? = nil) {
        self.title = title; self.kind = kind; self.start = start; self.end = end
        self.fixed = fixed; self.conflict = conflict; self.location = location
    }
}
