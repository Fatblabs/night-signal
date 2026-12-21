import Foundation

struct SleepPattern: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case lateOnset, shortSleep, variableWake, interruptedSleep, warmerWrist, lateWorkout
        case variableOnset, unusualVitals, breathingDisturbances, longLatency
    }

    let kind: Kind
    let matchingNights: Int
    let observedNights: Int
    let reference: Double
    var metrics: [TrendMetric]? = nil
}

enum SleepAdvice: Codable, Equatable, Sendable {
    case bedtime(target: Int, goal: Int)
    case moreSleep(target: Int, goal: Int)
    case steadyWake(target: Int)
    case quietRoom
    case quieterWindDown
    case coolRoom
    case earlierWorkout(previousGap: Int)
    case steadyBedtime(target: Int)
    case reviewVitals
    case reviewBreathing
    case reviewSleep
    case relaxBeforeBed
    case warmBathBeforeBed

    func addresses(_ kind: SleepPattern.Kind) -> Bool {
        switch (self, kind) {
        case (.bedtime, .lateOnset), (.moreSleep, .shortSleep), (.steadyWake, .variableWake),
             (.steadyBedtime, .variableOnset), (.quietRoom, .interruptedSleep),
             (.quieterWindDown, .interruptedSleep), (.reviewSleep, .interruptedSleep),
             (.relaxBeforeBed, .longLatency), (.warmBathBeforeBed, .longLatency), (.reviewSleep, .longLatency),
             (.coolRoom, .warmerWrist), (.reviewVitals, .warmerWrist),
             (.reviewVitals, .unusualVitals), (.earlierWorkout, .lateWorkout),
             (.reviewBreathing, .breathingDisturbances):
            return true
        default:
            return false
        }
    }
}

struct AdviceProgress: Codable, Equatable, Sendable {
    enum Outcome: String, Codable, Sendable {
        case met, missed, improved, ongoing
    }

    let advice: SleepAdvice
    let measured: Double
    let outcome: Outcome
}

struct DailyCheckIn: Codable, Equatable, Identifiable, Sendable {
    let day: SleepDay
    let goals: SleepGoals
    let timeZone: TimeZone
    let recentNights: Int
    let pattern: SleepPattern?
    let advice: SleepAdvice?
    let progress: AdviceProgress?
    var evidence: [CoachingNight]? = nil
    var relatedPatterns: [SleepPattern]? = nil
    var resolved: SleepPattern.Kind? = nil

    var id: SleepDay { day }
}

enum SleepCoach {
    // These thresholds distinguish worthwhile personal changes from ordinary
    // variation. They are deliberately separate from medical diagnostic criteria.
    private struct Observation {
        let day: SleepDay
        let magnitude: Double
    }

    private struct Assessment {
        let kind: SleepPattern.Kind
        let observations: [Observation]
        let reference: Double
        let weight: Double
        var metrics: [TrendMetric] = []
        var minimumObservations = 4
        var stableTiming = false

        var matches: Set<SleepDay> {
            Set(observations.filter { $0.magnitude >= 1 }.map(\.day))
        }

        func recovered(by day: SleepDay) -> Bool {
            let latest = observations.sorted { $0.day > $1.day }.prefix(3)
            return latest.count == 3 && latest.first?.day == day
                && latest.allSatisfy { $0.day >= day.addingDays(-3) }
                && (stableTiming || latest.allSatisfy { $0.magnitude < 1 })
        }

        func candidate(on day: SleepDay) -> Candidate? {
            let matching = observations.filter { $0.magnitude >= 1 }
            guard observations.count >= minimumObservations, matching.count >= 3,
                  !recovered(by: day) else { return nil }
            let severity = matching.map(\.magnitude).sorted()
            let recentMatch = matching.contains { $0.day >= day.addingDays(-2) }
            let strength = Double(matching.count) / Double(observations.count)
            let score = weight + 2 * strength + min(3, Statistics.quantile(0.5, sorted: severity)) * 0.6
                + (recentMatch ? 0.5 : 0)
            let pattern = SleepPattern(kind: kind, matchingNights: matching.count,
                                       observedNights: observations.count, reference: reference,
                                       metrics: metrics.isEmpty ? nil : metrics)
            return Candidate(pattern: pattern, days: matches, score: score)
        }
    }

