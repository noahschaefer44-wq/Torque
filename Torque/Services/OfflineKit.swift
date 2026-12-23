import Foundation
import Observation
import TorqueCore

enum OfflineError: LocalizedError {
    case noArticle(String), tooBig, busy, map
    var errorDescription: String? {
        switch self {
        case .noArticle(let title): "In der Wikipedia gibt es keinen Artikel „\(title)“."
        case .tooBig: "Dieser Umkreis ist zu groß. Wähle einen kleineren oder lade mehrere Gebiete."
        case .busy: "Es wird schon eine Karte geladen."
        case .map: "Die Karte konnte nicht geladen werden. Versuche es später noch einmal."
        }
    }
}

extension Article {
    /// Pflichtangabe unter jedem Artikel, zusammen mit einem Link auf `url`.
    var credit: String { "„\(title)“ aus der Wikipedia, Lizenz CC BY-SA 4.0. Autoren stehen in der Versionsgeschichte des Artikels." }
}

/// Artikel, Karten und Notrufkarte für unterwegs ohne Netz.
@Observable @MainActor final class OfflineKit: OfflineKitProtocol {
    /// Pflichtangabe auf jeder Karte.
    static let mapCredit = "OpenFreeMap © OpenMapTiles, Daten von OpenStreetMap"
    static let mapCreditURL = "https://www.openstreetmap.org/copyright"

    private(set) var articles: [Article] = []         // nach Titel
    /// Titel, die beim letzten `fetchEssentials` nicht gefunden wurden.
    private(set) var missing: [String] = []
    private var areas: [Area] = []
    /// Notrufkarte: nur auf diesem Gerät, nie im Sync, nur in der verschlüsselten Sicherung. Lesbar ohne Konto.
    var card = EmergencyCard() { didSet { if card != oldValue { saveCard() } } }

    private struct Area: Codable, Equatable { var region: MapRegion; var maxZoom: Int; var complete: Bool }

    @ObservationIgnored private let articleFolder = LocalFiles.folder("Articles", backup: false)
    @ObservationIgnored private let mapFolder = LocalFiles.folder("Maps", backup: false)
    @ObservationIgnored private let cardFile = LocalFiles.folder("Emergency", backup: false).appending(path: "card.json")
    @ObservationIgnored private var cardLoaded = false
    @ObservationIgnored private var articlesLoaded = false
    @ObservationIgnored private var areasLoaded = false
    @ObservationIgnored private var fetching = false

    init() {
        load()
        LocalFiles.whenUnlocked { [weak self] in self?.load() }
    }

    private func load() {
        if !articlesLoaded, let found = LocalFiles.readAll(Article.self, in: articleFolder) { articles = Self.sorted(found); articlesLoaded = true }
        if !areasLoaded {
            switch LocalFiles.read([Area].self, at: areaFile) {
            case .value(let found): areas = found; areasLoaded = true
            case .missing: areasLoaded = true
            case .locked: break
            }
            if areasLoaded { clearLeftovers() }
        }
        if !cardLoaded {
            switch LocalFiles.read(EmergencyCard.self, at: cardFile) {
            case .value(let found): cardLoaded = true; card = found
            case .missing: cardLoaded = true
            case .locked: break
            }
        }
    }

    private func saveCard() { if cardLoaded { try? LocalFiles.write(card, to: cardFile) } }

    // MARK: Artikel

    func fetchArticle(_ title: String) async throws {
        guard let url = Wikipedia.request(title) else { throw OfflineError.noArticle(title) }
        guard let page = Wikipedia.page(from: try await Web.load(url, service: "Wikipedia")) else { throw OfflineError.noArticle(title) }
        // Die Adresse ist eindeutig, auch wenn der Titel eine Weiterleitung war.
        let old = articles.first { $0.url == page.url }
        let article = Article(id: old?.id ?? UUID().uuidString, title: page.title, text: page.text, url: page.url, fetched: .now)
        try LocalFiles.write(article, to: file(article.id))
        articles = Self.sorted(articles.filter { $0.id != article.id } + [article])
    }

