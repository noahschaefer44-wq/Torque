import Foundation
import TorqueCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Fehler rund um Modelle, mit kurzen deutschen Texten für die Oberfläche.
enum ModelError: LocalizedError, Equatable {
    case invalidID
    case notFound(String)
    case gated
    case noWeights
    case unsupported(String)
    case tooLarge(Double)
    case noSpace(needed: Double)
    case server(Int)
    case offline
    case corrupted(String)
    case notEnoughMemory
    case needsNewerPhone
    case loadFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidID: "Das ist keine gültige Modell-ID. Sie sieht so aus: mlx-community/Qwen3.5-4B-MLX-4bit"
        case .notFound(let id): "\(id) gibt es auf Hugging Face nicht oder es ist nicht öffentlich."
        case .gated: "Dieses Modell ist nur nach Freigabe auf Hugging Face verfügbar. Nimm eine freie Variante."
        case .noWeights: "In diesem Repo liegt kein passendes Modell. Es geht MLX (safetensors) und LiteRT mit einer allgemeinen .litertlm-Datei, GGUF nicht."
        case .unsupported(let type): "Die Modellart „\(type)“ wird nicht unterstützt."
        case .tooLarge(let gb): "Das Modell ist mit \(Self.gb(gb)) zu groß für den Speicher des iPhones."
        case .noSpace(let gb): "Zu wenig freier Speicherplatz. Es fehlen \(Self.gb(gb))."
        case .server(let code): "Hugging Face antwortet gerade nicht richtig (Fehler \(code)). Versuch es später noch mal."
        case .offline: "Keine stabile Internetverbindung. Der bisherige Stand bleibt erhalten."
        case .corrupted(let file): "\(file) kam beschädigt an. Starte den Download noch mal."
        case .notEnoughMemory: "Gerade ist zu wenig Arbeitsspeicher frei. Schließ andere Apps und versuch es noch mal."
        case .needsNewerPhone: "Dieses Modell braucht ein iPhone mit mindestens 8 GB Arbeitsspeicher."
        case .loadFailed(let text): "Das Modell lässt sich nicht laden: \(text)"
        }
    }

    static func gb(_ value: Double) -> String {
        String(format: "%.1f GB", value).replacingOccurrences(of: ".", with: ",")
    }
}

/// Inhalt eines Hugging-Face-Repos, soweit für MLX oder LiteRT nötig.
struct ModelManifest: Sendable, Equatable {
    struct File: Sendable, Equatable { var path: String; var size: Int64; var sha256: String? }
    var id: String
    var revision: String
    var files: [File]
    var modelType: String
    var config: Data
    /// LiteRT steckt alles in eine einzige Datei
    var isLite: Bool { files.contains { $0.path.hasSuffix(".litertlm") } }
    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
}

/// Ablage der Modelle unter Application Support/Models, ohne iCloud-Backup.
struct ModelStore: Sendable {
    let root: URL
    private static let marker = "torque.complete"
    private static let revisionFile = "torque.revision"

    init(root: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.root = root ?? support.appendingPathComponent("Models", isDirectory: true)
    }

    func directory(for id: String) -> URL {
        root.appendingPathComponent(id.replacingOccurrences(of: "/", with: "--"), isDirectory: true)
    }

    func isComplete(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: directory(for: id).appendingPathComponent(Self.marker).path)
    }

    /// Legt den Ordner an. Reste einer anderen Repo-Version werden verworfen, sonst passt der Anfang nicht zum Ende.
    func prepare(_ manifest: ModelManifest) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        #if canImport(Darwin)
        var folder = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        #endif
        let target = directory(for: manifest.id)
        let revision = target.appendingPathComponent(Self.revisionFile)
        if fm.fileExists(atPath: target.path), (try? String(contentsOf: revision, encoding: .utf8)) != manifest.revision {
            try fm.removeItem(at: target)
        }
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try manifest.revision.write(to: revision, atomically: true, encoding: .utf8)
        return target
    }

    func markComplete(_ id: String) throws {
        try Data().write(to: directory(for: id).appendingPathComponent(Self.marker))
    }

    func delete(_ id: String) throws {
        let target = directory(for: id)
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
    }

    /// Größe der Gewichte auf der Platte
    func weightBytes(_ id: String) -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory(for: id), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "safetensors" }.reduce(0) { $0 + Self.size(of: $1) }
    }

    /// Die Modelldatei, falls es ein LiteRT-Modell ist
    func liteFile(_ id: String) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory(for: id), includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.pathExtension == "litertlm" }
    }

    static func size(of url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }
}

