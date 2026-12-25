import Foundation
import Observation
import TorqueCore

struct Watcher: Codable, Identifiable, Hashable, Sendable {
    struct Point: Codable, Hashable, Sendable { var date: Date; var text: String; var cents: Int?; var told: Bool }
    static func == (a: Watcher, b: Watcher) -> Bool { a.id == b.id && a.title == b.title && a.url == b.url && a.kind == b.kind && a.everyHours == b.everyHours && a.percent == b.percent && a.paused == b.paused
        && a.checked == b.checked && a.next == b.next && a.problem == b.problem && a.points == b.points }
    func hash(into h: inout Hasher) { h.combine(id) }

    var id = UUID(); var title: String; var url: String; var kind: WatchKind
    var everyHours = 6; var percent = 1.0; var paused = false
    var reported: WatchSight?        // zuletzt gemeldeter Stand, damit kleine Schritte sich nicht verstecken
    var latest: PagePrice?
    var checked: Date?; var next = Date(); var fails = 0
    var problem: String?
    var points: [Point] = []         // neueste zuerst
}

/// Seitenwächter. Lesen, vergleichen, melden, alles ohne KI. Was auf der Seite steht, ist nur Information.
@Observable @MainActor final class Watchers {
    static let most = 20
    private(set) var list: [Watcher] = []
    private(set) var isLoaded = false
    private(set) var checking: UUID?

    @ObservationIgnored private let file = LocalFiles.folder("Watchers").appending(path: "waechter.json")
    @ObservationIgnored private var robots: [String: (rules: RobotRules, date: Date)] = [:]
    @ObservationIgnored private var job: Task<Void, Never>?

    init() {
        load()
        LocalFiles.whenUnlocked { [weak self] in self?.load() }
    }
    private func load() {
        guard !isLoaded else { return }
        switch LocalFiles.read([Watcher].self, at: file) { case .locked: return; case .missing: break; case .value(let v): list = v }
        isLoaded = true
    }
    private func keep() { if isLoaded { try? LocalFiles.write(list, to: file) } }

    // MARK: Verwalten

    /// `first`: Stand aus der Probe. Damit zählt sie als erster Blick, und die Seite wird nicht gleich noch einmal geladen.
    func save(_ watcher: Watcher, first: WatchSight? = nil) {
        guard isLoaded else { return }
        var w = watcher
        w.everyHours = max(1, w.everyHours)
        if let i = list.firstIndex(where: { $0.id == w.id }) {
            let old = list[i]
            if old.url != w.url || old.kind != w.kind { w.reported = nil; w.latest = nil; w.points = [] }
            if old.paused, !w.paused { w.fails = 0; w.problem = nil }
            // Auch nach dem Bearbeiten bleibt eine Stunde Abstand
            w.next = max(.now, (w.checked ?? .distantPast).addingTimeInterval(Double(w.everyHours) * 3600))
            list[i] = w
        } else if list.count < Self.most {
            if let first {
                w.checked = .now; w.next = Date.now.addingTimeInterval(Double(w.everyHours) * 3600); w.latest = first.price
                // Ein schon erreichter Wunschpreis soll beim nächsten Blick gemeldet werden
                if case .price(below: .some(let goal)) = w.kind, let p = first.price, p.cents <= goal {} else { w.reported = first }
                w.points = [.init(date: .now, text: first.price?.text ?? "Beobachtung beginnt.", cents: first.price?.cents, told: false)]
            }
            list.insert(w, at: 0)
        }
        keep()
    }
    func delete(_ id: UUID) { list.removeAll { $0.id == id }; keep(); Task { await Signals.shared.withdraw("watch.\(id.uuidString)") } }
    func mayCheck(_ w: Watcher) -> Bool { w.checked.map { Date.now.timeIntervalSince($0) >= 3600 } ?? true }

    // MARK: Nachsehen

    /// Sieht nach allen, die dran sind. Im Hintergrund nur wenige, iOS gibt dort etwa 30 Sekunden.
    func runDue(most: Int = .max) async {
        if let job { return await job.value }
        let task = Task { [weak self] in
            guard let self else { return }
            let now = Date.now, due = self.list.filter { !$0.paused && $0.next <= now }.sorted { $0.next < $1.next }.prefix(most)
            for w in due {
                guard !Task.isCancelled, NetGate.shared.allowed else { return }
                await self.check(w.id)
            }
        }
        job = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        job = nil
    }

