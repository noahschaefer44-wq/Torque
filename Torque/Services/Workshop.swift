import Foundation
import Observation
import PDFKit
import TorqueCore
import UIKit
import WebKit

/// Baut Word, Excel, PowerPoint und PDF. Die KI liefert nur den Inhalt als JSON, die Datei schreibt die App selbst.
@Observable @MainActor final class Workshop {
    static let shared = Workshop()

    struct Item: Codable, Identifiable {
        var id = UUID()
        var title: String
        var kind: OfficeKind
        var file: String               // Name im Ordner Werkstatt
        var made = Date()
        var plan: OfficePlan?          // fehlt bei ausgefüllten Vorlagen
        var tone = OfficeTone.ink
    }
    struct Template: Codable, Identifiable, Hashable { var id = UUID(); var name: String; var kind: OfficeKind; var used = Date() }
    /// Vorlage, die gerade ausgefüllt wird
    struct Filling: Identifiable { var id: UUID; var name: String; var kind: OfficeKind; var fields: [OfficeField]; var values: [String: String] = [:] }

    private(set) var items: [Item] = []
    private(set) var templates: [Template] = []
    private(set) var step: String?             // was gerade geschieht
    var problem: String?
    var filling: Filling?
    var busy: Bool { step != nil }

    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private let store = LocalFiles.folder("Workshop")
    private var brain: Brain { Conductor.shared.brain }

