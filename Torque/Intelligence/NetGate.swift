import Foundation
import Observation
#if canImport(Network)
import Network
#endif

enum NetError: LocalizedError, Equatable {
    case offlineMode, noNetwork
    var errorDescription: String? {
        switch self {
        case .offlineMode: "Der Offline-Modus ist an. Dafür braucht Timely das Internet."
        case .noNetwork: "Keine Internetverbindung."
        }
    }
}

/// Einziger Ort, der über das Netz entscheidet.
@Observable @MainActor
final class NetGate: NetGateProtocol {
    static let shared = NetGate()
    private static let key = "net.offlineMode"

    private(set) var hasNetwork = true
    private var stored: Bool
    @ObservationIgnored private var offlineActions: [@MainActor () -> Void] = []
    /// Setzt `Brain`: Ist eine KI auf dem Gerät einsatzbereit?
    @ObservationIgnored var deviceModelReady: @MainActor () -> Bool = { false }
    #if canImport(Network)
    @ObservationIgnored private let monitor = NWPathMonitor()
    #endif

    private init() {
        stored = UserDefaults.standard.bool(forKey: Self.key)
        HTTPTransfer.setBlocked(stored)
        #if canImport(Network)
        // Ausdrücklich @Sendable, der Rückruf kommt nicht auf dem Hauptthread
        let handler: @Sendable (NWPath) -> Void = { path in
            // "requiresConnection" kann sich noch aufbauen, zum Beispiel ein VPN
            let reachable = path.status != .unsatisfied
            Task { @MainActor in
                if NetGate.shared.hasNetwork != reachable { NetGate.shared.hasNetwork = reachable }
            }
        }
        monitor.pathUpdateHandler = handler
        monitor.start(queue: DispatchQueue(label: "torque.netgate"))
        #endif
    }

    var offlineMode: Bool {
        get { stored }
        set {
            guard newValue != stored else { return }
            stored = newValue
            UserDefaults.standard.set(newValue, forKey: Self.key)
            // Laufende Übertragungen enden sofort
            HTTPTransfer.setBlocked(newValue)
            if newValue { offlineActions.forEach { $0() } }
        }
    }

    var allowed: Bool { hasNetwork && !stored }

    /// Für Netzaufrufe: wirft mit verständlichem Text, bevor irgendetwas rausgeht.
    func check() throws {
        if stored { throw NetError.offlineMode }
        if !hasNetwork { throw NetError.noNetwork }
    }

    /// Wird ausgeführt, sobald jemand den Offline-Modus einschaltet.
    func onOffline(_ action: @escaping @MainActor () -> Void) { offlineActions.append(action) }
}
