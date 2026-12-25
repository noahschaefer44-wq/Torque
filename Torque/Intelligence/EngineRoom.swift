import Foundation
import Observation
import TorqueCore
import UIKit
import os

/// Maschinenraum: Umschalter, Akku, Hitze und gemessenes Tempo der KI auf dem iPhone.
@Observable @MainActor
final class EngineRoom {
    private enum Keys { static let gear = "power.gear", speeds = "power.speeds" }

    /// Wovon die Restzeit abhängt.
    struct Work: Equatable, Sendable {
        enum Phase: Sendable { case loading, reading, writing }
        var phase: Phase
        /// nil, solange das Tempo dieses Modells noch nicht verlässlich bekannt ist
        var finish: Date?
    }

    var gear: Gear {
        didSet {
            UserDefaults.standard.set(gear.rawValue, forKey: Keys.gear)
            setPace()
        }
    }
    private(set) var battery: Double?
    private(set) var onPower = false
    private var heat = HeatLogic()
    /// Slimely fragt gerade, wie es trotz Hitze weitergeht. Leer heißt: keine Frage offen.
    private(set) var question: [HeatChoice] = []
    /// Was die KI auf dem iPhone gerade tut. nil bei Ruhe und bei einer Cloud.
    private(set) var work: Work?
    private(set) var speeds: SpeedBook

    /// Steigt bei jedem „Aufhören“
    @ObservationIgnored private(set) var stops = 0
    // Setzt `Brain`. `onStop` darf die Oberfläche überschreiben, damit der bisherige Text stehen bleibt.
    @ObservationIgnored var onStop: () -> Void = {}
    @ObservationIgnored var onSmaller: () -> Void = {}
    @ObservationIgnored var onHalt: () -> Void = {}
    @ObservationIgnored let pace = Pace()
    @ObservationIgnored private var active = 0        // laufende Antworten
    @ObservationIgnored private var longWork = 0      // Dokumente, die in Abschnitten gelesen werden
    @ObservationIgnored private var canSlow = false
    @ObservationIgnored private var hasSmaller = false
    @ObservationIgnored private var current: (id: String, limit: Int)?
    /// Beim Messen würden Pausen das Ergebnis verfälschen
    @ObservationIgnored var isMeasuring = false { didSet { setPace() } }

    init() {
        gear = Gear(rawValue: UserDefaults.standard.string(forKey: Keys.gear) ?? "") ?? .fast
        speeds = UserDefaults.standard.data(forKey: Keys.speeds).flatMap { try? JSONDecoder().decode(SpeedBook.self, from: $0) } ?? SpeedBook()
        UIDevice.current.isBatteryMonitoringEnabled = true
        readBattery()
        setPace()
        on(ProcessInfo.thermalStateDidChangeNotification) { $0.checkHeat() }
        on(UIDevice.batteryLevelDidChangeNotification) { $0.readBattery() }
        on(UIDevice.batteryStateDidChangeNotification) { $0.readBattery() }
        checkHeat()
    }