    private struct Candidate {
        var pattern: SleepPattern
        let days: Set<SleepDay>
        var score: Double
    }

    static func checkIn(for current: NightReport, history: [NightReport], previous: DailyCheckIn?,
                        goals: SleepGoals, lastWorkoutAdvice: SleepAdvice? = nil,
                        issuedAdvice: SleepAdvice? = nil, memory: [DailyCheckIn] = [],
                        retrospective: Bool = false) -> DailyCheckIn {
        guard current.main.permitsCoaching(near: goals.bedtimeMinute) else {
            return DailyCheckIn(day: current.day, goals: goals, timeZone: current.main.timeZone,
                                recentNights: 0, pattern: nil, advice: nil, progress: nil)
        }
        let firstDay = current.day.addingDays(-6)
        var unique = Dictionary(history.filter { $0.day <= current.day && $0.main.permitsCoaching(near: goals.bedtimeMinute) }
            .map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        unique[current.day] = current
        let eligible = unique.values.sorted { $0.day > $1.day }
        let recent = eligible.filter { $0.day >= firstDay }
        let clockHistory = eligible.filter { $0.main.sharesClock(with: current.main) }
        let clockRecent = recent.filter { $0.main.sharesClock(with: current.main) }
        let onsetGoal = goals.bedtimeMinute.map(Double.init)
            ?? Statistics.baseline(for: .onset, before: firstDay, history: clockHistory)?.median

        let prior = previous.flatMap { entry -> DailyCheckIn? in
            guard entry.day < current.day, entry.day >= current.day.addingDays(-7), entry.goals == goals,
                  entry.timeZone.secondsFromGMT(for: current.main.end)
                    == current.main.timeZone.secondsFromGMT(for: current.main.end) else { return nil }
            return entry
        }
        let progress = retrospective ? nil : (prior?.advice.flatMap { evaluate($0, current: current, recent: recent) }
            ?? lastWorkoutAdvice.flatMap { evaluate($0, current: current, recent: recent) })
        let outcomes = memory.filter { $0.goals == goals }.compactMap(\.progress)

        let assessments = assess(recent: recent, clockRecent: clockRecent, history: eligible,
                                 before: firstDay, goals: goals, onsetGoal: onsetGoal)
        var candidates = assessments.compactMap { $0.candidate(on: current.day) }
        let workout = workoutAssessment(current: current, history: eligible)
        if let candidate = workout.candidate { candidates.append(candidate) }

        // A later but stable schedule alone does not justify advancing bedtime
        // unless the user set a goal or there is evidence of lost sleep.
        if goals.bedtimeMinute == nil,
           !candidates.contains(where: { $0.pattern.kind == .shortSleep || $0.pattern.kind == .variableWake || $0.pattern.kind == .variableOnset }) {
            candidates.removeAll { $0.pattern.kind == .lateOnset }
        }
        rank(&candidates, current: current)
        let primary = candidates.first
        let pattern = primary?.pattern
        let related = primary.map { leader in
            candidates.dropFirst().filter { candidate in
                candidate.pattern.kind != leader.pattern.kind
                    && candidate.days.intersection(leader.days).count >= 2
            }.prefix(1).map(\.pattern)
        } ?? []

        let oldAdvice = prior?.advice ?? lastWorkoutAdvice
        let recovered = assessments.first { assessment in
            guard oldAdvice?.addresses(assessment.kind) == true,
                  prior?.pattern.map({ $0.kind == assessment.kind }) ?? true,
                  assessment.recovered(by: current.day) else { return false }
            guard assessment.kind == .unusualVitals else { return true }
            // Every previously implicated vital needs recent usable readings
            // showing recovery before the combined issue can be closed.
            let metrics = prior?.pattern?.metrics ?? assessment.metrics
            return !candidates.contains { $0.pattern.kind == .unusualVitals }
                && metrics.allSatisfy { metric in
                    assessments.contains { $0.metrics == [metric] && $0.recovered(by: current.day) }
                }
        }?.kind ?? (oldAdvice?.addresses(.lateWorkout) == true && workout.recovered ? .lateWorkout : nil)
        var advice: SleepAdvice?
        if !retrospective {
            if let issuedAdvice, let pattern, issuedAdvice.addresses(pattern.kind) {
                advice = issuedAdvice
            } else if let pattern {
                if let progress, progress.advice.addresses(pattern.kind) {
                    advice = followUp(for: progress, previousProgress: prior?.progress, pattern: pattern,
                                      outcomes: outcomes, recent: recent, clockRecent: clockRecent)
                } else {
                    advice = firstAdvice(for: pattern, recent: recent, clockRecent: clockRecent, outcomes: outcomes)
                }
            } else if recovered == nil, recent.count < 4, let progress {
                // Sparse history can support continuation of an active plan, but
                // enough normal recent nights retire it instead of repeating it.
                advice = continueUnfinishedPlan(progress, previousProgress: prior?.progress)
            }
        }
        return DailyCheckIn(day: current.day, goals: goals, timeZone: current.main.timeZone,
                            recentNights: recent.count, pattern: pattern, advice: advice, progress: progress,
                            relatedPatterns: related.isEmpty ? nil : related, resolved: retrospective ? nil : recovered)
    }

    private static func assess(recent: [NightReport], clockRecent: [NightReport], history: [NightReport],
                               before firstDay: SleepDay, goals: SleepGoals, onsetGoal: Double?) -> [Assessment] {
        func observations(_ reports: [NightReport], magnitude: (NightReport) -> Double?) -> [Observation] {
            reports.compactMap { report in
                magnitude(report).map { Observation(day: report.day, magnitude: $0) }
            }
        }

        var assessments: [Assessment] = []
        if let onsetGoal {
            assessments.append(Assessment(kind: .lateOnset, observations: observations(clockRecent) {
                clockDelta($0.main.onsetClockMinute, from: onsetGoal) / 45
            }, reference: onsetGoal, weight: 0.9))
        }
        let sleepGoal = Double(goals.durationMinutes)
        assessments.append(Assessment(kind: .shortSleep, observations: observations(recent) {
            (sleepGoal - $0.main.asleepSeconds / 60) / 30
        }, reference: sleepGoal, weight: 1.3))

        if let wake = clockMedian(clockRecent.map { $0.main.wakeClockMinute }) {
            assessments.append(Assessment(kind: .variableWake, observations: observations(clockRecent) {
                abs(clockDelta($0.main.wakeClockMinute, from: wake)) / CoachingEvidence.regularityMinutes
            }, reference: wake, weight: 0.8,
               stableTiming: stableClock(clockRecent.map { $0.main.wakeClockMinute })))
        }
        if let bedtime = clockMedian(clockRecent.map { $0.main.onsetClockMinute }) {
            assessments.append(Assessment(kind: .variableOnset, observations: observations(clockRecent) {
                abs(clockDelta($0.main.onsetClockMinute, from: bedtime)) / CoachingEvidence.regularityMinutes
            }, reference: bedtime, weight: 0.7,
               stableTiming: stableClock(clockRecent.map { $0.main.onsetClockMinute })))
        }
        assessments.append(Assessment(kind: .interruptedSleep, observations: observations(recent) {
            $0.main.awakeMinutes.map { $0 / CoachingEvidence.awakeMinutes }
        }, reference: CoachingEvidence.awakeMinutes, weight: 0.9))
        assessments.append(Assessment(kind: .longLatency, observations: observations(recent) {
            $0.main.latencyMinutes.map { $0 / CoachingEvidence.latencyMinutes }
        }, reference: CoachingEvidence.latencyMinutes, weight: 0.9))
        if let baseline = Statistics.baseline(for: .temperature, before: firstDay, history: history) {
            assessments.append(Assessment(kind: .warmerWrist, observations: observations(recent) {
                guard let value = TrendMetric.temperature.value(in: $0) else { return nil }
                return value > baseline.high ? (value - baseline.median + 0.000_001) / 0.4 : 0
            }, reference: baseline.median, weight: 0.6, metrics: [.temperature]))
        }

        // Evaluate each vital against its own baseline and sampling coverage.
        // RMSSD and SDNN remain separate measures.
        for (metric, floor, direction) in [(TrendMetric.heartRate, 5.0, 1.0), (.respiratoryRate, 2, 1),
                                            (.rmssd, 10, -1), (.sdnn, 10, -1)] {
            guard let baseline = Statistics.baseline(for: metric, before: firstDay, history: history) else { continue }
            let minimum = direction < 0 ? max(floor, baseline.median * 0.25) : floor
            assessments.append(Assessment(kind: .unusualVitals, observations: observations(recent) {
                guard metric.isUsable(in: $0), let value = metric.value(in: $0) else { return nil }
                let outside = direction > 0 ? value > baseline.high : value < baseline.low
                return outside ? (value - baseline.median) * direction / minimum : 0
            }, reference: baseline.median, weight: 0.8, metrics: [metric]))
        }
        // The category is provided by Apple; no threshold is inferred from its
        // numerical disturbance index.
        let breathing = history.filter { $0.day >= firstDay.addingDays(-7) }
        assessments.append(Assessment(kind: .breathingDisturbances, observations: observations(breathing) {
            $0.vitals[.disturbances]?.category.map { $0 == .elevated ? 1 : 0 }
        }, reference: 0, weight: 2.0, metrics: [.disturbances]))
        return assessments
    }

    private static func workoutAssessment(current: NightReport, history: [NightReport])
        -> (candidate: Candidate?, recovered: Bool) {
        let start = current.day.addingDays(-13)
        let observed = history.filter { $0.day >= start }.compactMap { report in
            WorkoutObservation.compare(report, with: history).map { (report.day, $0) }
        }
        // Three comparable workout nights with ordinary pulse readings can
        // end the timing trial, including workouts that moved earlier.
        let latest = observed.sorted { $0.0 > $1.0 }.prefix(3)
        let settled = latest.count == 3 && latest.allSatisfy { !$0.1.elevated }
        let recovered = settled && latest.first?.0 == current.day
        let late = observed.filter { $0.1.minutesBeforeSleep <= CoachingEvidence.lateWorkoutMinutes }
        let elevated = late.filter { $0.1.elevated }
        guard elevated.count >= 3, elevated.count * 2 >= late.count, !settled else { return (nil, recovered) }
        let gaps = elevated.map { $0.1.minutesBeforeSleep }.sorted()
        let magnitudes = elevated.map { $0.1.change / 5 }.sorted()
        let score = 1.2 + 2 * Double(elevated.count) / Double(late.count)
            + min(3, Statistics.quantile(0.5, sorted: magnitudes)) * 0.6
            + (elevated.contains { $0.0 >= current.day.addingDays(-2) } ? 0.5 : 0)
        let candidate = Candidate(pattern: SleepPattern(kind: .lateWorkout, matchingNights: elevated.count,
                                               observedNights: late.count,
                                               reference: Statistics.quantile(0.5, sorted: gaps)),
                         days: Set(elevated.map(\.0)), score: score)
        return (candidate, recovered)
    }

    private static func rank(_ candidates: inout [Candidate], current: NightReport) {
        let unranked = candidates
        let short = unranked.first { $0.pattern.kind == .shortSleep }
        let workout = unranked.first { $0.pattern.kind == .lateWorkout }
        for index in candidates.indices {
            let candidate = unranked[index]
            if (candidate.pattern.kind == .lateOnset || candidate.pattern.kind == .longLatency), let short,
               candidate.days.intersection(short.days).count >= 2 {
                candidates[index].score += 1
            }
            if candidate.pattern.kind == .lateWorkout, candidate.days.contains(current.day) {
                candidates[index].score += 0.6
            }
            if candidate.pattern.kind == .unusualVitals {
                let corroborating = unranked.filter {
                    ($0.pattern.kind == .unusualVitals || $0.pattern.kind == .warmerWrist)
                        && $0.pattern.metrics != candidate.pattern.metrics
                        && $0.days.intersection(candidate.days).count >= 2
                }
                candidates[index].score += min(1, Double(corroborating.count) * 0.5)
                if let workout, candidate.days.intersection(workout.days).count >= 2,
                   candidate.pattern.metrics?.contains(.heartRate) == true {
                    // Prefer a specific observed association over a generic pulse flag.
                    candidates[index].score -= 0.6
                }
                let metrics = candidate.pattern.metrics ?? []
                let otherMetrics = Set(corroborating.flatMap { $0.pattern.metrics ?? [] })
                candidates[index].pattern.metrics = metrics + TrendMetric.allCases.filter {
                    otherMetrics.contains($0) && !metrics.contains($0)
                }
            }
        }
        candidates.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.pattern.kind.rawValue < $1.pattern.kind.rawValue
        }
    }

