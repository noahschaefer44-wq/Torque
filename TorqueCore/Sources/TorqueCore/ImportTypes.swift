import Foundation

// Fremde Exporte einlesen. Reine Leselogik, schreibt nichts.

public struct ImportedChat: Equatable, Sendable {
    public struct Message: Equatable, Sendable { public var id: UUID; public var mine: Bool; public var text: String; public var date: Date; public var model: String }
    public var id: UUID; public var title: String; public var created: Date; public var updated: Date
    public var messages: [Message]; public var origin: String      // „ChatGPT“ oder „Claude“
}
public struct ImportedNote: Equatable, Sendable {
    public var id: UUID; public var title: String; public var text: String; public var links: [String]; public var date: Date
}
public struct ImportedEntry: Equatable, Sendable { public var id: UUID; public var date: Date; public var title: String; public var text: String }

/// Was gefunden wurde, bevor etwas gespeichert wird.
public struct ImportPreview: Equatable, Sendable {
    /// Wohin reine Textdateien gehen. Der Nutzer wählt.
    public enum Target: String, CaseIterable, Sendable { case note, journal }
    public var chats: [ImportedChat] = []
    public var entries: [ImportedEntry] = []
    public var markdown: [ImportedNote] = []
    public var texts: [ImportedNote] = []
    public var textsAs: Target = .note
    /// Verständliche Hinweise zu Dateien, die nicht oder nur zum Teil gelesen werden konnten.
    public var problems: [String] = []
    /// Schon auf dem Gerät vorhanden. Setzt die App vor dem Anzeigen.
    public var known = Set<UUID>()

    public init() {}

    public var notes: [ImportedNote] { textsAs == .note ? markdown + texts : markdown }
    public var journal: [ImportedEntry] {
        textsAs == .note ? entries : entries + texts.map { ImportedEntry(id: $0.id, date: $0.date, title: $0.title, text: $0.text) }
    }
    public var isEmpty: Bool { chats.isEmpty && entries.isEmpty && markdown.isEmpty && texts.isEmpty }

    /// Gleicher Titel aus verschiedenen Ordnern bleibt erhalten, gleicher Inhalt nicht.
    private static func unique(_ list: [ImportedNote]) -> [ImportedNote] {
        var seen: [UUID: String] = [:]
        return list.compactMap { note in
            var note = note
            if let text = seen[note.id], text != note.text { note.id = StableID.make(note.id.uuidString, note.text) }
            guard seen[note.id] == nil else { return nil }
            seen[note.id] = note.text
            return note
        }
    }

    /// Doppeltes innerhalb der Auswahl entfernen, bei Gesprächen bleibt die längere Fassung.
    mutating func tidy() {
        var best: [UUID: Int] = [:]
        for (i, c) in chats.enumerated() where best[c.id].map({ chats[$0].messages.count < c.messages.count }) ?? true { best[c.id] = i }
        chats = chats.enumerated().filter { best[$0.element.id] == $0.offset }.map(\.element)
        var seen = Set<UUID>()
        entries = entries.filter { seen.insert($0.id).inserted }
        markdown = Self.unique(markdown)
        texts = Self.unique(texts)
    }
}

public enum ImportError: LocalizedError, Equatable {
    case zipBroken, zipKind, zipLocked, tooBig, unknown, noDate
    public var errorDescription: String? {
        let unpack = "Tippe in der Dateien-App auf die ZIP-Datei, dann wird sie entpackt. Wähle danach den Ordner aus."
        switch self {
        case .zipBroken: return "Die ZIP-Datei ist beschädigt oder unvollständig. Lade sie noch einmal herunter."
        case .zipKind: return "Diese Art von ZIP-Datei kann Timely nicht öffnen. " + unpack
        case .zipLocked: return "Die ZIP-Datei ist mit einem Passwort geschützt. " + unpack
        case .tooBig: return "Die Datei ist zu groß, um sie auf dem iPhone einzulesen."
        case .unknown: return "Dieses Format kennt Timely nicht."
        case .noDate: return "In der Tabelle gibt es keine Spalte mit einem Datum."
        }
    }
}

/// ID aus der Quelle. Dieselbe Datei ergibt immer dieselbe ID, so fällt ein zweiter Import auf.
enum StableID {
    static func make(_ parts: String...) -> UUID {
        let bytes = Array(parts.joined(separator: "\u{1f}").utf8)
        // Zweimal FNV-1a mit verschiedenem Start. Reicht zum Wiedererkennen, ist kein Schutz gegen Fälschung.
        func hash(_ seed: UInt64) -> UInt64 {
            var h = bytes.reduce(seed) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
            h ^= h >> 33; h = h &* 0xff51afd7ed558ccd; h ^= h >> 33
            return h
        }
        var b: [UInt8] = []
        for h in [hash(0xcbf29ce484222325), hash(0x9e3779b97f4a7c15)] { b += (0..<8).map { UInt8(truncatingIfNeeded: h >> (56 - 8 * $0)) } }
        b[6] = b[6] & 0x0f | 0x80      // Version 8, frei belegbar
        b[8] = b[8] & 0x3f | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

/// Eine Datei nach der anderen hineingeben, am Ende `finish`.
public struct ImportReader {
    public static let maxFile = 300_000_000
    public static let maxTotal = 600_000_000
    private var out = ImportPreview()
    private var unread: [String] = []
    private var total = 0

    public init() {}

    /// Dateien, die einen Blick wert sind. Verstecktes und Medien bleiben ungelesen.
    public static func wants(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        guard let name = parts.last, !parts.contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }) else { return false }
        let ending = (String(name) as NSString).pathExtension.lowercased()
        return ["json", "md", "markdown", "txt", "html", "htm", "csv", "zip"].contains(ending)
    }

