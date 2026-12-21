import Foundation

enum SleepStage: String, CaseIterable, Codable, Sendable {
    case awake, rem, core, deep, asleep, gap, inBed

    var isAsleep: Bool {
        self == .rem || self == .core || self == .deep || self == .asleep
    }

    var isSpecific: Bool {
        self == .awake || self == .rem || self == .core || self == .deep
    }

    var title: String {
        switch self {
        case .awake: "Awake"
        case .rem: "REM"
        case .core: "Core"
        case .deep: "Deep"
        case .asleep: "Unspecified sleep"
        case .gap: "Unrecorded"
        case .inBed: "In bed"
        }
    }
}

struct SleepDay: Hashable, Comparable, Codable, Identifiable, Sendable {
    // A civil date encoded at UTC midnight so that every day stays one step apart on a chart.
    let date: Date
    var id: Date { date }

    static let utc: Calendar = calendar(in: TimeZone(secondsFromGMT: 0)!)

    init(containing timestamp: Date, in zone: TimeZone) {
        let parts = Self.calendar(in: zone).dateComponents([.year, .month, .day], from: timestamp)
        date = Self.utc.date(from: parts)!
    }

    private init(date: Date) { self.date = date }

    func addingDays(_ count: Int) -> Self {
        Self(date: Self.utc.date(byAdding: .day, value: count, to: date)!)
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.date < rhs.date }

    static func calendar(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
}

struct SleepInput: Sendable {
    let start: Date
    let end: Date
    let stage: SleepStage
    let source: String
    let isAppleWatch: Bool
    var timeZone: TimeZone? = nil
    var timeZoneEstimated: Bool = false

    var evidence: Int { (isAppleWatch ? 2 : 0) + (stage.isSpecific ? 1 : 0) }
}

struct SleepSegment: Codable, Hashable, Sendable {
    let start: Date
    var end: Date
    let stage: SleepStage
    let timeZone: TimeZone?
    var timeZoneEstimated: Bool? = nil

    var seconds: TimeInterval { end.timeIntervalSince(start) }

    func contains(_ date: Date) -> Bool { start <= date && date < end }
}

struct SleepSession: Codable, Identifiable, Sendable {
    let start: Date
    let end: Date
    let timeZone: TimeZone
    let segments: [SleepSegment]
    let inBed: DateInterval?
    var timeZoneEstimated: Bool? = nil

    var id: Date { start }
    var day: SleepDay { SleepDay(containing: end, in: timeZone) }
    var duration: TimeInterval { end.timeIntervalSince(start) }
    var asleepSeconds: TimeInterval { segments.lazy.filter { $0.stage.isAsleep }.map(\.seconds).reduce(0, +) }
    var unknownSeconds: TimeInterval { seconds(in: .gap) }
    var interruptions: Int? {
        guard hasWakeEvidence else { return nil }
        return segments.indices.count { index in
            segments[index].stage == .awake && (index == 0 || segments[index - 1].stage != .awake)
        }
    }
    var awakeMinutes: Double? { hasWakeEvidence ? seconds(in: .awake) / 60 : nil }
    var latencyMinutes: Double? { inBed.map { start.timeIntervalSince($0.start) / 60 } }
    var efficiency: Double? { inBed.map { asleepSeconds / $0.duration * 100 } }
    var onsetClockMinute: Double {
        clockMinute(at: start)
    }
    var wakeClockMinute: Double {
        clockMinute(at: end)
    }

    var likelyDaytimeNap: Bool {
        asleepSeconds < 3 * 3_600 && onsetClockMinute >= 8 * 60 && wakeClockMinute <= 23 * 60
            && onsetClockMinute < wakeClockMinute
    }

    private func clockMinute(at date: Date) -> Double {
        let time = SleepDay.calendar(in: timeZone).dateComponents([.hour, .minute, .second], from: date)
        return Double((time.hour ?? 0) * 60 + (time.minute ?? 0)) + Double(time.second ?? 0) / 60
    }

    private var hasWakeEvidence: Bool { segments.contains { $0.stage.isSpecific } }

    func seconds(in stage: SleepStage) -> TimeInterval {
        segments.lazy.filter { $0.stage == stage }.map(\.seconds).reduce(0, +)
    }

