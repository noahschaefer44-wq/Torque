import Foundation
import Observation
import TorqueCore
import UserNotifications

/// Einzige Stelle, die Slimelys Mitteilungen plant und schickt. Hält die Tagesgrenze und die 64 Plätze von iOS ein.
/// Nicht dabei: das Fokusende, das ist ein Wecker, den der Nutzer selbst stellt.
@Observable @MainActor final class Signals: NSObject {
    static let shared = Signals()
    static let taskCategory = "watt.task", done = "watt.done", later = "watt.later"
    private static let prefix = "watt.", old = ["nudge.", "morning-"]

    /// Höchstens so viele Mitteilungen am Tag, nie mehr als 20.
    var limit: Int { didSet { UserDefaults.standard.set(limit, forKey: "signals.limit"); Task { await apply() } } }
    private(set) var sentToday = 0
    private(set) var allowed = true

    @ObservationIgnored private var wishes: [String: [Notice]] = [:]
    @ObservationIgnored private var ledger = NoticeLedger()
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private let wishFile = LocalFiles.folder("Signals").appending(path: "geplant.json")
    @ObservationIgnored private let ledgerFile = LocalFiles.folder("Signals").appending(path: "verschickt.json")

    private override init() {
        limit = UserDefaults.standard.object(forKey: "signals.limit") as? Int ?? NoticeBudget.ceiling
        super.init()
        load()
        LocalFiles.whenUnlocked { [weak self] in self?.load() }
    }

