import Foundation
import Observation
import PDFKit
import TorqueCore
import UIKit
import Vision

enum DocumentError: LocalizedError {
    case unreadable, locked, empty
    var errorDescription: String? {
        switch self {
        case .unreadable: "Diese Datei lässt sich nicht als PDF öffnen."
        case .locked: "Das PDF ist mit einem Passwort geschützt. Speichere es ohne Passwort und versuche es noch einmal."
        case .empty: "Der Scan enthält keine Seiten."
        }
    }
}

/// Listeneintrag für den Sync: ohne Datei und ohne den vollen Text.
struct SyncedDocument: Codable, Equatable, Sendable {
    var id: UUID; var title: String; var added: Date; var pages: Int; var findings: [DocumentFinding]
    init(_ d: TorqueDocument) { id = d.id; title = d.title; added = d.added; pages = d.pages; findings = d.findings }
}

/// Dokumente: PDF und ausgelesener Text bleiben auf dem Gerät, die Texterkennung läuft dort.
@Observable @MainActor final class Documents: DocumentsProtocol {
    private(set) var documents: [TorqueDocument] = []     // neueste zuerst
    private(set) var revision = 0
    private(set) var isLoaded = false
    private(set) var saveFailed = false
    @ObservationIgnored var onDelete: ((UUID) -> Void)?
    @ObservationIgnored private let folder = LocalFiles.folder("Documents")
    @ObservationIgnored private var index = PassageIndex()
    /// Liest lange Dokumente in Abschnitten
    let reader = DocumentReader()

    var synced: [SyncedDocument] { documents.map { SyncedDocument($0) } }

    init() {
        reader.documents = self
        load()
        LocalFiles.whenUnlocked { [weak self] in self?.load() }
    }

    private func load() {
        guard !isLoaded, let found = LocalFiles.readAll(TorqueDocument.self, in: folder) else { return }
        documents = found.sorted { $0.added > $1.added }
        isLoaded = true
        revision += 1
        // Suchindex im Hintergrund aufbauen
        Task { [weak self] in
            var made = await Task.detached(priority: .utility) { found.reduce(into: PassageIndex()) { $0.add($1.id, title: $1.title, text: $1.text) } }.value
            guard let self else { return }
            // Inzwischen Geändertes oder Gelöschtes behält Vorrang.
            for d in found where !self.documents.contains(d) { made.remove(d.id) }
            made.merge(self.index)
            self.index = made
        }
    }

    // MARK: Einlesen

    func importPDF(_ url: URL) async throws -> TorqueDocument {
        let id = UUID(), target = file(id), name = url.deletingPathExtension().lastPathComponent
        let read = try await Task.detached(priority: .userInitiated) { () throws -> Content in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try LocalFiles.write(data: Data(contentsOf: url, options: .mappedIfSafe), to: target)
            do { return try Self.content(of: target) } catch { try? FileManager.default.removeItem(at: target); throw error }
        }.value
        return try add(id, title: name, read)
    }

