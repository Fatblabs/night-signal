import Foundation
import XCTest
@testable import SleepCore

final class SleepAnalysisTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let origin = Date(timeIntervalSince1970: 1_792_224_000)

    func testWatchStagesWinOverGenericSleepAndConflictsStayUnknown() throws {
        let input = [
            sample(0, 140, .asleep, watch: false),
            sample(0, 60, .core), sample(0, 60, .core),
            sample(55, 75, .deep), sample(75, 90, .awake), sample(90, 140, .rem),
            sample(-15, 150, .inBed, watch: false)
        ]
        let session = try XCTUnwrap(SleepAnalysis.sessions(from: input, fallbackZone: utc).first)
        XCTAssertEqual(session.seconds(in: .core), 55 * 60)
        XCTAssertEqual(session.seconds(in: .deep), 15 * 60)
        XCTAssertEqual(session.seconds(in: .rem), 50 * 60)
        XCTAssertEqual(session.unknownSeconds, 5 * 60)
        XCTAssertEqual(session.asleepSeconds, 120 * 60)
        XCTAssertEqual(session.awakeMinutes, 15)
        XCTAssertEqual(session.interruptions, 1)
        XCTAssertEqual(session.latencyMinutes, 15)
        XCTAssertEqual(try XCTUnwrap(session.efficiency), 120.0 / 165 * 100, accuracy: 0.01)
    }

    func testUnknownGapIsNotAwakeAndLongRecordedWakeCanBridgeSleep() throws {
        let input = [sample(0, 120, .core), sample(145, 180, .deep),
                     sample(180, 255, .awake), sample(255, 300, .rem), sample(365, 395, .asleep)]
        let sessions = SleepAnalysis.sessions(from: input, fallbackZone: utc)
        XCTAssertEqual(sessions.count, 2)
        let long = try XCTUnwrap(sessions.first)
        XCTAssertEqual(long.unknownSeconds, 25 * 60)
        XCTAssertEqual(long.awakeMinutes, 75)
        XCTAssertEqual(long.interruptions, 1)
        XCTAssertNil(long.efficiency)
        let result = SleepAnalysis.reports(sessions: sessions, readings: [])
        XCTAssertEqual(result.nights.count, 1)
        XCTAssertEqual(result.nights.first?.main.asleepSeconds, 200 * 60)
        XCTAssertEqual(result.nights.first?.otherSleep.first?.asleepSeconds, 30 * 60)
        XCTAssertNil(result.nights.first?.otherSleep.first?.awakeMinutes)
    }

    func testUnrelatedInBedRecordDoesNotCreateEfficiencyOrLatency() throws {
        let input = [sample(30, 80, .core), sample(20, 50, .inBed), sample(40, 100, .inBed, source: "Other")]
        let session = try XCTUnwrap(SleepAnalysis.sessions(from: input, fallbackZone: utc).first)
        XCTAssertNil(session.inBed)
        XCTAssertNil(session.latencyMinutes)
        XCTAssertNil(session.efficiency)
    }

    func testWakeDayUsesMetadataAndDurationsUseElapsedTimeOverDST() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let onset = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-08T07:30:00Z"))
        let wake = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-08T14:30:00Z"))
        let input = [SleepInput(start: onset, end: wake, stage: .core, source: "Watch",
                                isAppleWatch: true, timeZone: zone)]
        let session = try XCTUnwrap(SleepAnalysis.sessions(from: input, fallbackZone: utc).first)
        XCTAssertEqual(session.timeZone, zone)
        XCTAssertEqual(session.asleepSeconds, 7 * 3600)
        XCTAssertEqual(session.onsetClockMinute, 23 * 60 + 30)
        XCTAssertEqual(session.day, SleepDay(containing: wake, in: zone))
    }

    func testTravelCanChangeReportedCivilDateWithoutRewritingDuration() throws {
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let la = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let wake = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-17T03:00:00Z"))
        let input = [SleepInput(start: wake.addingTimeInterval(-7 * 3600), end: wake, stage: .core,
                                source: "Watch", isAppleWatch: true, timeZone: tokyo)]
        let report = try XCTUnwrap(SleepAnalysis.sessions(from: input, fallbackZone: la).first)
        XCTAssertEqual(report.day, SleepDay(containing: wake, in: tokyo))
        XCTAssertNotEqual(report.day, SleepDay(containing: wake, in: la))
        XCTAssertEqual(report.asleepSeconds, 7 * 3600)
    }

    func testNewInferredZoneFollowsTravelButPreviouslySeenSamplesKeepTheirZone() throws {
        let home = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let travel = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let id = UUID()
        let recorded = InferredSleepZone.resolve(id: id, start: origin, end: origin.addingTimeInterval(60),
                                                 on: home, saved: [:], previousReports: [])
        let known = [id: recorded]
        XCTAssertEqual(InferredSleepZone.resolve(id: id, start: origin, end: recorded.end,
                                                 on: travel, saved: known, previousReports: []).zone, home)
        XCTAssertEqual(InferredSleepZone.resolve(id: UUID(), start: origin, end: recorded.end,
                                                 on: travel, saved: known, previousReports: []).zone, travel)
    }

    func testPointReadingsExcludeAwakeGapsAndRequireSpreadForComparisons() throws {
        let input = [sample(0, 40, .core), sample(40, 55, .awake), sample(60, 110, .rem)]
        let sessions = SleepAnalysis.sessions(from: input, fallbackZone: utc)
        let heart = [1, 7, 15, 48, 57, 80, 87, 99].map { point(.heartRate, at: $0, value: Double($0 + 40)) }
        let breaths = [3, 4, 5].map { point(.respiratoryRate, at: $0, value: 12) }
        let rr = [point(.rmssd, at: 12, value: 40), point(.sdnn, at: 19, value: 60)]
        let result = SleepAnalysis.reports(sessions: sessions, readings: heart + breaths + rr + [heart[0]])
        let night = try XCTUnwrap(result.nights.first)
        let summary = try XCTUnwrap(night.vitals[.heartRate])
        XCTAssertEqual(summary.samples.count, 6)
        XCTAssertEqual(summary.samples.median, 87.5)
        XCTAssertEqual(summary.stages[.core]?.count, 3)
        XCTAssertEqual(summary.stages[.rem]?.count, 3)
        XCTAssertEqual(summary.early?.count, 3)
        XCTAssertEqual(summary.late?.count, 3)
        let sparse = try XCTUnwrap(night.vitals[.respiratoryRate])
        XCTAssertEqual(sparse.samples.count, 3)
        XCTAssertTrue(sparse.stages.isEmpty)
        XCTAssertNil(sparse.early)
        XCTAssertEqual(night.vitals[.rmssd]?.samples.median, 40)
        XCTAssertEqual(night.vitals[.sdnn]?.samples.median, 60)
    }

    func testIntervalAggregatesAssociateOnceAndUseGreatestOverlap() throws {
        let sessions = SleepAnalysis.sessions(from: [sample(0, 240, .core), sample(355, 400, .core)], fallbackZone: utc)
        let values = [
            VitalReading(id: UUID(), kind: .temperature, start: time(-20), end: time(410), value: 36),
            VitalReading(id: UUID(), kind: .temperature, start: time(30), end: time(180), value: 37),
            VitalReading(id: UUID(), kind: .disturbances, start: time(0), end: time(245), value: 5,
                         category: .elevated),
            point(.oxygen, at: 25, value: 98),
            point(.oxygen, at: 375, value: 93)
        ]
        let night = try XCTUnwrap(SleepAnalysis.reports(sessions: sessions, readings: values).nights.first)
        XCTAssertEqual(night.vitals[.temperature]?.samples.median, 36)
        XCTAssertEqual(night.vitals[.temperature]?.samples.count, 1)
        XCTAssertEqual(night.vitals[.disturbances]?.category, .elevated)
        XCTAssertEqual(night.vitals[.oxygen]?.samples.median, 98)
    }

    private func time(_ minutes: Int) -> Date { origin.addingTimeInterval(Double(minutes) * 60) }

    private func sample(_ start: Int, _ end: Int, _ stage: SleepStage, watch: Bool = true,
                        source: String = "Watch") -> SleepInput {
        SleepInput(start: time(start), end: time(end), stage: stage, source: source, isAppleWatch: watch)
    }

    private func point(_ kind: Vital, at minute: Int, value: Double) -> VitalReading {
        VitalReading(id: UUID(), kind: kind, start: time(minute), end: time(minute), value: value)
    }
}
