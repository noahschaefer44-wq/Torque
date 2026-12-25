import Foundation
import Observation
import TorqueCore
import UIKit
import WebKit

/// Kleine Werkzeuge, die Slimely baut. Jedes ist eine HTML-Datei und läuft ohne Netz in einem abgeschotteten WKWebView.
@Observable @MainActor final class Minis {
    static let shared = Minis()

    struct Version: Codable, Identifiable { var id = UUID(); var html: String; var note: String; var date = Date() }
    struct Mini: Codable, Identifiable {
        var id = UUID()
        var title: String
        var versions: [Version]           // älteste zuerst
        var shown: Int                    // welche Fassung läuft
        var data: [String: String] = [:]  // eigener Speicher des Minis, bleibt auf dem iPhone
        var used = Date()
        var html: String { versions.indices.contains(shown) ? versions[shown].html : versions.last?.html ?? "" }
    }
    static let examples: [(file: String, title: String, note: String)] = [
        ("mini-aufteilen", "Kosten aufteilen", "Ein Betrag, mehrere Parteien, aufs Cent genau"),
        ("mini-kopfrechnen", "Kopfrechnen", "60 Sekunden, wird langsam schwerer"),
        ("mini-intervalle", "Intervalle", "Belastung und Pause mit Zifferblatt"),
    ]

    private(set) var minis: [Mini] = []       // zuletzt benutzt zuerst
    private(set) var building = false
    private(set) var written = 0              // Zeichen, die schon da sind
    var problem: String?

    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var saving: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let folder = LocalFiles.folder("Minis")
    private var brain: Brain { Conductor.shared.brain }

    private init() { load(); LocalFiles.whenUnlocked { [weak self] in self?.load() } }
    private func load() {
        guard !loaded, let all = LocalFiles.readAll(Mini.self, in: folder) else { return }
        minis = all.filter { !$0.versions.isEmpty }.sorted { $0.used > $1.used }
        loaded = true
    }
    private func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".json") }
    private func write(_ m: Mini) {
        do { try LocalFiles.write(m, to: file(m.id)) } catch { problem = "Das Mini ließ sich nicht sichern: \(error.localizedDescription)" }
    }
    private func change(_ id: UUID, _ edit: (inout Mini) -> Void) {
        guard let i = minis.firstIndex(where: { $0.id == id }) else { return }
        edit(&minis[i])
        write(minis[i])
    }

    /// Wer bauen würde. nil: nur eine KI auf dem iPhone.
    var builder: CloudKind? { CloudDesk.kind(brain) }

    // MARK: Bauen

    func build(_ wish: String, done: @escaping @MainActor (Mini) -> Void) {
        work(note: wish, order: MiniPage.order(wish)) { [self] html in
            let title = MiniPage.title(html)
            let m = Mini(title: title.isEmpty ? String(wish.prefix(30)) : title, versions: [Version(html: html, note: String(wish.prefix(200)))], shown: 0)
            minis.insert(m, at: 0); write(m)
            done(m)
        }
    }
    func improve(_ m: Mini, wish: String) {
        work(note: wish, order: MiniPage.order(wish, html: m.html)) { [self] in add($0, to: m.id, note: wish) }
    }
    /// `failure` ist die Meldung aus der Konsole, die der Nutzer vorher gesehen hat.
    func repair(_ m: Mini, failure: String) {
        work(note: "Fehler behoben", order: MiniPage.order("", html: m.html, failure: failure)) { [self] in add($0, to: m.id, note: "Fehler behoben") }
    }
    private func add(_ html: String, to id: UUID, note: String) {
        change(id) { m in
            m.versions.append(Version(html: html, note: String(note.prefix(200))))
            if m.versions.count > 20 { m.versions.removeFirst(m.versions.count - 20) }
            m.shown = m.versions.count - 1
            let title = MiniPage.title(html)
            if !title.isEmpty { m.title = title }
        }
    }

    private func work(note: String, order: String, finish: @escaping @MainActor (String) -> Void) {
        job?.cancel()
        problem = nil; building = true; written = 0
        job = Task { @MainActor in
            KeepAwake.set("minis", true)
            do {
                let html = try await page(order)
                try Task.checkCancellation()
                finish(html)
            } catch {
                if !(error is CancellationError), !Task.isCancelled { problem = error.localizedDescription }
            }
            if !Task.isCancelled { building = false; KeepAwake.set("minis", false) }
        }
    }
    func stop() { job?.cancel(); job = nil; building = false; KeepAwake.set("minis", false) }

    private func page(_ order: String) async throws -> String {
        let cloud = builder
        var turns = [ChatTurn(role: .user, text: order)]
        for attempt in 0..<2 {
            let out: String
            if let cloud {
                let count: @Sendable (String) -> Void = { text in let n = text.count; Task { @MainActor in Minis.shared.written = n } }
                out = try await CloudDesk.ask(cloud, brain: brain, system: MiniPage.system(small: false), turns: turns, maxTokens: 12_000, onText: count)
            } else {
                guard order.count < 6000 else { throw Problem("Dieses Mini ist für die KI auf dem iPhone zu groß. Zum Ändern brauchst du Netz und Gemini.") }
                out = try await brain.finish(BrainRequest(task: .code, system: MiniPage.system(small: true), messages: turns, maxTokens: 2600, personal: true))
            }
            try Task.checkCancellation()
            do {
                let html = try MiniPage.extract(out), bad = MiniPage.problems(html)
                // Was im Käfig nicht geht, kommt einmal zurück. Danach läuft es trotzdem, nur eben ohne diesen Teil.
                if bad.isEmpty || attempt == 1 { return html }
                guard cloud != nil else { return html }
                turns.append(ChatTurn(role: .assistant, text: html))
                turns.append(ChatTurn(role: .user, text: "Das geht hier nicht: \(bad.joined(separator: " ")) Gib die ganze Datei neu aus."))
            } catch {
                guard attempt == 0, cloud != nil else { throw error }
                turns.append(ChatTurn(role: .user, text: "\(error.localizedDescription) Gib nur die ganze Datei aus, kürzer."))
            }
        }
        throw Problem("Daraus wurde kein Mini.")
    }

    // MARK: Benutzen

    func open(example name: String) -> Mini? {
        guard let e = Self.examples.first(where: { $0.file == name }) else { return nil }
        if let known = minis.first(where: { $0.title == e.title && $0.versions.first?.note == "Beispiel" }) { return known }
        guard let url = Bundle.main.url(forResource: e.file, withExtension: "html", subdirectory: "Linux"), let html = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let m = Mini(title: e.title, versions: [Version(html: html, note: "Beispiel")], shown: 0)
        minis.insert(m, at: 0); write(m)
        return m
    }
    func touch(_ id: UUID) { change(id) { $0.used = Date() } }
    func show(_ index: Int, of id: UUID) { change(id) { if $0.versions.indices.contains(index) { $0.shown = index } } }
    func rename(_ id: UUID, _ title: String) { let t = title.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty { change(id) { $0.title = String(t.prefix(40)) } } }
    func clearData(_ id: UUID) { change(id) { $0.data = [:] } }
    func delete(_ id: UUID) { saving.removeValue(forKey: id)?.cancel(); minis.removeAll { $0.id == id }; try? FileManager.default.removeItem(at: file(id)) }

    /// Speicherwunsch aus dem Mini. Geschrieben wird gesammelt, damit ein Regler nicht hundertmal schreibt.
    func store(_ value: String?, for key: String, in id: UUID) -> Bool {
        guard let i = minis.firstIndex(where: { $0.id == id }), let new = MiniPage.store(value, for: key, in: minis[i].data) else { return false }
        minis[i].data = new
        saving[id]?.cancel()
        saving[id] = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let m = minis.first(where: { $0.id == id }) else { return }
            write(m); saving[id] = nil
        }
        return true
    }
    func flush(_ id: UUID) { guard saving.removeValue(forKey: id) != nil, let m = minis.first(where: { $0.id == id }) else { return }; write(m) }
}

