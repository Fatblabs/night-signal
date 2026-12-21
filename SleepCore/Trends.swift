import Foundation

enum TrendMetric: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    case duration, onset, awake, interruptions
    case heartRate, respiratoryRate, rmssd, sdnn, temperature, disturbances, oxygen

    var id: Self { self }

    var vital: Vital? {
        switch self {
        case .heartRate: .heartRate
        case .respiratoryRate: .respiratoryRate
        case .rmssd: .rmssd
        case .sdnn: .sdnn
        case .temperature: .temperature
        case .disturbances: .disturbances
        case .oxygen: .oxygen
        default: nil
        }
    }

    var title: String {
        switch self {
        case .duration: "Time asleep"
        case .onset: "Sleep onset"
        case .awake: "Recorded awake"
        case .interruptions: "Interruptions"
        default: vital?.title ?? ""
        }
    }

    var unit: String {
        switch self {
        case .duration, .onset, .awake: "min"
        default: vital?.unit ?? ""
        }
    }

    func value(in report: NightReport) -> Double? {
        switch self {
        case .duration: report.main.asleepSeconds / 60
        case .onset: report.main.onsetClockMinute
        case .awake: report.main.awakeMinutes
        case .interruptions: report.main.interruptions.map(Double.init)
        default: vital.flatMap { report.vitals[$0]?.samples.median }
        }
    }

    func isUsable(in report: NightReport) -> Bool {
        guard value(in: report) != nil else { return false }
        if let vital, !vital.isNightly {
            return report.vitals[vital]?.samples.enoughForComparison == true
        }
        return report.main.unknownSeconds <= report.main.duration * 0.15 || vital != nil
    }
}

struct Baseline: Sendable {
    let count: Int
    let low: Double
    let median: Double
    let high: Double
}

enum Statistics {
    static func quantile(_ fraction: Double, sorted: [Double]) -> Double {
        let position = Double(sorted.count - 1) * fraction
        let lower = Int(position.rounded(.down))
        let upper = Int(position.rounded(.up))
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }

    static func baseline(for metric: TrendMetric, before day: SleepDay, history: [NightReport]) -> Baseline? {
        let first = day.addingDays(-28)
        let values = history.filter { first <= $0.day && $0.day < day && metric.isUsable(in: $0) }
            .sorted { $0.day < $1.day }
            .compactMap { metric.value(in: $0) }
        guard values.count >= 7, let latest = values.last else { return nil }
        let sorted = (metric == .onset ? values.map { unwrapClock($0, around: latest) } : values).sorted()
        return Baseline(count: sorted.count, low: quantile(0.25, sorted: sorted),
                        median: quantile(0.50, sorted: sorted), high: quantile(0.75, sorted: sorted))
    }

    static func unwrapClock(_ minutes: Double, around reference: Double) -> Double {
        minutes + ((reference - minutes) / 1_440).rounded() * 1_440
    }
}

struct HistoryCoverage: Sendable {
    let sleepFrom: Date
    let sleepReadable: Bool
    var sleepAccessFrom: Date = .distantPast
    let vitalReadFrom: [Vital: Date]
    let workoutReadFrom: Date?
}

struct ReconciledNights: Sendable {
    let saved: [NightReport]
    let visible: [NightReport]

    var hasHiddenValues: Bool {
        guard saved.count == visible.count else { return true }
        return zip(saved, visible).contains {
            $0.vitals.count != $1.vitals.count || $0.workoutBeforeSleep != $1.workoutBeforeSleep
        }
    }
}

enum NightHistory {
    static func reconciled(fresh: [NightReport], cached: [NightReport], today: SleepDay,
                           coverage: HistoryCoverage) -> ReconciledNights {
        let firstDay = today.addingDays(-89)
        let retained = cached.filter { $0.day >= firstDay }
        guard coverage.sleepReadable else {
            // A successful empty HealthKit query can also mean read permission was revoked.
            return ReconciledNights(saved: retained, visible: [])
        }

        var byDay = Dictionary(retained.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        let freshDays = Set(fresh.map(\.day))
        for cached in retained where cached.main.start >= coverage.sleepFrom && !freshDays.contains(cached.day) {
            byDay.removeValue(forKey: cached.day)
        }
        for incoming in fresh where incoming.day >= firstDay {
            // A query that starts in the middle of an already saved night cannot replace it.
            let old = byDay[incoming.day]
            if let old, old.main.start < coverage.sleepFrom, incoming.main.start > old.main.start { continue }

            var report = incoming
            if let old {
                for (kind, value) in old.vitals where coverage.vitalReadFrom[kind] == nil {
                    report.vitals[kind] = value
                }
                if coverage.vitalReadFrom[.heartRate] == nil, old.main.start == report.main.start {
                    report.firstHourHeartRate = old.firstHourHeartRate
                }
                if coverage.workoutReadFrom == nil, let workout = old.workoutBeforeSleep {
                    let workoutEnd = old.main.start.addingTimeInterval(-workout.minutesBeforeSleep * 60)
                    let gap = report.main.start.timeIntervalSince(workoutEnd) / 60
                    if (0...480).contains(gap) { report.workoutBeforeSleep = WorkoutBeforeSleep(minutesBeforeSleep: gap) }
                }
            }
            byDay[report.day] = report
        }

        let saved = byDay.values.sorted { $0.day > $1.day }
        let visible = saved.filter { $0.main.start >= coverage.sleepAccessFrom }.map { stored -> NightReport in
            var report = stored
            report.vitals = stored.vitals.filter { kind, _ in
                guard let floor = coverage.vitalReadFrom[kind] else { return false }
                return stored.main.start >= floor
            }
            if report.vitals[.heartRate] == nil { report.firstHourHeartRate = nil }
            if let workout = stored.workoutBeforeSleep {
                let end = stored.main.start.addingTimeInterval(-workout.minutesBeforeSleep * 60)
                if coverage.workoutReadFrom.map({ end >= $0 }) != true { report.workoutBeforeSleep = nil }
            }
            return report
        }
        return ReconciledNights(saved: saved, visible: visible)
    }
}
