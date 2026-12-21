import SwiftUI

struct NightSummaryCard: View {
    let store: NightStore
    let day: SleepDay

    var body: some View {
        let recap = store.summaries.recaps.first { $0.day == day }
        let logged = store.summaries.checkIns.first { $0.day == day }
        let entry = logged ?? recap?.historicalReview
        VStack(alignment: .leading, spacing: 7) {
            SectionHeading(title: "Sleep summary", symbol: "sun.horizon")
            if let recap {
                let paragraphs = SummaryCopy.combined(recap, entry: entry, historical: day != store.today)
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .font(.caption)
                        .foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Preparing your sleep summary.")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            }
            if let advice = logged?.advice {
                let prefix = day == store.today ? "" : "Suggested then: "
                Text(prefix + SummaryCopy.advice(advice, following: logged?.progress))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.mint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let pattern = entry?.pattern {
                let topic = CoachingEvidence.source(for: pattern.kind)
                Text("Research: \(topic.title)")
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if logged == nil, entry != nil, day != store.today {
                Text("Retrospective review")
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
            }
        }
        .nightCard(emphasis: true)
    }
}

struct HistoricalNightView: View {
    let store: NightStore
    let day: SleepDay

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                if store.reports.contains(where: { $0.day == day }) {
                    Text(Display.day(day, long: true))
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                    NightSummaryCard(store: store, day: day)
                    NavigationLink {
                        NightDetailsView(store: store, day: day)
                    } label: { RouteRow(label: "Night details", icon: "moon.stars") }
                    .buttonStyle(.plain)
                } else {
                    Text("No readings available").font(.caption).foregroundStyle(Palette.muted).nightCard()
                }
            }
            .padding(.horizontal, 7)
            .padding(.bottom, 10)
        }
        .navigationTitle(Display.shortDay(day.date))
        .nightScreen()
    }
}

struct ResearchSourcesView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(CoachingEvidence.peerReviewedCount) peer-reviewed publications, plus official guidance.")
                    .font(.caption).foregroundStyle(Palette.muted)
                ForEach(CoachingEvidence.allCases, id: \.self) { topic in
                    NavigationLink {
                        ResearchTopicView(topic: topic)
                    } label: { RouteRow(label: topic.title, icon: "book.closed") }
                    .buttonStyle(.plain)
                }
                Text("Pattern thresholds and adaptive targets are personal tracking heuristics.")
                    .font(.caption2).foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 7)
            .padding(.bottom, 10)
        }
        .nightScreen()
        .navigationTitle("Research")
    }
}

private struct ResearchTopicView: View {
    let topic: CoachingEvidence

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                Text(topic.application)
                    .font(.caption)
                    .foregroundStyle(Palette.text)
                    .nightCard(emphasis: true)
                ForEach(topic.sources) { source in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(source.title).font(.caption.weight(.semibold)).foregroundStyle(Palette.mint)
                        Text(source.publication).font(.caption2).foregroundStyle(Palette.muted)
                        Text(source.kind.rawValue).font(.caption2).foregroundStyle(Palette.muted)
                        Text(source.takeaway).font(.caption)
                        Link("Read source", destination: source.url)
                            .font(.caption2)
                    }
                    .nightCard()
                }
            }
            .padding(.horizontal, 7)
            .padding(.bottom, 10)
        }
        .nightScreen()
        .navigationTitle(topic.title)
    }
}