    func check(_ id: UUID) async {
        guard checking == nil, let w = list.first(where: { $0.id == id }) else { return }
        checking = id
        defer { checking = nil }
        do {
            let page = try await PageFetch.page(w.url, rules: rules)
            try Task.checkCancellation()
            let sight = Self.sight(page, kind: w.kind)
            guard let i = list.firstIndex(where: { $0.id == id }), list[i].url == w.url, list[i].kind == w.kind else { return }
            if case .price = w.kind, sight.price == nil { return settle(i, .unreadable, "Auf der Seite steht gerade kein Preis, den ich lesen kann.") }
            list[i].checked = .now; list[i].fails = 0; list[i].problem = nil
            list[i].next = Date.now.addingTimeInterval(WatchLogic.wait(.fine, everyHours: w.everyHours, fails: 0).seconds)
            let before = list[i].latest
            list[i].latest = sight.price
            if let news = WatchLogic.news(w.kind, old: w.reported, new: sight, percent: w.percent) {
                list[i].reported = sight
                let told = await Signals.shared.post("watch.\(id.uuidString).\(Int(Date.now.timeIntervalSince1970))", title: w.title, body: news, rank: .soon, info: ["kind": "watch", "id": id.uuidString])
                if let k = list.firstIndex(where: { $0.id == id }) { note(k, news, sight.price?.cents, told) }
            } else {
                // Unter dem Wunschpreis zählt der letzte Stand, damit ein erneutes Fallen auffällt
                if w.reported == nil { list[i].reported = sight } else if case .price(below: .some) = w.kind { list[i].reported = sight }
                if let p = sight.price, p != before || list[i].points.isEmpty { note(i, p.text, p.cents, false) } else if list[i].points.isEmpty { note(i, "Beobachtung beginnt.", nil, false) }
            }
            keep()
        } catch {
            if error is CancellationError || Task.isCancelled { return }
            guard let i = list.firstIndex(where: { $0.id == id }) else { return }
            let failure = error as? PageFetch.Failure
            settle(i, failure?.outcome ?? .network, failure?.errorDescription ?? error.localizedDescription)
        }
    }
    private func note(_ i: Int, _ text: String, _ cents: Int?, _ told: Bool) {
        list[i].points.insert(.init(date: .now, text: text, cents: cents, told: told), at: 0)
        list[i].points = Array(list[i].points.prefix(60))
    }
    private func settle(_ i: Int, _ outcome: WatchLogic.Outcome, _ text: String) {
        // Kein Netz ist kein Fehler der Seite
        if outcome != .network { list[i].fails += 1; list[i].checked = .now }
        let wait = WatchLogic.wait(outcome, everyHours: list[i].everyHours, fails: list[i].fails)
        list[i].next = Date.now.addingTimeInterval(wait.seconds)
        list[i].problem = wait.stop ? text + " Der Wächter macht Pause." : text
        if wait.stop { list[i].paused = true }
        keep()
    }

    /// Probelauf beim Anlegen, damit man sieht, was der Wächter sieht.
    func preview(_ address: String, kind: WatchKind) async throws -> (title: String, url: String, sight: WatchSight) {
        let page = try await PageFetch.page(address, rules: rules)
        return (page.title, page.url, Self.sight(page, kind: kind))
    }
    private static func sight(_ page: PageFetch.Page, kind: WatchKind) -> WatchSight {
        switch kind {
        case .price: WatchSight(price: PriceFinder.find(html: page.html, text: page.text))
        case .phrase(let p): WatchSight(found: PageText.contains(p, in: page.text))
        case .page: WatchSight(lines: PageText.lines(page.text))
        }
    }

    private func rules(for url: URL) async throws -> RobotRules {
        let host = url.host ?? ""
        if let known = robots[host], Date.now.timeIntervalSince(known.date) < 86_400 { return known.rules }
        guard let address = URL(string: "https://\(host)\(url.port.map { ":\($0)" } ?? "")/robots.txt") else { return .open }
        let r = try await PageFetch.load(address, accept: "text/plain")
        // RFC 9309: Fehlt die Datei, ist alles erlaubt. Streikt der Server, wird gewartet.
        if r.status == 429 || r.status >= 500 { throw PageFetch.Failure(outcome: .server, status: r.status) }
        let found = (200..<300).contains(r.status) ? RobotRules(String(decoding: r.body, as: UTF8.self), agent: "Timely") : .open
        robots[host] = (found, .now)
        return found
    }
}

