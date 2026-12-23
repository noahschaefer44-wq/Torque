import Foundation

/// Kleiner ZIP-Leser für „stored“ und „deflate“. Liest nur in den Speicher, Pfade landen nie auf der Platte.
public enum ImportZip {
    public struct Entry: Sendable {
        public var name: String; public var size: Int; public var modified: Date?
        var packed: Int; var method: UInt16; var offset: Int; var crc: UInt32; var locked: Bool
    }
    static let maxEntries = 100_000

    public static func entries(in data: Data) throws -> [Entry] {
        try data.withUnsafeBytes { (b: UnsafeRawBufferPointer) throws -> [Entry] in
            guard let end = trailer(b) else { throw ImportError.zipBroken }
            let count = Int(u16(b, end + 10)), size = Int(u32(b, end + 12)), start = Int(u32(b, end + 16))
            // Volle Werte bedeuten ZIP64 für sehr große Archive.
            guard count != 0xffff, size != 0xffff_ffff, start != 0xffff_ffff, u16(b, end + 4) == 0 else { throw ImportError.zipKind }
            guard count <= maxEntries, start + size <= end else { throw ImportError.zipBroken }
            var out: [Entry] = [], at = start
            for _ in 0..<count {
                guard at + 46 <= end, u32(b, at) == 0x0201_4b50 else { throw ImportError.zipBroken }
                let nameLength = Int(u16(b, at + 28)), next = at + 46 + nameLength + Int(u16(b, at + 30)) + Int(u16(b, at + 32))
                guard next <= end else { throw ImportError.zipBroken }
                let name = String(decoding: b[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
                let entry = Entry(name: name, size: Int(u32(b, at + 24)), modified: date(u16(b, at + 14), u16(b, at + 12)), packed: Int(u32(b, at + 20)),
                                  method: u16(b, at + 10), offset: Int(u32(b, at + 42)), crc: u32(b, at + 16), locked: u16(b, at + 8) & 1 != 0)
                at = next
                // Ordner und Pfade, die aus dem Archiv herausführen, auslassen.
                if name.hasSuffix("/") || name.hasPrefix("/") || name.contains("\\") || name.split(separator: "/").contains("..") { continue }
                out.append(entry)
            }
            return out
        }
    }

    public static func read(_ e: Entry, in data: Data, limit: Int) throws -> Data {
        guard !e.locked else { throw ImportError.zipLocked }
        guard e.size <= limit else { throw ImportError.tooBig }
        guard e.size != 0xffff_ffff, e.packed != 0xffff_ffff, e.offset != 0xffff_ffff else { throw ImportError.zipKind }
        return try data.withUnsafeBytes { (b: UnsafeRawBufferPointer) throws -> Data in
            guard e.offset + 30 <= b.count, u32(b, e.offset) == 0x0403_4b50 else { throw ImportError.zipBroken }
            let start = e.offset + 30 + Int(u16(b, e.offset + 26)) + Int(u16(b, e.offset + 28))
            guard start + e.packed <= b.count else { throw ImportError.zipBroken }
            let body = UnsafeRawBufferPointer(rebasing: b[start..<(start + e.packed)])
            let out: Data
            switch e.method {
            case 0:
                guard e.packed == e.size else { throw ImportError.zipBroken }
                out = Data(body)
            case 8:
                // Deflate schafft höchstens das 1032-Fache. Mehr ist gelogen und soll keinen Speicher bekommen.
                guard e.size <= e.packed * 1032 + 1024 else { throw ImportError.zipBroken }
                out = try Inflate.run(body, size: e.size)
            default: throw ImportError.zipKind
            }
            guard crc32(out) == e.crc else { throw ImportError.zipBroken }
            return out
        }
    }

    /// Ende des Verzeichnisses. Dahinter darf nur ein Kommentar stehen.
    private static func trailer(_ b: UnsafeRawBufferPointer) -> Int? {
        guard b.count >= 22 else { return nil }
        var i = b.count - 22
        while i >= max(0, b.count - 22 - 65_535) {
            if u32(b, i) == 0x0605_4b50, i + 22 + Int(u16(b, i + 20)) == b.count { return i }
            i -= 1
        }
        return nil
    }

    private static func u16(_ b: UnsafeRawBufferPointer, _ i: Int) -> UInt16 { UInt16(littleEndian: b.loadUnaligned(fromByteOffset: i, as: UInt16.self)) }
    private static func u32(_ b: UnsafeRawBufferPointer, _ i: Int) -> UInt32 { UInt32(littleEndian: b.loadUnaligned(fromByteOffset: i, as: UInt32.self)) }

    private static func date(_ d: UInt16, _ t: UInt16) -> Date? {
        let parts = DateComponents(year: Int(d >> 9) + 1980, month: Int(d >> 5 & 15), day: Int(d & 31), hour: Int(t >> 11), minute: Int(t >> 5 & 63))
        return d == 0 ? nil : Calendar(identifier: .gregorian).date(from: parts)
    }

    private static let table: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 != 0 ? 0xedb8_8320 ^ c >> 1 : c >> 1 } }
    static func crc32(_ data: Data) -> UInt32 {
        table.withUnsafeBufferPointer { t in
            data.withUnsafeBytes { (b: UnsafeRawBufferPointer) in ~b.reduce(~UInt32(0)) { t[Int(($0 ^ UInt32($1)) & 255)] ^ $0 >> 8 } }
        }
    }
}