    /// `picked`: vom Nutzer selbst gewählt. Dann ist ein unbekanntes Format ein Hinweis wert, in Archiven und Ordnern nicht.
    public mutating func add(name path: String, data: Data, modified: Date, picked: Bool) {
        let name = (path as NSString).lastPathComponent
        do {
            guard data.count <= Self.maxFile else { throw ImportError.tooBig }
            if data.starts(with: [0x50, 0x4b, 0x03, 0x04]) { return try addZip(data, modified: modified) }
            total += data.count
            guard total <= Self.maxTotal else { throw ImportError.tooBig }
            try addPlain(name, data, modified, picked)
        } catch { out.problems.append("\(name): \(error.localizedDescription)") }
    }

    public mutating func problem(_ text: String) { out.problems.append(text) }

    public mutating func finish() -> ImportPreview {
        out.tidy()
        return out
    }

    private mutating func addZip(_ data: Data, modified: Date) throws {
        for entry in try ImportZip.entries(in: data) where Self.wants(entry.name) && !entry.name.lowercased().hasSuffix(".zip") {
            let name = (entry.name as NSString).lastPathComponent
            do {
                guard total + entry.size <= Self.maxTotal else { throw ImportError.tooBig }
                let content = try ImportZip.read(entry, in: data, limit: Self.maxFile)
                total += content.count
                try addPlain(name, content, entry.modified ?? modified, false)
            } catch { out.problems.append("\(name): \(error.localizedDescription)") }
        }
    }

    private mutating func addPlain(_ name: String, _ data: Data, _ modified: Date, _ picked: Bool) throws {
        let base = (name as NSString).deletingPathExtension
        switch (name as NSString).pathExtension.lowercased() {
        case "json":
            let found = try ImportJSON.read(data)
            out.chats += found.chats
            out.entries += found.entries
            if found.skipped > 0 { out.problems.append("\(name): \(found.skipped) Einträge ohne lesbaren Text ausgelassen.") }
            if !found.known, picked { throw ImportError.unknown }
        case "html", "htm":
            if let e = ImportHTML.journal(ImportText.decode(data), name: base) { out.entries.append(e) }
            else if picked { throw ImportError.unknown }
        case "csv":
            let found = try ImportCSV.entries(ImportText.decode(data))
            out.entries += found.entries
            if found.skipped > 0 { out.problems.append("\(name): \(found.skipped) Zeilen ohne Datum oder Text ausgelassen.") }
        case "md", "markdown":
            if let n = ImportText.markdown(ImportText.decode(data), title: base, modified: modified) { out.markdown.append(n) }
        case "txt":
            if let n = ImportText.plain(ImportText.decode(data), title: base, modified: modified) { out.texts.append(n) }
        default: throw ImportError.unknown
        }
    }
}

extension MemoryGraph {
    /// Notizen als neue Knoten mit ihren Verbindungen, bereit für `apply`. Vorhandenes bleibt unverändert.
    /// Gibt es den Titel schon, bekommt die Notiz eine Nummer.
    public func importing(_ notes: [ImportedNote]) -> [SyncedNode] {
        let known = Set(nodes.map(\.id)), fresh = notes.filter { !known.contains($0.id) }
        var place = Dictionary(nodes.map { (MemoryText.key($0.title), $0.id) }, uniquingKeysWith: { a, _ in a })
        // Verweise meinen zuerst Notizen aus demselben Import, auch schon früher eingelesene.
        for n in notes.reversed() { place[MemoryText.key(n.title)] = n.id }
        var taken = Set(nodes.map { MemoryText.key($0.title) }), near: [UUID: Set<UUID>] = [:]
        for n in fresh {
            for link in n.links {
                guard let other = place[MemoryText.key(link)], other != n.id else { continue }
                near[n.id, default: []].insert(other)
                near[other, default: []].insert(n.id)
            }
        }
        return fresh.map { n in
            var title = n.title, count = 2
            while !taken.insert(MemoryText.key(title)).inserted { title = "\(n.title) \(count)"; count += 1 }
            let node = MemoryNode(id: n.id, title: title, kind: .topic, text: n.text, created: n.date, touched: n.date, source: "Import")
            return SyncedNode(node: node, links: (near[n.id] ?? []).sorted { $0.uuidString < $1.uuidString })
        }
    }
}