    private func on(_ name: Notification.Name, _ action: @escaping @MainActor @Sendable (EngineRoom) -> Void) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
    }

    // MARK: Regeln

    /// 0 normal, 1 warm, 2 heiß, 3 kritisch
    var thermal: Int { heat.level }
    var isHalted: Bool { heat.level >= 3 }
    /// Unter 40 % ohne Ladekabel
    var isSaving: Bool { PowerRules.saves(battery: battery, onPower: onPower) }
    /// Akku oder Hitze verlangen das kleinste Modell
    var wantsSmallest: Bool { isSaving || heat.downshifted }
    var isSlowed: Bool { heat.slowed }
    /// Daueraufträge mit KI und lange Dokumente warten sonst
    var allowsLongWork: Bool { !isSaving && !isHalted }
    /// Der Kern soll jetzt nur glimmen, die KI braucht die Leistung.
    var isComputing: Bool { work != nil }

    /// Ein Satz für Chat und Pult, warum gerade etwas anders läuft
    var notice: String? {
        if isHalted { return "Zu heiß. Die KI auf dem iPhone macht Pause." }
        if isSaving { return "Akku unter 40 %: nur kurze Fragen, kleinstes Modell." }
        if heat.downshifted { return "Warm geworden: Es antwortet das kleinere Modell." }
        if heat.slowed { return "Warm geworden: Ich rechne langsamer." }
        return nil
    }

    private func readBattery() {
        let device = UIDevice.current
        battery = device.batteryLevel >= 0 ? Double(device.batteryLevel) : nil
        onPower = device.batteryState == .charging || device.batteryState == .full
    }

    private func setPace() { pace.ratio = isMeasuring ? 0 : PowerRules.rest(gear: gear, slowed: heat.slowed) }

    // MARK: Hitze

    private func checkHeat() {
        switch heat.check(level: ProcessInfo.processInfo.thermalState.rawValue, running: active + longWork > 0, canSlow: canSlow || longWork > 0, hasSmaller: hasSmaller) {
        case .nothing: break
        case .ask(let choices): question = choices
        case .close: question = []
        case .halt:
            question = []
            onHalt()
        }
        setPace()
    }

    func answer(_ choice: HeatChoice) {
        guard !question.isEmpty else { return }
        question = []
        heat.answer(choice)
        setPace()
        switch choice {
        case .goOn, .slower: break
        case .smaller: onSmaller()
        case .stop:
            stops += 1
            onStop()
        }
    }

    // MARK: Laufende Arbeit

    func began() { active += 1 }

    /// Hält eine Frage auch zwischen zwei Abschnitten offen. Pausen gehen dort mit jedem Modell.
    func beganLongWork() { longWork += 1 }
    func endedLongWork() { longWork = max(0, longWork - 1); checkHeat() }

    /// Sekunden bis zum nächsten Abschnitt. nil: warten, bis es kühler ist oder der Nutzer entschieden hat.
    var gap: Double? {
        if thermal == 2, heat.isAnswered { return heat.slowed ? 20 : 8 }
        return PowerRules.gap(thermal: thermal, gear: gear, slowed: heat.slowed)
    }

    func ended() {
        active = max(0, active - 1)
        guard active == 0 else { return }
        work = nil
        current = nil
        checkHeat()
    }

    /// `canSlow`: Das Modell lässt sich zwischen zwei Wörtern bremsen.
    func start(_ id: String, characters: Int, limit: Int, loading: Bool, canSlow: Bool, hasSmaller: Bool) {
        self.canSlow = canSlow
        self.hasSmaller = hasSmaller
        current = (id, limit)
        let seconds = pace.ratio > 0 ? nil : speeds.estimate(id, reading: SpeedBook.tokens(characters: characters), limit: limit, loading: loading)
        work = Work(phase: loading ? .loading : .reading, finish: seconds.map { Date().addingTimeInterval($0) })
        checkHeat()
    }

    /// Das Modell weiß jetzt genau, wie viel es noch lesen muss.
    func reads(_ tokens: Int) {
        guard let current, work != nil else { return }
        let seconds = pace.ratio > 0 ? nil : speeds.estimate(current.id, reading: tokens, limit: current.limit, loading: false)
        work = Work(phase: .reading, finish: seconds.map { Date().addingTimeInterval($0) })
    }

    func writes() { if work != nil, work?.phase != .writing { work?.phase = .writing } }

    // MARK: Tempo

    func record(_ stats: RunStats, for id: String) { speeds.add(stats, for: id); save() }
    func measured(_ stats: RunStats, for id: String) { speeds.measured(stats, for: id, at: Date()); save() }
    func loaded(_ id: String, seconds: Double) { speeds.loaded(id, seconds: seconds); save() }
    func forget(_ id: String) { speeds.forget(id); save() }
    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(speeds), forKey: Keys.speeds) }
}

/// Freier Speicher, wie iOS ihn dieser App noch zugesteht.
enum FreeMemory {
    /// Entladenes wird erst nach einem Moment wirklich frei, deshalb bis zu anderthalb Sekunden Geduld.
    static func settles(above needed: Int) async -> Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        for _ in 0..<15 {
            if os_proc_available_memory() > needed { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return os_proc_available_memory() > needed
        #endif
    }
}
