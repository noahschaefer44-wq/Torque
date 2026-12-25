import Observation
import UIKit
import WebKit

/// Kleines Alpine-Linux in einem Emulator (v86) innerhalb einer unsichtbar vernetzten Webansicht.
/// Es sieht nur den Ordner „Linux“ in der Dateien-App und das Internet, nichts sonst vom iPhone.
@Observable @MainActor final class LinuxBox: NSObject {
    enum State: Equatable { case off, starting, ready, failed(String) }
    private(set) var state = State.off
    struct Output: Sendable { var code: Int; var text: String; var refused = false }

    /// Programm, das gerade in der sichtbaren Shell läuft
    private(set) var running = false
    /// Es wartet auf eine Eingabe. `question` ist seine letzte Zeile.
    private(set) var waits = false
    private(set) var question = ""

    @ObservationIgnored private(set) var web: WKWebView?
    @ObservationIgnored private var waiting: [String: CheckedContinuation<Output, Error>] = [:]
    @ObservationIgnored private let assets = LinuxAssets()

    static var folder: URL {
        let url = URL.documentsDirectory.appending(path: "Linux", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func start() {
        guard state != .starting, state != .ready else { return }
        state = .starting
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "linux")
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(assets, forURLScheme: LinuxAssets.scheme)
        config.userContentController.add(Relay(owner: self), name: "linux")
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 360, height: 480), configuration: config)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.navigationDelegate = self
        web = view
        if let url = URL(string: "\(LinuxAssets.scheme)://app/index.html") { view.load(URLRequest(url: url)) }
    }

    /// Kurzer Handgriff neben der Shell des Nutzers, ohne Eingabe
    func ask(_ script: String) async throws -> Output { try await order("machine.ask(tag, script)", ["script": script]) }

    /// Startet eine Datei aus dem Ordner oder installiert („+paket“), sichtbar in der Shell. Der Nutzer kann tippen.
    func launch(_ what: [String]) async throws -> Output {
        defer { running = false; waits = false; question = "" }
        let out = try await withTaskCancellationHandler { try await order("machine.launch(tag, what)", ["what": what]) } onCancel: { Task { @MainActor in self.interrupt() } }
        if out.refused { throw Problem(out.text) }
        return out
    }
    func interrupt() { call("machine.stop()", [:]) }

    /// Legt eine Textdatei in den Ordner, ohne Umweg über Shell-Text.
    func store(_ name: String, _ text: String) async throws {
        try await ready()
        guard let web else { throw Problem("Linux ist nicht gestartet.") }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            web.callAsyncJavaScript("await machine.store(path, text)", arguments: ["path": name, "text": text], in: nil, in: .page) { result in
                switch result { case .success: c.resume(); case .failure: c.resume(throwing: Problem("\(name) ließ sich nicht ablegen.")) }
            }
        }
    }

    /// Programme im Ordner, neueste zuerst
    static func scripts() -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast }
        return all.filter { ["py", "sh"].contains($0.pathExtension.lowercased()) }.sorted { date($0) > date($1) }
    }
    static func names() -> [String] { ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []).map(\.lastPathComponent) }

    private func ready() async throws {
        if state != .ready {
            start()
            for _ in 0..<300 where state == .starting { try await Task.sleep(for: .milliseconds(100)) }
        }
        guard state == .ready else { throw Problem("Linux ist nicht gestartet.") }
    }
    private func order(_ js: String, _ args: [String: Any]) async throws -> Output {
        try await ready()
        try Task.checkCancellation()
        let tag = UUID().uuidString
        return try await withCheckedThrowingContinuation { c in
            waiting[tag] = c
            call(js, args.merging(["tag": tag]) { a, _ in a }) { [weak self] why in self?.waiting.removeValue(forKey: tag)?.resume(throwing: Problem("Linux hat nicht reagiert: \(why)")) }
        }
    }
    func type(_ text: String) { call("machine.type(text)", ["text": text]) }
    func pause() { if state == .ready { call("await machine.save(); machine.pause()", [:]) } }
    func resume() { if state == .ready { call("await machine.resume()", [:]) } }
    func hideKeyboard() { web?.endEditing(true) }

    // MARK: Bildröhre

    /// Schaltet die Röhre ein oder aus, mit Strich und Aufklappen.
    func show(_ on: Bool) { call("machine.tube.show(on)", ["on": on]) }
    /// Slimely kommt ins Bild und sagt etwas. Ohne Haltung geht er wieder.
    func watt(_ pose: String, _ text: String = "") { call("machine.tube.watt(pose, text)", ["pose": pose, "text": text]) }
    func tube(tint: SIMD3<Float>, hot: SIMD3<Float>, curve: Double, text: Int) {
        let size = [11, 14.667, 18.333][min(2, max(0, text))]
        call("machine.tube.look(a, b, c, size)", ["a": [tint.x, tint.y, tint.z].map(Double.init), "b": [hot.x, hot.y, hot.z].map(Double.init), "c": curve, "size": size])
    }

    private func call(_ js: String, _ args: [String: Any], failed: ((String) -> Void)? = nil) {
        web?.callAsyncJavaScript(js, arguments: args, in: nil, in: .page) { result in
            if case .failure(let error) = result { failed?(error.localizedDescription) }
        }
    }

    fileprivate func receive(_ body: Any) {
        guard let m = body as? [String: Any], let kind = m["kind"] as? String else { return }
        switch kind {
        case "page":
            let net = "\(LinuxAssets.scheme)://app/net?u="
            Task {
                let files = await withCheckedContinuation { c in Self.disk.async { c.resume(returning: Self.readFolder()) } }
                call("await machine.boot({files, net})", ["files": files.map { ["path": $0.0, "data": $0.1] }, "net": net]) { [weak self] _ in
                    if self?.state == .starting { self?.stopped("Linux konnte nicht starten.") }
                }
            }
        case "ready": state = .ready
        case "done":
            guard let tag = m["tag"] as? String, let c = waiting.removeValue(forKey: tag) else { return }
            c.resume(returning: Output(code: m["code"] as? Int ?? 1, text: m["text"] as? String ?? "", refused: m["refused"] as? Bool ?? false))
        case "run":
            running = true; waits = m["waits"] as? Bool ?? false
            question = waits ? (m["text"] as? String ?? "").trimmingCharacters(in: .whitespaces) : ""
        case "files":
            let changed = (m["changed"] as? [[String: String]] ?? []).compactMap { f in f["path"].flatMap { p in f["data"].map { (p, $0) } } }
            let gone = m["gone"] as? [String] ?? []
            Self.disk.async { Self.store(changed, gone) }
        default: break
        }
    }
    private func stopped(_ why: String) {
        state = .failed(why); running = false; waits = false
        let open = waiting; waiting = [:]
        for c in open.values { c.resume(throwing: Problem(why)) }
    }

    // MARK: Dateien

    /// Eine Schlange für Lesen und Schreiben, damit nie ein alter Stand gewinnt.
    private nonisolated static let disk = DispatchQueue(label: "torque.linux", qos: .utility)

    /// Lässt nur Pfade innerhalb des Ordners zu.
    private nonisolated static func safe(_ path: String, in root: URL) -> URL? {
        let parts = path.split(separator: "/")
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else { return nil }
        return root.appending(path: parts.joined(separator: "/"))
    }
    private nonisolated static var root: URL { URL.documentsDirectory.appending(path: "Linux", directoryHint: .isDirectory) }

    private nonisolated static func readFolder() -> [(String, String)] {
        let root = Self.root.resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { return [] }
        var out: [(String, String)] = [], total = 0
        for case let url as URL in walk {
            guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true, let size = v.fileSize, size < 20_000_000, total + size < 32_000_000,
                  let data = try? Data(contentsOf: url) else { continue }
            total += size
            let path = url.resolvingSymlinksInPath().path(percentEncoded: false)
            out.append((String(path.dropFirst(root.path(percentEncoded: false).count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")), data.base64EncodedString()))
        }
        return out
    }
    private nonisolated static func store(_ changed: [(String, String)], _ gone: [String]) {
        for (path, b64) in changed {
            guard let url = safe(path, in: root), let data = Data(base64Encoded: b64) else { continue }
            if (try? Data(contentsOf: url)) == data { continue }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        for path in gone { if let url = safe(path, in: root) { try? FileManager.default.removeItem(at: url) } }
    }

    /// Bricht den Haltekreis zwischen Webansicht und Besitzer.
    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var owner: LinuxBox?
        init(owner: LinuxBox) { self.owner = owner }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) { owner?.receive(message.body) }
    }
}

extension LinuxBox: WKNavigationDelegate {
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { stopped("iOS hat Linux beendet, vermutlich wegen Speichermangel. Deine gesicherten Dateien sind noch da.") }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { stopped("Linux konnte nicht starten: \(error.localizedDescription)") }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy { action.request.url?.scheme == LinuxAssets.scheme ? .allow : .cancel }
}

/// Liefert die mitgelieferten Dateien aus und reicht Netzanfragen des Linux weiter.
@MainActor final class LinuxAssets: NSObject, WKURLSchemeHandler {
    static let scheme = "torque-linux"
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral     // keine Cookies, kein Zwischenspeicher
        c.httpCookieStorage = nil; c.timeoutIntervalForRequest = 60
        return URLSession(configuration: c)
    }()

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let key = ObjectIdentifier(task), request = task.request
        tasks[key] = Task {
            let (status, type, data) = await answer(request)
            guard !Task.isCancelled, tasks[key] != nil, let url = request.url,
                  let head = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type, "Content-Length": "\(data.count)", "Access-Control-Allow-Origin": "*"]) else { return }
            tasks[key] = nil
            task.didReceive(head); task.didReceive(data); task.didFinish()
        }
    }
    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { tasks.removeValue(forKey: ObjectIdentifier(task))?.cancel() }

    private func answer(_ request: URLRequest) async -> (Int, String, Data) {
        guard let url = request.url else { return (400, "text/plain", Data()) }
        if url.path() == "/net" { return await forward(request, url) }
        let name = url.lastPathComponent
        guard let file = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "Linux") else { return (404, "text/plain", Data()) }
        let data = await Task.detached { (try? Data(contentsOf: file, options: .mappedIfSafe)) ?? Data() }.value
        let type = switch file.pathExtension { case "html": "text/html; charset=utf-8"; case "js": "text/javascript; charset=utf-8"; case "css": "text/css; charset=utf-8"; case "wasm": "application/wasm"; default: "application/octet-stream" }
        return (200, type, data)
    }
    private func forward(_ request: URLRequest, _ url: URL) async -> (Int, String, Data) {
        guard NetGate.shared.allowed else { return (503, "text/plain", Data()) }
        guard let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "u" })?.value,
              var target = URLComponents(string: raw), ["http", "https"].contains(target.scheme) else { return (400, "text/plain", Data()) }
        target.scheme = "https"          // iOS erlaubt nur verschlüsselte Verbindungen
        if target.port == 80 { target.port = nil }
        guard let goal = target.url else { return (400, "text/plain", Data()) }
        var out = URLRequest(url: goal)
        out.httpMethod = request.httpMethod; out.httpBody = request.httpBody
        if let t = request.value(forHTTPHeaderField: "Content-Type") { out.setValue(t, forHTTPHeaderField: "Content-Type") }
        guard let (data, response) = try? await session.data(for: out), let r = response as? HTTPURLResponse else { return (502, "text/plain", Data()) }
        return (r.statusCode, r.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream", data)
    }
}