    private static func firstAdvice(for pattern: SleepPattern, recent: [NightReport],
                                    clockRecent: [NightReport], outcomes: [AdviceProgress]) -> SleepAdvice {
        switch pattern.kind {
        case .lateOnset:
            let goal = roundedClock(pattern.reference)
            let offsets = clockRecent.map { clockDelta($0.main.onsetClockMinute, from: Double(goal)) }.sorted()
            let typical = max(0, Int(Statistics.quantile(0.5, sorted: offsets).rounded()))
            return .bedtime(target: wrapClock(goal + typical - practicalAdjustment(gap: typical)), goal: goal)
        case .shortSleep:
            let goal = Int(pattern.reference)
            let readings = recent.map { $0.main.asleepSeconds / 60 }.sorted()
            let median = Int(Statistics.quantile(0.5, sorted: readings).rounded())
            return .moreSleep(target: min(goal, median + practicalAdjustment(gap: goal - median)), goal: goal)
        case .variableWake:
            return .steadyWake(target: roundedClock(pattern.reference))
        case .variableOnset:
            return .steadyBedtime(target: roundedClock(pattern.reference))
        case .interruptedSleep:
            let prior = outcomes.filter { $0.advice.addresses(.interruptedSleep) }
            if prior.filter({ $0.advice == .quieterWindDown && $0.outcome == .ongoing }).count >= 3 { return .reviewSleep }
            if prior.filter({ $0.advice == .quietRoom && $0.outcome == .ongoing }).count >= 2 { return .quieterWindDown }
            return .quietRoom
        case .longLatency:
            let prior = outcomes.filter { $0.advice.addresses(.longLatency) }
            if prior.filter({ $0.advice == .warmBathBeforeBed && $0.outcome == .ongoing }).count >= 3 { return .reviewSleep }
            if prior.filter({ $0.advice == .relaxBeforeBed && $0.outcome == .ongoing }).count >= 2 { return .warmBathBeforeBed }
            return .relaxBeforeBed
        case .warmerWrist:
            if outcomes.filter({ $0.advice == .coolRoom && $0.outcome == .ongoing }).count >= 3 {
                return .reviewVitals
            }
            return .coolRoom
        case .lateWorkout:
            return .earlierWorkout(previousGap: Int(pattern.reference.rounded()))
        case .unusualVitals:
            return .reviewVitals
        case .breathingDisturbances:
            return .reviewBreathing
        }
    }

