import SwiftUI

struct NightDetailsView: View {
    let store: NightStore
    let day: SleepDay
    @State private var showSleep = false
    @State private var showTimeline = false
    @State private var showVitals = false
    @State private var timelineVisible = false
    @State private var selectedMinute: Double?
    @State private var scrubbing = false

    private var report: NightReport? { store.reports.first { $0.day == day } }
    private var timelineInterval: DateInterval? {
        report.map { DateInterval(start: $0.main.start, end: $0.main.end) }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            detailsScroll
            if showTimeline, timelineVisible, let report {
                TimelineScrubber(session: report.main, selectedMinute: $selectedMinute,
                                 isActive: $scrubbing)
            }
        }
        .onChange(of: showTimeline) { _, expanded in
            if !expanded {
                timelineVisible = false
                scrubbing = false
            }
        }
        .onChange(of: timelineInterval) { _, interval in
            scrubbing = false
            selectedMinute = nil
            if interval == nil { timelineVisible = false }
        }
        .onDisappear { scrubbing = false }
        .task(id: (showTimeline || showVitals) ? store.readingsRevision : nil) {
            if showTimeline || showVitals { await store.loadReadings(for: day) }
        }
        .navigationTitle(Display.shortDay(day.date))
        .nightScreen()
    }

    private var detailsScroll: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if let report {
                    Text(Display.day(day, long: true)).font(.caption).foregroundStyle(Palette.muted)
                    if report.main.timeZoneEstimated == true {
                        Text("Recording time zone estimated").font(.caption2).foregroundStyle(Palette.muted)
                    }
                    ValueRow(label: "Time asleep", value: Display.duration(report.main.asleepSeconds), color: Palette.mint)
                        .nightCard(emphasis: true)
                    ExpandableNightSection(title: "Sleep breakdown", icon: "moon.stars", isExpanded: $showSleep) {
                        SleepDetails(report: report)
                    }
                    ExpandableNightSection(title: "Vitals", icon: "heart.text.clipboard", isExpanded: $showVitals) {
                        VitalDetails(store: store, report: report)
                    }
                    ExpandableNightSection(title: "Timeline", icon: "waveform.path", isExpanded: $showTimeline) {
                        TimelineView(session: report.main, readings: store.readings(for: day),
                                     selectedMinute: selectedMinute)
                            .onScrollVisibilityChange(threshold: 0.05) { visible in
                                timelineVisible = visible
                                if !visible { scrubbing = false }
                            }
                            .onDisappear {
                                timelineVisible = false
                                scrubbing = false
                            }
                    }
                } else {
                    Text("No readings available").font(.caption).foregroundStyle(Palette.muted).nightCard()
                }
            }
            .padding(.horizontal, 7)
            // Leave room to scroll the last readings above the pinned overlay.
            // The scroll viewport itself stays stable as the bar appears.
            .padding(.bottom, showTimeline ? 50 : 10)
        }
        .onScrollPhaseChange { _, phase in
            if phase == .tracking || phase == .interacting || phase == .decelerating {
                scrubbing = false
            }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in
            scrubbing = false
        }, isEnabled: scrubbing)
    }
}

private struct ExpandableNightSection<Content: View>: View {
    let title: String
    let icon: String
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: icon).foregroundStyle(Palette.mint).accessibilityHidden(true)
                    Text(title).font(.caption.weight(.semibold))
                    Spacer(minLength: 3)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2).foregroundStyle(Palette.muted).accessibilityHidden(true)
                }
                .frame(minHeight: 25)
                .nightCard()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            if isExpanded { content() }
        }
    }
}

private struct SleepDetails: View {
    let report: NightReport

    private var sleep: SleepSession { report.main }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                ValueRow(label: "Time asleep", value: Display.duration(sleep.asleepSeconds), color: Palette.mint)
                ValueRow(label: "First sleep", value: Display.time(sleep.start, zone: sleep.timeZone))
                ValueRow(label: "Final wake", value: Display.time(sleep.end, zone: sleep.timeZone))
                if let awake = sleep.awakeMinutes, let interruptions = sleep.interruptions {
                    ValueRow(label: "Recorded awake", value: Display.duration(awake * 60))
                    ValueRow(label: "Interruptions", value: String(interruptions))
                }
                if sleep.unknownSeconds > 0 {
                    ValueRow(label: "Unrecorded", value: Display.duration(sleep.unknownSeconds), color: Palette.muted)
                }
                if let latency = sleep.latencyMinutes, let efficiency = sleep.efficiency {
                    ValueRow(label: "Time to sleep", value: Display.duration(latency * 60))
                    ValueRow(label: "Sleep efficiency", value: Display.value(efficiency, unit: "%"))
                    Text("Estimates use the recorded in-bed interval.").font(.caption2).foregroundStyle(Palette.muted)
                }
            }
            .nightCard()
            VStack(alignment: .leading, spacing: 5) {
                SectionHeading(title: "Stages")
                ForEach([SleepStage.rem, .core, .deep, .asleep], id: \.self) { stage in
                    let seconds = sleep.seconds(in: stage)
                    if seconds > 0 {
                        StageStat(stage: stage, duration: seconds, total: sleep.asleepSeconds)
                    }
                }
            }
            .nightCard()
            if !report.otherSleep.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    SectionHeading(title: "Other sleep")
                    ForEach(report.otherSleep) { period in
                        ValueRow(label: Display.time(period.start, zone: period.timeZone),
                                 value: Display.duration(period.asleepSeconds))
                    }
                }
                .nightCard()
            }
        }
        .padding(.top, 6)
    }
}

private struct StageStat: View {
    let stage: SleepStage
    let duration: TimeInterval
    let total: TimeInterval