    /// Sichtbar in der Dateien-App unter Timely
    nonisolated static var folder: URL {
        let url = URL.documentsDirectory.appending(path: "Werkstatt", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private init() { load(); LocalFiles.whenUnlocked { [weak self] in self?.load() } }

    private func load() {
        guard !loaded else { return }
        switch LocalFiles.read([Item].self, at: store.appending(path: "items.json")) { case .value(let v): items = v; case .missing: break; case .locked: return }
        if case .value(let v) = LocalFiles.read([Template].self, at: store.appending(path: "templates.json")) { templates = v }
        loaded = true
    }
    private func save() {
        guard loaded else { return }
        do {
            try LocalFiles.write(items, to: store.appending(path: "items.json"))
            try LocalFiles.write(templates, to: store.appending(path: "templates.json"))
        } catch { problem = "Die Liste ließ sich nicht sichern: \(error.localizedDescription)" }
    }

    func url(of item: Item) -> URL { Self.folder.appending(path: item.file) }
    func exists(_ item: Item) -> Bool { FileManager.default.fileExists(atPath: url(of: item).path) }

    func stop() { job?.cancel(); job = nil; step = nil; KeepAwake.set("workshop", false) }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        job?.cancel()
        problem = nil
        let task = Task { @MainActor in
            KeepAwake.set("workshop", true)
            do { try await work() } catch {
                if !(error is CancellationError), !Task.isCancelled { problem = error.localizedDescription }
            }
            // Ein neuer Auftrag hat schon seinen eigenen Zustand
            if !Task.isCancelled { step = nil; KeepAwake.set("workshop", false) }
        }
        job = task
    }

    // MARK: Neu erstellen

    /// `material` sind eigene Texte, etwa ein Dokument. Sie gehen nur mit Freigabe in eine Cloud.
    func make(_ kind: OfficeKind, wish: String, material: String, tone: OfficeTone, done: @escaping @MainActor (Item) -> Void) {
        step = "Slimely plant den Inhalt"
        run { [self] in
            let plan = try await self.plan(kind, order: "Auftrag: \(wish)" + fenced(material, kind))
            step = "Datei wird gebaut"
            let item = try await write(Item(title: plan.title, kind: kind, file: "", plan: plan, tone: tone), plan: plan)
            done(item)
        }
    }
    func improve(_ item: Item, wish: String, done: @escaping @MainActor (Item) -> Void) {
        guard let old = item.plan else { return }
        step = "Slimely überarbeitet den Inhalt"
        run { [self] in
            let new = try await self.plan(item.kind, order: "Das ist der bisherige Inhalt:\n\(try Self.json(old))\n\nÄndere: \(wish)\nLass alles andere, wie es ist, und gib das ganze JSON aus.")
            step = "Datei wird gebaut"
            // Die alte Fassung bleibt liegen, nichts geht verloren
            let made = try await write(Item(title: new.title, kind: item.kind, file: "", plan: new, tone: item.tone), plan: new)
            done(made)
        }
    }
    /// Andere Farbe oder anderes Format, ohne KI
    func rebuild(_ item: Item, tone: OfficeTone, kind: OfficeKind? = nil, done: @escaping @MainActor (Item) -> Void) {
        guard let plan = item.plan else { return }
        step = "Datei wird gebaut"
        run { [self] in done(try await write(Item(title: item.title, kind: kind ?? item.kind, file: "", plan: plan, tone: tone), plan: plan)) }
    }
    /// Fertiger Inhalt, etwa ein Recherchebericht
    func export(_ plan: TextPlan, as kind: OfficeKind, tone: OfficeTone = .ink) async throws -> Item {
        try await write(Item(title: plan.title, kind: kind, file: "", plan: .text(plan), tone: tone), plan: .text(plan))
    }

    private func fenced(_ material: String, _ kind: OfficeKind) -> String {
        guard !material.isEmpty else { return "" }
        let room = CloudDesk.room(brain, task: .plan, personal: true)
        return "\n\n" + Untrusted.fenced(String(material.prefix(room.characters)), tag: "material")
    }

    private func plan(_ kind: OfficeKind, order: String) async throws -> OfficePlan {
        let room = CloudDesk.room(brain, task: .plan, personal: true)
        var turns = [ChatTurn(role: .user, text: order)]
        for attempt in 0..<2 {
            let out = try await brain.finish(BrainRequest(task: .plan, system: OfficePlan.system(kind), messages: turns, maxTokens: room.tokens, personal: true))
            try Task.checkCancellation()
            do { return try OfficePlan.parse(out, kind: kind) } catch {
                guard attempt == 0 else { throw Problem("Der Plan der KI ist nicht brauchbar: \(error.localizedDescription) Beschreib es kleiner oder nimm ein stärkeres Modell.") }
                step = "Slimely bessert den Plan aus"
                // Kleine Modelle haben für beide Fassungen keinen Platz
                if room.cloud { turns.append(ChatTurn(role: .assistant, text: String(out.prefix(12_000)))) }
                turns.append(ChatTurn(role: .user, text: "Das ging nicht: \(error.localizedDescription) Gib das ganze JSON noch einmal aus, richtig und vollständig."))
            }
        }
        throw Problem("Daraus wurde keine Datei.")
    }

    private func write(_ draft: Item, plan: OfficePlan) async throws -> Item {
        let tone = draft.tone, kind = draft.kind
        let data: Data
        switch (plan, kind) {
        case (.text(let p), .pdf): data = try await PDFPress().press(OfficeHTML.page(p, tone: tone), title: p.title)
        case (.text(let p), .word): data = await Task.detached { OfficeWord.file(p, tone: tone) }.value
        case (.sheet(let p), .excel): data = try await Task.detached { try OfficeExcel.file(p, tone: tone) }.value
        case (.slides(let p), .powerpoint): data = await Task.detached { OfficeSlides.file(p, tone: tone) }.value
        default: throw Problem("Aus diesem Inhalt lässt sich kein \(kind.title) machen.")
        }
        try Task.checkCancellation()
        return try keep(draft, data)
    }

    private func keep(_ draft: Item, _ data: Data) throws -> Item {
        guard loaded else { throw Problem("Entsperr das iPhone einmal, dann kann ich speichern.") }
        var item = draft
        let base = OfficePlan.fileName(item.title), end = item.kind.fileExtension
        var name = "\(base).\(end)", n = 2
        while FileManager.default.fileExists(atPath: Self.folder.appending(path: name).path) { name = "\(base) \(n).\(end)"; n += 1 }
        try LocalFiles.write(data: data, to: Self.folder.appending(path: name))
        item.file = name
        items.insert(item, at: 0)
        save()
        return item
    }

    func delete(_ item: Item) {
        do { if exists(item) { try FileManager.default.trashItem(at: url(of: item), resultingItemURL: nil) } } catch {
            // Ohne Papierkorb bleibt die Datei in der Dateien-App, nur der Eintrag geht
        }
        items.removeAll { $0.id == item.id }
        save()
    }

    // MARK: Vorlagen

    func add(template url: URL) {
        problem = nil
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            guard let kind = OfficeKind(fileExtension: url.pathExtension), kind != .pdf else { throw OfficeError.notOffice }
            let data = try Data(contentsOf: url), fields = try OfficeTemplate.fields(in: data, kind: kind)
            guard !fields.isEmpty else { throw Problem("In dieser Datei finde ich nichts zum Ausfüllen. Setz Platzhalter wie {{Name}} an die Stellen, oder nimm eine Tabelle mit leeren Zellen.") }
            let t = Template(name: url.deletingPathExtension().lastPathComponent, kind: kind)
            try LocalFiles.write(data: data, to: source(t))
            templates.insert(t, at: 0); save()
            filling = Filling(id: t.id, name: t.name, kind: kind, fields: fields)
        } catch { problem = error.localizedDescription }
    }
    func open(_ t: Template) {
        problem = nil
        do {
            let fields = try OfficeTemplate.fields(in: Data(contentsOf: source(t)), kind: t.kind)
            filling = Filling(id: t.id, name: t.name, kind: t.kind, fields: fields)
            if let i = templates.firstIndex(where: { $0.id == t.id }) { templates[i].used = Date(); save() }
        } catch { problem = error.localizedDescription }
    }
    func remove(_ t: Template) { try? FileManager.default.removeItem(at: source(t)); templates.removeAll { $0.id == t.id }; save() }
    private func source(_ t: Template) -> URL { store.appending(path: "\(t.id.uuidString).\(t.kind.fileExtension)") }