    private static func evaluate(_ advice: SleepAdvice, current: NightReport,
                                 recent: [NightReport]) -> AdviceProgress? {
        let measured: Double
        let outcome: AdviceProgress.Outcome
        switch advice {
        case .bedtime(let target, _):
            measured = current.main.onsetClockMinute
            outcome = clockDelta(measured, from: Double(target)) <= 15 ? .met : .missed
        case .moreSleep(let target, _):
            measured = current.main.asleepSeconds / 60
            outcome = measured >= Double(target) ? .met : .missed
        case .steadyWake(let target):
            measured = current.main.wakeClockMinute
            outcome = abs(clockDelta(measured, from: Double(target))) <= 30 ? .met : .missed
        case .steadyBedtime(let target):
            measured = current.main.onsetClockMinute
            outcome = abs(clockDelta(measured, from: Double(target))) <= 30 ? .met : .missed
        case .quietRoom, .quieterWindDown:
            guard let awake = current.main.awakeMinutes else { return nil }
            measured = awake
            outcome = awake < CoachingEvidence.awakeMinutes ? .improved : .ongoing
        case .relaxBeforeBed, .warmBathBeforeBed:
            guard let latency = current.main.latencyMinutes else { return nil }
            measured = latency
            outcome = latency < CoachingEvidence.latencyMinutes ? .improved : .ongoing
        case .coolRoom:
            guard let temperature = current.vitals[.temperature]?.samples.median,
                  let prior = recent.first(where: { $0.day == current.day.addingDays(-1) })?
                    .vitals[.temperature]?.samples.median else { return nil }
            measured = temperature - prior
            outcome = measured <= -0.2 ? .improved : .ongoing
        case .earlierWorkout(let gap):
            guard let workout = current.workoutBeforeSleep else { return nil }
            measured = workout.minutesBeforeSleep
            outcome = measured >= min(Double(gap + 30), CoachingEvidence.lateWorkoutMinutes) ? .met : .missed
        case .reviewVitals, .reviewBreathing, .reviewSleep:
            return nil
        }
        return AdviceProgress(advice: advice, measured: measured, outcome: outcome)
    }