    var body: some View {
        let share = duration / total
        VStack(alignment: .leading, spacing: 3) {
            ValueRow(label: stage.title, value: "\(Display.duration(duration)) · \(Display.number(share * 100))%")
            GeometryReader { geometry in
                Capsule().fill(Palette.stage(stage))
                    .frame(width: geometry.size.width * share)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 3)
            .background(Palette.stage(stage).opacity(0.15), in: Capsule())
            .accessibilityHidden(true)
        }
    }
}

private struct VitalDetails: View {
    let store: NightStore
    let report: NightReport

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let workout = report.workoutBeforeSleep { workoutCard(workout, report: report) }
            let readings = store.readings(for: report.day)
            ForEach(Vital.allCases.filter { report.vitals[$0] != nil }) { kind in
                if let summary = report.vitals[kind] {
                    let metric = TrendMetric.allCases.first { $0.vital == kind }
                    VitalCard(kind: kind, summary: summary, session: report.main,
                              readings: readings[kind] ?? [],
                              usual: metric.flatMap { Statistics.baseline(for: $0, before: report.day, history: store.reports) })
                }
            }
            if report.vitals.isEmpty && report.workoutBeforeSleep == nil {
                Text("No vital readings available").font(.caption2).foregroundStyle(Palette.muted).nightCard()
            }
            if !store.isSampleMode && !store.failedVitals.isEmpty {
                Text("Some readings could not refresh.").font(.caption2).foregroundStyle(Palette.muted)
            }
        }
        .padding(.top, 6)
    }

    private func workoutCard(_ workout: WorkoutBeforeSleep, report: NightReport) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionHeading(title: "Before sleep", symbol: "figure.run")
            ValueRow(label: "Workout ended", value: Display.time(
                report.main.start.addingTimeInterval(-workout.minutesBeforeSleep * 60), zone: report.main.timeZone
            ))
            ValueRow(label: "Before first sleep", value: Display.duration(workout.minutesBeforeSleep * 60))
            if let pulse = report.firstHourHeartRate {
                ValueRow(label: "First-hour heart rate", value: Display.value(pulse.median, unit: "bpm"))
                Text("\(pulse.count) \(pulse.count == 1 ? "reading" : "readings") while recorded asleep")
                    .font(.caption2).foregroundStyle(Palette.muted)
            }
        }
        .nightCard()
    }
}

private struct VitalCard: View {
    let kind: Vital
    let summary: VitalSummary
    let session: SleepSession
    let readings: [VitalReading]
    let usual: Baseline?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionHeading(title: kind.title)
            headline
            if !kind.isNightly {
                let values = summary.samples
                if values.count > 1 {
                    ValueRow(label: "Observed range",
                             value: "\(Display.number(values.low))–\(Display.value(values.high, unit: kind.unit))")
                }
                let span = values.span > 0 ? " · across \(Display.duration(values.span))" : ""
                Text("\(values.count) \(values.count == 1 ? "reading" : "readings")\(span)")
                    .font(.caption2).foregroundStyle(Palette.muted)
                if !readings.isEmpty && !kind.isComparableByStage {
                    ReadingPlot(session: session, readings: readings, kind: kind, color: Palette.mint, cursor: nil)
                        .frame(height: 27)
                }
            }
            if let usual {
                ValueRow(label: "Usual median", value: Display.value(usual.median, unit: kind.unit))
                Text("Middle half: \(Display.number(usual.low))–\(Display.value(usual.high, unit: kind.unit)) · \(usual.count) nights")
                    .font(.caption2).foregroundStyle(Palette.muted)
            }
            if let early = summary.early, let late = summary.late {
                VStack(alignment: .leading, spacing: 4) {
                    Divider().padding(.vertical, 2)
                    ValueRow(label: "First third · \(early.count)", value: Display.value(early.median, unit: kind.unit))
                    ValueRow(label: "Last third · \(late.count)", value: Display.value(late.median, unit: kind.unit))
                }
            }
            if !summary.stages.isEmpty {
                Divider().padding(.vertical, 2)
                ForEach([SleepStage.rem, .core, .deep, .asleep], id: \.self) { stage in
                    if let values = summary.stages[stage] {
                        ValueRow(label: "\(stage.title) · \(values.count)", value: Display.value(values.median, unit: kind.unit),
                                 color: Palette.stage(stage))
                    }
                }
            }
            if !readings.isEmpty && !kind.isNightly {
                NavigationLink {
                    VitalLog(kind: kind, readings: readings, zone: session.timeZone)
                } label: { Text("Individual readings").font(.caption2) }
            }
        }
        .nightCard()
    }

    @ViewBuilder
    private var headline: some View {
        if kind == .temperature, let usual {
            let change = summary.samples.median - usual.median
            ValueRow(label: "Change vs usual", value: Display.difference(change, for: .temperature), color: Palette.mint)
            ValueRow(label: "Nightly reading", value: Display.value(summary.samples.median, unit: kind.unit))
        } else {
            ValueRow(label: kind.isNightly ? "Nightly reading" : "Median",
                     value: Display.value(summary.samples.median, unit: kind.unit), color: Palette.mint)
        }
        if let category = summary.category {
            ValueRow(label: "Apple category", value: category.rawValue)
        }
    }
}

private struct VitalLog: View {
    let kind: Vital
    let readings: [VitalReading]
    let zone: TimeZone

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(readings) { reading in
                    ValueRow(label: Display.time(reading.time, zone: zone), value: Display.value(reading.value, unit: kind.unit))
                        .nightCard()
                }
            }
            .padding(.horizontal, 7)
        }
        .navigationTitle(kind.title)
        .nightScreen()
    }
}
