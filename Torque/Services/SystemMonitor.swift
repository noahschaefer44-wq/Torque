import CoreLocation
import Foundation
import MapKit
import Network
import Observation
import os
import TorqueCore
import UIKit

/// Gerätewerte und Wetter.
@Observable @MainActor final class SystemMonitor: SystemProtocol {
    private(set) var vitals = Vitals()
    private(set) var weather: WeatherNow?
    /// Grund, falls das Wetter zuletzt nicht geladen werden konnte.
    private(set) var weatherError: String?

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var weatherTask: Task<Void, Never>?
    @ObservationIgnored private var lastWeatherTry: Date?
    @ObservationIgnored private var weatherDate: Date?
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let locator = Locator()

    init() {}

    func start() {
        guard loop == nil else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        pathMonitor.pathUpdateHandler = { @Sendable [weak self] path in
            let name = path.status != .satisfied ? "Offline"
                : path.usesInterfaceType(.wifi) ? "WLAN"
                : path.usesInterfaceType(.cellular) ? "Mobilfunk" : "Online"
            Task { @MainActor [weak self] in
                guard let self, self.vitals.network != name else { return }
                self.vitals.network = name
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "torque.network"))
        loop = Task { [weak self] in
            var round = 0
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick(withStorage: round % 12 == 0)
                round += 1
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func tick(withStorage: Bool) async {
        let storage = withStorage ? await Self.storage() : nil
        var v = vitals
        let device = UIDevice.current
        v.battery = Double(max(device.batteryLevel, 0))
        v.charging = device.batteryState == .charging || device.batteryState == .full
        v.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        v.thermal = ProcessInfo.processInfo.thermalState.rawValue
        if let storage { v.storageFree = storage.free; v.storageUsedFraction = storage.used }
        if let used = Self.footprint() {
            let free = Double(os_proc_available_memory())
            v.memoryUsed = used / 1_048_576
            v.memoryFraction = free > 0 ? used / (used + free) : 0
        }
        if v != vitals { vitals = v }
        // Von allein nur, wenn der Standort schon erlaubt ist. Die Frage stellt erst refreshWeather().
        if locator.allowed, lastWeatherTry.map({ Date.now.timeIntervalSince($0) > 5 * 60 }) ?? true, !weatherIsFresh, weatherTask == nil {
            Task { await self.refreshWeather() }
        }
    }

    private nonisolated static func storage() async -> (free: Double, used: Double)? {
        await Task.detached(priority: .utility) { () -> (free: Double, used: Double)? in
            let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
            guard let r = try? URL.homeDirectory.resourceValues(forKeys: keys),
                  let free = r.volumeAvailableCapacityForImportantUsage, let total = r.volumeTotalCapacity, total > 0 else { return nil }
            return (Double(free) / 1e9, min(max(1 - Double(free) / Double(total), 0), 1))
        }.value
    }

    private nonisolated static func footprint() -> Double? {
        var info = task_vm_info_data_t()
        let words = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(words)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: words) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) : nil
    }

    // MARK: Wetter

    private var weatherIsFresh: Bool { weatherDate.map { Date.now.timeIntervalSince($0) < 20 * 60 } ?? false }

    func refreshWeather() async {
        if weatherIsFresh || !NetGate.shared.allowed { return }
        if let weatherTask { return await weatherTask.value }
        let task = Task { await self.loadWeather() }
        weatherTask = task
        await task.value
        weatherTask = nil
    }

    private func loadWeather() async {
        lastWeatherTry = .now
        do {
            guard let spot = await locator.locate() else {
                weatherError = locator.denied ? "Kein Zugriff auf den Standort." : "Standort gerade nicht verfügbar."
                return
            }
            guard NetGate.shared.allowed else { return }
            let place = await Self.placeName(spot)
            guard NetGate.shared.allowed else { return }
            weather = try await Self.forecast(spot, place: place ?? weather?.place ?? "")
            weatherDate = .now
            weatherError = nil
        } catch {
            // Letzten Stand behalten.
            weatherError = "Wetter gerade nicht erreichbar."
        }
    }

