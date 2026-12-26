#if os(iOS)
import SwiftUI
import Charts
import PulseCore

struct HistoryCard: View {
    let dashboard: Dashboard
    let period: Period
    let metric: Metric
    let trend: Trend
    let window: HistoryWindow
    let cursor: Date?
    let scaleWidth: CGFloat
    let inspect: (Double) -> Void
    let jump: (Date) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.pulseTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var wide: Bool { heightClass == .compact && typeSize < .xxLarge }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                timeline.id(period).transition(.opacity)
            }
            .animation(reduced ? nil : .easeInOut(duration: 0.22), value: period)
            summary
        }
        .padding(.top, 6)
    }

    @ViewBuilder private var summary: some View {
        if let first = trend.points.first, trend.peak?.value == first.value, trend.points.allSatisfy({ $0.value == first.value }) {
            let count = trend.points.count
            let value = Format.metric(metric, first.value)
            Text(count == 1 ? "1 个采样点，数值为 \(value)" : "\(count) 个采样点均为 \(value)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.vertical, 6)
        } else {
            statistics
        }
    }

    private func statistic(_ title: String, _ value: Double?) -> some View {
        HStack(spacing: 5) {
            Text(title).foregroundStyle(.secondary)
            Text(Format.metric(metric, value)).fontWeight(.medium)
        }
        .accessibilityElement(children: .combine)
    }

    private var statistics: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                          : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            statistic("平均", trend.mean)
            if typeSize < .xxLarge { Spacer(minLength: 0) }
            if let peak = trend.peak {
                Button {
                    jump(peak.date)
                } label: {
                    let label = HStack(spacing: 4) {
                        Image(systemName: "scope")
                        Text("峰值")
                        Text(Format.metric(metric, peak.value)).fontWeight(.semibold)
                    }
                    let time = Text(peak.date, format: period == .week || period == .day ?
                                    .dateTime.month().day().hour().minute() : .dateTime.hour().minute())
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { label; time }.fixedSize()
                        VStack(alignment: .leading, spacing: 3) { label; time }
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(ReadingPress(tint: .pulse))
                .foregroundStyle(Color.pulse)
                .accessibilityHint("在所有曲线上定位峰值时刻")
                .accessibilityIdentifier("peak-" + metric.title(in: dashboard))
            }
        }
        .font(.footnote)
        .monospacedDigit()
        .minimumScaleFactor(0.8)
    }

    private var timeline: some View {
        let color = metric.traceColor(for: trend)
        let scale = TrendScale(metric: metric, peak: trend.peak?.value ?? 0)
        let axes = TrendGeometry(time: window.domain, bounds: 0...scale.maximum, flipped: false)
        return HistoryPlot(period: period, metric: metric, trend: trend, scale: scale,
                           axes: axes, scaleWidth: scaleWidth, latestDate: window.latestDate, style: theme.design.history)
            .equatable()
            .overlay {
                GeometryReader { geometry in
                    let size = geometry.size
                    if let cursor {
                        let column = axes.x(cursor, in: size)
                        Path { line in
                            line.move(to: CGPoint(x: column, y: 0))
                            line.addLine(to: CGPoint(x: column, y: size.height))
                        }
                        .stroke(Color.pulse, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        if let point = trend.point(at: cursor) {
                            let y = axes.y(point.value, in: size)
                            let dot = CGRect(x: column - 5, y: y - 5, width: 10, height: 10)
                            Path(ellipseIn: dot.insetBy(dx: -2, dy: -2)).fill(Color.surface)
                            Path(ellipseIn: dot).fill(color)
                        }
                    }
                    Rectangle().fill(.clear)
                        .contentShape(.rect)
                        .onTapGesture { location in
                            inspect((location.x - 4) / max(1, size.width - 8))
                        }
                        .gesture(ScrubGesture { x in inspect((x - 4) / max(1, size.width - 8)) })
                }
                .accessibilityHidden(true)
            }
            .padding(.trailing, scaleWidth)
            .padding(.bottom, typeSize >= .xxLarge ? 26 : 18)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(height: wide ? 120 : 160)
            .accessibilityLabel(metric.title(in: dashboard) + "趋势")
            .accessibilityHint("点按或横拖以同步查看各项读数")
    }
}

