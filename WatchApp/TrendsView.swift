import Charts
import SwiftUI

struct TrendsView: View {
    let store: NightStore
    @State private var days = 7
    @State private var metric = TrendMetric.duration

    private var lastDay: SleepDay {
        if store.isSampleMode, let demo = store.reports.first { return demo.day }
        let today = SleepDay(containing: .now, in: .current)
        return max(today, store.reports.first?.day ?? today)
    }

    private var firstDay: SleepDay { lastDay.addingDays(1 - days) }

    private var visibleReports: [NightReport] {
        store.reports.filter { firstDay <= $0.day && $0.day <= lastDay }.sorted { $0.day > $1.day }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                rangePicker
                Picker("Metric", selection: $metric) {
                    ForEach(TrendMetric.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.navigationLink)
                let series = TrendSeries(metric: metric, reports: visibleReports, history: store.reports)
                trendCard(series)
            }
            .padding(.horizontal, 7)
            .padding(.bottom, 10)
        }
        .navigationTitle("Trends")
        .nightScreen()
    }

    private var rangePicker: some View {
        HStack(spacing: 4) {
            ForEach([7, 30, 90], id: \.self) { span in
                Button {
                    days = span
                } label: {
                    Text("\(span)D").font(.caption2.weight(.semibold))
                        .foregroundStyle(days == span ? Palette.ink : Palette.text)
                        .frame(maxWidth: .infinity, minHeight: 31)
                        .background(days == span ? Palette.mint : Palette.panel, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(span) days")
                .accessibilityAddTraits(days == span ? .isSelected : [])
            }
        }
    }

    private func trendCard(_ series: TrendSeries) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeading(title: metric.title)
            if series.points.isEmpty {
                Text("No readings in this range").font(.caption2).foregroundStyle(Palette.muted)
            } else {
                TrendPlot(series: series, days: firstDay.date...lastDay.date).frame(height: 79)
                Text("\(series.points.count) of \(days) nights").font(.caption2).foregroundStyle(Palette.muted)
                if let last = series.points.last {
                    ValueRow(label: Display.shortDay(last.day.date), value: Display.metric(last.value, for: metric))
                }
                if let latest = series.bands.last {
                    ValueRow(label: "Usual median", value: Display.metric(latest.median, for: metric), color: Palette.mint)
                    Text("Middle half: \(Display.metric(latest.low, for: metric))–\(Display.metric(latest.high, for: metric))")
                        .font(.caption2).foregroundStyle(Palette.muted)
                } else {
                    Text("Usual range needs seven usable prior nights.").font(.caption2).foregroundStyle(Palette.muted)
                }
            }
        }
        .nightCard(emphasis: true)
    }
}

private struct TrendSeries {
    struct Point: Identifiable {
        let day: SleepDay
        let value: Double
        let run: Int

        var id: SleepDay { day }
    }

    struct Band: Identifiable {
        let day: SleepDay
        let low: Double
        let median: Double
        let high: Double
        let run: Int

        var id: SleepDay { day }
    }

    let metric: TrendMetric
    let points: [Point]
    let bands: [Band]

    init(metric: TrendMetric, reports: [NightReport], history: [NightReport]) {
        self.metric = metric
        let reference = reports.compactMap { metric.value(in: $0) }.first ?? 0
        var points: [Point] = []
        var bands: [Band] = []
        for report in reports.reversed() {
            guard let value = metric.value(in: report) else { continue }
            let run = points.last.map { $0.run + ($0.day.addingDays(1) == report.day ? 0 : 1) } ?? 0
            let plotted = metric == .onset ? Statistics.unwrapClock(value, around: reference) : value
            points.append(Point(day: report.day, value: plotted, run: run))
            let comparable = metric == .onset ? history.filter { $0.main.sharesClock(with: report.main) } : history
            if let baseline = Statistics.baseline(for: metric, before: report.day, history: comparable) {
                let median = metric == .onset ? Statistics.unwrapClock(baseline.median, around: reference) : baseline.median
                let offset = median - baseline.median
                let bandRun = bands.last.map { $0.run + ($0.day.addingDays(1) == report.day ? 0 : 1) } ?? 0
                bands.append(Band(day: report.day, low: baseline.low + offset, median: median,
                                  high: baseline.high + offset, run: bandRun))
            }
        }
        self.points = points
        self.bands = bands
    }

    var yRange: ClosedRange<Double> {
        let values = points.map(\.value) + bands.flatMap { [$0.low, $0.high] }
        let low = values.min() ?? 0
        let high = values.max() ?? low
        let padding = max((high - low) * 0.15, 0.1)
        return (low - padding)...(high + padding)
    }
}

private struct TrendPlot: View {
    let series: TrendSeries
    let days: ClosedRange<Date>

    var body: some View {
        Chart {
            ForEach(series.bands) { band in
                // A separate group per consecutive run prevents filling days with no data.
                AreaMark(x: .value("Day", band.day.date), yStart: .value("Usual low", band.low),
                         yEnd: .value("Usual high", band.high), series: .value("Usual range group", band.run))
                    .foregroundStyle(Palette.violet.opacity(0.22))
                    .accessibilityHidden(true)
            }
            ForEach(series.points) { point in
                LineMark(x: .value("Day", point.day.date), y: .value(series.metric.title, point.value),
                         series: .value("Recorded nights group", point.run))
                    .foregroundStyle(Palette.mint.opacity(0.75))
                    .lineStyle(StrokeStyle(lineWidth: 1.2))
                    .accessibilityHidden(true)
                PointMark(x: .value("Day", point.day.date), y: .value(series.metric.title, point.value))
                    .foregroundStyle(Palette.mint)
                    .symbolSize(12)
                    .accessibilityLabel(Display.day(point.day))
                    .accessibilityValue(Display.metric(point.value, for: series.metric))
            }
        }
        .chartXScale(domain: days)
        .chartYScale(domain: series.yRange)
        .chartXAxis {
            AxisMarks(values: [days.lowerBound, days.upperBound]) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) { Text(Display.shortDay(date)).font(.caption2) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(Palette.muted.opacity(0.2))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(Display.metric(number, for: series.metric)).font(.caption2)
                    }
                }
            }
        }
        .accessibilityLabel(series.metric.title)
    }
}
