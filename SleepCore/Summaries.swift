import Foundation

struct SleepGoals: Codable, Equatable, Sendable {
    var durationMinutes = CoachingEvidence.adultSleepMinutes
    var bedtimeMinute: Int?
}

struct NightFinding: Codable, Equatable, Sendable {
    let metric: TrendMetric
    let value: Double
    let change: Double
}

struct WorkoutObservation: Codable, Equatable, Sendable {
    let minutesBeforeSleep: Double
    let heartRate: Double
    let change: Double
    let usualHigh: Double

    var elevated: Bool { change >= 5 && heartRate > usualHigh }

    static func compare(_ report: NightReport, with history: [NightReport]) -> Self? {
        guard let workout = report.workoutBeforeSleep, let pulse = report.firstHourHeartRate,
              pulse.enoughForComparison else { return nil }
        let start = report.day.addingDays(-28)
        // Compare against nights without a recorded late workout, including
        // earlier workouts. Repeated late workouts cannot inflate the reference.
        let prior = history.filter {
            start <= $0.day && $0.day < report.day && $0.main.isCoachingEligible
                && ($0.workoutBeforeSleep?.minutesBeforeSleep ?? .infinity) > CoachingEvidence.lateWorkoutMinutes
        }
            .compactMap { $0.firstHourHeartRate }
            .filter(\.enoughForComparison)
            .map(\.median)
            .sorted()
        guard prior.count >= 7 else { return nil }
        return Self(minutesBeforeSleep: workout.minutesBeforeSleep, heartRate: pulse.median,
                    change: pulse.median - Statistics.quantile(0.5, sorted: prior),
                    usualHigh: Statistics.quantile(0.75, sorted: prior))
    }
}

struct NightRecap: Codable, Equatable, Identifiable, Sendable {
    enum State: String, Codable, Sendable {
        case changes, typical, learning, incomplete
    }

    let day: SleepDay
    let state: State
    let findings: [NightFinding]
    let sleepMinutes: Double
    let measurements: [TrendMetric: Double]
    let comparisonCount: Int
    var workout: WorkoutObservation? = nil
    var historicalReview: DailyCheckIn? = nil

    var id: SleepDay { day }
}

struct CoachingNight: Codable, Equatable, Sendable {
    let day: SleepDay
    let start: Date
    let end: Date
    let zone: TimeZone
    let sleepSeconds: TimeInterval
    let awakeMinutes: Double?
    let missingSeconds: TimeInterval
    let wristTemperature: Double?
    let heartRateFirstHour: Double?
    let workoutGap: Double?
    var vitalMeasurements: [TrendMetric: Double]? = nil
    var breathingCategory: BreathingCategory? = nil
    var estimatedLatency: Double? = nil

    init(_ report: NightReport) {
        day = report.day
        start = report.main.start
        end = report.main.end
        zone = report.main.timeZone
        sleepSeconds = report.main.asleepSeconds
        awakeMinutes = report.main.awakeMinutes
        missingSeconds = report.main.unknownSeconds
        wristTemperature = report.vitals[.temperature]?.samples.median
        heartRateFirstHour = report.firstHourHeartRate.flatMap { $0.enoughForComparison ? $0.median : nil }
        workoutGap = report.workoutBeforeSleep?.minutesBeforeSleep
        vitalMeasurements = Dictionary(uniqueKeysWithValues: TrendMetric.allCases.compactMap { metric in
            guard metric.vital != nil, metric.isUsable(in: report), let value = metric.value(in: report) else {
                return nil
            }
            return (metric, value)
        })
        breathingCategory = report.vitals[.disturbances]?.category
        estimatedLatency = report.main.latencyMinutes
    }
}

struct SummaryLog: Codable, Sendable {
    var recaps: [NightRecap] = []
    var checkIns: [DailyCheckIn] = []

    var days: [SleepDay] {
        Set(recaps.map(\.day)).union(checkIns.map(\.day)).sorted(by: >)
    }