    func importScan(_ pages: [Data]) async throws -> TorqueDocument {
        let id = UUID(), target = file(id)
        let read = try await Task.detached(priority: .userInitiated) { () throws -> Content in
            // Verkleinert und neu gepackt, damit das PDF klein bleibt
            let sheets = pages.compactMap { data -> Data? in
                autoreleasepool { UIImage(data: data).flatMap { Self.upright($0, side: 2400).jpegData(compressionQuality: 0.7) } }
            }
            guard !sheets.isEmpty else { throw DocumentError.empty }
            let width: CGFloat = 595      // A4 in Punkten
            let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: width, height: 842)).pdfData { context in
                for sheet in sheets {
                    autoreleasepool {
                        guard let image = UIImage(data: sheet), image.size.width > 0 else { return }
                        let page = CGRect(x: 0, y: 0, width: width, height: width * image.size.height / image.size.width)
                        context.beginPage(withBounds: page, pageInfo: [:])
                        image.draw(in: page)
                    }
                }
            }
            let text = try sheets.map { sheet -> String in
                try autoreleasepool { () throws -> String in
                    guard let image = UIImage(data: sheet)?.cgImage else { return "" }
                    return try Self.recognize(image)
                }
            }
            try LocalFiles.write(data: pdf, to: target)
            return Self.examine(text.joined(separator: "\n\n"), pages: sheets.count)
        }.value
        let first = read.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.count > 3 }
        let day = Date.now.formatted(.dateTime.locale(Locale(identifier: "de_DE")).day().month().year())
        return try add(id, title: first.map { String($0.prefix(60)) } ?? "Scan vom " + day, read)
    }

    private struct Content: Sendable { var text: String; var pages: Int; var findings: [DocumentFinding] }

    private nonisolated static func examine(_ text: String, pages: Int) -> Content {
        Content(text: text, pages: pages, findings: DocumentRules.findings(in: text).map { DocumentFinding(title: $0.title, date: $0.date, amount: $0.amount, quote: $0.quote) })
    }

    private func add(_ id: UUID, title: String, _ content: Content) throws -> TorqueDocument {
        let document = TorqueDocument(id: id, title: title, file: file(id).lastPathComponent, pages: content.pages, text: content.text, findings: content.findings)
        do { try write(document) } catch { try? FileManager.default.removeItem(at: file(id)); throw error }
        return document
    }

    /// Text aus dem PDF. Seiten ohne Text gehen durch die Texterkennung.
    private nonisolated static func content(of url: URL) throws -> Content {
        guard let pdf = PDFDocument(url: url) else { throw DocumentError.unreadable }
        guard !pdf.isLocked else { throw DocumentError.locked }
        guard pdf.pageCount > 0 else { throw DocumentError.unreadable }
        let parts = try (0..<pdf.pageCount).map { i -> String in
            try autoreleasepool { () throws -> String in
                guard let page = pdf.page(at: i) else { return "" }
                let text = page.string ?? ""
                if text.filter({ $0.isLetter || $0.isNumber }).count > 20 { return text }
                guard let image = page.thumbnail(of: CGSize(width: 2000, height: 2800), for: .mediaBox).cgImage else { return text }
                return try recognize(image)
            }
        }
        return examine(parts.joined(separator: "\n\n"), pages: pdf.pageCount)
    }

    private nonisolated static func recognize(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["de-DE", "en-US"]
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// Dreht nach der Aufnahmerichtung und begrenzt die lange Seite.
    private nonisolated static func upright(_ image: UIImage, side: CGFloat) -> UIImage {
        let scale = min(1, side / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    // MARK: Verwalten

    func update(_ document: TorqueDocument) {
        guard let mine = documents.first(where: { $0.id == document.id }) else { return }
        // Wer gerade bearbeitet, kennt neue Zusammenfassungen vielleicht noch nicht
        var new = document
        new.readings = mine.readings ?? document.readings
        guard new != mine else { return }
        try? write(new)
    }

    /// Speichert einen Zwischenstand oder das Ergebnis am Dokument. Der Suchindex bleibt, der Text ist derselbe.
    func keep(_ reading: DocumentReading, for id: UUID) {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return }
        var new = documents[i]
        var list = (new.readings ?? []).filter { $0.question != reading.question && $0.fingerprint == reading.fingerprint }
        // Die Zusammenfassung bleibt immer, von einzelnen Fragen nur die letzten vier
        while list.filter({ $0.question != nil }).count >= 4, let old = list.firstIndex(where: { $0.question != nil }) { list.remove(at: old) }
        new.readings = list + [reading]
        do { try LocalFiles.write(new, to: note(id)); saveFailed = false } catch { saveFailed = true }
        documents[i] = new
    }

    func delete(_ id: UUID) {
        guard remove(id) else { return }
        onDelete?(id)
    }

    func url(of document: TorqueDocument) -> URL { file(document.id) }
    /// false bei Einträgen, die per Sync kamen. Die Datei liegt dann auf dem anderen Gerät.
    func hasFile(_ document: TorqueDocument) -> Bool { FileManager.default.fileExists(atPath: file(document.id).path) }

    func passages(for query: String, in id: UUID?, limit: Int) -> [(document: TorqueDocument, text: String)] {
        for d in documents where !index.contains(d.id) && (id == nil || id == d.id) { index.add(d.id, title: d.title, text: d.text) }
        return index.search(query, in: id, limit: limit).compactMap { hit in documents.first { $0.id == hit.id }.map { ($0, hit.text) } }
    }

    /// Übernimmt die Liste vom Server. Text und Datei auf diesem Gerät bleiben.
    @discardableResult func apply(_ incoming: [SyncedDocument], deleting gone: Set<UUID>) -> Bool {
        var ok = true
        for s in incoming {
            var d = documents.first { $0.id == s.id } ?? TorqueDocument(id: s.id, title: s.title, file: file(s.id).lastPathComponent, pages: s.pages, text: "")
            d.title = s.title; d.added = s.added; d.pages = s.pages; d.findings = s.findings
            do { try write(d) } catch { ok = false }
        }
        for id in gone where documents.contains(where: { $0.id == id }) { ok = remove(id) && ok }
        return ok
    }

    private func write(_ document: TorqueDocument) throws {
        do { try LocalFiles.write(document, to: note(document.id)); saveFailed = false } catch { saveFailed = true; throw error }
        documents = (documents.filter { $0.id != document.id } + [document]).sorted { $0.added > $1.added }
        index.remove(document.id)
        revision += 1
    }

    private func remove(_ id: UUID) -> Bool {
        guard documents.contains(where: { $0.id == id }) else { return false }
        for url in [file(id), note(id)] {
            do { try FileManager.default.removeItem(at: url) } catch CocoaError.fileNoSuchFile {} catch { saveFailed = true; return false }
        }
        documents.removeAll { $0.id == id }
        index.remove(id)
        revision += 1
        return true
    }

    private func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".pdf") }
    private func note(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".json") }
}
