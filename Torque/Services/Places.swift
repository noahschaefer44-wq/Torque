import CoreLocation
import Foundation
import MapKit
import Observation
import TorqueCore
import UserNotifications

struct Spot: Codable, Hashable, Sendable { var name: String; var address: String; var lat: Double; var lon: Double }

struct PlaceNote: Codable, Identifiable, Hashable, Sendable {
    var id = UUID(); var task: String; var spot: Spot
    var leaving = false; var always = false; var radius = 150.0
    var active = true; var created = Date(); var fired: Date?
}

enum PlaceError: LocalizedError {
    case full, location, notices, nothing
    var errorDescription: String? {
        switch self {
        case .full: "Mehr als 20 Orte kann iOS nicht im Blick behalten. Lösch oder pausier einen."
        case .location: "Ohne Standort weiß ich nicht, wann du da bist. Erlaube ihn in den iOS-Einstellungen unter Torque."
        case .notices: "Erlaube Mitteilungen in den iOS-Einstellungen unter Torque, sonst höre ich dich, du mich aber nicht."
        case .nothing: "Dazu finde ich keinen Ort. Versuch es mit Straße oder Stadt."
        }
    }
}

/// Erinnerungen an Orten über `UNLocationNotificationTrigger`: iOS überwacht die Umgebung selbst und zeigt die Mitteilung auch,
/// wenn Torque beendet ist. Dafür genügt laut Apple „Beim Verwenden der App“. CLMonitor meldet nur an die App, die dafür erst laufen müsste.
@Observable @MainActor final class Places {
    static let most = 20
    private(set) var list: [PlaceNote] = []
    private(set) var isLoaded = false
    /// Ort schon einmal ausgesucht: „Zuhause“ muss man nur einmal erklären.
    private(set) var known: [String: Spot] = [:]

    @ObservationIgnored private let file = LocalFiles.folder("Places").appending(path: "orte.json")
    @ObservationIgnored private let asker = LocationAsker()
    private struct Saved: Codable { var list: [PlaceNote]; var known: [String: Spot] }

    init() {
        load()
        LocalFiles.whenUnlocked { [weak self] in self?.load() }
    }
    private func load() {
        guard !isLoaded else { return }
        switch LocalFiles.read(Saved.self, at: file) { case .locked: return; case .missing: break; case .value(let v): list = v.list; known = v.known }
        isLoaded = true
    }
    private func keep() { if isLoaded { try? LocalFiles.write(Saved(list: list, known: known), to: file) } }

    var activeCount: Int { list.filter(\.active).count }
    /// Nur ungefährer Standort: Dann meldet iOS Orte sehr spät oder gar nicht.
    var isRough: Bool { asker.isRough }
    var isDenied: Bool { asker.isDenied }

    // MARK: Suchen

    func remembered(_ query: String) -> Spot? { known[query.lowercased()] }