    private static func followUp(for progress: AdviceProgress, previousProgress: AdviceProgress?,
                                 pattern: SleepPattern, outcomes: [AdviceProgress], recent: [NightReport],
                                 clockRecent: [NightReport]) -> SleepAdvice? {
        let sameTrial = outcomes.filter { $0.advice == progress.advice }
        let repeatedMiss = progress.outcome == .missed && sameTrial.suffix(2).count == 2
            && sameTrial.suffix(2).allSatisfy { $0.outcome == .missed }
        switch progress.advice {
        case .bedtime, .moreSleep:
            if repeatedMiss {
                return firstAdvice(for: pattern, recent: recent, clockRecent: clockRecent, outcomes: outcomes)
            }
            return continueUnfinishedPlan(progress, previousProgress: previousProgress) ?? progress.advice
        case .steadyWake, .steadyBedtime:
            return repeatedMiss ? firstAdvice(for: pattern, recent: recent, clockRecent: clockRecent, outcomes: outcomes) : progress.advice
        case .quietRoom, .quieterWindDown, .coolRoom, .relaxBeforeBed, .warmBathBeforeBed:
            return firstAdvice(for: pattern, recent: recent, clockRecent: clockRecent, outcomes: outcomes + [progress])
        case .earlierWorkout:
            // The next measured workout determines whether the timing trial was
            // met. Keep that achievement visible without issuing a harder target.
            return progress.outcome == .missed ? progress.advice : nil
        case .reviewVitals, .reviewBreathing, .reviewSleep:
            return progress.advice
        }
    }