    func stage(at date: Date) -> SleepStage? {
        var lower = 0
        var upper = segments.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if segments[middle].end <= date { lower = middle + 1 } else { upper = middle }
        }
        guard lower < segments.count, segments[lower].contains(date) else { return nil }
        return segments[lower].stage
    }
}

enum SleepAnalysis {
    static func sessions(from input: [SleepInput], fallbackZone: TimeZone) -> [SleepSession] {
        let valid = input.filter { $0.end > $0.start }
        let inBed = inBedIntervals(from: valid.filter { $0.stage == .inBed })
        let segments = normalize(valid.filter { $0.stage != .inBed })
        let sleepIndices = segments.indices.filter { segments[$0].stage.isAsleep }
        guard let first = sleepIndices.first else { return [] }

        var ranges: [ClosedRange<Int>] = []
        var start = first
        var last = first
        for index in sleepIndices.dropFirst() {
            let separation = segments[index].start.timeIntervalSince(segments[last].end)
            let bridge = segments[(last + 1)..<index]
            if separation > 60 * 60 && !bridge.allSatisfy({ $0.stage == .awake }) {
                ranges.append(start...last)
                start = index
            }
            last = index
        }
        ranges.append(start...last)

        return ranges.map { indices in
            let period = Array(segments[indices])
            let first = period[0]
            let last = period[period.count - 1]
            let zoneSample = period.last { $0.timeZone != nil && $0.timeZoneEstimated != true }
                ?? period.last { $0.timeZone != nil }
            let zone = zoneSample?.timeZone ?? fallbackZone
            let bed = inBed
                .filter { $0.start <= first.start && $0.end >= last.end }
                .min { $0.duration < $1.duration }
            return SleepSession(start: first.start, end: last.end, timeZone: zone, segments: period, inBed: bed,
                                timeZoneEstimated: zoneSample?.timeZone == nil || zoneSample?.timeZoneEstimated == true)
        }
    }

    private static func normalize(_ samples: [SleepInput]) -> [SleepSegment] {
        var starts: [Date: [Int]] = [:]
        var ends: [Date: [Int]] = [:]
        for (index, sample) in samples.enumerated() {
            starts[sample.start, default: []].append(index)
            ends[sample.end, default: []].append(index)
        }
        let boundaries = Set(starts.keys).union(ends.keys).sorted()
        var segments: [SleepSegment] = []
        var active: Set<Int> = []
        for (start, end) in zip(boundaries, boundaries.dropFirst()) {
            active.subtract(ends[start] ?? [])
            active.formUnion(starts[start] ?? [])
            let candidates = active.map { samples[$0] }
            let priority = candidates.map(\.evidence).max()
            let leading = candidates.filter { $0.evidence == priority }
            let stages = Set(leading.map(\.stage))
            let stage = stages.count == 1 ? stages.first! : .gap
            let observedZones = Set(leading.filter { !$0.timeZoneEstimated }.compactMap(\.timeZone))
            let zones = observedZones.isEmpty ? Set(leading.compactMap(\.timeZone)) : observedZones
            let zone = zones.count == 1 ? zones.first : nil
            let estimated = zone != nil && observedZones.isEmpty
            if let last = segments.last, last.stage == stage, last.timeZone == zone, last.timeZoneEstimated == estimated {
                segments[segments.count - 1].end = end
            } else {
                segments.append(SleepSegment(start: start, end: end, stage: stage, timeZone: zone, timeZoneEstimated: estimated))
            }
        }
        return segments
    }

    private static func inBedIntervals(from samples: [SleepInput]) -> [DateInterval] {
        Dictionary(grouping: samples, by: \.source).values.flatMap { source -> [DateInterval] in
            var intervals: [DateInterval] = []
            for sample in source.sorted(by: { $0.start < $1.start }) {
                if let last = intervals.last, sample.start <= last.end {
                    intervals[intervals.count - 1] = DateInterval(start: last.start, end: max(last.end, sample.end))
                } else {
                    intervals.append(DateInterval(start: sample.start, end: sample.end))
                }
            }
            return intervals
        }
    }
}
