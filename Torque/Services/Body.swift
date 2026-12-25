import Foundation
import HealthKit
import Observation
import TorqueCore

/// Körperwerte aus Apple Health und Google Health, zusammengelegt nach Tagen. Bleibt auf dem iPhone: kein Abgleich, kein Backup, keine Cloud-KI.
@Observable @MainActor final class BodyLog {
    struct Saved: Codable { var days: [BodyDay] = []; var vo2: Double?; var read = Date.distantPast; var google = Date.distantPast }

    private(set) var saved = Saved()
    /// Puls von heute, je zehn Minuten ein Wert
    private(set) var pulse: [(at: Date, bpm: Int)] = []
    private(set) var googleOn = false
    private(set) var googleProblem: String?
    private(set) var loading = false
    /// Vorschläge für heute, die er abgelehnt oder schon übernommen hat
    private(set) var settled: Set<String> = []

    var bedOn: Bool { didSet { UserDefaults.standard.set(bedOn, forKey: "body.bed") } }
    var target: Double { didSet { UserDefaults.standard.set(target, forKey: "body.sleep") } }
    /// Selbst eingestellter Höchstpuls, 0 = aus dem Alter geschätzt
    var ownTop: Int { didSet { UserDefaults.standard.set(ownTop, forKey: "body.top") } }
    var age: Int { didSet { UserDefaults.standard.set(age, forKey: "body.age") } }
    var top: Int { ownTop > 0 ? ownTop : PulseZone.estimatedMax(age: age) }
    var appleOn: Bool { UserDefaults.standard.bool(forKey: "body.apple") }

    @ObservationIgnored private let google = GoogleBody()
    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private let file = LocalFiles.folder("Body", backup: false).appending(path: "werte.json")
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var staged = false

    static let appleTypes: Set<HKObjectType> = Set([.stepCount, .activeEnergyBurned, .distanceWalkingRunning, .heartRate, .restingHeartRate, .respiratoryRate, .oxygenSaturation, .vo2Max, .heartRateVariabilitySDNN]
        .map { (id: HKQuantityTypeIdentifier) -> HKObjectType in HKQuantityType(id) }
        + [HKCategoryType(.sleepAnalysis), HKObjectType.workoutType(), HKCharacteristicType(.dateOfBirth)])

    init() {
        let d = UserDefaults.standard
        bedOn = d.object(forKey: "body.bed") as? Bool ?? true
        target = d.object(forKey: "body.sleep") as? Double ?? 8
        ownTop = d.integer(forKey: "body.top")
        age = d.object(forKey: "body.age") as? Int ?? 25
        googleOn = google.isOn
        open()
        LocalFiles.whenUnlocked { [weak self] in self?.open() }
    }
    private func open() {
        guard !loaded else { return }
        switch LocalFiles.read(Saved.self, at: file) {
        case .locked: return
        case .missing: break
        case .value(let v): saved = v
        }
        let d = UserDefaults.standard
        settled = Set(d.stringArray(forKey: "body.settled." + DayKey.of(Date())) ?? [])
        loaded = true
    }