    func updating(reports: [NightReport], today: SleepDay, goals: SleepGoals, createToday: Bool = true) -> Self {
        let eligible = reports.filter { $0.main.permitsCoaching(near: goals.bedtimeMinute) }
        let previousRecaps = Dictionary(recaps.map { ($0.day, $0) }, uniquingKeysWith: { newer, _ in newer })
        var recaps = reports.map { report in
            let recap = NightSummary.make(for: report, history: eligible, bedtime: goals.bedtimeMinute)
            if report.day < today.addingDays(-28), let previous = previousRecaps[report.day],
               previous.measurements == recap.measurements, previous.workout == recap.workout,
               previous.comparisonCount > recap.comparisonCount {
                return previous
            }
            return recap
        }

        let byDay = Dictionary(reports.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        let inputs = Dictionary(uniqueKeysWithValues: byDay.map { ($0.key, CoachingNight($0.value)) })
        let prior = Dictionary(checkIns.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        let wanted = createToday ? Set(prior.keys).union([today]) : Set(prior.keys)
        let retention = today.addingDays(-89)
        var entries: [SleepDay: DailyCheckIn] = [:]
        for day in wanted.sorted() where day >= retention {
            guard let report = byDay[day] else { continue }
            let saved = prior[day]
            let dayGoals = day == today && createToday ? goals : (saved?.goals ?? goals)
            guard report.main.permitsCoaching(near: dayGoals.bedtimeMinute) else { continue }
            let start = max(day.addingDays(-41), retention)
            let evidence = inputs.keys.filter { start <= $0 && $0 <= day }.sorted().compactMap { inputs[$0] }
            let previous = entries.values.filter { day.addingDays(-7) <= $0.day && $0.day < day }
                .max { $0.day < $1.day }
            let lastWorkout = entries.values.filter { day.addingDays(-7) <= $0.day && $0.day < day }
                .filter { if case .earlierWorkout = $0.advice { return true }; return false }
                .max { $0.day < $1.day }?.advice
            let workoutStillRecorded = saved?.evidence?.filter { $0.workoutGap != nil }
                .allSatisfy { $0.day < retention || inputs[$0.day]?.workoutGap == $0.workoutGap } ?? false
            let sameInputs = saved?.evidence?.filter { $0.day >= retention } == evidence
            let keepIssued = saved?.goals == dayGoals && (
                sameInputs || saved?.advice?.addresses(.lateWorkout) != true || workoutStillRecorded
            )
            let memory = entries.values.filter { day.addingDays(-28) <= $0.day && $0.day < day }
                .sorted { $0.day < $1.day }
            var entry = SleepCoach.checkIn(for: report, history: reports, previous: previous, goals: dayGoals,
                                           lastWorkoutAdvice: lastWorkout, issuedAdvice: keepIssued ? saved?.advice : nil,
                                           memory: memory)
            // Keep historical guidance after its comparison window ages out. A
            // change to a known source inside retention takes the recomputed path.
            if day < today, let saved, sameInputs, day.addingDays(-41) < retention,
               entry.pattern == nil, saved.progress?.advice == entry.progress?.advice {
                entry = saved
            }
            entry.evidence = evidence
            entries[day] = entry
        }
        // Backfill the pattern context for imported nights without inventing
        // advice that was never issued or using it as an intervention outcome.
        for index in recaps.indices {
            let day = recaps[index].day
            recaps[index].historicalReview = nil
            guard day < today, entries[day] == nil, let report = byDay[day],
                  report.main.permitsCoaching(near: goals.bedtimeMinute) else { continue }
            recaps[index].historicalReview = SleepCoach.checkIn(for: report, history: reports,
                previous: nil, goals: goals, retrospective: true)
        }
        return SummaryLog(recaps: recaps.sorted { $0.day > $1.day },
                          checkIns: entries.values.sorted { $0.day > $1.day })
    }
}

struct NightArchiveDocument: Codable, Sendable {
    var version = 3
    var reports: [NightReport] = []
    var summaries: SummaryLog? = SummaryLog()
    var inferredZones: [UUID: InferredSleepZone]? = nil
    var lastFullRefresh: Date? = nil
}

struct InferredSleepZone: Codable, Equatable, Sendable {
    let zone: TimeZone
    let end: Date

    static func resolve(id: UUID, start: Date, end: Date, on currentZone: TimeZone,
                        saved: [UUID: Self], previousReports: [NightReport]) -> Self {
        if let previous = saved[id] { return previous }
        // Archives created before per-sample inference can preserve the zone of
        // matching historical intervals on their first refresh after migration.
        let previous = previousReports.lazy
            .flatMap { [$0.main] + $0.otherSleep }
            .first { $0.start <= start && end <= $0.end }
        return Self(zone: previous?.timeZone ?? currentZone, end: end)
    }
}

enum NightSummary {
    private static let thresholds: [(TrendMetric, Double)] = [
        (.onset, 60), (.duration, 45), (.awake, 20),
        (.temperature, 0.4), (.heartRate, 5), (.respiratoryRate, 2),
        (.rmssd, 10), (.sdnn, 10), (.oxygen, 3)
    ]

    static func make(for report: NightReport, history: [NightReport], bedtime: Int? = nil) -> NightRecap {
        let minutes = report.main.asleepSeconds / 60
        guard report.main.permitsCoaching(near: bedtime) else {
            return NightRecap(day: report.day, state: .incomplete, findings: [], sleepMinutes: minutes,
                             measurements: [:], comparisonCount: 0)
        }

        var measurements: [TrendMetric: Double] = [:]
        var compared: Set<TrendMetric> = []
        var differences: [(finding: NightFinding, magnitude: Double)] = []
        for (metric, floor) in thresholds {
            guard metric.isUsable(in: report), let reading = metric.value(in: report) else { continue }
            measurements[metric] = reading
            let compatible = metric == .onset ? history.filter { $0.main.sharesClock(with: report.main) } : history
            guard let baseline = Statistics.baseline(for: metric, before: report.day, history: compatible) else { continue }
            compared.insert(metric)
            let value = metric == .onset ? Statistics.unwrapClock(reading, around: baseline.median) : reading
            let change = value - baseline.median
            let minimum = (metric == .rmssd || metric == .sdnn) ? max(floor, baseline.median * 0.25) : floor
            let outside = max(baseline.low - value, value - baseline.high)
            guard abs(change) + 0.000_001 >= minimum, outside > 0 else { continue }
            let finding = NightFinding(metric: metric, value: reading, change: change)
            differences.append((finding, outside / max(minimum, baseline.high - baseline.low)))
        }

        let workout = WorkoutObservation.compare(report, with: history).flatMap {
            $0.minutesBeforeSleep <= CoachingEvidence.lateWorkoutMinutes && $0.elevated ? $0 : nil
        }
        let findings = differences.filter { workout == nil || $0.finding.metric != .heartRate }.sorted {
            if $0.magnitude == $1.magnitude { return $0.finding.metric.rawValue < $1.finding.metric.rawValue }
            return $0.magnitude > $1.magnitude
        }.prefix(workout == nil ? 2 : 1).map(\.finding)
        let hasSleepBaseline = compared.contains(.onset) && compared.contains(.duration)
        let state: NightRecap.State = findings.isEmpty && workout == nil ? (hasSleepBaseline ? .typical : .learning) : .changes
        return NightRecap(day: report.day, state: state, findings: findings, sleepMinutes: minutes,
                         measurements: measurements, comparisonCount: compared.count, workout: workout)
    }
}

extension SleepSession {
    var isCoachingEligible: Bool { permitsCoaching(near: nil) }

    func permitsCoaching(near bedtime: Int?) -> Bool {
        guard duration >= 90 * 60, unknownSeconds <= duration * 0.15 else { return false }
        guard likelyDaytimeNap else { return true }
        guard let bedtime else { return false }
        let start = Statistics.unwrapClock(onsetClockMinute, around: Double(bedtime))
        return abs(start - Double(bedtime)) <= 3 * 60
    }

    func sharesClock(with other: SleepSession) -> Bool {
        timeZone.secondsFromGMT(for: end) == other.timeZone.secondsFromGMT(for: end)
    }
}