/// Lädt ein Modell mit Fortschritt in Bytes. Abbrechen lässt die Teildateien liegen, der nächste Versuch macht dort weiter.
struct ModelDownloader: Sendable {
    var store: ModelStore

    /// Ohne Sonderberechtigung bekommt eine App nur etwa die Hälfte des Arbeitsspeichers.
    static func maxGB(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Double { min(5.5, Double(memory) / 2e9) }

    /// Nimmt auch eine eingefügte Webadresse an.
    static func normalizedID(_ input: String) throws -> String {
        var id = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = id.range(of: "huggingface.co/") { id = String(id[range.upperBound...]) }
        let parts = id.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { throw ModelError.invalidID }
        let pair = parts.prefix(2)
        let valid = pair.allSatisfy { part in
            part.range(of: #"^[A-Za-z0-9_][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil && !part.contains("..")
        }
        guard valid else { throw ModelError.invalidID }
        return pair.joined(separator: "/")
    }

    // MARK: Prüfen

    private struct RepoInfo: Decodable {
        struct Sibling: Decodable {
            struct LFS: Decodable { var sha256: String? }
            var rfilename: String; var size: Int64?; var lfs: LFS?
        }
        enum Gate: Decodable {
            case open, closed
            init(from decoder: Decoder) throws {
                // false oder ein Text wie "auto"
                let flag = try? decoder.singleValueContainer().decode(Bool.self)
                self = flag == false ? .open : .closed
            }
        }
        var sha: String; var gated: Gate?; var siblings: [Sibling]
    }

    /// Holt Dateiliste und Modellart, bevor Gigabytes geladen werden.
    func manifest(for id: String) async throws -> ModelManifest {
        let info: RepoInfo
        do {
            let data = try await get("https://huggingface.co/api/models/\(id)?blobs=true", id: id)
            info = try JSONDecoder().decode(RepoInfo.self, from: data)
        } catch is DecodingError { throw ModelError.server(200) }
        if info.gated == .closed { throw ModelError.gated }

        // Ein LiteRT-Repo enthält viele Fassungen für fremde Chips. Geladen wird nur die allgemeine.
        if let name = LiteFile.pick(repo: id, files: info.siblings.map(\.rfilename)),
           let file = info.siblings.first(where: { $0.rfilename == name }), let size = file.size {
            guard ProcessInfo.processInfo.physicalMemory >= LiteModel.minimumMemory else { throw ModelError.needsNewerPhone }
            return ModelManifest(id: id, revision: info.sha, files: [.init(path: name, size: size, sha256: file.lfs?.sha256)], modelType: "litertlm", config: Data())
        }

        let files = info.siblings.compactMap { file -> ModelManifest.File? in
            // Nur oberste Ebene. Die Bibliothek liest nichts anderes.
            guard !file.rfilename.contains("/"), !file.rfilename.hasPrefix("."), let size = file.size,
                  ["safetensors", "json", "jinja"].contains((file.rfilename as NSString).pathExtension) else { return nil }
            return .init(path: file.rfilename, size: size, sha256: file.lfs?.sha256)
        }
        guard files.contains(where: { $0.path.hasSuffix(".safetensors") }),
              files.contains(where: { $0.path == "config.json" }),
              files.contains(where: { $0.path == "tokenizer.json" }) else { throw ModelError.noWeights }

        let config = try await get("https://huggingface.co/\(id)/resolve/\(info.sha)/config.json", id: id)
        let object = (try? JSONSerialization.jsonObject(with: config)) as? [String: Any]
        guard let type = object?["model_type"] as? String else { throw ModelError.unsupported("unbekannt") }
        let manifest = ModelManifest(id: id, revision: info.sha, files: files.sorted { $0.size < $1.size }, modelType: type, config: config)
        let gb = Double(manifest.totalBytes) / 1e9
        if gb > Self.maxGB() { throw ModelError.tooLarge(gb) }
        return manifest
    }

    private func get(_ address: String, id: String) async throws -> Data {
        guard let url = URL(string: address) else { throw ModelError.invalidID }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200: return data
            case 401, 404: throw ModelError.notFound(id)
            case 403: throw ModelError.gated
            case let code: throw ModelError.server(code)
            }
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw ModelError.offline
        }
    }

    // MARK: Laden

