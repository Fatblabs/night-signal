import Foundation

enum Vital: String, CaseIterable, Codable, Identifiable, Sendable {
    case heartRate, respiratoryRate, rmssd, sdnn, temperature, disturbances, oxygen

    var id: Self { self }

    var title: String {
        switch self {
        case .heartRate: "Heart rate"
        case .respiratoryRate: "Breathing rate"
        case .rmssd: "HRV · RMSSD"
        case .sdnn: "HRV · SDNN"
        case .temperature: "Wrist temperature"
        case .disturbances: "Breathing disturbances"
        case .oxygen: "Blood oxygen"
        }
    }

    var unit: String {
        switch self {
        case .heartRate: "bpm"
        case .respiratoryRate: "br/min"
        case .rmssd, .sdnn: "ms"
        case .temperature: "°C"
        case .disturbances: ""
        case .oxygen: "%"
        }
    }

    var isNightly: Bool { self == .temperature || self == .disturbances }
    var isComparableByStage: Bool { self == .heartRate || self == .respiratoryRate }
}

enum BreathingCategory: String, Codable, Sendable {
    case elevated = "Elevated"
    case notElevated = "Not elevated"
}

struct VitalReading: Identifiable, Sendable {
    let id: UUID
    let kind: Vital
    let start: Date
    let end: Date
    let value: Double
    var category: BreathingCategory? = nil

    var time: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }
}

struct SampleSummary: Codable, Sendable {
    let count: Int
    let median: Double
    let low: Double
    let high: Double
    let span: TimeInterval

    init?(_ readings: [VitalReading]) {
        let values = readings.map(\.value).sorted()
        guard let low = values.first, let high = values.last,
              let start = readings.map(\.time).min(), let end = readings.map(\.time).max() else { return nil }
        self.count = values.count
        self.median = Statistics.quantile(0.5, sorted: values)
        self.low = low
        self.high = high
        self.span = end.timeIntervalSince(start)
    }

    var enoughForComparison: Bool { count >= 3 && span >= 10 * 60 }
}

struct VitalSummary: Codable, Sendable {
    let samples: SampleSummary
    let stages: [SleepStage: SampleSummary]
    let early: SampleSummary?
    let late: SampleSummary?
    let category: BreathingCategory?

    init?(kind: Vital, readings: [VitalReading], session: SleepSession) {
        guard let summary = SampleSummary(readings) else { return nil }
        self.samples = summary
        self.category = readings.first?.category
        if kind.isComparableByStage {
            let groups = Dictionary(grouping: readings) { session.stage(at: $0.time) ?? .gap }
            let stages = groups.compactMapValues(SampleSummary.init)
            let coveredStages = stages.filter { $0.value.enoughForComparison }
            self.stages = coveredStages.count >= 2 ? coveredStages : [:]
            let third = session.duration / 3
            let early = SampleSummary(readings.filter { $0.time < session.start.addingTimeInterval(third) })
            let late = SampleSummary(readings.filter { $0.time >= session.end.addingTimeInterval(-third) })
            if let early, let late, early.enoughForComparison && late.enoughForComparison {
                self.early = early
                self.late = late
            } else {
                self.early = nil
                self.late = nil
            }
        } else {
            self.stages = [:]
            self.early = nil
            self.late = nil
        }
    }
}

struct NightReport: Codable, Identifiable, Sendable {
    let main: SleepSession
    let otherSleep: [SleepSession]
    var vitals: [Vital: VitalSummary]
    var firstHourHeartRate: SampleSummary? = nil
    var workoutBeforeSleep: WorkoutBeforeSleep? = nil

    var day: SleepDay { main.day }
    var id: SleepDay { day }
}

struct WorkoutBeforeSleep: Codable, Equatable, Sendable {
    let minutesBeforeSleep: Double
}

struct RecordedWorkout: Sendable {
    let end: Date
}

struct AnalysisResult: Sendable {
    let nights: [NightReport]
    let readingsByNight: [SleepDay: [Vital: [VitalReading]]]
}

extension SleepAnalysis {
    static func joinSplitNights(_ sessions: [SleepSession]) -> [SleepSession] {
        var periods: [SleepSession] = []
        for next in sessions.sorted(by: { $0.start < $1.start }) {
            guard let first = periods.last, let joined = joinOvernight(first, next) else {
                periods.append(next)
                continue
            }
            periods[periods.count - 1] = joined
        }
        return periods
    }