    /// Muss vor dem Ende des Appstarts laufen, sonst gehen Antworten auf Mitteilungen verloren.
    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.taskCategory, actions: [
            UNNotificationAction(identifier: Self.done, title: "Erledigt"),
            UNNotificationAction(identifier: Self.later, title: "In 20 Minuten"),
        ], intentIdentifiers: [])])
    }

    private func load() {
        guard !isLoaded else { return }
        switch LocalFiles.read([String: [Notice]].self, at: wishFile) {
        case .locked: return
        case .missing: break
        case .value(let v): wishes = v.merging(wishes) { _, new in new }
        }
        switch LocalFiles.read(NoticeLedger.self, at: ledgerFile) {
        case .locked: return
        case .missing: break
        case .value(let v): ledger = v
        }
        isLoaded = true
    }

    // MARK: Planen

    /// Ersetzt alles, was diese Quelle bisher geplant hatte.
    func plan(_ new: [String: [Notice]]) async {
        for (source, list) in new { wishes[source] = list }
        await apply()
    }

    /// Neu einsortieren, wenn sich Ruhezeit oder Schlaf geändert haben.
    func settle() async { await apply() }

    /// Schickt sofort, wenn heute noch Platz ist. false: Grenze erreicht oder nicht erlaubt.
    @discardableResult func post(_ id: String, title: String, body: String, rank: Notice.Rank, category: String? = nil, info: [String: String] = [:]) async -> Bool {
        await queue?.value
        guard isLoaded, await mayNotify() else { return false }
        let now = Date.now, center = UNUserNotificationCenter.current()
        let wish = Notice(id: id, at: now.addingTimeInterval(1), title: title, body: body, rank: rank, category: category, info: info)
        // In der Ruhezeit wartet es bis danach
        if rank != .order, let end = Quiet.shared.end(now) {
            wishes["ruhe", default: []].removeAll { $0.id == id }
            wishes["ruhe", default: []].append(Notice(id: id, at: end.addingTimeInterval(120), title: title, body: body, rank: rank, category: category, info: info))
            await apply()
            return true
        }
        let places = await locationCount()
        ledger.settle(now: now)
        // Wichtigeres von heute Abend behält seinen Platz
        let chosen = NoticeBudget.pick(wishes.values.flatMap { $0 } + [wish], perDay: limit - reserve(places), sent: ledger.count(on: now), slots: NoticeBudget.system, now: now)
        guard chosen.contains(where: { $0.id == id }) else { return false }
        do { try await center.add(UNNotificationRequest(identifier: Self.prefix + id, content: Self.content(wish), trigger: nil)) } catch { return false }
        ledger.mark(id, at: now)
        await apply()
        return true
    }

    /// Nimmt alles zurück, dessen Kennung so beginnt, auch schon Gezeigtes.
    func withdraw(_ start: String) async {
        for key in wishes.keys { wishes[key]?.removeAll { $0.id.hasPrefix(start) } }
        let shown = await deliveredIDs().filter { $0.hasPrefix(Self.prefix + start) }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: shown)
        await apply()
    }

    /// Nacheinander, damit sich zwei Neuplanungen nicht mischen.
    private func apply() async {
        let before = queue
        let task = Task { [weak self] in
            await before?.value
            await self?.applyNow()
        }
        queue = task
        await task.value
    }

    private func applyNow() async {
        load()
        // Vor dem ersten Entsperren ist unbekannt, was schon geplant war
        guard isLoaded else { return }
        let center = UNUserNotificationCenter.current(), now = Date.now
        ledger.settle(now: now)
        for (id, date) in await deliveredPlaces() { ledger.mark(id, at: date) }
        sentToday = ledger.count(on: now)
        for key in wishes.keys { wishes[key]?.removeAll { $0.at <= now } }
        wishes = wishes.filter { !$0.value.isEmpty }
        try? LocalFiles.write(wishes, to: wishFile)

        let pending = await pendingRequests()
        let stale = pending.filter { p in Self.old.contains { p.id.hasPrefix($0) } }.map(\.id)
        center.removePendingNotificationRequests(withIdentifiers: stale)
        let mine = pending.filter { $0.id.hasPrefix(Self.prefix) && !$0.isPlace }, others = pending.count - mine.count - stale.count
        guard await mayNotify() else { ledger.replace(planned: []); try? LocalFiles.write(ledger, to: ledgerFile); return }

        let chosen = NoticeBudget.pick(Quiet.shared.sift(wishes.values.flatMap { $0 }), perDay: limit - reserve(pending.filter(\.isPlace).count), sent: sentToday, slots: max(0, NoticeBudget.system - others - 2), now: now)
        let marks = Dictionary(chosen.map { (Self.prefix + $0.id, Self.mark($0)) }, uniquingKeysWith: { a, _ in a })
        let have = Dictionary(mine.map { ($0.id, $0.mark) }, uniquingKeysWith: { a, _ in a })
        center.removePendingNotificationRequests(withIdentifiers: mine.filter { marks[$0.id] != $0.mark }.map(\.id))
        for n in chosen where have[Self.prefix + n.id] != Self.mark(n) {
            // Termine sind feste Zeitpunkte, alles andere richtet sich nach der Ortszeit
            let trigger: UNNotificationTrigger = n.absolute
                ? UNTimeIntervalNotificationTrigger(timeInterval: max(1, n.at.timeIntervalSinceNow), repeats: false)
                : UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: n.at), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: Self.prefix + n.id, content: Self.content(n), trigger: trigger))
        }
        ledger.replace(planned: chosen)
        try? LocalFiles.write(ledger, to: ledgerFile)
    }

    /// Wann jemand an einem Ort ankommt, weiß vorher niemand. Dafür bleiben am Tag bis zu fünf Plätze frei.
    private func reserve(_ places: Int) -> Int { min(places, 5, limit / 4) }

    private func mayNotify() async -> Bool {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        allowed = status == .authorized || status == .provisional
        return allowed
    }

    // MARK: iOS

    private struct Pending: Sendable { var id: String; var mark: String; var isPlace: Bool }
    private nonisolated func pendingRequests() async -> [Pending] {
        await UNUserNotificationCenter.current().pendingNotificationRequests().map {
            Pending(id: $0.identifier, mark: $0.content.userInfo["mark"] as? String ?? "", isPlace: $0.trigger is UNLocationNotificationTrigger)
        }
    }
    private func locationCount() async -> Int { await pendingRequests().filter(\.isPlace).count }
    private nonisolated func deliveredPlaces() async -> [(String, Date)] {
        await UNUserNotificationCenter.current().deliveredNotifications().filter { $0.request.trigger is UNLocationNotificationTrigger }.map { ($0.request.identifier, $0.date) }
    }

    private nonisolated func deliveredIDs() async -> [String] { await UNUserNotificationCenter.current().deliveredNotifications().map(\.request.identifier) }

    private static func mark(_ n: Notice) -> String { "\(Int(n.at.timeIntervalSince1970))|\(n.title)|\(n.body)|\(n.category ?? "")" }
    static func content(_ n: Notice) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = n.title; c.body = n.body; c.sound = .default
        if let category = n.category { c.categoryIdentifier = category }
        c.userInfo = n.info.merging(["mark": mark(n)]) { a, _ in a }
        // Gleiches Thema stapelt sich auf dem Sperrbildschirm
        c.threadIdentifier = n.info["kind"] ?? "watt"
        return c
    }
}

extension Signals: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
        // Wird ein Auftrag bei offener App fällig, fängt Slimely gleich an
        if notification.request.content.userInfo["kind"] as? String == "order" { Task { @MainActor in await Autopilot.shared.orders.runDue() } }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        var info: [String: String] = [:]
        for (key, value) in response.notification.request.content.userInfo { if let k = key as? String, let v = value as? String { info[k] = v } }
        let known = info
        Task { @MainActor in
            await Autopilot.shared.answer(action, info: known)
            completionHandler()
        }
    }
}