    /// Slimely schlägt Werte vor. Was der Nutzer schon eingetragen hat, bleibt.
    func suggest(from notes: String) {
        guard let f = filling else { return }
        step = "Slimely füllt aus"
        run { [self] in
            let room = CloudDesk.room(brain, task: .plan, personal: true), size = room.cloud ? 120 : 25
            let open = f.fields.filter { (f.values[$0.id] ?? "").isEmpty }
            var found = 0
            for start in stride(from: 0, to: open.count, by: size) {
                try Task.checkCancellation()
                let part = Array(open[start..<min(open.count, start + size)])
                if open.count > size { step = "Slimely füllt aus, Feld \(start + 1) bis \(start + part.count) von \(open.count)" }
                let known = f.values.isEmpty ? "" : "\nSchon ausgefüllt: " + f.fields.compactMap { x in (f.values[x.id] ?? "").isEmpty ? nil : "\(x.label): \(f.values[x.id] ?? "")" }.prefix(12).joined(separator: "; ")
                let prompt = "Vorlage: \(f.name)\nFelder:\n\(OfficeTemplate.list(part))\(known)\n\n" + Untrusted.fenced(String(notes.prefix(room.characters)), tag: "material")
                let out = try await brain.finish(BrainRequest(task: .plan, system: OfficeTemplate.system, messages: [ChatTurn(role: .user, text: prompt)], maxTokens: room.tokens, personal: true))
                let new = OfficeTemplate.values(from: out, fields: part)
                guard filling?.id == f.id else { return }
                for (k, v) in new where (filling?.values[k] ?? "").isEmpty { filling?.values[k] = v; found += 1 }
            }
            if found == 0 { throw Problem("Aus den Angaben konnte ich nichts zuordnen. Schreib dazu, was in welches Feld gehört.") }
        }
    }
    func fill(done: @escaping @MainActor (Item) -> Void) {
        guard let f = filling else { return }
        step = "Datei wird ausgefüllt"
        run { [self] in
            let t = Template(id: f.id, name: f.name, kind: f.kind), from = source(t), values = f.values
            let data = try await Task.detached { try OfficeTemplate.fill(Data(contentsOf: from), kind: f.kind, values: values) }.value
            let day = Date().formatted(.dateTime.locale(.de).day().month(.twoDigits).year())
            let item = try keep(Item(title: "\(f.name) \(day)", kind: f.kind, file: ""), data)
            filling = nil
            done(item)
        }
    }