    func fetchEssentials(_ progress: @escaping (Double) -> Void) async throws {
        missing = []
        for (i, title) in Wikipedia.essentials.enumerated() {
            try Task.checkCancellation()
            if !articles.contains(where: { $0.title == title }) {
                do { try await fetchArticle(title) } catch OfflineError.noArticle { missing.append(title) }
                // Einzeln und mit Pause, um die Wikipedia nicht zu belasten.
                try await Task.sleep(for: .milliseconds(400))
            }
            progress(Double(i + 1) / Double(Wikipedia.essentials.count))
        }
    }

    func searchArticles(_ query: String) -> [Article] {
        let titled = articles.filter { TextSearch.snippet(for: query, in: $0.title) != nil }, ids = Set(titled.map(\.id))
        return titled + articles.filter { !ids.contains($0.id) && TextSearch.snippet(for: query, in: $0.text) != nil }
    }

    func deleteArticle(_ id: String) {
        guard articles.contains(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: file(id))
        articles.removeAll { $0.id == id }
    }

    private func file(_ id: String) -> URL { articleFolder.appending(path: id + ".json") }
    private static func sorted(_ list: [Article]) -> [Article] { list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }

    // MARK: Karten

    // Quelle: OpenFreeMap. Erlaubt sind Downloads durch den Nutzer bis 3000 Kacheln und 50 MB mit höchstens vier
    // gleichzeitigen Anfragen und eigenem User-Agent (openfreemap.org/tos, Stand 19.12.2026). Deshalb nie von selbst laden.

    var regions: [MapRegion] { areas.map(\.region) }
    private var areaFile: URL { mapFolder.appending(path: "regions.json") }

    /// Megabyte, grob geschätzt: in Städten bis doppelt so viel, auf dem Land halb so viel. 0 heißt: zu groß.
    func estimate(_ region: MapRegion) -> Double { MapPlan(lat: region.lat, lon: region.lon, radiusKm: region.radiusKm)?.megabytes ?? 0 }
    /// Feinste Stufe, die für diesen Umkreis geladen würde: 14 mit Gebäuden, 12 und weniger nur größere Straßen. nil heißt: zu groß.
    func detail(_ region: MapRegion) -> Int? { MapPlan(lat: region.lat, lon: region.lon, radiusKm: region.radiusKm)?.maxZoom }
    /// Gespeicherte Stufen.
    func zooms(of region: MapRegion) -> ClosedRange<Int> { MapPlan.minZoom...(areas.first { $0.region.id == region.id }?.maxZoom ?? detail(region) ?? MapPlan.minZoom) }
    /// false, wenn die Grenze von 50 MB erreicht war. Dann fehlen am Rand Kacheln der feinsten Stufen.
    func isComplete(_ region: MapRegion) -> Bool { areas.first { $0.region.id == region.id }?.complete ?? false }