    private static func continueUnfinishedPlan(_ progress: AdviceProgress,
                                               previousProgress: AdviceProgress?) -> SleepAdvice? {
        switch progress.advice {
        case .bedtime(let target, let goal):
            guard clockDelta(progress.measured, from: Double(goal)) > 15 else { return nil }
            if progress.outcome == .missed { return progress.advice }
            let distance = max(0, Int(clockDelta(Double(target), from: Double(goal))))
            let metTwice = previousProgress?.advice == progress.advice && previousProgress?.outcome == .met
            let comfortablyEarlier = clockDelta(progress.measured, from: Double(target)) <= -10
            guard metTwice || comfortablyEarlier else { return progress.advice }
            return .bedtime(target: wrapClock(goal + distance - practicalAdjustment(gap: distance)), goal: goal)
        case .moreSleep(let target, let goal):
            guard progress.measured < Double(goal) else { return nil }
            if progress.outcome == .missed { return progress.advice }
            return .moreSleep(target: target + practicalAdjustment(gap: goal - target), goal: goal)
        default:
            return nil
        }
    }

    // A variable planning step toward a personal goal, not a clinical protocol.
    private static func practicalAdjustment(gap: Int) -> Int {
        guard gap > 0 else { return 0 }
        let step = max(5, Int((Double(gap) / 20).rounded()) * 5)
        return min(gap, step, 30)
    }

    private static func clockMedian(_ values: [Double]) -> Double? {
        guard let anchor = values.first else { return nil }
        return Statistics.quantile(0.5, sorted: values.map { Statistics.unwrapClock($0, around: anchor) }.sorted())
    }

    private static func stableClock(_ values: [Double]) -> Bool {
        let latest = values.prefix(3)
        guard latest.count == 3, let anchor = latest.first else { return false }
        let unwrapped = latest.map { Statistics.unwrapClock($0, around: anchor) }
        return unwrapped.max()! - unwrapped.min()! < CoachingEvidence.regularityMinutes
    }

    private static func clockDelta(_ time: Double, from target: Double) -> Double {
        Statistics.unwrapClock(time, around: target) - target
    }

    private static func roundedClock(_ time: Double) -> Int {
        wrapClock(Int((time / 15).rounded()) * 15)
    }

    private static func wrapClock(_ minute: Int) -> Int {
        ((minute % 1_440) + 1_440) % 1_440
    }
}
