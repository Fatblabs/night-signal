import Foundation
import XCTest
@testable import SleepCore

final class TrendsAndHistoryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_792_296_000)
    private let utc = TimeZone(secondsFromGMT: 0)!

    func testBaselineRequiresSevenNightsAndUsesOnlyPrior28CalendarDays() throws {
        let current = night(age: 0, minutes: 600)
        let prior = (1...7).map { night(age: $0, minutes: 400 + $0 * 5) }
        XCTAssertNil(Statistics.baseline(for: .duration, before: current.day, history: Array(prior.dropLast())))
        let all = prior + [current, night(age: 29, minutes: 1), night(age: -1, minutes: 800)]
        let baseline = try XCTUnwrap(Statistics.baseline(for: .duration, before: current.day, history: all))
        XCTAssertEqual(baseline.count, 7)
        XCTAssertEqual(baseline.low, 412.5)
        XCTAssertEqual(baseline.median, 420)
        XCTAssertEqual(baseline.high, 427.5)
    }

    func testRecapKeepsMeaningfulChangeOutsideNarrowBaseline() throws {
        let current = night(age: 0, minutes: 470, pulse: 65)
        let prior = (1...8).map { night(age: $0, minutes: 428 + $0 * 4, pulse: 55 + Double($0 % 3)) }
        let observation = try XCTUnwrap(NightSummary.make(for: current, history: prior + [current]).findings.first)
        XCTAssertEqual(observation.metric, .heartRate)
        XCTAssertGreaterThan(observation.change, 0)
        let flat = (1...8).map { night(age: $0, minutes: 455, pulse: 58) }
        XCTAssertEqual(NightSummary.make(for: current, history: flat).findings.map(\.metric), [.heartRate])
    }

    func testSleepOnsetBaselineWrapsAcrossMidnight() throws {
        let current = night(age: 0, minutes: 450)
        let offsets = [1_420, 1_430, 10, 15, 20, 30, 1_435]
        let prior = offsets.enumerated().map { offset, minute in
            night(age: offset + 1, minutes: 420, onset: minute)
        }
        let baseline = try XCTUnwrap(Statistics.baseline(for: .onset, before: current.day, history: prior))
        XCTAssertLessThan(baseline.high - baseline.low, 60)
        XCTAssertEqual(Statistics.unwrapClock(10, around: 1_430), 1_450)
    }

    func testFreshSnapshotsReplaceChangedAndDeletedNightsAndCutOffOldRollups() throws {
        let current = night(age: 0, minutes: 450, pulse: 61)
        let stale = night(age: 0, minutes: 390, pulse: 75)
        let removed = night(age: 2, minutes: 380)
        let older = night(age: 15, minutes: 430, pulse: 55)
        let expired = night(age: 95, minutes: 430)
        let floor = now.addingTimeInterval(-7 * 86400)
        let result = NightHistory.reconciled(fresh: [current], cached: [stale, removed, older, expired],
                                             today: current.day, coverage: HistoryCoverage(
                                                sleepFrom: floor, sleepReadable: true, vitalReadFrom: [.heartRate: floor],
                                                workoutReadFrom: nil))
        XCTAssertEqual(result.visible.map(\.day), [current.day, older.day])
        XCTAssertEqual(result.visible.first?.main.asleepSeconds, 450 * 60)
        XCTAssertEqual(result.visible.first?.vitals[.heartRate]?.samples.median, 61)
        XCTAssertNil(result.visible.last?.vitals[.heartRate])
        XCTAssertEqual(result.saved.last?.vitals[.heartRate]?.samples.median, 55)
    }

    func testEmptySnapshotHidesButDoesNotEraseCodableArchive() throws {
        let night = night(age: 12, minutes: 450, pulse: 58)
        let data = try JSONEncoder().encode([night])
        let decoded = try JSONDecoder().decode([NightReport].self, from: data)
        XCTAssertEqual(decoded.first?.day, night.day)
        XCTAssertEqual(decoded.first?.vitals[.heartRate]?.samples.count, 3)
        let query = HistoryCoverage(sleepFrom: now, sleepReadable: false, vitalReadFrom: [:], workoutReadFrom: nil)
        let result = NightHistory.reconciled(fresh: [], cached: decoded, today: night.day, coverage: query)
        XCTAssertTrue(result.visible.isEmpty)
        XCTAssertEqual(result.saved.first?.vitals[.heartRate]?.samples.median, 58)
    }

    func testPartialReadProtectsArchivedValuesAndLimitedSleepAccessHidesOldNights() throws {
        let latest = night(age: 0, minutes: 420)
        var cached = night(age: 0, minutes: 420, pulse: 61)
        cached.workoutBeforeSleep = WorkoutBeforeSleep(minutesBeforeSleep: 90)
        let older = night(age: 15, minutes: 420, pulse: 57)
        let query = HistoryCoverage(sleepFrom: now.addingTimeInterval(-7 * 86_400), sleepReadable: true,
                                    sleepAccessFrom: now.addingTimeInterval(-7 * 86_400),
                                    vitalReadFrom: [:], workoutReadFrom: nil)
        let result = NightHistory.reconciled(fresh: [latest], cached: [cached, older], today: latest.day, coverage: query)
        XCTAssertEqual(result.saved.count, 2)
        XCTAssertEqual(result.saved.first?.vitals[.heartRate]?.samples.median, 61)
        XCTAssertEqual(result.saved.first?.workoutBeforeSleep?.minutesBeforeSleep, 90)
        XCTAssertEqual(result.visible.count, 1)
        XCTAssertNil(result.visible.first?.vitals[.heartRate])
        XCTAssertNil(result.visible.first?.workoutBeforeSleep)
        XCTAssertTrue(result.hasHiddenValues)
    }

    func testRefreshedCoveredNightCanRemoveConfirmedMissingValues() throws {
        let latest = night(age: 0, minutes: 420)
        var prior = night(age: 0, minutes: 420, pulse: 61)
        prior.workoutBeforeSleep = WorkoutBeforeSleep(minutesBeforeSleep: 90)
        let covered = HistoryCoverage(sleepFrom: now.addingTimeInterval(-86_400), sleepReadable: true,
                                      vitalReadFrom: [.heartRate: .distantPast], workoutReadFrom: .distantPast)
        let result = NightHistory.reconciled(fresh: [latest], cached: [prior], today: latest.day, coverage: covered)
        XCTAssertNil(result.saved.first?.vitals[.heartRate])
        XCTAssertNil(result.saved.first?.workoutBeforeSleep)
    }

    func testWindowBoundaryDoesNotTruncateAlreadySavedNight() throws {
        let saved = night(age: 0, minutes: 420, pulse: 58)
        let truncated = night(age: 0, minutes: 350, pulse: 57)
        let boundary = saved.main.start.addingTimeInterval(40 * 60)
        let coverage = HistoryCoverage(sleepFrom: boundary, sleepReadable: true,
                                       vitalReadFrom: [.heartRate: .distantPast], workoutReadFrom: nil)
        let result = NightHistory.reconciled(fresh: [truncated], cached: [saved], today: saved.day, coverage: coverage)
        XCTAssertEqual(result.visible.first?.main.asleepSeconds, 420 * 60)
        XCTAssertEqual(result.visible.first?.vitals[.heartRate]?.samples.median, 58)
    }

    private func night(age: Int, minutes: Int, pulse: Double? = nil, onset: Int? = nil) -> NightReport {
        let end = now.addingTimeInterval(TimeInterval(-age * 86_400))
        let midnight = SleepDay.utc.startOfDay(for: end)
        let start = onset.map { midnight.addingTimeInterval(Double($0 - ($0 > 720 ? 1_440 : 0)) * 60) }
            ?? end.addingTimeInterval(Double(-minutes) * 60)
        let wake = start.addingTimeInterval(Double(minutes) * 60)
        let sessions = SleepAnalysis.sessions(from: [
            SleepInput(start: start, end: wake, stage: .core, source: "Watch", isAppleWatch: true)
        ], fallbackZone: utc)
        let points: [VitalReading] = pulse.map { value in
            [2, 12, 22].map { minute in
                let time = start.addingTimeInterval(Double(minute) * 60)
                return VitalReading(id: UUID(), kind: .heartRate, start: time, end: time, value: value)
            }
        } ?? []
        return SleepAnalysis.reports(sessions: sessions, readings: points).nights[0]
    }
}