/// Der Käfig: flüchtiger Webspeicher, kein Netz, keine Navigation, keine Fenster, keine Geräte.
@MainActor final class MiniCage: NSObject, WKNavigationDelegate, WKUIDelegate {
    private static let base = URL(string: "torque-mini://mini/")!
    let web: WKWebView
    private let id: UUID
    private let onError: (String) -> Void
    private var loading = false

    static func rules() async -> WKContentRuleList? {
        let list = ["^https?://", "^wss?://", "^ftp://", "^file://"].map { ["trigger": ["url-filter": $0], "action": ["type": "block"]] }
        guard let data = try? JSONSerialization.data(withJSONObject: list) else { return nil }
        return try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "torque.minis", encodedContentRuleList: String(decoding: data, as: UTF8.self))
    }

    /// Ohne Sperrliste startet kein Mini, deshalb wird sie hereingereicht.
    init(id: UUID, rules: WKContentRuleList, onError: @escaping (String) -> Void) {
        self.id = id; self.onError = onError
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.allowsInlineMediaPlayback = true
        config.dataDetectorTypes = []
        config.userContentController.add(rules)
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        config.userContentController.add(Relay(owner: self), name: "mini")
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.allowsLinkPreview = false
        web.allowsBackForwardNavigationGestures = false
    }
    func load(_ mini: Minis.Mini) {
        func text(_ name: String, _ end: String) -> String { Bundle.main.url(forResource: name, withExtension: end, subdirectory: "Linux").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "" }
        let bridge = text("mini", "js")
        guard !bridge.isEmpty else { onError("Die Brücke fehlt in der App."); return }
        loading = true
        web.loadHTMLString(MiniPage.wrapped(mini.html, bridge: bridge, style: text("mini", "css"), data: mini.data), baseURL: Self.base)
    }
    func close() { web.stopLoading(); web.configuration.userContentController.removeAllScriptMessageHandlers(); Minis.shared.flush(id) }

    fileprivate func receive(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let m = message.body as? [String: Any], let kind = m["kind"] as? String else { return }
        switch kind {
        case "store":
            guard let key = m["key"] as? String else { return }
            if !Minis.shared.store(m["value"] as? String, for: key, in: id) { onError("Der Speicher des Minis ist voll.") }
        case "tap": UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.8)
        case "error":
            let line = (m["line"] as? NSNumber)?.intValue ?? 0, text = String((m["text"] as? String ?? "").prefix(400))
            onError(line > 0 ? "\(text) (Zeile \(line))" : text)
        case "ready": if m["empty"] as? Bool == true { onError("Das Mini zeigt nichts an.") }
        default: break
        }
    }
    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var owner: MiniCage?
        init(owner: MiniCage) { self.owner = owner }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) { owner?.receive(message) }
    }

    /// Nur die eigene Seite, genau einmal je Laden. Sonst trüge ein Seitenwechsel Eingaben in der Adresse nach draußen.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard loading, action.targetFrame?.isMainFrame == true, action.request.url == Self.base else {
            // Sprungmarken innerhalb der Seite sind harmlos
            if action.targetFrame?.isMainFrame == true, let u = action.request.url?.absoluteString, u.hasPrefix(Self.base.absoluteString + "#") { return .allow }
            return .cancel
        }
        loading = false
        return .allow
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onError("Das Mini hat zu viel Speicher gebraucht und wurde beendet.") }
}
