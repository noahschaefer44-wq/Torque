import Foundation

/// Liest die Antworten der Google Health API. Zahlen kommen dort mal als Zahl, mal als Text.
public enum GoogleHealth {
    public enum Daily: String, CaseIterable, Sendable {
        case resting = "daily-resting-heart-rate", hrv = "daily-heart-rate-variability", breath = "daily-respiratory-rate", oxygen = "daily-oxygen-saturation", warmth = "daily-sleep-temperature-derivations", vo2 = "daily-vo2-max"
        var field: String {
            switch self { case .resting: "dailyRestingHeartRate"; case .hrv: "dailyHeartRateVariability"; case .breath: "dailyRespiratoryRate"; case .oxygen: "dailyOxygenSaturation"; case .warmth: "dailySleepTemperatureDerivations"; case .vo2: "dailyVo2Max" }
        }
    }
    private static func points(_ data: Data, _ list: String = "dataPoints") -> [[String: Any]] {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?[list] as? [[String: Any]] ?? []
    }
    static func number(_ v: Any?) -> Double? {
        if let s = v as? String { return Double(s) }
        return (v as? NSNumber)?.doubleValue
    }
    static func day(_ v: Any?) -> String? {
        guard let d = v as? [String: Any], let y = number(d["year"]), let m = number(d["month"]), let t = number(d["day"]), y > 2000 else { return nil }
        return String(format: "%04d-%02d-%02d", Int(y), Int(m), Int(t))
    }
    static func date(_ v: Any?) -> Date? {
        guard let s = v as? String else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }

    /// Tag zu Wert. Bei der Temperatur ist es der Abstand zum eigenen Normalwert.
    public static func daily(_ kind: Daily, _ data: Data) -> [String: Double] {
        var out: [String: Double] = [:]
        for p in points(data) {
            // Der Name schreibt sich in der Doku mal VO2, mal Vo2
            guard let v = (p[kind.field] ?? p.first { $0.key.lowercased() == kind.field.lowercased() }?.value) as? [String: Any], let day = day(v["date"]) else { continue }
            let value: Double? = switch kind {
            case .resting: number(v["beatsPerMinute"])
            case .hrv: number(v["averageHeartRateVariabilityMilliseconds"])
            case .breath: number(v["breathsPerMinute"])
            case .oxygen: number(v["averagePercentage"])
            case .warmth: number(v["nightlyTemperatureCelsius"]).flatMap { n in number(v["baselineTemperatureCelsius"]).map { n - $0 } }
            case .vo2: number(v["vo2Max"])
            }
            if let value, value.isFinite, out[day] == nil { out[day] = value }
        }
        return out
    }

    /// Nächte nach dem Tag des Aufwachens
    public static func nights(_ data: Data, calendar: Calendar) -> [String: Night] {
        var out: [String: Night] = [:]
        for p in points(data) {
            guard let s = p["sleep"] as? [String: Any], let span = s["interval"] as? [String: Any], let a = date(span["startTime"]), let b = date(span["endTime"]), b > a else { continue }
            if ((s["metadata"] ?? p["metadata"]) as? [String: Any])?["nap"] as? Bool == true { continue }
            var parts = (s["stages"] as? [[String: Any]] ?? []).compactMap { g -> SleepPart? in
                guard let from = date(g["startTime"]), let to = date(g["endTime"]), to > from, let type = (g["type"] as? String)?.uppercased() else { return nil }
                let stage: SleepStage = type.contains("DEEP") ? .deep : type.contains("REM") ? .rem : type.contains("AWAKE") || type.contains("RESTLESS") ? .awake : .light
                return SleepPart(start: from, end: to, stage: stage, vague: type.contains("ASLEEP"))
            }
            if parts.isEmpty { parts = [SleepPart(start: a, end: b, stage: .light, vague: true)] }
            let night = Night(parts: parts), c = calendar.dateComponents([.year, .month, .day], from: b)
            let key = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
            if night.asleep > out[key]?.asleep ?? 0 { out[key] = night }
        }
        return out
    }

    /// Schritte je Tag aus `dailyRollUp`
    public static func steps(_ data: Data) -> [String: Int] {
        var out: [String: Int] = [:]
        for p in points(data, "rollupDataPoints") {
            guard let from = p["civilStartTime"] as? [String: Any], let day = day(from["date"] ?? from), let n = number((p["steps"] as? [String: Any])?["countSum"]) else { continue }
            out[day] = Int(n)
        }
        return out
    }
    public static func stepsRequest(from: Date, to: Date, calendar: Calendar) -> Data {
        func civil(_ d: Date) -> [String: Any] {
            let c = calendar.dateComponents([.year, .month, .day], from: d)
            return ["date": ["year": c.year ?? 0, "month": c.month ?? 0, "day": c.day ?? 0], "time": ["hours": 0, "minutes": 0, "seconds": 0, "nanos": 0]]
        }
        return (try? JSONSerialization.data(withJSONObject: ["range": ["start": civil(from), "end": civil(to)], "windowSizeDays": 1], options: [.sortedKeys])) ?? Data()
    }
}
