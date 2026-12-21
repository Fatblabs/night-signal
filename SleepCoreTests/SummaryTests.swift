import Foundation
import XCTest
@testable import SleepCore

final class SummaryTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let morning = Date(timeIntervalSince1970: 1_798_329_600)

    func testRecapDistinguishesNormalNewAndIncompleteNights() {
        let normal = night(0)
        let baseline = (1...10).map { night($0) }
        XCTAssertEqual(NightSummary.make(for: normal, history: baseline).state, .typical)
        XCTAssertEqual(NightSummary.make(for: normal, history: Array(baseline.prefix(6))).state, .learning)
        XCTAssertEqual(NightSummary.make(for: night(0, duration: 70), history: baseline).state, .incomplete)
        XCTAssertEqual(NightSummary.make(for: night(0, gap: 100), history: baseline).state, .incomplete)
    }

    func testRecapDetectsMidnightCrossingAndTemperatureDeviation() throws {
        let past = (1...12).map { night($0, onset: 1_400, temperature: 35.9) }
        let late = night(0, onset: 240, temperature: 36.5)
        let recap = NightSummary.make(for: late, history: past)
        XCTAssertEqual(recap.state, .changes)
        let onset = try XCTUnwrap(recap.findings.first { $0.metric == .onset })
        XCTAssertEqual(onset.value, 240)
        XCTAssertEqual(onset.change, 280)
        let temperature = try XCTUnwrap(recap.findings.first { $0.metric == .temperature })
        XCTAssertEqual(temperature.change, 0.6, accuracy: 0.01)
    }

    func testNormalRangeIgnoresSmallDeviations() {
        let history = (1...8).map { night($0, onset: 1_425, temperature: 35.8) }
        let current = night(0, onset: 12, duration: 440, temperature: 35.9)
        XCTAssertEqual(NightSummary.make(for: current, history: history).state, .typical)
    }

    func testIrregularTimingAndShortSleepCanProduceAdviceWithoutBedtimeGoal() throws {
        let short = (0...6).map { night($0, duration: 355 + $0 * 3) }
        let checkIn = SleepCoach.checkIn(for: short[0], history: short, previous: nil, goals: SleepGoals())
        XCTAssertEqual(checkIn.pattern?.kind, .shortSleep)
        XCTAssertEqual(checkIn.pattern?.matchingNights, 7)
        guard case .moreSleep(let trial, let aim) = checkIn.advice else { return XCTFail("Missing sleep target") }
        XCTAssertGreaterThan(trial, 355)
        XCTAssertLessThanOrEqual(trial, aim)

        let varied = (0...6).map { night($0, onset: $0.isMultiple(of: 2) ? 1_270 : 120) }
        let wake = SleepCoach.checkIn(for: varied[0], history: varied, previous: nil, goals: SleepGoals())
        XCTAssertEqual(wake.pattern?.kind, .variableWake)
        guard case .steadyWake = wake.advice else { return XCTFail("Missing wake time target") }
    }

    func testBedtimeMissRepeatsAndSuccessAdaptsTowardGoal() throws {
        let goals = SleepGoals(durationMinutes: 420, bedtimeMinute: 23 * 60)
        let stored = DailyCheckIn(day: night(1).day, goals: goals, timeZone: utc, recentNights: 6,
                                  pattern: nil, advice: .bedtime(target: 0, goal: 1_380), progress: nil)
        let missed = night(0, onset: 80)
        let miss = SleepCoach.checkIn(for: missed, history: [missed], previous: stored, goals: goals)
        XCTAssertEqual(miss.advice, .bedtime(target: 0, goal: 1_380))
        XCTAssertEqual(miss.progress?.outcome, .missed)

        let near = night(0, onset: 5)
        let steady = SleepCoach.checkIn(for: near, history: [near], previous: stored, goals: goals)
        XCTAssertEqual(steady.advice, .bedtime(target: 0, goal: 1_380))
        XCTAssertEqual(steady.progress?.outcome, .met)

        let early = night(0, onset: 1_425)
        let advance = SleepCoach.checkIn(for: early, history: [early], previous: stored, goals: goals)
        guard case .bedtime(let next, let goal) = advance.advice else { return XCTFail("Missing bedtime target") }
        XCTAssertTrue((goal..<1_440).contains(next))
        XCTAssertEqual(advance.progress?.outcome, .met)
        XCTAssertEqual(goal, 1_380)

        let far = DailyCheckIn(day: stored.day, goals: goals, timeZone: utc, recentNights: 6,
                              pattern: nil, advice: .bedtime(target: 120, goal: 1_380), progress: nil)
        let arrivedEarly = night(0, onset: 100)
        let largerGap = SleepCoach.checkIn(for: arrivedEarly, history: [arrivedEarly], previous: far, goals: goals)
        guard case .bedtime(let second, _) = largerGap.advice else { return XCTFail("Missing bedtime target") }
        XCTAssertNotEqual(1_440 - next, 120 - second)
    }

    func testTravelDoesNotReapplyYesterdayLocalBedtime() throws {
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let goals = SleepGoals(durationMinutes: 420, bedtimeMinute: 1_380)
        let prior = DailyCheckIn(day: night(1).day, goals: goals, timeZone: tokyo, recentNights: 7,
                                 pattern: nil, advice: .bedtime(target: 0, goal: 1_380), progress: nil)
        let current = night(0, onset: 80)
        let checkIn = SleepCoach.checkIn(for: current, history: [current], previous: prior, goals: goals)
        XCTAssertNil(checkIn.advice)
        XCTAssertNil(checkIn.progress)
    }

    func testAfternoonOrEveningNapDoesNotMeetBedtimeTarget() {
        let goals = SleepGoals(durationMinutes: 420, bedtimeMinute: 23 * 60 + 30)
        let previous = DailyCheckIn(day: night(1).day, goals: goals, timeZone: utc, recentNights: 7,
                                    pattern: nil, advice: .bedtime(target: 23 * 60 + 45, goal: 23 * 60 + 30), progress: nil)
        for wake in [18, 22] {
            let end = morning.addingTimeInterval(Double(wake * 3_600))
            let start = end.addingTimeInterval(-2 * 3_600)
            let session = SleepSession(start: start, end: end, timeZone: utc,
                                       segments: [SleepSegment(start: start, end: end, stage: .core, timeZone: utc)],
                                       inBed: nil)
            let nap = NightReport(main: session, otherSleep: [], vitals: [:])
            let checkIn = SleepCoach.checkIn(for: nap, history: [nap], previous: previous, goals: goals)
            XCTAssertNil(checkIn.progress)
            XCTAssertNil(checkIn.advice)
            let log = SummaryLog().updating(reports: [nap], today: nap.day, goals: goals)
            XCTAssertTrue(log.checkIns.isEmpty)
            XCTAssertEqual(log.recaps.first?.state, .incomplete)
            XCTAssertTrue(session.permitsCoaching(near: (wake - 2) * 60))
        }
    }

    func testSplitOvernightBlocksCountTowardSleepGoalWithoutCountingGapAsAwake() throws {
        let sessions = (0...3).flatMap { age -> [SleepSession] in
            let base = morning.addingTimeInterval(Double(-age * 86_400))
            let intervals = [(-60, 180), (255, 450)]
            let samples = intervals.map { from, until in
                SleepInput(start: base.addingTimeInterval(Double(from * 60)), end: base.addingTimeInterval(Double(until * 60)),
                           stage: .core, source: "Watch", isAppleWatch: true, timeZone: utc)
            }
            return SleepAnalysis.sessions(from: samples, fallbackZone: utc)
        }
        let nights = SleepAnalysis.reports(sessions: sessions, readings: []).nights
        let report = try XCTUnwrap(nights.first)
        XCTAssertEqual(report.main.asleepSeconds, 435 * 60)
        XCTAssertEqual(report.main.unknownSeconds, 75 * 60)
        XCTAssertEqual(report.main.awakeMinutes, 0)
        XCTAssertNotEqual(SleepCoach.checkIn(for: report, history: nights, previous: nil, goals: SleepGoals()).pattern?.kind, .shortSleep)
    }

    func testWorkoutEditInvalidatesOldCheckInAndRemovesItsFollowUp() {
        let workouts = (1...3).map { night($0, firstPulse: 64, workoutGap: 80) }
        let baseline = (4...20).map { night($0, firstPulse: 55) }
        let yesterday = workouts[0].day
        let log = SummaryLog().updating(reports: workouts + baseline, today: yesterday, goals: SleepGoals())
        XCTAssertEqual(log.checkIns.first?.pattern?.kind, .lateWorkout)
        XCTAssertNotNil(log.checkIns.first?.advice)

        let new = night(0, firstPulse: 57, workoutGap: 100)
        let corrected = [new] + (1...3).map { night($0, firstPulse: 64) } + baseline
        let refreshed = log.updating(reports: corrected, today: new.day, goals: SleepGoals())
        XCTAssertNil(refreshed.checkIns.first { $0.day == yesterday }?.pattern)
        XCTAssertNil(refreshed.checkIns.first { $0.day == yesterday }?.advice)
        XCTAssertNil(refreshed.checkIns.first?.progress)
    }

    func testRecurringRecordedAwakeAndWristTemperatureHaveSeparateSuggestions() {
        let interrupted = (0...6).map { night($0, duration: 490, awake: $0 < 4 ? 31 : 12) }
        let continuity = SleepCoach.checkIn(for: interrupted[0], history: interrupted, previous: nil, goals: SleepGoals())
        XCTAssertEqual(continuity.pattern?.kind, .interruptedSleep)
        XCTAssertEqual(continuity.advice, .quietRoom)

        let recent = (0...6).map { night($0, temperature: 36.4) }
        let baseline = (7...20).map { night($0, temperature: 35.8) }
        let warm = SleepCoach.checkIn(for: recent[0], history: recent + baseline, previous: nil, goals: SleepGoals())
        XCTAssertEqual(warm.pattern?.kind, .warmerWrist)
        XCTAssertEqual(warm.advice, .coolRoom)
    }

    func testRecapPairsLateWorkoutOnlyWithMeasuredFirstHourChange() throws {
        let usual = (1...12).map { night($0, firstPulse: 55) }
        let late = night(0, firstPulse: 63, workoutGap: 82)
        let recap = NightSummary.make(for: late, history: usual)
        XCTAssertEqual(recap.workout?.minutesBeforeSleep, 82)
        XCTAssertEqual(recap.workout?.change, 8)
        XCTAssertNil(NightSummary.make(for: night(0, firstPulse: 56, workoutGap: 82), history: usual).workout)
        XCTAssertNil(NightSummary.make(for: night(0, firstPulse: 63, workoutGap: 280), history: usual).workout)
        XCTAssertNil(NightSummary.make(for: night(0, workoutGap: 82), history: usual).workout)
        XCTAssertNil(NightSummary.make(for: night(0, firstPulse: 63, workoutGap: 82),
                                       history: Array(usual.prefix(6))).workout)
    }

    func testWorkoutPatternRequiresRepeatAndCanCompareNextSessionAcrossSkippedDay() throws {
        let current = night(0, firstPulse: 64, workoutGap: 80)
        let ordinary = (5...25).map { night($0, firstPulse: 55) }
        let isolated = SleepCoach.checkIn(for: current, history: [current] + ordinary, previous: nil, goals: SleepGoals())
        XCTAssertNil(isolated.pattern)
        let history = [current, night(2, firstPulse: 65, workoutGap: 90),
                       night(4, firstPulse: 64, workoutGap: 100)] + ordinary
        let goals = SleepGoals()
        let yesterday = DailyCheckIn(day: current.day.addingDays(-1), goals: goals, timeZone: utc, recentNights: 6,
                                     pattern: nil, advice: .bedtime(target: 1_380, goal: 1_350), progress: nil)
        let repeated = SleepCoach.checkIn(for: current, history: history, previous: yesterday, goals: goals)
        XCTAssertEqual(repeated.pattern?.kind, .lateWorkout)
        XCTAssertEqual(repeated.pattern?.matchingNights, 3)
        XCTAssertEqual(repeated.progress?.outcome, .missed)
        XCTAssertEqual(repeated.advice, .earlierWorkout(previousGap: 90))

        let earlier = night(-2, firstPulse: 56, workoutGap: 160)
        let followUp = SleepCoach.checkIn(for: earlier, history: history + [earlier], previous: nil,
                                         goals: SleepGoals(), lastWorkoutAdvice: repeated.advice)
        XCTAssertEqual(followUp.progress?.outcome, .met)
        XCTAssertEqual(followUp.progress?.measured, 160)
    }

    func testFirstHourExcludesAwakeReadingsAndUsesNearestCompletedWorkout() throws {
        let template = night(0)
        let sleepStart = template.main.start
        let segments = [
            SleepInput(start: sleepStart, end: sleepStart.addingTimeInterval(600), stage: .core,
                       source: "Watch", isAppleWatch: true),
            SleepInput(start: sleepStart.addingTimeInterval(600), end: sleepStart.addingTimeInterval(1_200),
                       stage: .awake, source: "Watch", isAppleWatch: true),
            SleepInput(start: sleepStart.addingTimeInterval(1_200), end: template.main.end, stage: .core,
                       source: "Watch", isAppleWatch: true)
        ]
        let readings = [2, 12, 24, 48, 62].map { minute in
            let time = sleepStart.addingTimeInterval(Double(minute * 60))
            return VitalReading(id: UUID(), kind: .heartRate, start: time, end: time, value: Double(minute))
        }
        let workouts = [45, 75, -20].map { RecordedWorkout(end: sleepStart.addingTimeInterval(Double(-$0 * 60))) }
        let result = SleepAnalysis.reports(sessions: SleepAnalysis.sessions(from: segments, fallbackZone: utc),
                                           readings: readings, workouts: workouts)
        let night = try XCTUnwrap(result.nights.first)
        XCTAssertEqual(night.workoutBeforeSleep?.minutesBeforeSleep, 45)
        XCTAssertEqual(night.firstHourHeartRate?.count, 3)
        XCTAssertEqual(night.firstHourHeartRate?.median, 24)
    }

    func testLogKeepsOneEntryPerDayAndSurvivesPriorArchiveVersion() throws {
        let goals = SleepGoals(durationMinutes: 420, bedtimeMinute: 1_380)
        let history = (1...8).map { night($0, onset: 90 - $0) }
        let yesterday = night(1, onset: 80)
        let first = SummaryLog().updating(reports: history, today: yesterday.day, goals: goals)
        let today = night(0, onset: 80)
        let second = first.updating(reports: [today] + history, today: today.day, goals: goals)
        XCTAssertEqual(second.recaps.count, history.count + 1)
        XCTAssertEqual(second.checkIns.count, 2)
        let refreshed = second.updating(reports: [night(0, onset: 240)] + history, today: today.day, goals: goals)
        XCTAssertEqual(refreshed.checkIns.count, 2)
        XCTAssertEqual(refreshed.checkIns.first?.advice, second.checkIns.first?.advice)
        let data = try JSONEncoder().encode(NightArchiveDocument(reports: history, summaries: refreshed))
        XCTAssertEqual(try JSONDecoder().decode(NightArchiveDocument.self, from: data).summaries?.checkIns,
                       refreshed.checkIns)
        let legacy = try JSONDecoder().decode(NightArchiveDocument.self, from: Data("{\"version\":1,\"reports\":[]}".utf8))
        XCTAssertEqual(legacy.version, 1)
        XCTAssertNil(legacy.summaries)
        XCTAssertTrue(refreshed.updating(reports: [], today: today.day, goals: goals).days.isEmpty)
    }

    func testHealthyStableScheduleDoesNotInventGoalAfterTimingShift() {
        let recent = (0...6).map { night($0, onset: 240, duration: 460) }
        let baseline = (7...20).map { night($0) }
        let summary = SleepCoach.checkIn(for: recent[0], history: recent + baseline, previous: nil, goals: SleepGoals())
        XCTAssertNil(summary.pattern)
        XCTAssertNil(summary.advice)
    }

    func testThreeRecoveredNightsRetirePreviousBedtimeGoalEvenWithOlderLateNights() {
        let goals = SleepGoals(durationMinutes: 420, bedtimeMinute: 1_380)
        let history = (0...6).map { night($0, onset: $0 < 3 ? 1_380 : 80) }
        let prior = DailyCheckIn(day: history[1].day, goals: goals, timeZone: utc, recentNights: 7,
                                 pattern: nil, advice: .bedtime(target: 0, goal: 1_380), progress: nil)
        let summary = SleepCoach.checkIn(for: history[0], history: history, previous: prior, goals: goals)
        XCTAssertNil(summary.pattern)
        XCTAssertNil(summary.advice)
        XCTAssertEqual(summary.resolved, .lateOnset)
        XCTAssertEqual(summary.progress?.outcome, .met)
    }

    func testRepeatedMissesAdaptAnUnrealisticTargetAcrossSkippedDays() throws {
        let goals = SleepGoals(durationMinutes: 420, bedtimeMinute: 1_380)
        let history = (0...6).map { night($0, onset: 180) }
        let trial = SleepAdvice.bedtime(target: 120, goal: 1_380)
        let misses = [3, 2].map { age in
            DailyCheckIn(day: night(age).day, goals: goals, timeZone: utc, recentNights: 7,
                         pattern: nil, advice: trial, progress: AdviceProgress(advice: trial, measured: 180, outcome: .missed))
        }
        let summary = SleepCoach.checkIn(for: history[0], history: history, previous: misses.last,
                                         goals: goals, memory: misses)
        XCTAssertEqual(summary.progress?.outcome, .missed)
        guard case .bedtime(let target, let final) = summary.advice else { return XCTFail("Expected adapted trial") }
        XCTAssertGreaterThan(target, 120)
        XCTAssertLessThan(target, 180)
        XCTAssertEqual(final, 1_380)
    }

    func testVitalPatternsCorroborateWithIndependentCoverage() throws {
        let history = (0...20).map { age -> NightReport in
            var report = night(age)
            report = addingVital(.heartRate, value: age < 7 ? 70 : 55, to: report)
            report = addingVital(.rmssd, value: age < 7 ? 36 : 60, to: report)
            report = addingVital(.respiratoryRate, value: age < 7 ? 20 : 13, count: age < 7 ? 1 : 3, to: report)
            return report
        }
        let summary = SleepCoach.checkIn(for: history[0], history: history, previous: nil, goals: SleepGoals())
        let pattern = try XCTUnwrap(summary.pattern)
        XCTAssertEqual(pattern.kind, .unusualVitals)
        XCTAssertEqual(Set(pattern.metrics ?? []), Set([.heartRate, .rmssd]))
        XCTAssertEqual(summary.advice, .reviewVitals)
    }

    func testRanksRepeatedElevatedBreathingCategoriesAlongsideShortSleep() {
        let history = (0...6).map { age in
            addingVital(.disturbances, value: 12, count: 1, category: .elevated, to: night(age, duration: 370))
        }
        let summary = SleepCoach.checkIn(for: history[0], history: history, previous: nil, goals: SleepGoals())
        XCTAssertEqual(summary.pattern?.kind, .breathingDisturbances)
        XCTAssertEqual(summary.relatedPatterns?.first?.kind, .shortSleep)
        XCTAssertEqual(summary.advice, .reviewBreathing)
    }

    func testEstimatedLatencyUsesMatchingInBedRecordsAndChangesUnhelpfulIntervention() {
        let history = (0...6).map { age -> NightReport in
            let report = night(age)
            let session = report.main
            let bed = DateInterval(start: session.start.addingTimeInterval(-40 * 60), end: session.end)
            let withBed = SleepSession(start: session.start, end: session.end, timeZone: session.timeZone,
                                       segments: session.segments, inBed: bed)
            return NightReport(main: withBed, otherSleep: [], vitals: report.vitals)
        }
        let goals = SleepGoals()
        let first = SleepCoach.checkIn(for: history[0], history: history, previous: nil, goals: goals)
        XCTAssertEqual(first.pattern?.kind, .longLatency)
        XCTAssertEqual(first.advice, .relaxBeforeBed)
        let old = DailyCheckIn(day: history[1].day, goals: goals, timeZone: utc, recentNights: 6,
                               pattern: first.pattern, advice: .relaxBeforeBed,
                               progress: AdviceProgress(advice: .relaxBeforeBed, measured: 40, outcome: .ongoing))
        let next = SleepCoach.checkIn(for: history[0], history: history, previous: old, goals: goals, memory: [old])
        XCTAssertEqual(next.advice, .warmBathBeforeBed)

        let missing = (0...6).map { night($0) }
        let unknown = SleepCoach.checkIn(for: missing[0], history: missing, previous: old, goals: goals)
        XCTAssertNil(unknown.progress)
        XCTAssertNil(unknown.advice)
    }

    func testBundledEvidenceHasDistinctResearchSourcesAcrossAllTopics() {
        let sources = CoachingEvidence.allCases.flatMap(\.sources)
        XCTAssertTrue((25...40).contains(CoachingEvidence.peerReviewedCount))
        XCTAssertEqual(Set(sources.map(\.id)).count, sources.count)
        XCTAssertTrue(CoachingEvidence.allCases.allSatisfy { $0.sources.contains { $0.kind.peerReviewed } })
        XCTAssertEqual(sources.count, 37)
    }

    func testBackfilledHistoricalReviewsUseOnlyPastDataAndNeverCreatePriorAdvice() throws {
        let history = (0...15).map { age in night(age, duration: age < 7 ? 355 : 450) }
        let log = SummaryLog().updating(reports: history, today: history[0].day, goals: SleepGoals())
        XCTAssertEqual(log.checkIns.count, 1)
        XCTAssertEqual(log.checkIns.first?.pattern?.kind, .shortSleep)
        let past = try XCTUnwrap(log.recaps.first { $0.day == history[7].day }?.historicalReview)
        XCTAssertNil(past.pattern)
        XCTAssertNil(past.advice)
        let short = try XCTUnwrap(log.recaps.first { $0.day == history[1].day }?.historicalReview)
        XCTAssertEqual(short.pattern?.kind, .shortSleep)
        XCTAssertNil(short.advice)
        XCTAssertNil(short.progress)
        XCTAssertNil(log.checkIns.first?.progress)
        let encoded = try JSONEncoder().encode(log)
        XCTAssertEqual(try JSONDecoder().decode(SummaryLog.self, from: encoded).recaps, log.recaps)
    }

    private func addingVital(_ kind: Vital, value: Double, count: Int = 3,
                             category: BreathingCategory? = nil, to report: NightReport) -> NightReport {
        var updated = report
        let readings = (0..<count).map { index in
            let timestamp = report.main.start.addingTimeInterval(Double(index * 15 * 60))
            return VitalReading(id: UUID(), kind: kind, start: timestamp, end: timestamp,
                                value: value, category: category)
        }
        updated.vitals[kind] = VitalSummary(kind: kind, readings: readings, session: report.main)
        return updated
    }

    private func night(_ age: Int, onset: Int = 1_425, duration: Int = 450, gap: Int = 0, awake: Int = 0,
                       temperature: Double? = nil, firstPulse: Double? = nil,
                       workoutGap: Double? = nil) -> NightReport {
        let midnight = SleepDay.utc.startOfDay(for: morning.addingTimeInterval(Double(-age * 86_400)))
        let local = onset >= 720 ? onset - 1_440 : onset
        let start = midnight.addingTimeInterval(Double(local * 60))
        let end = start.addingTimeInterval(Double(duration * 60))
        let split = start.addingTimeInterval(60 * 60)
        let gapEnd = split.addingTimeInterval(Double((gap + awake) * 60))
        let stages = gap + awake > 0 ? [
            SleepSegment(start: start, end: split, stage: .core, timeZone: nil),
            SleepSegment(start: split, end: gapEnd, stage: gap > 0 ? .gap : .awake, timeZone: nil),
            SleepSegment(start: gapEnd, end: end, stage: .core, timeZone: nil)
        ] : [SleepSegment(start: start, end: end, stage: .core, timeZone: nil)]
        let session = SleepSession(start: start, end: end, timeZone: utc, segments: stages, inBed: nil)
        let vitals: [VitalReading] = temperature.map {
            [VitalReading(id: UUID(), kind: .temperature, start: start, end: end, value: $0)]
        } ?? []
        var report = SleepAnalysis.reports(sessions: [session], readings: vitals).nights[0]
        report.firstHourHeartRate = firstPulse.flatMap { pulse in
            SampleSummary([5, 20, 38].map { offset in
                let time = start.addingTimeInterval(Double(offset * 60))
                return VitalReading(id: UUID(), kind: .heartRate, start: time, end: time, value: pulse)
            })
        }
        report.workoutBeforeSleep = workoutGap.map { WorkoutBeforeSleep(minutesBeforeSleep: $0) }
        return report
    }
}
