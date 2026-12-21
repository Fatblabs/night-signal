import Foundation
import HealthKit

struct HealthSnapshot: Sendable {
    let analysis: AnalysisResult
    let coverage: HistoryCoverage
    let failedVitals: Set<Vital>
    let inferredZones: [UUID: InferredSleepZone]
    let wasFullRefresh: Bool
    let hasIncompleteRead: Bool
}

actor HealthReader {
    private let store = HKHealthStore()
    private let sleepType = HKCategoryType(.sleepAnalysis)

    func requestAccess() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthError.unavailable }
        try await store.requestAuthorization(toShare: [], read: dataTypes)
    }

    func snapshot(now: Date, zone: TimeZone, full: Bool, archive: NightArchiveDocument) async throws -> HealthSnapshot {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthError.unavailable }

        let platformFloor = store.earliestPermittedSampleDate()
        let calendar = SleepDay.calendar(in: zone)
        let dayStart = calendar.startOfDay(for: now)
        let historyFloor = calendar.date(byAdding: .day, value: -92, to: dayStart) ?? dayStart
        let recentFloor = calendar.date(byAdding: .day, value: -8, to: dayStart) ?? dayStart
        let accessFloors: [HKObjectType: Date] = try await withCheckedThrowingContinuation { continuation in
            store.getEarliestAuthorizedSampleDate(for: dataTypes) { dates, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: dates ?? [:])
                }
            }
        }
        let sleepFloor = accessFloors[sleepType] ?? .distantPast
        let fullWindow = max(historyFloor, platformFloor, sleepFloor)
        var sleepWindow = full ? fullWindow : max(recentFloor, fullWindow)
        var samples = try await sleepSamples(from: sleepWindow, to: now)
        if samples.isEmpty && sleepWindow > fullWindow {
            sleepWindow = fullWindow
            samples = try await sleepSamples(from: sleepWindow, to: now)
        }
        var inferred = (archive.inferredZones ?? [:]).filter { $0.value.end >= historyFloor }
        let migrationReports = archive.inferredZones == nil ? archive.reports : []
        let inputs = samples.compactMap { sample -> SleepInput? in
            guard var input = Self.sleepInput(sample) else { return nil }
            if input.timeZone == nil {
                let guess = InferredSleepZone.resolve(id: sample.uuid, start: sample.startDate, end: sample.endDate,
                                                      on: zone, saved: inferred, previousReports: migrationReports)
                inferred[sample.uuid] = guess
                input.timeZone = guess.zone
                input.timeZoneEstimated = true
            }
            return input
        }
        let sessions = SleepAnalysis.sessions(from: inputs, fallbackZone: zone)
        let mainSessions = SleepAnalysis.primarySessions(from: SleepAnalysis.joinSplitNights(sessions))
        var quantities: [VitalReading] = []
        var vitalFloors: [Vital: Date] = [:]
        var failedVitals: Set<Vital> = []

        for vital in Vital.allCases where !mainSessions.isEmpty {
            try Task.checkCancellation()
            let type = vital.healthType
            let accessFloor = accessFloors[type] ?? .distantPast
            let floor = max(historyFloor, platformFloor, accessFloor)
            let windows = mainSessions.compactMap { session -> NSPredicate? in
                let start = max(session.start, floor)
                guard start < session.end else { return nil }
                return HKQuery.predicateForSamples(withStart: start, end: session.end, options: [])
            }
            guard !windows.isEmpty else { continue }
            let matching = NSCompoundPredicate(orPredicateWithSubpredicates: windows)
            let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: type, predicate: matching)],
                                                sortDescriptors: [])
            do {
                let samples = try await query.result(for: store)
                let readings = try await expandReadings(samples, kind: vital)
                quantities.append(contentsOf: readings)
                if !samples.isEmpty {
                    vitalFloors[vital] = accessFloor
                } else if sleepWindow > fullWindow {
                    let probe = HKQuery.predicateForSamples(withStart: max(historyFloor, platformFloor, accessFloor),
                                                           end: now, options: [])
                    let prior = HKSampleQueryDescriptor(predicates: [.quantitySample(type: type, predicate: probe)],
                                                        sortDescriptors: [], limit: 1)
                    if !(try await prior.result(for: store)).isEmpty { vitalFloors[vital] = accessFloor }
                }
            } catch {
                try Task.checkCancellation()
                failedVitals.insert(vital)
            }
        }

        let workoutType = HKObjectType.workoutType()
        let workoutAccess = accessFloors[workoutType] ?? .distantPast
        let workoutStart = max(sleepWindow.addingTimeInterval(-8 * 3_600), platformFloor, workoutAccess)
        let workoutPredicate = HKQuery.predicateForSamples(withStart: workoutStart, end: now, options: [])
        let workoutQuery = HKSampleQueryDescriptor(predicates: [.workout(workoutPredicate)], sortDescriptors: [])
        var workouts: [HKWorkout] = []
        var workoutFloor: Date?
        var workoutFailed = false
        do {
            workouts = try await workoutQuery.result(for: store)
            if !workouts.isEmpty {
                workoutFloor = workoutAccess
            } else if sleepWindow > fullWindow {
                let probe = HKQuery.predicateForSamples(withStart: max(historyFloor, platformFloor, workoutAccess),
                                                       end: now, options: [])
                let prior = HKSampleQueryDescriptor(predicates: [.workout(probe)], sortDescriptors: [], limit: 1)
                if !(try await prior.result(for: store)).isEmpty { workoutFloor = workoutAccess }
            }
        } catch {
            workoutFailed = true
        }
        try Task.checkCancellation()
        let logged = workouts.filter { $0.duration >= 5 * 60 }.map { RecordedWorkout(end: $0.endDate) }

        let coverage = HistoryCoverage(sleepFrom: sleepWindow, sleepReadable: !inputs.isEmpty, sleepAccessFrom: sleepFloor,
                                       vitalReadFrom: vitalFloors, workoutReadFrom: workoutFloor)
        return HealthSnapshot(analysis: SleepAnalysis.reports(sessions: sessions, readings: quantities, workouts: logged),
                              coverage: coverage, failedVitals: failedVitals, inferredZones: inferred,
                              wasFullRefresh: sleepWindow == fullWindow,
                              hasIncompleteRead: workoutFailed || !failedVitals.isEmpty)
    }

    private func sleepSamples(from start: Date, to end: Date) async throws -> [HKCategorySample] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: sleepType, predicate: predicate)],
                                             sortDescriptors: [])
        return try await query.result(for: store)
    }

    func readings(for report: NightReport) async -> [Vital: [VitalReading]] {
        let session = report.main
        let window = HKQuery.predicateForSamples(withStart: session.start, end: session.end, options: [])
        var readings: [VitalReading] = []
        for kind in Vital.allCases where !kind.isNightly && report.vitals[kind] != nil {
            guard !Task.isCancelled else { return [:] }
            let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: kind.healthType, predicate: window)],
                                                sortDescriptors: [])
            if let samples = try? await query.result(for: store),
               let values = try? await expandReadings(samples, kind: kind) {
                readings.append(contentsOf: values)
            }
        }
        return SleepAnalysis.reports(sessions: [session], readings: readings).readingsByNight[report.day] ?? [:]
    }
    private var dataTypes: Set<HKObjectType> {
        Set<HKObjectType>([sleepType, HKObjectType.workoutType()] + Vital.allCases.map { $0.healthType as HKSampleType })
    }

    private func expandReadings(_ samples: [HKQuantitySample], kind: Vital) async throws -> [VitalReading] {
        let eligible = samples.filter { Self.isEligibleVital($0, kind: kind) }
        let seriesIDs = Set(eligible.lazy.filter { !kind.isNightly && $0.count > 1 }.map(\.uuid))
        var readings = eligible.compactMap { sample -> VitalReading? in
            guard !seriesIDs.contains(sample.uuid) else { return nil }
            return Self.vitalReading(sample.quantity, kind: kind, id: sample.uuid,
                                     start: sample.startDate, end: sample.endDate)
        }
        if !seriesIDs.isEmpty {
            let predicate = HKQuery.predicateForObjects(with: seriesIDs)
            let query = HKQuantitySeriesSampleQueryDescriptor(
                predicate: .quantitySample(type: kind.healthType, predicate: predicate)
            )
            for try await result in query.results(for: store) {
                if let reading = Self.vitalReading(result.quantity, kind: kind, id: UUID(),
                                                   start: result.dateInterval.start, end: result.dateInterval.end) {
                    readings.append(reading)
                }
            }
        }
        return readings
    }

    private static func sleepInput(_ sample: HKCategorySample) -> SleepInput? {
        guard let value = HKCategoryValueSleepAnalysis(rawValue: sample.value) else { return nil }
        let stage: SleepStage
        switch value {
        case .inBed: stage = .inBed
        case .awake: stage = .awake
        case .asleepCore: stage = .core
        case .asleepDeep: stage = .deep
        case .asleepREM: stage = .rem
        case .asleepUnspecified: stage = .asleep
        @unknown default: return nil
        }
        let zone = (sample.metadata?[HKMetadataKeyTimeZone] as? String).flatMap(TimeZone.init(identifier:))
        let source = sample.sourceRevision.source.bundleIdentifier
        return SleepInput(start: sample.startDate, end: sample.endDate, stage: stage, source: source,
                          isAppleWatch: isWatchSample(sample), timeZone: zone)
    }

    private static func isWatchSample(_ sample: HKSample) -> Bool {
        let revision = sample.sourceRevision
        guard sample.metadata?[HKMetadataKeyWasUserEntered] as? Bool != true else { return false }
        // The device is useful for samples produced on the paired iPhone from watch sensors.
        return revision.productType?.lowercased().hasPrefix("watch") == true
            || sample.device?.model?.localizedCaseInsensitiveContains("watch") == true
            || sample.device?.name?.localizedCaseInsensitiveContains("Apple Watch") == true
    }

    private static func isEligibleVital(_ sample: HKQuantitySample, kind: Vital) -> Bool {
        let source = sample.sourceRevision.source.bundleIdentifier
        let isAppleOvernightValue = (kind.isNightly || kind == .oxygen) && source.hasPrefix("com.apple.")
        return sample.metadata?[HKMetadataKeyWasUserEntered] as? Bool != true
            && (isWatchSample(sample) || isAppleOvernightValue)
    }

    private static func vitalReading(_ quantity: HKQuantity, kind: Vital, id: UUID,
                                     start: Date, end: Date) -> VitalReading? {
        var value = quantity.doubleValue(for: kind.healthUnit)
        if kind == .oxygen { value *= 100 }
        guard value.isFinite else { return nil }

        var category: BreathingCategory?
        if kind == .disturbances {
            switch HKAppleSleepingBreathingDisturbancesClassification(classifying: quantity) {
            case .elevated: category = .elevated
            case .notElevated: category = .notElevated
            default: break
            }
        }
        return VitalReading(id: id, kind: kind, start: start, end: end, value: value, category: category)
    }
}

private enum HealthError: LocalizedError {
    case unavailable

    var errorDescription: String? { "HealthKit is unavailable on this device." }
}

private extension Vital {
    var healthType: HKQuantityType {
        switch self {
        case .heartRate: HKQuantityType(.heartRate)
        case .respiratoryRate: HKQuantityType(.respiratoryRate)
        case .rmssd: HKQuantityType(.heartRateVariabilityRMSSD)
        case .sdnn: HKQuantityType(.heartRateVariabilitySDNN)
        case .temperature: HKQuantityType(.appleSleepingWristTemperature)
        case .disturbances: HKQuantityType(.appleSleepingBreathingDisturbances)
        case .oxygen: HKQuantityType(.oxygenSaturation)
        }
    }

    var healthUnit: HKUnit {
        switch self {
        case .heartRate, .respiratoryRate: HKUnit.count().unitDivided(by: .minute())
        case .rmssd, .sdnn: .secondUnit(with: .milli)
        case .temperature: .degreeCelsius()
        case .oxygen: .percent()
        case .disturbances: .count()
        }
    }
}