    func fetch(_ region: MapRegion, progress: @escaping (Double) -> Void) async throws {
        try NetGate.shared.check()
        guard !fetching else { throw OfflineError.busy }
        guard let plan = MapPlan(lat: region.lat, lon: region.lon, radiusKm: region.radiusKm) else { throw OfflineError.tooBig }
        fetching = true
        defer { fetching = false }
        let template = try await Self.template()
        let temp = mapFolder.appending(path: "neu-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        var bytes = 0, done = 0, queue = plan.tiles[...]
        // Einige Kacheln sind noch unterwegs, wenn die Grenze erreicht ist.
        let limit = Int(MapPlan.maxMegabytes * 1_000_000) - 3_000_000
        try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<4 { if let tile = queue.popFirst() { group.addTask { try await Self.download(tile, template, to: temp) } } }
            while let size = try await group.next() {
                bytes += size; done += 1
                progress(Double(done) / Double(plan.tiles.count))
                try Task.checkCancellation()
                try NetGate.shared.check()
                if bytes < limit, let tile = queue.popFirst() { group.addTask { try await Self.download(tile, template, to: temp) } }
            }
        }
        var saved = region
        saved.megabytes = Double(bytes) / 1_000_000
        saved.fetched = .now
        let target = folder(region.id)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temp, to: target)
        areas = areas.filter { $0.region.id != region.id } + [Area(region: saved, maxZoom: plan.maxZoom, complete: queue.isEmpty)]
        try LocalFiles.write(areas, to: areaFile)
        progress(1)
    }

    func delete(_ region: MapRegion) {
        guard areas.contains(where: { $0.region.id == region.id }) else { return }
        areas.removeAll { $0.region.id == region.id }
        try? LocalFiles.write(areas, to: areaFile)
        try? FileManager.default.removeItem(at: folder(region.id))
    }

    /// Rohe Vektorkachel (MVT), falls gespeichert.
    func tileData(_ id: TileID, in region: MapRegion) -> Data? { Self.read(id, in: folder(region.id)) }

    /// Fertig gelesene Kachel, Punkte in 0…1. nil, wenn sie nicht gespeichert ist. Dann die gröbere `id.parent` zeichnen.
    func tile(_ id: TileID, in region: MapRegion) async -> MapTile? {
        let folder = folder(region.id)
        return await Task.detached(priority: .userInitiated) { Self.read(id, in: folder).flatMap { VectorTile.decode($0) } }.value
    }

    private func folder(_ id: UUID) -> URL { mapFolder.appending(path: id.uuidString, directoryHint: .isDirectory) }
    private nonisolated static func name(_ t: TileID) -> String { "\(t.z)-\(t.x)-\(t.y)" }

    private nonisolated static func read(_ tile: TileID, in folder: URL) -> Data? {
        guard let packed = try? Data(contentsOf: folder.appending(path: name(tile))) else { return nil }
        return packed.isEmpty ? packed : (try? (packed as NSData).decompressed(using: .zlib)) as Data?
    }

    /// Reste abgebrochener Downloads
    private func clearLeftovers() {
        let known = Set(areas.map { $0.region.id.uuidString })
        for url in (try? FileManager.default.contentsOfDirectory(at: mapFolder, includingPropertiesForKeys: nil)) ?? [] where url.hasDirectoryPath && !known.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Die Adresse enthält den Stand der Karte und wechselt mit jeder neuen Fassung.
    private static func template() async throws -> String {
        struct Source: Decodable { var tiles: [String] }
        let data = try await Web.load(URL(string: "https://tiles.openfreemap.org/planet")!, service: "OpenFreeMap")
        guard let found = (try? JSONDecoder().decode(Source.self, from: data))?.tiles.first, found.hasPrefix("https://tiles.openfreemap.org/"),
              ["{z}", "{x}", "{y}"].allSatisfy({ found.contains($0) }) else { throw OfflineError.map }
        return found
    }

    /// Lädt eine Kachel und legt sie gepackt ab. Gibt die gepackte Größe zurück, sie entspricht etwa der übertragenen.
    private nonisolated static func download(_ tile: TileID, _ template: String, to folder: URL) async throws -> Int {
        let address = template.replacingOccurrences(of: "{z}", with: "\(tile.z)").replacingOccurrences(of: "{x}", with: "\(tile.x)").replacingOccurrences(of: "{y}", with: "\(tile.y)")
        guard let url = URL(string: address) else { throw OfflineError.map }
        for attempt in 0..<3 {
            if attempt > 0 { try await Task.sleep(for: .seconds(attempt * 2)) }
            try await NetGate.shared.check()
            let data: Data, response: URLResponse
            do { (data, response) = try await Web.session.data(from: url) } catch let error as URLError where error.code != .cancelled && attempt < 2 { continue }
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200:
                let packed = data.isEmpty ? data : try (data as NSData).compressed(using: .zlib) as Data
                try LocalFiles.write(data: packed, to: folder.appending(path: name(tile)))
                return packed.count
            case 204, 404:
                // Hier ist nichts, etwa auf offener See.
                try LocalFiles.write(data: Data(), to: folder.appending(path: name(tile)))
                return 0
            case 429, 500...599: continue
            default: throw OfflineError.map
            }
        }
        throw OfflineError.map
    }
}