    var today: BodyDay? { saved.days.first { $0.day == DayKey.of(Date()) } }
    var last: Night? { today?.night }
    var recovery: Recovery? { Recovery.judge(saved.days, today: DayKey.of(Date()), target: target) }
    /// Werte der letzten 14 Tage, alte zuerst
    func series(_ value: (BodyDay) -> Double?) -> [Double?] {
        let cal = Calendar.current, by = Dictionary(saved.days.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        return (0..<14).reversed().map { back in cal.date(byAdding: .day, value: -back, to: Date()).flatMap { by[DayKey.of($0)] }.flatMap(value) }
    }

    // MARK: Laden

    func refresh(force: Bool) async {
        guard !staged, !loading, appleOn || googleOn else { return }
        // Apple Health liegt auf dem Gerät, Google muss nicht bei jedem Öffnen gefragt werden
        let now = Date(), askGoogle = googleOn && (force || now.timeIntervalSince(saved.google) > 1800)
        guard force || askGoogle || now.timeIntervalSince(saved.read) > 60 else { return }
        loading = true
        defer { loading = false }
        open()
        var days = Dictionary(saved.days.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        if appleOn, HKHealthStore.isHealthDataAvailable() {
            for (key, fresh) in await readApple() { days[key] = fresh.filled(from: days[key] ?? BodyDay(day: key)) }
            pulse = await readPulse()
        }
        if askGoogle {
            do {
                let g = try await google.load()
                // Google misst selbst, dessen Werte gehen vor. Schritte zählt das iPhone mit, da gewinnt der höhere Wert.
                for (key, fresh) in g.days {
                    let old = days[key] ?? BodyDay(day: key)
                    var d = fresh.filled(from: old)
                    d.steps = [fresh.steps, old.steps].compactMap { $0 }.max()
                    days[key] = d
                }
                if let v = g.vo2 { saved.vo2 = v }
                saved.google = now; googleProblem = nil
            } catch { if !(error is CancellationError) { googleProblem = error.localizedDescription } }
        }
        let edge = DayKey.of(Calendar.current.date(byAdding: .day, value: -60, to: now) ?? now)
        saved.days = days.values.filter { $0.day >= edge }.sorted { $0.day > $1.day }
        saved.read = now
        if loaded { try? LocalFiles.write(saved, to: file) }
    }

    private func readApple() async -> [String: BodyDay] {
        let cal = Calendar.current, now = Date(), start = cal.date(byAdding: .day, value: -21, to: cal.startOfDay(for: now)) ?? now
        var out: [String: BodyDay] = [:]
        func put(_ day: String, _ change: (inout BodyDay) -> Void) { var d = out[day] ?? BodyDay(day: day); change(&d); out[day] = d }
        let span = HKQuery.predicateForSamples(withStart: start, end: now, options: [])
        func daily(_ id: HKQuantityTypeIdentifier, _ options: HKStatisticsOptions) async -> [HKStatistics] {
            let q = HKStatisticsCollectionQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(id), predicate: span), options: options, anchorDate: start, intervalComponents: DateComponents(day: 1))
            return (try? await q.result(for: store))?.statistics() ?? []
        }
        let beats = HKUnit.count().unitDivided(by: .minute())
        for s in await daily(.stepCount, .cumulativeSum) { if let v = s.sumQuantity()?.doubleValue(for: .count()) { put(DayKey.of(s.startDate)) { $0.steps = Int(v) } } }
        for s in await daily(.activeEnergyBurned, .cumulativeSum) { if let v = s.sumQuantity()?.doubleValue(for: .kilocalorie()) { put(DayKey.of(s.startDate)) { $0.energy = Int(v) } } }
        for s in await daily(.distanceWalkingRunning, .cumulativeSum) { if let v = s.sumQuantity()?.doubleValue(for: .meter()) { put(DayKey.of(s.startDate)) { $0.meters = v } } }
        for s in await daily(.restingHeartRate, .discreteAverage) { if let v = s.averageQuantity()?.doubleValue(for: beats) { put(DayKey.of(s.startDate)) { $0.resting = v } } }
        for s in await daily(.respiratoryRate, .discreteAverage) { if let v = s.averageQuantity()?.doubleValue(for: beats) { put(DayKey.of(s.startDate)) { $0.breath = v } } }
        for s in await daily(.oxygenSaturation, .discreteAverage) { if let v = s.averageQuantity()?.doubleValue(for: .percent()) { put(DayKey.of(s.startDate)) { $0.oxygen = v * 100 } } }
        if saved.vo2 == nil || !googleOn {
            let unit = HKUnit(from: "ml/kg*min")
            if let v = await daily(.vo2Max, .discreteAverage).last?.averageQuantity()?.doubleValue(for: unit) { saved.vo2 = v }
        }

        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: span)], sortDescriptors: [SortDescriptor(\.startDate)])
        var nights: [String: [String: [SleepPart]]] = [:]
        for s in (try? await query.result(for: store)) ?? [] {
            guard let value = HKCategoryValueSleepAnalysis(rawValue: s.value) else { continue }
            let stage: SleepStage, vague: Bool
            switch value {
            case .asleepDeep: (stage, vague) = (.deep, false)
            case .asleepREM: (stage, vague) = (.rem, false)
            case .asleepCore: (stage, vague) = (.light, false)
            case .awake: (stage, vague) = (.awake, false)
            case .asleepUnspecified: (stage, vague) = (.light, true)
            default: continue
            }
            // Eine Nacht reicht von 18 Uhr bis 18 Uhr und gehört zum Morgen danach
            let day = DayKey.of(s.startDate.addingTimeInterval(6 * 3600))
            nights[day, default: [:]][s.sourceRevision.source.bundleIdentifier, default: []].append(SleepPart(start: s.startDate, end: s.endDate, stage: stage, vague: vague))
        }
        for (day, sources) in nights { if let n = Night.best(sources) { put(day) { $0.night = n } } }
        // Das Alter einmal übernehmen, danach gilt, was er einstellt
        if UserDefaults.standard.object(forKey: "body.age") == nil, let born = try? store.dateOfBirthComponents(), let year = born.year {
            let years = cal.component(.year, from: now) - year
            if (5...110).contains(years) { age = years }
        }
        return out
    }
    private func readPulse() async -> [(at: Date, bpm: Int)] {
        let start = Calendar.current.startOfDay(for: Date()), beats = HKUnit.count().unitDivided(by: .minute())
        let q = HKStatisticsCollectionQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForSamples(withStart: start, end: Date(), options: [])),
                                                      options: .discreteAverage, anchorDate: start, intervalComponents: DateComponents(minute: 10))
        return ((try? await q.result(for: store))?.statistics() ?? []).compactMap { s in s.averageQuantity().map { (s.startDate, Int($0.doubleValue(for: beats).rounded())) } }
    }

    // MARK: Google

    func connectGoogle(client: String) async throws {
        try await google.signIn(client: client)
        googleOn = true; googleProblem = nil
        await refresh(force: true)
    }
    func leaveGoogle() { google.signOut(); googleOn = false; googleProblem = nil; saved.google = .distantPast }
    /// Vergisst alles, was Timely gelesen hat. In Apple Health und bei Google bleibt es.
    func erase() {
        saved = Saved(); pulse = []
        try? FileManager.default.removeItem(at: file)
    }

    // MARK: Vorschläge

    func ideas(_ events: [DayEvent]) -> [DayEase.Idea] {
        guard let r = recovery else { return [] }
        let slots = events.filter { !$0.isAllDay }.map { DayEase.Slot(id: $0.id, title: $0.title, start: $0.start, end: $0.end) }
        return DayEase.ideas(r.level, events: slots, now: Date(), calendar: .current).filter { !settled.contains($0.id) }
    }
    func settle(_ idea: DayEase.Idea) {
        settled.insert(idea.id)
        UserDefaults.standard.set(Array(settled), forKey: "body.settled." + DayKey.of(Date()))
    }

    // MARK: Bettzeit

    func bedtime(tonight now: Date, events: [DayEvent]) -> (at: Date, first: DayEvent?)? {
        let cal = Calendar.current
        let day = cal.component(.hour, from: now) < 4 ? cal.date(byAdding: .day, value: -1, to: now) ?? now : now
        guard let next = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: day)) else { return nil }
        let first = events.first { !$0.isAllDay && $0.start >= next.addingTimeInterval(4 * 3600) && $0.start < next.addingTimeInterval(14 * 3600) }
        let wakes = saved.days.prefix(14).compactMap { $0.night?.end }
        return BedPlan.bedtime(tonight: now, firstEvent: first?.start, wakes: wakes, target: target, calendar: cal).map { ($0, first) }
    }
    /// Erinnert eine halbe Stunde vorher, heute und morgen.
    func planBed(events: [DayEvent], bite: Int) async {
        var list: [Notice] = []
        let now = Date(), cal = Calendar.current
        if bedOn, appleOn || googleOn {
            for ahead in 0..<2 {
                guard let day = cal.date(byAdding: .day, value: ahead, to: now), let bed = bedtime(tonight: day, events: events) else { continue }
                let key = DayKey.of(day), turn = cal.component(.day, from: day)
                let text = WattCoach.bed(at: bed.at.clock, first: bed.first.map { "\($0.start.clock) \($0.title)" }, bite: bite, turn: turn)
                let at = bed.at.addingTimeInterval(-1800)
                if at > now { list.append(Notice(id: "bed." + key, at: at, title: "Slimely", body: text, rank: .nag, info: ["kind": "bed"])) }
            }
        }
        await Signals.shared.plan(["bed": list])
    }

    /// Beispieldaten für Bildschirmfotos
    func preview() {
        staged = true; loaded = false; googleOn = true
        let cal = Calendar.current, start = cal.startOfDay(for: Date())
        saved.days = (0..<14).map { i in
            let day = cal.date(byAdding: .day, value: -i, to: start) ?? start
            var d = BodyDay(day: DayKey.of(day)), t = day.addingTimeInterval(-2100), parts: [SleepPart] = []
            for (stage, minutes) in [(SleepStage.light, 24), (.deep, 52), (.light, 41), (.rem, 19), (.awake, 6), (.light, 55), (.deep, 33), (.light, 38), (.rem, 34), (.light, 30)] {
                let extra: Int = (i * 7) % 11 + (i == 0 ? -4 : 6)
                let end = t.addingTimeInterval(Double(minutes + extra) * 60)
                parts.append(SleepPart(start: t, end: end, stage: stage)); t = end
            }
            d.night = Night(parts: parts); d.resting = i == 0 ? 63 : 56 + Double((i * 5) % 4); d.hrv = i == 0 ? 41 : 47 + Double((i * 7) % 9)
            d.breath = 14.2 + Double(i % 3) * 0.3; d.oxygen = 96 + Double(i % 2); d.warmth = Double(i % 5) * 0.1 - 0.2; d.steps = i == 0 ? 4312 : 5200 + (i * 1733) % 6000; d.energy = 280 + i * 11; d.meters = 3100
            return d
        }
        saved.vo2 = 46.2
        pulse = []
        for i in 0..<96 {
            var bpm = 58 + (i * 13) % 9
            if i > 42 { bpm += 14 }
            if i >= 60, i <= 64 { bpm += 55 }
            pulse.append((at: start.addingTimeInterval(Double(i) * 600), bpm: bpm))
        }
    }
}