/// Lädt Seiten über dieselbe Prüfung wie `WebPage`: nur https, nie ins eigene Netz, jede Weiterleitung neu geprüft.
@MainActor enum PageFetch {
    struct Page { var title: String; var url: String; var html: String; var text: String }
    struct Answer { var status: Int; var body: Data; var type: String; var retry: Int?; var url: URL }
    struct Failure: LocalizedError {
        var outcome: WatchLogic.Outcome; var status = 0
        var errorDescription: String? {
            switch outcome {
            case .robots: "Diese Seite möchte nicht automatisch gelesen werden."
            case .refused: "Die Seite lässt mich nicht rein (Fehler \(status))."
            case .limited: "Der Seite war das zu oft. Ich warte länger."
            case .gone: "Unter dieser Adresse liegt nichts mehr."
            case .server: "Die Seite hat gerade eine Störung."
            case .unreadable: "Dort liegt keine lesbare Webseite."
            case .network, .fine: "Die Seite ist gerade nicht erreichbar."
            }
        }
    }

    static func page(_ address: String, rules: @escaping @MainActor (URL) async throws -> RobotRules) async throws -> Page {
        let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = try WebPage.checked(typed.lowercased().hasPrefix("http") ? typed : "https://" + typed)
        let r = try await load(url, accept: "text/html, text/plain;q=0.9") { target in
            let query = target.query(percentEncoded: true).map { "?" + $0 } ?? ""
            guard try await rules(target).allows(target.path(percentEncoded: true) + query) else { throw Failure(outcome: .robots) }
        }
        switch r.status {
        case 200..<300: break
        case 401, 402, 403, 451: throw Failure(outcome: .refused, status: r.status)
        case 404, 410: throw Failure(outcome: .gone, status: r.status)
        case 429: throw Failure(outcome: .limited(retryAfter: r.retry), status: r.status)
        case 503 where r.retry != nil: throw Failure(outcome: .limited(retryAfter: r.retry), status: r.status)
        default: throw Failure(outcome: r.status >= 500 ? .server : .refused, status: r.status)
        }
        guard r.type.contains("html") || r.type.hasPrefix("text/") else { throw Failure(outcome: .unreadable) }
        let hit: WebHit
        do { hit = try WebPage.hit(r.body, type: r.type, url: r.url) } catch { throw Failure(outcome: .unreadable) }
        return Page(title: hit.title, url: r.url.absoluteString, html: String(decoding: r.body, as: UTF8.self), text: hit.text)
    }

    static func load(_ start: URL, accept: String, before check: (@MainActor (URL) async throws -> Void)? = nil) async throws -> Answer {
        try NetGate.shared.check()
        var url = try WebPage.checked(start.absoluteString)
        for _ in 0...4 {
            guard await WebPage.isPublic(url.host ?? "") else { throw ExtensionError.privateAddress }
            try await check?(url)
            var request = URLRequest(url: url)
            request.timeoutInterval = 12
            request.setValue(accept, forHTTPHeaderField: "Accept")
            request.setValue("de, en;q=0.7", forHTTPHeaderField: "Accept-Language")
            request.setValue("Timely/1.0 (iOS app; personal assistant)", forHTTPHeaderField: "User-Agent")
            let transfer = HTTPTransfer()
            let (status, chunks) = try await transfer.start(request)
            let head = transfer.response
            if (300..<400).contains(status), let to = head?.value(forHTTPHeaderField: "Location"), let target = URL(string: to, relativeTo: url) {
                url = try WebPage.checked(target.absoluteString)
                continue
            }
            var body = Data()
            for try await chunk in chunks { body.append(chunk); if body.count >= 2_000_000 { break } }
            try Task.checkCancellation()
            return Answer(status: status, body: body.prefix(2_000_000), type: head?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? "text/html", retry: retry(head?.value(forHTTPHeaderField: "Retry-After")), url: url)
        }
        throw ExtensionError.redirect
    }
    /// Sekunden oder ein Datum
    private static func retry(_ value: String?) -> Int? {
        guard let value else { return nil }
        if let n = Int(value) { return max(0, n) }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f.date(from: value).map { max(0, Int(min($0.timeIntervalSinceNow, 7 * 86_400))) }
    }
}