/// Deflate nach RFC 1951. Eigener Code statt Compression, damit derselbe Weg unter Linux getestet wird.
struct Inflate {
    private let input: UnsafeRawBufferPointer
    private let out: UnsafeMutablePointer<UInt8>
    private let size: Int
    private var at = 0, written = 0
    private var bits: UInt64 = 0, count = 0

    /// `size` ist die erwartete Länge. Mehr oder weniger gilt als beschädigt.
    static func run(_ input: UnsafeRawBufferPointer, size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        let memory = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        do {
            var me = Inflate(input: input, out: memory, size: size)
            try me.blocks()
            guard me.written == size else { throw ImportError.zipBroken }
            return Data(bytesNoCopy: memory, count: size, deallocator: .custom { p, _ in p.deallocate() })
        } catch { memory.deallocate(); throw error }
    }
    private init(input: UnsafeRawBufferPointer, out: UnsafeMutablePointer<UInt8>, size: Int) { self.input = input; self.out = out; self.size = size }

    /// Huffman-Tabelle: kurze Codes direkt nachschlagen, lange schrittweise.
    private struct Codes {
        static let fast = 10
        var quick = [UInt16](repeating: 0, count: 1 << Codes.fast)     // Symbol << 4 | Länge
        var counts = [Int](repeating: 0, count: 16), symbols: [UInt16] = []

        init(_ lengths: some Collection<UInt8>) throws {
            for l in lengths { counts[Int(l)] += 1 }
            counts[0] = 0
            var left = 1, offsets = [Int](repeating: 0, count: 17), code = 0, next = [Int](repeating: 0, count: 16)
            for l in 1...15 {
                left = left * 2 - counts[l]
                guard left >= 0 else { throw ImportError.zipBroken }
                offsets[l + 1] = offsets[l] + counts[l]
                code = (code + counts[l - 1]) << 1
                next[l] = code
            }
            symbols = [UInt16](repeating: 0, count: offsets[16])
            for (s, l) in lengths.enumerated() where l > 0 {
                let n = Int(l)
                symbols[offsets[n]] = UInt16(s)
                offsets[n] += 1
                if n <= Codes.fast {
                    // Codes kommen mit dem höchsten Bit zuerst, der Puffer beginnt unten.
                    let turned = (0..<n).reduce(0) { $0 | (next[n] >> $1 & 1) << (n - 1 - $1) }
                    for i in stride(from: turned, to: 1 << Codes.fast, by: 1 << n) { quick[i] = UInt16(s) << 4 | UInt16(n) }
                }
                next[n] += 1
            }
        }
    }

