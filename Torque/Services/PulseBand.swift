import CoreBluetooth
import Foundation
import Observation
import TorqueCore

/// Live-Puls von der Fitbit Air oder jedem anderen Gerät mit dem Bluetooth-Standard für Herzfrequenz.
@Observable @MainActor final class PulseBand: NSObject {
    enum State: Equatable { case off, blocked, poweredOff, searching, connecting, live }
    struct Found: Identifiable, Equatable { var id: UUID; var name: String }

    private(set) var state = State.off
    private(set) var bpm: Int?
    /// Das Band ist verbunden, liegt aber nicht am Arm.
    private(set) var loose = false
    private(set) var found: [Found] = []
    private(set) var battery: Int?
    /// Schon einmal ausgewählt
    private(set) var name: String? { didSet { UserDefaults.standard.set(name, forKey: "band.name") } }
    @ObservationIgnored var onPulse: (Int?) -> Void = { _ in }

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var device: CBPeripheral?
    @ObservationIgnored private var seen: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var stale: Task<Void, Never>?
    @ObservationIgnored private var wanted = false
    @ObservationIgnored private var staged = false
    private static let heart = CBUUID(string: "180D"), pulse = CBUUID(string: "2A37"), power = CBUUID(string: "180F"), level = CBUUID(string: "2A19")

    override init() { super.init(); name = UserDefaults.standard.string(forKey: "band.name") }

    /// Sucht nach Geräten. Erst hier fragt iOS nach Bluetooth.
    func search() {
        guard !staged else { return }
        wanted = true; found = []; seen = [:]
        if central == nil { central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionRestoreIdentifierKey: "app.torque.band"]) } else { begin() }
    }
    func choose(_ f: Found) {
        guard let p = seen[f.id] else { return }
        name = f.name
        UserDefaults.standard.set(f.id.uuidString, forKey: "band.id")
        connect(p)
    }
    func forget() {
        rest(); name = nil; battery = nil
        UserDefaults.standard.removeObject(forKey: "band.id")
    }
    /// Verbindet ein bekanntes Band wieder, sobald Timely offen ist.
    func wake() { if name != nil, !wanted { search() } }
    /// Im Hintergrund ohne Training trennen, das schont den Akku am Band.
    func rest() {
        guard !staged else { return }
        wanted = false
        if central?.state == .poweredOn { central?.stopScan(); if let device { central?.cancelPeripheralConnection(device) } }
        device = nil; found = []; state = .off; put(nil)
    }

    private func begin() {
        guard let central, wanted else { return }
        switch central.state {
        case .poweredOn: break
        case .unauthorized: state = .blocked; return
        case .poweredOff: state = .poweredOff; return
        default: return
        }
        if device?.state == .connected { return }
        state = .searching
        if let id = UserDefaults.standard.string(forKey: "band.id").flatMap(UUID.init(uuidString:)), let known = central.retrievePeripherals(withIdentifiers: [id]).first { connect(known) }
        // Das Band kann seine Kennung wechseln, deshalb trotzdem weitersuchen
        for p in central.retrieveConnectedPeripherals(withServices: [Self.heart]) { note(p, name: p.name) }
        central.scanForPeripherals(withServices: [Self.heart])
    }
    private func note(_ p: CBPeripheral, name label: String?) {
        seen[p.identifier] = p
        let title = label ?? p.name ?? "Pulssensor"
        if title == name, device?.state != .connected, device?.identifier != p.identifier {
            if let device { central?.cancelPeripheralConnection(device) }
            UserDefaults.standard.set(p.identifier.uuidString, forKey: "band.id")
            connect(p); return
        }
        if !found.contains(where: { $0.id == p.identifier }) { found.append(Found(id: p.identifier, name: title)) }
    }
    private func connect(_ p: CBPeripheral) {
        device = p; p.delegate = self
        if state != .live { state = .connecting }
        central?.connect(p)
    }
    private func put(_ value: Int?) {
        stale?.cancel()
        if bpm != value { bpm = value }
        onPulse(value)
        guard value != nil else { return }
        stale = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { self?.put(nil) }
        }
    }

    // MARK: Ereignisse

    fileprivate func adopt(_ p: CBPeripheral) { wanted = true; device = p; p.delegate = self; state = p.state == .connected ? .live : .connecting; if p.state == .connected { p.discoverServices([Self.heart, Self.power]) } }

    fileprivate func connected(_ p: CBPeripheral) {
        guard p === device else { central?.cancelPeripheralConnection(p); return }
        central?.stopScan(); found = []; state = .live
        p.discoverServices([Self.heart, Self.power])
    }
    fileprivate func dropped(_ p: CBPeripheral) {
        guard p === device else { return }
        put(nil)
        guard wanted else { state = .off; return }
        state = .connecting
        // Ohne Zeitgrenze: iOS verbindet, sobald das Band wieder in Reichweite ist, auch im Hintergrund
        central?.connect(p)
        central?.scanForPeripherals(withServices: [Self.heart])
    }
    fileprivate func received(_ id: CBUUID, _ data: Data) {
        if id == Self.level { battery = data.first.map(Int.init); return }
        guard id == Self.pulse, let packet = PulsePacket(data) else { return }
        loose = packet.worn == false || packet.bpm == 0
        put(loose ? nil : packet.bpm)
    }

    func preview(_ value: Int) { staged = true; name = "Fitbit Air"; state = .live; battery = 81; bpm = value; onPulse(value) }
}

extension PulseBand: @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    /// iOS hat die App für das Band neu gestartet, etwa nachts.
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        if let p = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first { adopt(p) }
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn { put(nil) }
        begin()
    }
    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        note(p, name: advertisementData[CBAdvertisementDataLocalNameKey] as? String)
    }
    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) { connected(p) }
    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { dropped(p) }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) { dropped(p) }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for s in p.services ?? [] { p.discoverCharacteristics([Self.pulse, Self.level], for: s) }
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for ch in service.characteristics ?? [] {
            if ch.properties.contains(.notify) { p.setNotifyValue(true, for: ch) }
            if ch.uuid == Self.level { p.readValue(for: ch) }
        }
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        if let data = ch.value { received(ch.uuid, data) }
    }
}