    private struct Forecast: Decodable {
        struct Current: Decodable { var temperature_2m: Double; var weather_code: Int; var is_day: Int }
        struct Daily: Decodable {
            var temperature_2m_max: [Double?]; var temperature_2m_min: [Double?]; var precipitation_probability_max: [Int?]
        }
        struct Soon: Decodable { var precipitation: [Double?] }
        var current: Current; var daily: Daily; var minutely_15: Soon?
    }

    private nonisolated static func forecast(_ spot: CLLocationCoordinate2D, place: String) async throws -> WeatherNow {
        guard var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast") else { throw URLError(.badURL) }
        // Zwei Nachkommastellen, also nur ungefähr ein Kilometer genau.
        func rough(_ v: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), v) }
        url.queryItems = [
            URLQueryItem(name: "latitude", value: rough(spot.latitude)),
            URLQueryItem(name: "longitude", value: rough(spot.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            URLQueryItem(name: "minutely_15", value: "precipitation"),
            URLQueryItem(name: "forecast_minutely_15", value: "5"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "1"),
        ]
        guard let target = url.url else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: target, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let f = try JSONDecoder().decode(Forecast.self, from: data)
        let look = WeatherCode.describe(f.current.weather_code, isDay: f.current.is_day == 1)
        let now = f.current.temperature_2m
        return WeatherNow(temperature: now, high: (f.daily.temperature_2m_max.first ?? nil) ?? now,
                          low: (f.daily.temperature_2m_min.first ?? nil) ?? now, symbol: look.symbol, text: look.text,
                          rainChance: (f.daily.precipitation_probability_max.first ?? nil) ?? 0, place: place,
                          rain: rainLine((f.minutely_15?.precipitation ?? []).map { $0 ?? 0 }))
    }
    /// Fünf Viertelstunden ab jetzt. Unter 0,1 mm gilt als trocken.
    private nonisolated static func rainLine(_ mm: [Double]) -> String? {
        let wet = mm.prefix(5).map { $0 >= 0.1 }
        guard let first = wet.firstIndex(of: true) else { return nil }
        if first > 0 { return first >= 4 ? "Regen in einer Stunde" : "Regen in \(first * 15) Minuten" }
        guard let dry = wet.firstIndex(of: false) else { return "Regen, noch länger als eine Stunde" }
        return "Regen, trocken in \(dry * 15) Minuten"
    }

    /// CLGeocoder ist seit iOS 26 veraltet, MapKit liefert den Ort.
    private static func placeName(_ spot: CLLocationCoordinate2D) async -> String? {
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: spot.latitude, longitude: spot.longitude)) else { return nil }
        let items = try? await request.mapItems
        return items?.first?.addressRepresentations?.cityName
    }
}

/// Einmalige grobe Standortabfrage.
@MainActor private final class Locator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocationCoordinate2D?, Never>?
    private var timeout: Task<Void, Never>?

    var allowed: Bool { manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways }
    var denied: Bool { manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted }

    override init() {
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyReduced
        manager.delegate = self
    }

    /// Wird nur nacheinander aufgerufen (SystemMonitor bündelt die Anfragen).
    func locate() async -> CLLocationCoordinate2D? {
        if denied || waiting != nil { return nil }
        if allowed, let last = manager.location, last.timestamp.timeIntervalSinceNow > -3600 { return last.coordinate }
        return await withCheckedContinuation { continuation in
            waiting = continuation
            if allowed { request() } else { manager.requestWhenInUseAuthorization() }
        }
    }

    private func request() {
        manager.requestLocation()
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { self?.finish(nil) }
        }
    }

    private func finish(_ spot: CLLocationCoordinate2D?) {
        timeout?.cancel()
        let done = waiting
        waiting = nil
        done?.resume(returning: spot)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.waiting != nil else { return }
            if self.allowed { self.request() } else if self.denied { self.finish(nil) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let spot = locations.last?.coordinate else { return }
        Task { @MainActor in self.finish(spot) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}