    private mutating func fill() {
        while count <= 56, at < input.count { bits |= UInt64(input[at]) << UInt64(count); at += 1; count += 8 }
    }
    private mutating func take(_ n: Int) throws -> Int {
        if count < n { fill() }
        guard count >= n else { throw ImportError.zipBroken }
        let v = Int(bits & (1 << UInt64(n) - 1))
        bits >>= UInt64(n); count -= n
        return v
    }

    private mutating func symbol(_ c: borrowing Codes) throws -> Int {
        if count < 15 { fill() }
        let hit = c.quick[Int(bits & UInt64(1 << Codes.fast - 1))]
        if hit != 0 {
            let n = Int(hit & 15)
            guard n <= count else { throw ImportError.zipBroken }
            bits >>= UInt64(n); count -= n
            return Int(hit >> 4)
        }
        var code = 0, first = 0, index = 0
        for l in 1...15 {
            guard count >= l else { break }
            code |= Int(bits >> UInt64(l - 1) & 1)
            let n = c.counts[l]
            if code - n < first {
                bits >>= UInt64(l); count -= l
                return Int(c.symbols[index + code - first])
            }
            index += n; first = (first + n) << 1; code <<= 1
        }
        throw ImportError.zipBroken
    }

    private mutating func blocks() throws {
        var last = false
        while !last {
            last = try take(1) == 1
            switch try take(2) {
            case 0: try stored()
            case 1: try body(Self.fixedLiterals, Self.fixedDistances)
            case 2:
                let (literals, distances) = try dynamic()
                try body(literals, distances)
            default: throw ImportError.zipBroken
            }
        }
    }

    private mutating func stored() throws {
        _ = try take(count % 8)
        let n = try take(16), check = try take(16)
        guard n == ~check & 0xffff, written + n <= size else { throw ImportError.zipBroken }
        for _ in 0..<n { out[written] = UInt8(try take(8)); written += 1 }
    }

    private static let fixedLiterals = try! Codes((0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 } as [UInt8])
    private static let fixedDistances = try! Codes([UInt8](repeating: 5, count: 30))
    private static let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    private mutating func dynamic() throws -> (Codes, Codes) {
        let nl = try take(5) + 257, nd = try take(5) + 1, nc = try take(4) + 4
        guard nl <= 286, nd <= 30 else { throw ImportError.zipBroken }
        var lengths = [UInt8](repeating: 0, count: 19)
        for i in 0..<nc { lengths[Self.order[i]] = UInt8(try take(3)) }
        let codes = try Codes(lengths)
        lengths = []
        while lengths.count < nl + nd {
            let s = try symbol(codes)
            if s < 16 { lengths.append(UInt8(s)); continue }
            guard s != 16 || !lengths.isEmpty else { throw ImportError.zipBroken }
            let value = s == 16 ? lengths.last! : 0
            let n = s == 16 ? try take(2) + 3 : s == 17 ? try take(3) + 3 : try take(7) + 11
            lengths.append(contentsOf: repeatElement(value, count: n))
        }
        guard lengths.count == nl + nd, lengths[256] != 0 else { throw ImportError.zipBroken }
        return (try Codes(lengths[..<nl]), try Codes(lengths[nl...]))
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]

    private mutating func body(_ literals: Codes, _ distances: Codes) throws {
        while true {
            let s = try symbol(literals)
            if s < 256 {
                guard written < size else { throw ImportError.zipBroken }
                out[written] = UInt8(s); written += 1
                continue
            }
            if s == 256 { return }
            guard s - 257 < 29 else { throw ImportError.zipBroken }
            let n = Self.lengthBase[s - 257] + (try take(Self.lengthExtra[s - 257]))
            let d = try symbol(distances)
            guard d < 30 else { throw ImportError.zipBroken }
            let back = Self.distanceBase[d] + (try take(max(0, d / 2 - 1)))
            guard back <= written, written + n <= size else { throw ImportError.zipBroken }
            // Byteweise, weil sich Quelle und Ziel überlappen dürfen.
            for _ in 0..<n { out[written] = out[written - back]; written += 1 }
        }
    }
}
