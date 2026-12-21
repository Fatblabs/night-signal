import Charts
import SwiftUI

struct StageChart: View {
    let session: SleepSession
    let cursor: Date?

    var body: some View {
        Chart {
            ForEach(session.segments, id: \.start) { segment in
                RectangleMark(
                    xStart: .value("Start", segment.start), xEnd: .value("End", segment.end),
                    yStart: .value("Stage", lane(segment.stage) - 0.36),
                    yEnd: .value("Stage", lane(segment.stage) + 0.36)
                )
                .foregroundStyle(Palette.stage(segment.stage).opacity(segment.stage == .gap ? 0.52 : 1))
                .cornerRadius(2)
                .accessibilityLabel(segment.stage.title)
                .accessibilityValue(Display.spokenDuration(segment.seconds))
            }
            if let cursor {
                RuleMark(x: .value("Selected time", cursor))
                    .foregroundStyle(Palette.text.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    .accessibilityHidden(true)
            }
        }
        .chartXScale(domain: session.start...session.end)
        .chartYScale(domain: -0.5...5.5)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
    }

    private func lane(_ stage: SleepStage) -> Double {
        switch stage {
        case .awake: 5
        case .rem: 4
        case .core: 3
        case .deep: 2
        case .asleep: 1
        case .gap, .inBed: 0
        }
    }
}

struct ReadingPlot: View {
    let session: SleepSession
    let readings: [VitalReading]
    let kind: Vital
    let color: Color
    let cursor: Date?

    var body: some View {
        Chart {
            ForEach(readings) { reading in
                PointMark(x: .value("Time", reading.time), y: .value(kind.title, reading.value))
                    .foregroundStyle(color)
                    .symbolSize(9)
                    .accessibilityLabel(Display.time(reading.time, zone: session.timeZone))
                    .accessibilityValue(Display.value(reading.value, unit: kind.unit))
            }
            if let cursor {
                RuleMark(x: .value("Selected time", cursor))
                    .foregroundStyle(Palette.text.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    .accessibilityHidden(true)
            }
        }
        .chartXScale(domain: session.start...session.end)
        .chartYScale(domain: scale)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .accessibilityLabel(kind.title)
    }

    private var scale: ClosedRange<Double> {
        let values = readings.map(\.value)
        let low = values.min() ?? 0
        let high = values.max() ?? low
        let padding = max((high - low) * 0.15, kind == .heartRate ? 2 : 0.5)
        return (low - padding)...(high + padding)
    }
}

struct TimelineView: View {
    let session: SleepSession
    let readings: [Vital: [VitalReading]]
    let selectedMinute: Double?