// Use the same trace from the first frame through dismissal. Only the cursor
// changes during inspection. Swift Charts supplies the accessible data series.
private struct HistoryPlot: View, Equatable {
    let period: Period
    let metric: Metric
    let trend: Trend
    let scale: TrendScale
    let axes: TrendGeometry
    let scaleWidth: CGFloat
    let latestDate: Date?
    let style: PulseTheme.Design.History

    private struct Reading {
        let point: Trend.Point
        let metric: Metric
        var label: Text { Text(point.date, format: .dateTime.month().day().hour().minute().second()) }
        var spokenValue: String { Format.metric(metric, point.value) }
    }

    var body: some View {
        let color = metric.traceColor(for: trend)
        let dates = tickDates(endingAt: axes.time.upperBound)
        GeometryReader { geometry in
            let size = geometry.size
            ForEach(scale.ticks, id: \.self) { value in
                let y = axes.y(value, in: size)
                Path { line in
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                }
                .stroke(.secondary.opacity(0.45), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                Text(Format.decimal(value / scale.divisor, digits: 2) + scale.unit)
                    .frame(width: scaleWidth, alignment: .leading)
                    .position(x: size.width + scaleWidth * 0.5, y: y)
            }
            ForEach(dates, id: \.self) { date in
                let x = axes.x(date, in: size)
                Rectangle().fill(.secondary.opacity(0.45))
                    .frame(width: 0.5, height: 4)
                    .position(x: x, y: size.height - 2)
                Text(date, format: period == .week ? .dateTime.month(.twoDigits).day(.twoDigits) :
                                     .dateTime.hour().minute())
                    .frame(width: size.width * 0.22)
                    .position(x: x, y: size.height + 11)
            }
            // Retained paths stay in the outgoing view until its transition ends.
            let paths = axes.paths(for: trend.points, in: size, style: style)
            paths.fill.fill(LinearGradient(colors: [color.opacity(style == .area ? 0.42 : 0.28), color.opacity(0.02)],
                                          startPoint: .top, endPoint: .bottom))
            paths.line.stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            paths.dots.fill(color)
            if let marker = trend.points.last, marker.date == latestDate {
                Circle().fill(color).frame(width: 6.5, height: 6.5)
                    .position(axes.position(marker, in: size))
            }
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
        .lineLimit(1).minimumScaleFactor(0.72)
        .accessibilityRepresentation {
            let readings = trend.points.map { Reading(point: $0, metric: metric) }
            Chart {
                LinePlot(readings, x: .value("时间", \.point.date), y: .value("数值", \.point.value),
                         series: .value("段", \.point.segment))
                    .accessibilityLabel(\.label)
                    .accessibilityValue(\.spokenValue)
            }
            .chartXScale(domain: axes.time, range: .plotDimension(startPadding: 4, endPadding: 4))
            .chartYScale(domain: axes.bounds, range: .plotDimension(startPadding: 4, endPadding: 4))
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
        }
    }

    private func tickDates(endingAt end: Date) -> [Date] {
        let step: TimeInterval = switch period {
        case .hour: 900
        case .sixHours: 7200
        case .day: 21600
        case .week: 172800
        }
        let zoneOffset = Double(TimeZone.current.secondsFromGMT(for: end))
        let edge = period.seconds * 0.11
        let last = floor((end.timeIntervalSince1970 + zoneOffset - edge) / step) * step - zoneOffset
        let start = end.timeIntervalSince1970 - period.seconds + edge
        return stride(from: last, through: start, by: -step).reversed().map(Date.init(timeIntervalSince1970:))
    }
}

struct PeriodPicker: View {
    @Binding var period: Period
    let displayed: Period
    let privateAccess: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ScaledMetric(relativeTo: .caption) private var indicatorWidth: CGFloat = 16

    var body: some View {
        Menu {
            Picker("时间范围", selection: $period) {
                ForEach(Period.allCases.filter { privateAccess || $0 != .week }, id: \.self) { range in
                    Text(range.label).tag(range)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text("近 " + displayed.label)
                    .monospacedDigit()
                    .contentTransition(reduced ? .identity : .numericText())
                ZStack {
                    if period != displayed {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }
                }
                .frame(width: indicatorWidth)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(minHeight: 34)
            .glassEffect(.regular.interactive(), in: .capsule)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .animation(reduced ? nil : .smooth(duration: 0.24), value: displayed)
        .accessibilityLabel("时间范围")
        .accessibilityValue(displayed == period ? displayed.label : "当前 \(displayed.label)，正在加载 \(period.label)")
        .accessibilityIdentifier("period")
    }
}
#endif
