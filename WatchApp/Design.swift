import SwiftUI

enum Palette {
    static let ink = Color(red: 0.035, green: 0.047, blue: 0.09)
    static let panel = Color(red: 0.075, green: 0.095, blue: 0.17)
    static let panelLight = Color(red: 0.115, green: 0.16, blue: 0.27)
    static let text = Color(red: 0.96, green: 0.97, blue: 1)
    static let muted = Color(red: 0.65, green: 0.72, blue: 0.86)
    static let mint = Color(red: 0.44, green: 0.95, blue: 0.83)
    static let pink = Color(red: 1, green: 0.61, blue: 0.72)
    static let violet = Color(red: 0.70, green: 0.60, blue: 1)

    static func stage(_ stage: SleepStage) -> Color {
        switch stage {
        case .awake: Color(red: 1, green: 0.73, blue: 0.50)
        case .rem: mint
        case .core: Color(red: 0.31, green: 0.66, blue: 1)
        case .deep: violet
        case .asleep: Color(red: 0.66, green: 0.69, blue: 0.81)
        case .gap, .inBed: Color(red: 0.42, green: 0.47, blue: 0.60)
        }
    }
}

extension View {
    func nightCard(emphasis: Bool = false, inset: CGFloat = 10) -> some View {
        padding(inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 15)
                    .fill(LinearGradient(colors: [emphasis ? Palette.panelLight : Palette.panel, Palette.panel],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 15)
                    .strokeBorder(Palette.muted.opacity(emphasis ? 0.28 : 0.14), lineWidth: 0.7)
            }
    }

    func nightScreen() -> some View {
        background {
            LinearGradient(colors: [Palette.ink, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
        }
        .foregroundStyle(Palette.text)
        .tint(Palette.mint)
    }
}

struct SectionHeading: View {
    let title: String
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).foregroundStyle(Palette.mint).accessibilityHidden(true) }
            Text(title)
        }
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
    }
}

struct ValueRow: View {
    let label: String
    let value: String
    var color: Color = Palette.text

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(label).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                Text(value).monospacedDigit().fixedSize(horizontal: true, vertical: false).foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                Text(value).monospacedDigit().foregroundStyle(color)
            }
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}

struct RouteRow: View {
    let label: String
    let icon: String

    var body: some View {
        HStack {
            Image(systemName: icon).foregroundStyle(Palette.mint).accessibilityHidden(true)
            Text(label).font(.caption.weight(.semibold))
            Spacer(minLength: 3)
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                .foregroundStyle(Palette.muted).accessibilityHidden(true)
        }
        .nightCard()
        .contentShape(Rectangle())
    }
}

enum Display {
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int((seconds / 60).rounded()))
        if minutes == 0 && seconds > 0 { return "<1m" }
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m"
    }

    static func spokenDuration(_ seconds: TimeInterval) -> String {
        let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes, .seconds],
                                              width: .wide, maximumUnitCount: 2)
        return Duration.seconds(seconds.rounded()).formatted(style)
    }

    static func day(_ day: SleepDay, long: Bool = false) -> String {
        var style = Date.FormatStyle.dateTime.weekday(long ? .wide : .abbreviated).month(.abbreviated).day()
        style.timeZone = SleepDay.utc.timeZone
        return day.date.formatted(style)
    }

    static func shortDay(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.timeZone = SleepDay.utc.timeZone
        return date.formatted(style)
    }

    static func time(_ date: Date, zone: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = zone
        return date.formatted(style)
    }

    static func clock(_ minutes: Double) -> String {
        let minuteOfDay = ((Int(minutes.rounded()) % 1_440) + 1_440) % 1_440
        return time(Date(timeIntervalSince1970: Double(minuteOfDay * 60)), zone: SleepDay.utc.timeZone)
    }

    static func number(_ value: Double, precision: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(0...precision)))
    }

    static func value(_ value: Double, unit: String) -> String {
        let separator = unit.isEmpty || unit == "%" || unit == "°C" ? "" : " "
        return number(value, precision: unit == "°C" ? 2 : 1) + separator + unit
    }

    static func metric(_ value: Double, for metric: TrendMetric) -> String {
        if metric == .onset { return clock(value) }
        if metric == .duration || metric == .awake { return duration(value * 60) }
        return Display.value(value, unit: metric.unit)
    }

    static func difference(_ difference: Double, for metric: TrendMetric) -> String {
        if metric == .onset {
            return "\(Display.duration(abs(difference) * 60)) \(difference >= 0 ? "later" : "earlier")"
        }
        let magnitude = metric == .temperature ? value(abs(difference), unit: metric.unit) : Self.metric(abs(difference), for: metric)
        return "\(difference < 0 ? "−" : "+")\(magnitude)"
    }
}