    private var cursor: Date? {
        selectedMinute.map { session.timelineTime(at: $0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            timeline
            if let cursor {
                cursorCard(cursor)
            }
            stageLegend
            NavigationLink {
                TimelineLog(session: session)
            } label: { Text("Stage log").font(.caption2) }
        }
        .nightCard()
    }

    private var stageLegend: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                ForEach([SleepStage.awake, .rem, .core, .deep], id: \.self) { stage in
                    if session.seconds(in: stage) > 0 { stageKey(stage, title: stage.title) }
                }
            }
            if session.seconds(in: .asleep) > 0 || session.unknownSeconds > 0 {
                HStack(spacing: 6) {
                    if session.seconds(in: .asleep) > 0 { stageKey(.asleep, title: "Unspecified") }
                    if session.unknownSeconds > 0 { stageKey(.gap, title: "Unrecorded") }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func stageKey(_ stage: SleepStage, title: String) -> some View {
        HStack(spacing: 2) {
            Circle().fill(Palette.stage(stage)).frame(width: 4, height: 4)
            Text(title).font(.system(.caption2, design: .rounded))
                .foregroundStyle(Palette.muted)
        }
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 5) {
            StageChart(session: session, cursor: cursor).frame(height: 59)
            ForEach([Vital.heartRate, .respiratoryRate]) { kind in
                if let points = readings[kind], !points.isEmpty {
                    let color = kind == .heartRate ? Palette.pink : Palette.mint
                    Label(kind.title, systemImage: kind == .heartRate ? "heart.fill" : "wind")
                        .font(.caption2.weight(.medium)).foregroundStyle(color)
                    ReadingPlot(session: session, readings: points, kind: kind, color: color, cursor: cursor)
                        .frame(height: 25)
                }
            }
            HStack {
                Text(Display.time(session.start, zone: session.timeZone))
                Spacer(minLength: 0)
                Text(Display.time(session.end, zone: session.timeZone))
            }
            .font(.caption2).foregroundStyle(Palette.muted)
        }
    }

    private func cursorCard(_ time: Date) -> some View {
        let stage = session.stage(at: time) ?? .gap
        return VStack(alignment: .leading, spacing: 3) {
            ValueRow(label: Display.time(time, zone: session.timeZone), value: stage.title, color: Palette.stage(stage))
            ForEach([Vital.heartRate, .respiratoryRate]) { kind in
                if let reading = nearby(kind, at: time) {
                    VStack(alignment: .leading, spacing: 1) {
                        ValueRow(label: kind.title, value: Display.value(reading.value, unit: kind.unit))
                        Text(Display.time(reading.time, zone: session.timeZone))
                            .font(.caption2).foregroundStyle(Palette.muted)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selected timeline readings")
    }

    private func nearby(_ kind: Vital, at time: Date) -> VitalReading? {
        // Keep the selected time's reading local to its known sleep stage.
        guard let stage = session.stage(at: time), stage.isAsleep, let values = readings[kind] else { return nil }
        let from = time.addingTimeInterval(-5 * 60)
        let through = time.addingTimeInterval(5 * 60)
        var low = 0
        var high = values.count
        while low < high {
            let center = (low + high) / 2
            if values[center].time < from { low = center + 1 } else { high = center }
        }
        return values[low...].prefix { $0.time <= through }
            .filter { session.stage(at: $0.time) == stage }
            .min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }
    }
}

/// The pinned control is the only Crown focus target for timeline exploration.
/// Keeping the selected minute in the parent lets the chart retain its cursor
/// after touch scrolling returns the Crown to normal page navigation.
struct TimelineScrubber: View {
    let session: SleepSession
    @Binding var selectedMinute: Double?
    @Binding var isActive: Bool
    @FocusState private var crownFocus: Bool

    private var time: Date {
        session.timelineTime(at: selectedMinute ?? 0)
    }

    private var stage: SleepStage { session.stage(at: time) ?? .gap }

    private var crownMinute: Binding<Double> {
        Binding {
            selectedMinute ?? 0
        } set: { minute in
            guard isActive, crownFocus else { return }
            selectedMinute = min(max(0, minute), session.timelineMaxMinute)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if isActive {
                control
                    .focusable()
                    .focused($crownFocus)
                    .focusEffectDisabled()
                    .digitalCrownRotation(crownMinute, from: 0, through: session.timelineMaxMinute, by: 1,
                                          sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
                    .onAppear { crownFocus = true }
                    .onChange(of: crownFocus) { wasFocused, isFocused in
                        if wasFocused && !isFocused { isActive = false }
                    }
            } else {
                control
            }
        }
        .onChange(of: isActive) { _, active in
            if !active { crownFocus = false }
        }
        .onDisappear {
            crownFocus = false
            isActive = false
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 2)
    }

    private var control: some View {
        Button {
            if isActive {
                isActive = false
            } else {
                if selectedMinute == nil { selectedMinute = 0 }
                isActive = true
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: "digitalcrown.horizontal.arrow.clockwise")
                        .accessibilityHidden(true)
                    Text(isActive ? Display.time(time, zone: session.timeZone) : "Tap to scrub")
                        .fontWeight(.semibold)
                    Spacer(minLength: 0)
                    if isActive {
                        Text(stage.title)
                            .foregroundStyle(Palette.stage(stage))
                    } else if selectedMinute != nil {
                        Text(Display.time(time, zone: session.timeZone))
                    }
                }
                .font(.caption2)
                .foregroundStyle(isActive ? Palette.mint : Palette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                track
            }
            .padding(.horizontal, 9)
            .frame(minHeight: 36)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(isActive ? Palette.mint : Palette.muted.opacity(0.45),
                                  lineWidth: isActive ? 1.5 : 0.75)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Timeline scrubber")
        .accessibilityValue("\(Display.time(time, zone: session.timeZone)), \(stage.title), "
                            + (isActive ? "Crown active" : "Crown available"))
        .accessibilityHint(isActive ? "Turn the Digital Crown to explore. Tap to release."
                          : "Tap to enable the Digital Crown. Adjust to move five minutes.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: adjust(minutes: 5)
            case .decrement: adjust(minutes: -5)
            @unknown default: break
            }
        }
    }

    private var track: some View {
        GeometryReader { geometry in
            let knob: CGFloat = 8
            let progress = CGFloat(min(1, max(0, (selectedMinute ?? 0) / session.timelineMaxMinute)))
            let position = max(0, geometry.size.width - knob) * progress
            let tint = isActive ? Palette.mint : Palette.muted
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.muted.opacity(0.25)).frame(height: 3)
                Capsule().fill(tint).frame(width: position + knob / 2, height: 3)
                Circle().fill(tint).frame(width: knob, height: knob).offset(x: position)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    private func adjust(minutes: Double) {
        selectedMinute = min(max(0, (selectedMinute ?? 0) + minutes), session.timelineMaxMinute)
        isActive = true
    }
}

private extension SleepSession {
    var timelineMaxMinute: Double { max(1, (duration / 60).rounded(.up)) }

    func timelineTime(at minute: Double) -> Date {
        start.addingTimeInterval(max(0, min(minute * 60, duration - 0.001)))
    }
}

private struct TimelineLog: View {
    let session: SleepSession

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 5) {
                ForEach(session.segments, id: \.start) { segment in
                    VStack(alignment: .leading, spacing: 2) {
                        ValueRow(label: segment.stage.title, value: Display.duration(segment.seconds),
                                 color: Palette.stage(segment.stage))
                        Text("\(Display.time(segment.start, zone: session.timeZone))–\(Display.time(segment.end, zone: session.timeZone))")
                            .font(.caption2).foregroundStyle(Palette.muted)
                    }
                    .nightCard()
                }
            }
            .padding(.horizontal, 7)
        }
        .navigationTitle("Timeline")
        .nightScreen()
    }
}