struct HistoryView: View {
    let store: NightStore

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                NavigationLink {
                    TrendsView(store: store)
                } label: { RouteRow(label: "Trends", icon: "chart.xyaxis.line") }
                .buttonStyle(.plain)
                ForEach(store.reports) { report in
                    let day = report.day
                    NavigationLink {
                        HistoricalNightView(store: store, day: day)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(Display.day(day)).font(.caption.weight(.semibold))
                                Spacer(minLength: 2)
                                Image(systemName: "chevron.right")
                                    .font(.caption2).foregroundStyle(Palette.muted)
                                    .accessibilityHidden(true)
                            }
                            Text("\(Display.duration(report.main.asleepSeconds)) asleep")
                                .font(.caption2)
                                .foregroundStyle(Palette.muted)
                        }
                        .nightCard()
                    }
                    .buttonStyle(.plain)
                }
                if store.reports.isEmpty {
                    Text("Your summaries will appear here after sleep data is available.")
                        .font(.caption).foregroundStyle(Palette.muted).nightCard()
                }
            }
            .padding(.horizontal, 7)
            .padding(.bottom, 10)
        }
        .navigationTitle("History")
        .nightScreen()
    }
}

struct SleepGoalsView: View {
    let store: NightStore
    @Environment(\.dismiss) private var dismiss
    @State private var duration: Int
    @State private var hasBedtime: Bool
    @State private var bedtime: Int

    init(store: NightStore) {
        self.store = store
        _duration = State(initialValue: store.goals.durationMinutes)
        _hasBedtime = State(initialValue: store.goals.bedtimeMinute != nil)
        _bedtime = State(initialValue: store.goals.bedtimeMinute ?? (23 * 60 + 45))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Sleep duration", selection: $duration) {
                    ForEach(Array(stride(from: 300, through: 660, by: 15)), id: \.self) { minutes in
                        Text(Display.duration(Double(minutes) * 60)).tag(minutes)
                    }
                }
                .pickerStyle(.navigationLink)
                Toggle("Use a bedtime goal", isOn: $hasBedtime).font(.caption)
                if hasBedtime {
                    Picker("Bedtime goal", selection: $bedtime) {
                        ForEach(Array(stride(from: 0, to: 1_440, by: 15)), id: \.self) { minute in
                            Text(Display.clock(Double(minute))).tag(minute)
                        }
                    }
                    .pickerStyle(.navigationLink)
                } else {
                    Text("Without a goal, sleep timing is compared with your usual schedule.")
                        .font(.caption2).foregroundStyle(Palette.muted)
                }
                Button("Save goals") {
                    Task {
                        await store.saveGoals(SleepGoals(durationMinutes: duration, bedtimeMinute: hasBedtime ? bedtime : nil))
                        dismiss()
                    }
                }
                .disabled(store.isRefreshing)
                .tint(Palette.mint)
            }
            .padding(.horizontal, 7)
        }
        .navigationTitle("Sleep Goals")
        .nightScreen()
    }
}

private enum SummaryCopy {
    static func combined(_ recap: NightRecap, entry: DailyCheckIn?, historical: Bool) -> [String] {
        if recap.state == .typical, let entry, entry.recentNights >= 4,
           entry.pattern == nil, entry.progress == nil, entry.advice == nil, entry.resolved == nil {
            return ["Typical night. You slept \(duration(recap.sleepMinutes)), with no notable changes or recurring concerns in the available readings."]
        }

        var paragraphs = [recapText(recap)]
        if let entry {
            var context: [String] = []
            if let progress = entry.progress {
                context.append(Self.progress(progress))
            }
            if let resolved = entry.resolved {
                context.append("Your recent \(issueName(resolved)) pattern has improved. The previous recommendation is complete.")
            }
            if let pattern = entry.pattern {
                context.append(Self.pattern(pattern))
                if let related = entry.relatedPatterns?.first {
                    context.append("Your \(issueName(related.kind)) also stood out on overlapping nights.")
                }
                context.append(CoachingEvidence.context(for: pattern.kind))
            } else if entry.advice == nil, entry.resolved == nil, entry.progress == nil, recap.state != .incomplete {
                if entry.recentNights >= 4 {
                    context.append("No recurring patterns stood out across \(entry.recentNights) recent nights.")
                } else if recap.state != .learning {
                    context.append("More nights will help identify recurring patterns.")
                }
            }
            if !context.isEmpty { paragraphs.append(context.joined(separator: " ")) }
        } else if !historical, recap.state != .incomplete {
            paragraphs.append("More recorded nights will help identify patterns.")
        }
        return paragraphs
    }