    private static func json(_ plan: OfficePlan) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = switch plan {
        case .text(let p): try encoder.encode(p)
        case .sheet(let p): try encoder.encode(p)
        case .slides(let p): try encoder.encode(p)
        }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Druckt HTML über WebKit in ein PDF, mit Seitenumbrüchen und Fußzeile.
@MainActor final class PDFPress: NSObject, WKNavigationDelegate {
    private var waiting: CheckedContinuation<Void, Error>?

    private final class Sheets: UIPrintPageRenderer {
        let title: String
        init(title: String) { self.title = title; super.init(); footerHeight = 28 }
        // A4 in Punkten, 25 mm Rand
        override var paperRect: CGRect { CGRect(x: 0, y: 0, width: 595.2, height: 841.8) }
        override var printableRect: CGRect { CGRect(x: 70.9, y: 70.9, width: 453.4, height: 714) }
        override func drawFooterForPage(at index: Int, in rect: CGRect) {
            let font = UIFont(name: "TrebuchetMS", size: 8) ?? .systemFont(ofSize: 8)
            let look: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(white: 0.35, alpha: 1)]
            let number = NSAttributedString(string: "\(index + 1)", attributes: look), y = rect.maxY - 10
            NSAttributedString(string: title, attributes: look).draw(with: CGRect(x: rect.minX, y: y, width: rect.width - 40, height: 12), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            number.draw(at: CGPoint(x: rect.maxX - number.size().width, y: y))
        }
    }

    func press(_ html: String, title: String) async throws -> Data {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 595, height: 842), configuration: config)
        web.navigationDelegate = self
        web.isUserInteractionEnabled = false
        web.accessibilityElementsHidden = true
        // Außerhalb eines Fensters liefert WebKit manchmal leere Seiten, deshalb liegt die Ansicht kurz unter allem anderen
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        window?.insertSubview(web, at: 0)
        defer { web.navigationDelegate = nil; web.removeFromSuperview() }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            waiting = c
            web.loadHTMLString(html, baseURL: nil)
        }
        try await Task.sleep(for: .milliseconds(150))
        let sheets = Sheets(title: title)
        sheets.addPrintFormatter(web.viewPrintFormatter(), startingAtPageAt: 0)
        let out = NSMutableData()
        UIGraphicsBeginPDFContextToData(out, sheets.paperRect, [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "Timely"])
        let count = sheets.numberOfPages
        sheets.prepare(forDrawingPages: NSRange(location: 0, length: count))
        for i in 0..<count { UIGraphicsBeginPDFPage(); sheets.drawPage(at: i, in: UIGraphicsGetPDFContextBounds()) }
        UIGraphicsEndPDFContext()
        // Lieber ein Fehler als ein leeres Blatt
        guard count > 0, let made = PDFDocument(data: out as Data), (made.string ?? "").contains(where: \.isLetter) else { throw Problem("Das PDF ist leer geblieben. Versuch es noch einmal oder nimm Word.") }
        return out as Data
    }
    private func finish(_ result: Result<Void, Error>) { waiting?.resume(with: result); waiting = nil }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(.failure(Problem("iOS hat den Druck abgebrochen, vermutlich fehlte Speicher."))) }
}
