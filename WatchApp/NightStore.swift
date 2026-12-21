import Foundation
import Observation

@MainActor @Observable
final class NightStore {
    private let reader = HealthReader()
    private let archive = HistoryArchive()
    private let preferences = UserDefaults.standard
    private var liveReports: [NightReport] = []
    private var liveReadings: [SleepDay: [Vital: [VitalReading]]] = [:]
    private var liveSummaries = SummaryLog()
    private var sampleData: AnalysisResult?
    private var sampleSummaries = SummaryLog()
    private var refreshTask: Task<Void, Never>?
    private var requestFullRefresh = false
    private var runningFullRefresh = false
    private var lastRefresh: Date?
    private var archiveSnapshot: NightArchiveDocument?
    private var loadingReadings: Set<SleepDay> = []

    private(set) var requestedAccess = false
    private(set) var isRefreshing = false
    private(set) var hasRefreshed = false
    private(set) var error: String?
    private(set) var failedVitals: Set<Vital> = []
    private(set) var readingsRevision = 0
    private(set) var goals: SleepGoals

    var isSampleMode: Bool { sampleData != nil }
    var reports: [NightReport] { sampleData?.nights ?? liveReports }
    var summaries: SummaryLog { isSampleMode ? sampleSummaries : liveSummaries }
    var today: SleepDay { SleepDay(containing: .now, in: .current) }

    init() {
        requestedAccess = preferences.bool(forKey: "requestedHealthAccess")
        goals = preferences.data(forKey: "sleepGoals")
            .flatMap { try? JSONDecoder().decode(SleepGoals.self, from: $0) } ?? SleepGoals()
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--sample-data") { startSampleMode() }
        #endif
    }

    func readings(for day: SleepDay) -> [Vital: [VitalReading]] {
        if let sampleData { return sampleData.readingsByNight[day] ?? [:] }
        return liveReadings[day] ?? [:]
    }

    func connect() async {
        do {
            try await reader.requestAccess()
            requestedAccess = true
            preferences.set(true, forKey: "requestedHealthAccess")
            sampleData = nil
            await refresh(full: true)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func refresh(full: Bool = false) async {
        guard requestedAccess, !isSampleMode else { return }
        if let refreshTask {
            if full && !runningFullRefresh { requestFullRefresh = true }
            await refreshTask.value
            return
        }
        guard !isRefreshing else { return }
        if !full, let lastRefresh, Date().timeIntervalSince(lastRefresh) < 5 * 60 { return }
        requestFullRefresh = full
        let task = Task {
            repeat {
                runningFullRefresh = requestFullRefresh
                requestFullRefresh = false
                await load(full: runningFullRefresh)
            } while requestFullRefresh
            runningFullRefresh = false
        }
        refreshTask = task
        await task.value
        refreshTask = nil
    }

    private func load(full: Bool) async {
        isRefreshing = true
        error = nil
        defer { isRefreshing = false }

        do {
            let now = Date()
            let zone = TimeZone.current
            let reportDay = SleepDay(containing: now, in: zone)
            let cutoff = preferences.object(forKey: "historyResetDate") as? Date ?? .distantPast
            let disk = try? await archive.read()
            let previous = archiveSnapshot ?? disk ?? NightArchiveDocument()
            let backfill = full || previous.lastFullRefresh.map { now.timeIntervalSince($0) >= 7 * 86_400 } != false
            let snapshot = try await reader.snapshot(now: now, zone: zone, full: backfill, archive: previous)
            let prepared = await archive.prepare(snapshot, using: previous, today: reportDay, now: now, cutoff: cutoff, goals: goals)
            liveReports = prepared.nights
            liveSummaries = prepared.summaries
            liveReadings = prepared.readings
            failedVitals = snapshot.failedVitals
            readingsRevision += 1
            hasRefreshed = true
            lastRefresh = now
            archiveSnapshot = prepared.document

            if disk != nil {
                do {
                    try await archive.write(prepared.document)
                } catch {
                    self.error = "Nightly history could not be saved. Current readings are still available."
                }
            } else {
                error = "Could not open saved history. Current readings are still available."
            }
        } catch {
            hasRefreshed = true
            self.error = "Health data could not refresh. Try again when your watch is unlocked."
        }
    }

    func loadReadings(for day: SleepDay) async {
        guard !isSampleMode, liveReadings[day] == nil, !loadingReadings.contains(day),
              let report = liveReports.first(where: { $0.day == day }), !report.vitals.isEmpty else { return }
        loadingReadings.insert(day)
        defer { loadingReadings.remove(day) }
        let readings = await reader.readings(for: report)
        guard !Task.isCancelled, let current = liveReports.first(where: { $0.day == day }),
              current.main.start == report.main.start, current.main.end == report.main.end, liveReadings[day] == nil else { return }
        liveReadings[day] = readings.filter { current.vitals[$0.key] != nil }
    }

    func startSampleMode() {
        let sample = DemoData.make()
        let demoGoals = SleepGoals(durationMinutes: 420, bedtimeMinute: 23 * 60 + 45)
        var history = SummaryLog()
        for day in sample.nights.prefix(7).map(\.day).reversed() {
            history = history.updating(reports: sample.nights.filter { $0.day <= day }, today: day, goals: demoGoals)
        }
        sampleSummaries = history
        sampleData = sample
    }

    func stopSampleMode() {
        sampleData = nil
        sampleSummaries = SummaryLog()
    }

    func saveGoals(_ updated: SleepGoals) async {
        guard !isRefreshing, goals != updated, let encoded = try? JSONEncoder().encode(updated) else { return }
        goals = updated
        preferences.set(encoded, forKey: "sleepGoals")
        lastRefresh = nil
        await refresh()
    }

    func resetHistory() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            try await archive.remove()
            preferences.set(Date(), forKey: "historyResetDate")
            liveReports = []
            liveReadings = [:]
            liveSummaries = SummaryLog()
            archiveSnapshot = nil
            lastRefresh = nil
            readingsRevision += 1
            error = nil
        } catch {
            self.error = "Nightly history could not be cleared."
        }
    }