    private static func recapText(_ recap: NightRecap) -> String {
        switch recap.state {
        case .changes:
            let workout = recap.workout.map {
                "Your first-hour pulse was \(Display.value($0.change, unit: "bpm")) above usual after a workout ending \(duration($0.minutesBeforeSleep)) before sleep."
            }
            let findings = ([workout].compactMap { $0 } + recap.findings.map(finding)).joined(separator: " ")
            return recap.findings.contains { $0.metric == .duration }
                ? findings : "You slept \(duration(recap.sleepMinutes)). " + findings
        case .typical:
            return "You slept \(duration(recap.sleepMinutes)). Your night was within the usual range of the readings compared."
        case .learning:
            return "Recorded \(duration(recap.sleepMinutes)) of sleep. Still learning your usual patterns."
        case .incomplete:
            return "Recorded \(duration(recap.sleepMinutes)) of sleep. There’s too little coverage to compare this session."
        }
    }

    private static func finding(_ finding: NightFinding) -> String {
        let amount = abs(finding.change)
        let direction = finding.change < 0 ? "lower" : "higher"
        let label = finding.metric.title
        switch finding.metric {
        case .onset:
            let timing = finding.change < 0 ? "earlier" : "later"
            return "You fell asleep around \(Display.clock(finding.value)), \(duration(amount)) \(timing) than usual."
        case .duration:
            let length = finding.change < 0 ? "less" : "more"
            return "You slept \(duration(finding.value)), \(duration(amount)) \(length) than usual."
        case .awake:
            let length = finding.change < 0 ? "less" : "more"
            return "The watch recorded \(duration(finding.value)) awake, \(duration(amount)) \(length) than usual."
        default:
            let delta = Display.value(amount, unit: finding.metric.unit)
            return "\(label) was \(delta) \(direction) than your recent median."
        }
    }

    private static func issueName(_ kind: SleepPattern.Kind) -> String {
        switch kind {
        case .lateOnset: "sleep timing"
        case .shortSleep: "sleep duration"
        case .variableWake: "wake time"
        case .variableOnset: "bedtime consistency"
        case .interruptedSleep: "sleep interruptions"
        case .longLatency: "time to fall asleep"
        case .warmerWrist: "wrist temperature"
        case .lateWorkout: "heart rate after late workouts"
        case .unusualVitals: "overnight vitals"
        case .breathingDisturbances: "breathing disturbances"
        }
    }

    static func pattern(_ pattern: SleepPattern) -> String {
        let count = "\(pattern.matchingNights) of \(pattern.observedNights) nights"
        switch pattern.kind {
        case .lateOnset:
            return "You fell asleep at least 45m after \(Display.clock(pattern.reference)) on \(count)."
        case .shortSleep:
            return "Sleep was at least 30m below your \(duration(pattern.reference)) goal on \(count)."
        case .variableWake:
            return "Wake time varied by at least 1h from your recent median on \(count)."
        case .variableOnset:
            return "Sleep onset varied by at least 1h from your recent median on \(count)."
        case .interruptedSleep:
            return "The watch recorded at least 30m awake on \(count)."
        case .longLatency:
            return "Estimated time to fall asleep was at least 30m on \(count) with in-bed records."
        case .warmerWrist:
            return "Wrist temperature was above your usual range on \(count)."
        case .lateWorkout:
            return "First-hour pulse was higher on \(pattern.matchingNights) of \(pattern.observedNights) late-workout nights than on comparison nights."
        case .unusualVitals:
            guard let metric = pattern.metrics?.first else {
                return "Overnight vitals repeatedly differed from your usual range on \(count)."
            }
            let direction = metric == .rmssd || metric == .sdnn ? "lower" : "higher"
            var text = "\(metric.title) was \(direction) than usual on \(count)."
            let others = (pattern.metrics ?? []).dropFirst().map(\.title)
            if !others.isEmpty {
                text += " \(others.joined(separator: ", ")) also shifted on overlapping nights."
            }
            return text
        case .breathingDisturbances:
            return "Apple classified breathing disturbances as Elevated on \(count)."
        }
    }

