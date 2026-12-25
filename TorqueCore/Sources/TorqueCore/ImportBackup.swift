import Foundation

/// Aufbau der Sicherungsdatei: Kennung, 16 Zufallsbytes, dann verschlüsselte Stücke mit Längenangabe.
/// Jedes Stück kennt seine Stelle und ob es das letzte ist. So fällt Kürzen, Vertauschen und Mischen auf,
/// und es muss nie mehr als ein Stück im Speicher liegen. Das Verschlüsseln selbst macht die App.
public enum BackupFrames {
    public static let magic = Data("TORQUE-SICHERUNG-1\n".utf8)
    public static let chunk = 1 << 20
    public typealias Cipher = (_ data: Data, _ context: Data) throws -> Data

    public enum Failure: LocalizedError {
        case foreign, damaged
        public var errorDescription: String? {
            switch self {
            case .foreign: "Das ist keine Sicherung von Timely."
            case .damaged: "Die Sicherung lässt sich nicht öffnen. Der Code passt nicht oder die Datei ist beschädigt."
            }
        }
    }

    static func context(_ salt: Data, _ index: Int, last: Bool) -> Data {
        salt + withUnsafeBytes(of: UInt64(index).bigEndian) { Data($0) } + Data([last ? 1 : 0])
    }

    public struct Writer {
        private var buffer = Data(), index = 0
        private let salt: Data, seal: Cipher, sink: (Data) throws -> Void

        public init(salt: Data, seal: @escaping Cipher, sink: @escaping (Data) throws -> Void) throws {
            precondition(salt.count == 16)
            self.salt = salt; self.seal = seal; self.sink = sink
            try sink(BackupFrames.magic + salt)
        }
        public mutating func write(_ data: Data) throws {
            var rest = data[...]
            while !rest.isEmpty {
                // Volle Stücke erst schreiben, wenn sicher noch etwas folgt.
                if buffer.count == BackupFrames.chunk { try flush(last: false) }
                let part = rest.prefix(BackupFrames.chunk - buffer.count)
                buffer.append(part)
                rest = rest.dropFirst(part.count)
            }
        }
        public mutating func finish() throws { try flush(last: true) }
        private mutating func flush(last: Bool) throws {
            let sealed = try seal(buffer, BackupFrames.context(salt, index, last: last))
            try sink(withUnsafeBytes(of: UInt32(sealed.count).bigEndian) { Data($0) } + sealed)
            index += 1
            buffer.removeAll(keepingCapacity: true)
        }
    }

    public struct Reader {
        private var buffer = Data(), index = 0, left: Int, done = false
        private let salt: Data, open: Cipher, source: (Int) throws -> Data

        /// `size` ist die Länge der Datei, `source` liefert die nächsten Bytes.
        public init(size: Int, open: @escaping Cipher, source: @escaping (Int) throws -> Data) throws {
            let head = BackupFrames.magic.count + 16
            guard size > head, case let start = try source(head), start.count == head, start.prefix(BackupFrames.magic.count) == BackupFrames.magic else { throw Failure.foreign }
            salt = Data(start.suffix(16)); left = size - head
            self.open = open; self.source = source
        }
        /// Genau `count` Bytes, kleine Mengen sparen Speicher.
        public mutating func read(_ count: Int) throws -> Data {
            while buffer.count < count { try next() }
            let out = Data(buffer.prefix(count))
            buffer = Data(buffer.dropFirst(count))
            return out
        }
        /// Prüft, dass nichts mehr folgt.
        public mutating func finish() throws {
            if !done, buffer.isEmpty { try next() }
            guard done, buffer.isEmpty else { throw Failure.damaged }
        }

        private mutating func next() throws {
            guard !done, left > 4 else { throw Failure.damaged }
            let head = try source(4)
            guard head.count == 4 else { throw Failure.damaged }
            let n = head.reduce(0) { $0 << 8 | Int($1) }
            left -= 4 + n
            guard n <= BackupFrames.chunk + 64, left >= 0 else { throw Failure.damaged }
            let sealed = try source(n)
            done = left == 0
            guard sealed.count == n, let plain = try? open(sealed, BackupFrames.context(salt, index, last: done)) else { throw Failure.damaged }
            index += 1
            buffer.append(plain)
        }
    }
}

/// Namen und Aufräumen. `tag` steht für den Schlüssel, damit mehrere Geräte sich einen Ordner teilen können.
public enum BackupFiles {
    public static func name(day: String, tag: String) -> String { "Timely \(day) \(tag).torquebackup" }

    /// Eigene Dateien, neueste zuerst. Alles mit abweichendem Namen gehört uns nicht.
    public static func own(_ names: [String], tag: String) -> [String] {
        names.filter { n in
            guard let m = n.wholeMatch(of: #/(?:Torque|Timely) (\d{4}-\d{2}-\d{2}) ([0-9a-f]+)\.torquebackup/#) else { return false }
            return String(m.2) == tag
        }.sorted(by: >)
    }
    public static func outdated(_ names: [String], tag: String, keep: Int) -> [String] { Array(own(names, tag: tag).dropFirst(keep)) }
}