    /// Sucht in Apple Karten, das Nächste zuerst. Dafür geht der Suchtext an Apple.
    func search(_ query: String) async throws -> [Spot] {
        try NetGate.shared.check()
        let here = await asker.locate()
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = [.pointOfInterest, .address]
        if let here { request.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 20_000, longitudinalMeters: 20_000) }
        let items: [MKMapItem]
        do { items = try await MKLocalSearch(request: request).start().mapItems } catch let error as MKError where error.code == .placemarkNotFound { throw PlaceError.nothing }
        let spots = items.map { item in
            (Spot(name: item.name ?? query, address: item.address?.shortAddress ?? item.address?.fullAddress ?? "", lat: item.location.coordinate.latitude, lon: item.location.coordinate.longitude), here.map { item.location.distance(from: $0) } ?? 0)
        }
        guard !spots.isEmpty else { throw PlaceError.nothing }
        return Array(spots.sorted { $0.1 < $1.1 }.map(\.0).prefix(12))
    }
    func distance(to spot: Spot) -> String? {
        guard let here = asker.last else { return nil }
        let m = here.distance(from: CLLocation(latitude: spot.lat, longitude: spot.lon))
        return m < 950 ? "\(Int((m / 50).rounded()) * 50) m" : "\((m / 1000).formatted(.number.locale(.de).precision(.fractionLength(m < 10_000 ? 1 : 0)))) km"
    }

    // MARK: Verwalten

    func save(_ note: PlaceNote, query: String? = nil) async throws {
        guard isLoaded else { return }
        var n = note
        n.radius = min(1000, max(100, n.radius))
        if n.active {
            guard list.filter({ $0.active && $0.id != n.id }).count < Self.most else { throw PlaceError.full }
            guard await asker.allow() else { throw PlaceError.location }
            guard await Notifier.allow() else { throw PlaceError.notices }
            n.fired = nil
            try await schedule(n)
        } else { cancel(n.id) }
        if let i = list.firstIndex(where: { $0.id == n.id }) { list[i] = n } else { list.insert(n, at: 0) }
        if let query, !query.isEmpty { known[query.lowercased()] = n.spot }
        keep()
        await Autopilot.shared.replan()
    }
    func delete(_ id: UUID) async { cancel(id); list.removeAll { $0.id == id }; keep(); await Autopilot.shared.replan() }
    func finish(_ id: UUID) { guard let i = list.firstIndex(where: { $0.id == id }) else { return }; if !list[i].always { list[i].active = false }; list[i].fired = list[i].fired ?? .now; keep() }

    private static func key(_ id: UUID) -> String { "place.\(id.uuidString)" }
    private func cancel(_ id: UUID) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.key(id)]); center.removeDeliveredNotifications(withIdentifiers: [Self.key(id)])
    }
    private func schedule(_ n: PlaceNote) async throws {
        let region = CLCircularRegion(center: CLLocationCoordinate2D(latitude: n.spot.lat, longitude: n.spot.lon), radius: n.radius, identifier: n.id.uuidString)
        region.notifyOnEntry = !n.leaving; region.notifyOnExit = n.leaving
        let content = Signals.content(Notice(id: Self.key(n.id), at: n.created, title: n.leaving ? "Du gehst: \(n.spot.name)" : n.spot.name, body: n.task, rank: .nag, category: Signals.taskCategory,
                                             info: ["kind": "place", "id": n.id.uuidString, "title": n.task]))
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.key(n.id), content: content, trigger: UNLocationNotificationTrigger(region: region, repeats: n.always)))
    }

    /// Einmalige Orte verschwinden bei iOS, sobald sie gemeldet wurden. Hier wird das nachgetragen.
    func settle() async {
        load()
        guard isLoaded, list.contains(where: \.active) else { return }
        guard await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized else { return }
        let state = await Self.state()
        var changed = false
        for i in list.indices where list[i].active {
            let key = Self.key(list[i].id)
            if let date = state.shown[key] { if list[i].fired != date { list[i].fired = date; changed = true } }
            guard !state.pending.contains(key) else { continue }
            if !list[i].always, Date.now.timeIntervalSince(list[i].created) > 5 {
                list[i].active = false; list[i].fired = list[i].fired ?? .now; changed = true
            } else if list[i].always { try? await schedule(list[i]) }
        }
        if changed { keep() }
    }
    private nonisolated static func state() async -> (pending: Set<String>, shown: [String: Date]) {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let shown = await center.deliveredNotifications().map { ($0.request.identifier, $0.date) }
        return (Set(pending), Dictionary(shown, uniquingKeysWith: max))
    }
}

/// Fragt nach dem Standort, nur beim Verwenden der App.
@MainActor private final class LocationAsker: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var asking: [CheckedContinuation<Bool, Never>] = []
    private var waiting: [CheckedContinuation<CLLocation?, Never>] = []
    private(set) var last: CLLocation?

    override init() { super.init(); manager.delegate = self; manager.desiredAccuracy = kCLLocationAccuracyHundredMeters }
    var isAllowed: Bool { manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways }
    var isDenied: Bool { manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted }
    var isRough: Bool { isAllowed && manager.accuracyAuthorization == .reducedAccuracy }

    func allow() async -> Bool {
        if isAllowed { return true }
        if isDenied { return false }
        return await withCheckedContinuation { k in
            asking.append(k)
            if asking.count == 1 { manager.requestWhenInUseAuthorization() }
        }
    }
    func locate() async -> CLLocation? {
        guard await allow() else { return nil }
        if let known = manager.location, known.timestamp.timeIntervalSinceNow > -600 { last = known; return known }
        return await withCheckedContinuation { k in
            waiting.append(k)
            guard waiting.count == 1 else { return }
            manager.requestLocation()
            Task { try? await Task.sleep(for: .seconds(10)); self.answer(self.manager.location) }
        }
    }
    private func answer(_ spot: CLLocation?) {
        if let spot { last = spot }
        let all = waiting
        waiting = []
        all.forEach { $0.resume(returning: spot) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.isAllowed || self.isDenied else { return }
            let all = self.asking, yes = self.isAllowed
            self.asking = []
            all.forEach { $0.resume(returning: yes) }
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let spot = locations.last
        Task { @MainActor in self.answer(spot) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { Task { @MainActor in self.answer(nil) } }
}