    static func progress(_ progress: AdviceProgress) -> String {
        switch progress.advice {
        case .bedtime(let target, _):
            let actual = Display.clock(progress.measured)
            let expected = Display.clock(Double(target))
            if progress.outcome == .met { return "You met your \(expected) target, falling asleep around \(actual)." }
            return "You fell asleep around \(actual), after your \(expected) target."
        case .moreSleep(let target, _):
            let actual = duration(progress.measured)
            let goal = duration(Double(target))
            if progress.outcome == .met { return "You met your \(goal) sleep target with \(actual) asleep." }
            return "You slept \(actual) against a \(goal) target."
        case .steadyWake(let target):
            let actual = Display.clock(progress.measured)
            if progress.outcome == .met { return "You woke around \(actual), close to your target." }
            return "You woke around \(actual), outside your \(Display.clock(Double(target))) target window."
        case .steadyBedtime(let target):
            let actual = Display.clock(progress.measured)
            if progress.outcome == .met { return "You fell asleep around \(actual), close to your target." }
            return "You fell asleep around \(actual), outside your \(Display.clock(Double(target))) target window."
        case .quietRoom, .quieterWindDown:
            return "Your watch recorded \(duration(progress.measured)) awake last night."
        case .relaxBeforeBed, .warmBathBeforeBed:
            return "Estimated time to fall asleep was \(duration(progress.measured))."
        case .coolRoom:
            if progress.outcome == .improved {
                return "Wrist temperature was \(Display.value(abs(progress.measured), unit: "°C")) lower than the night before."
            }
            return "Wrist temperature was similar to or higher than the night before."
        case .earlierWorkout:
            let actual = duration(progress.measured)
            if progress.outcome == .met {
                return "Your workout ended \(actual) before sleep, giving you more time to wind down."
            }
            return "Your workout ended \(actual) before sleep."
        case .reviewVitals, .reviewBreathing, .reviewSleep:
            return "Continue watching the recorded trends."
        }
    }

    static func advice(_ advice: SleepAdvice, following progress: AdviceProgress?) -> String {
        switch advice {
        case .bedtime(let target, _):
            let time = Display.clock(Double(target))
            if progress?.advice == advice, progress?.outcome == .missed { return "Try \(time) again tonight." }
            return "Aim to fall asleep around \(time) tonight."
        case .moreSleep(let target, _):
            return "Set aside enough time for \(duration(Double(target))) of sleep tonight."
        case .steadyWake(let target):
            return "Try getting up around \(Display.clock(Double(target))) tomorrow."
        case .steadyBedtime(let target):
            return "Aim for a steady sleep time around \(Display.clock(Double(target)))."
        case .quietRoom:
            return "Try a dark, quiet, comfortably cool room tonight."
        case .quieterWindDown:
            return "Try a quiet, dimly lit hour before bed tonight."
        case .relaxBeforeBed:
            return "Try a quiet, dimly lit wind-down and a relaxing activity before bed."
        case .warmBathBeforeBed:
            return "Try a comfortably warm shower or bath an hour or two before bedtime, if comfortable for you."
        case .coolRoom:
            return "Check bedroom comfort and how you feel. Try a comfortably cool room if you have been too warm."
        case .earlierWorkout:
            return "Try moving harder workouts earlier or choosing a lighter late session."
        case .reviewVitals:
            return "Consider recent routine changes and how you feel. If the changes persist or concern you, speak with a healthcare professional."
        case .reviewBreathing:
            return "Review your breathing history and Apple Sleep Apnea Notifications. Discuss recurring elevations or symptoms with a healthcare professional."
        case .reviewSleep:
            return "If repeated interruptions continue or affect how you feel during the day, discuss your sleep with a healthcare professional."
        }
    }

    private static func duration(_ minutes: Double) -> String { Display.duration(minutes * 60) }
}