    var canRestoreHistory: Bool { preferences.object(forKey: "historyResetDate") != nil }

    func restoreHistory() async {
        guard !isRefreshing else { return }
        preferences.removeObject(forKey: "historyResetDate")
        await refresh(full: true)
    }
}

private actor HistoryArchive {
    struct Prepared: Sendable {
        let nights: [NightReport]
        let summaries: SummaryLog
        let readings: [SleepDay: [Vital: [VitalReading]]]
        let document: NightArchiveDocument
    }

    func prepare(_ snapshot: HealthSnapshot, using previous: NightArchiveDocument, today: SleepDay,
                 now: Date, cutoff: Date, goals: SleepGoals) -> Prepared {
        let fresh = snapshot.analysis.nights.filter { $0.main.end >= cutoff }
        let nights = NightHistory.reconciled(fresh: fresh, cached: previous.reports,
                                             today: today, coverage: snapshot.coverage)
        let original = previous.summaries ?? SummaryLog()
        let visible = original.updating(reports: nights.visible, today: today, goals: goals)
        var saved = visible
        if nights.hasHiddenValues {
            // Keep the protected log and archived data when a query cannot establish
            // access. The UI only sees summaries rebuilt from confirmed inputs.
            saved = original.updating(reports: nights.saved, today: today, goals: goals, createToday: false)
            if !saved.checkIns.contains(where: { $0.day == today }),
               let current = visible.checkIns.first(where: { $0.day == today }) {
                saved.checkIns.insert(current, at: 0)
            }
        }
        let visibleDays = Set(nights.visible.map(\.day))
        var readings = snapshot.analysis.readingsByNight.filter { visibleDays.contains($0.key) }
        for night in fresh where visibleDays.contains(night.day) && readings[night.day] == nil {
            readings[night.day] = [:]
        }
        let fullDate = snapshot.wasFullRefresh && snapshot.coverage.sleepReadable && !snapshot.hasIncompleteRead
            ? now : previous.lastFullRefresh
        let zones = snapshot.coverage.sleepReadable ? snapshot.inferredZones : previous.inferredZones
        let document = NightArchiveDocument(reports: nights.saved, summaries: saved,
                                            inferredZones: zones, lastFullRefresh: fullDate)
        return Prepared(nights: nights.visible, summaries: visible, readings: readings, document: document)
    }

    func read() throws -> NightArchiveDocument {
        let file = try location()
        guard FileManager.default.fileExists(atPath: file.path) else { return NightArchiveDocument() }
        let document = try JSONDecoder().decode(NightArchiveDocument.self, from: Data(contentsOf: file))
        guard (1...3).contains(document.version) else { throw CocoaError(.fileReadUnknown) }
        return document
    }

    func write(_ document: NightArchiveDocument) throws {
        let file = try location()
        let data = try JSONEncoder().encode(document)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
    }

    func remove() throws {
        let file = try location()
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    private func location() throws -> URL {
        var directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
            .appending(path: "NightSignal", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try directory.setResourceValues(attributes)
        return directory.appending(path: "nightly-history.json")
    }
}