    func download(_ manifest: ModelManifest, progress: @escaping @Sendable (Int64) -> Void) async throws {
        let folder = try store.prepare(manifest)
        let present = manifest.files.reduce(Int64(0)) { sum, file in
            let target = folder.appendingPathComponent(file.path)
            return sum + max(ModelStore.size(of: target), ModelStore.size(of: target.appendingPathExtension("part")))
        }
        try checkSpace(missing: manifest.totalBytes - present)

        var done: Int64 = 0
        for file in manifest.files {
            let target = folder.appendingPathComponent(file.path)
            if file.path.contains("/") { try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true) }
            if ModelStore.size(of: target) != file.size || !FileManager.default.fileExists(atPath: target.path) {
                let base = done
                guard let url = URL(string: "https://huggingface.co/\(manifest.id)/resolve/\(manifest.revision)/\(file.path)")
                else { throw ModelError.invalidID }
                try await fetch(url, file: file, to: target) { progress(base + $0) }
            }
            done += file.size
            progress(done)
        }
        try store.markComplete(manifest.id)
    }

    private func checkSpace(missing: Int64) throws {
        #if os(iOS)
        let values = try? store.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let free = values?.volumeAvailableCapacityForImportantUsage else { return }
        let needed = missing + 500_000_000
        if free < needed { throw ModelError.noSpace(needed: Double(needed - free) / 1e9) }
        #endif
    }

    private func fetch(_ url: URL, file: ModelManifest.File, to target: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        let part = target.appendingPathExtension("part")
        var failures = 0
        while true {
            try Task.checkCancellation()
            let before = ModelStore.size(of: part)
            if before > file.size { try? FileManager.default.removeItem(at: part) }
            if before == file.size, file.size > 0 { break }
            do {
                try await PartFetcher(url: url, part: part, progress: progress).run()
                if ModelStore.size(of: part) == file.size { break }
                failures += 1
            } catch let error as URLError {
                if error.code == .cancelled || Task.isCancelled { throw CancellationError() }
                // Verbindungsabbruch, auch nach einer Pause im Hintergrund: mit Fortschritt zählt die Zählung neu
                failures = ModelStore.size(of: part) > before ? 1 : failures + 1
            } catch ModelError.server(let code) where code >= 500 || code == 429 {
                failures += 1
            }
            if failures > 8 { throw ModelError.offline }
            try await Task.sleep(nanoseconds: UInt64(min(failures * 2, 15)) * 1_000_000_000)
        }
        if let expected = file.sha256, let actual = try await Self.sha256(of: part), actual != expected {
            try? FileManager.default.removeItem(at: part)
            throw ModelError.corrupted(file.path)
        }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: part, to: target)
    }

    private static func sha256(of url: URL) async throws -> String? {
        #if canImport(CryptoKit)
        return try await Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hash = SHA256()
            var more = true
            while more {
                try autoreleasepool {
                    if let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hash.update(data: chunk) } else { more = false }
                }
            }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
        #else
        return nil
        #endif
    }
}

/// Eine HTTP-Übertragung, die an eine Teildatei anhängt.
private final class PartFetcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL, part: URL
    private let progress: @Sendable (Int64) -> Void
    // Nur in der Delegate-Warteschlange benutzt
    private var handle: FileHandle?
    private var written: Int64 = 0
    private var startsOver = false
    private var failure: Error?
    private var continuation: CheckedContinuation<Void, Error>?

    init(url: URL, part: URL, progress: @escaping @Sendable (Int64) -> Void) {
        self.url = url; self.part = part; self.progress = progress
    }

    func run() async throws {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 60
        #if canImport(Darwin)
        configuration.waitsForConnectivity = true
        #endif
        configuration.timeoutIntervalForResource = 7 * 24 * 3600
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let offset = ModelStore.size(of: part)
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.addOperation {
                    self.continuation = continuation
                    task.resume()
                }
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        do {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch code {
            case 200, 206:
                // Erst mit den ersten Daten schreiben. Eine Zwischenantwort darf die Teildatei nicht leeren.
                startsOver = code == 200
                completionHandler(.allow)
            case 416:
                // Teildatei passt nicht mehr, von vorn
                try? FileManager.default.removeItem(at: part)
                throw ModelError.server(503)
            default:
                throw ModelError.server(code)
            }
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            if handle == nil {
                if startsOver || !FileManager.default.fileExists(atPath: part.path) { try Data().write(to: part) }
                let opened = try FileHandle(forWritingTo: part)
                written = Int64(try opened.seekToEnd())
                handle = opened
            }
            try handle?.write(contentsOf: data)
            written += Int64(data.count)
            progress(written)
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        handle = nil
        if let error = failure ?? error { continuation?.resume(throwing: error) } else { continuation?.resume() }
        continuation = nil
    }
}