    private static func joinOvernight(_ first: SleepSession, _ next: SleepSession) -> SleepSession? {
        let gap = next.start.timeIntervalSince(first.end)
        guard gap > 0, gap <= 2 * 3_600, first.asleepSeconds >= 3_600, next.asleepSeconds >= 3_600,
              next.end.timeIntervalSince(first.start) <= 14 * 3_600, first.sharesClock(with: next) else { return nil }
        let sharedBed = [first.inBed, next.inBed].compactMap { $0 }
            .first { $0.start <= first.start && next.end <= $0.end }
        guard sharedBed != nil || (first.wakeClockMinute >= 21 * 60 || first.wakeClockMinute <= 8 * 60)
            && (next.onsetClockMinute >= 21 * 60 || next.onsetClockMinute <= 9 * 60) else { return nil }
        let unknown = SleepSegment(start: first.end, end: next.start, stage: .gap, timeZone: nil)
        return SleepSession(start: first.start, end: next.end, timeZone: next.timeZone,
                            segments: first.segments + [unknown] + next.segments, inBed: sharedBed,
                            timeZoneEstimated: first.timeZoneEstimated == true || next.timeZoneEstimated == true)
    }

    static func primarySessions(from sessions: [SleepSession]) -> [SleepSession] {
        Dictionary(grouping: sessions, by: \.day).values.compactMap { periods -> SleepSession? in
            periods.max {
                if $0.likelyDaytimeNap != $1.likelyDaytimeNap { return $0.likelyDaytimeNap }
                if $0.asleepSeconds == $1.asleepSeconds { return $0.end < $1.end }
                return $0.asleepSeconds < $1.asleepSeconds
            }
        }.sorted { $0.start < $1.start }
    }

    static func reports(sessions: [SleepSession], readings: [VitalReading],
                        workouts: [RecordedWorkout] = []) -> AnalysisResult {
        let sessions = joinSplitNights(sessions)
        let nights = Dictionary(grouping: sessions, by: \.day)
        let mainSessions = primarySessions(from: sessions)

        let unique = Dictionary(grouping: readings.filter { $0.value.isFinite && $0.end >= $0.start }, by: \.id)
        let ordered = unique.values.compactMap(\.first).sorted {
            if $0.time == $1.time { return $0.id.uuidString < $1.id.uuidString }
            return $0.time < $1.time
        }
        var values: [SleepDay: [Vital: [VitalReading]]] = [:]
        var aggregates: [SleepDay: [Vital: (reading: VitalReading, overlap: TimeInterval)]] = [:]
        var sessionIndex = 0
        for reading in ordered where !reading.kind.isNightly {
            while sessionIndex < mainSessions.count && mainSessions[sessionIndex].end <= reading.time {
                sessionIndex += 1
            }
            guard sessionIndex < mainSessions.count else { break }
            let session = mainSessions[sessionIndex]
            if session.stage(at: reading.time)?.isAsleep == true {
                values[session.day, default: [:]][reading.kind, default: []].append(reading)
            }
        }
        for reading in ordered where reading.kind.isNightly {
            let matching = mainSessions.compactMap { session -> (SleepDay, TimeInterval)? in
                let overlap = min(session.end, reading.end).timeIntervalSince(max(session.start, reading.start))
                if overlap > 0 || (reading.start == reading.end && session.stage(at: reading.time)?.isAsleep == true) {
                    return (session.day, max(overlap, 0))
                }
                return nil
            }
            guard let (day, overlap) = matching.max(by: { $0.1 < $1.1 }) else { continue }
            let previous = aggregates[day]?[reading.kind]
            if overlap >= (previous?.overlap ?? -1) {
                aggregates[day, default: [:]][reading.kind] = (reading, overlap)
            }
        }
        for (day, data) in aggregates {
            for (kind, entry) in data { values[day, default: [:]][kind] = [entry.reading] }
        }
        let workoutEnds = workouts.map(\.end).sorted(by: >)
        let reports = mainSessions.reversed().map { session in
            let summaries = (values[session.day] ?? [:]).reduce(into: [Vital: VitalSummary]()) { summary, entry in
                summary[entry.key] = VitalSummary(kind: entry.key, readings: entry.value, session: session)
            }
            let other = (nights[session.day] ?? []).filter { $0.id != session.id }.sorted { $0.start < $1.start }
            let hourEnd = session.start.addingTimeInterval(3_600)
            let firstHour = SampleSummary((values[session.day]?[.heartRate] ?? []).filter { $0.time < hourEnd })
            let workout = workoutEnds.first { $0 <= session.start && session.start.timeIntervalSince($0) <= 8 * 3_600 }
                .map { WorkoutBeforeSleep(minutesBeforeSleep: session.start.timeIntervalSince($0) / 60) }
            return NightReport(main: session, otherSleep: other, vitals: summaries,
                               firstHourHeartRate: firstHour, workoutBeforeSleep: workout)
        }
        return AnalysisResult(nights: reports, readingsByNight: values)
    }
}
