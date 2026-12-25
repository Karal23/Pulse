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
    let opening: Bool
    let scaleWidth: CGFloat
    @State private var showingStatistics = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    let inspect: (Double) -> Void
    let jump: (Date) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass

    private var wide: Bool { heightClass == .compact && typeSize < .xxLarge }

    private struct Reading {
        let point: Trend.Point
        let metric: Metric
        var label: Text { Text(point.date, format: .dateTime.month().day().hour().minute().second()) }
        var spokenValue: String { Format.metric(metric, point.value) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            timeline
            summary
        }
        .padding(.top, 6)
    }

    @ViewBuilder private var summary: some View {
        if let first = trend.points.first, trend.points.allSatisfy({ $0.value == first.value }) {
            let count = trend.points.count
            let value = Format.metric(metric, first.value)
            Text(count == 1 ? "1 个采样点，数值为 \(value)" : "\(count) 个采样点均为 \(value)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.vertical, 6)
        } else {
            if let distribution = trend.latencyDistribution, showingStatistics {
                let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                                         : AnyLayout(HStackLayout(spacing: 20))
                layout {
                    statistic(period.label + "中位", distribution.median)
                    statistic("P95", distribution.p95)
                    Text("\(trend.points.count) 次采样").foregroundStyle(.secondary)
                }
                .font(.footnote.monospacedDigit())
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("latencyDistribution")
            }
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
            if trend.latencyDistribution != nil {
                Button {
                    withAnimation(reduced ? nil : .smooth(duration: 0.22)) { showingStatistics.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text("详细统计")
                        Image(systemName: "chevron.down").font(.caption2.bold())
                            .rotationEffect(.degrees(showingStatistics ? 180 : 0))
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .accessibilityIdentifier("distribution-" + metric.title(in: dashboard))
            } else {
                statistic("平均", trend.mean)
            }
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
                .buttonStyle(.plain)
                .foregroundStyle(Color.pulse)
                .accessibilityHint("在所有曲线上定位峰值时刻")
                .accessibilityIdentifier("peak-" + metric.title(in: dashboard))
            }
        }
        .font(.footnote)
        .monospacedDigit()
        .minimumScaleFactor(0.8)
    }

    @ViewBuilder private var timeline: some View {
        if opening {
            let scale = TrendScale(metric: metric, peak: trend.peak?.value ?? 0)
            MiniTrend(trend: trend, color: metric.traceColor(for: trend), timeRange: window.domain,
                      scale: 0...scale.maximum, cursor: cursor, markLatest: window.latest.value(metric) != nil)
                .padding(.trailing, scaleWidth)
                .padding(.top, -4)
                .padding(.bottom, typeSize >= .xxLarge ? 26 : 18)
                .frame(height: wide ? 120 : 160)
        } else {
            plot
        }
    }

    private var plot: some View {
        let color = metric.traceColor(for: trend)
        let scale = TrendScale(metric: metric, peak: trend.peak?.value ?? 0)
        let domain = window.domain
        let end = domain.upperBound
        let readings = trend.points.map { Reading(point: $0, metric: metric) }
        return Chart {
            AreaPlot(readings, x: .value("时间", \.point.date), y: .value("数值", \.point.value),
                     series: .value("段", \.point.segment), stacking: .unstacked)
                .foregroundStyle(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.02)],
                                                startPoint: .top, endPoint: .bottom))
                .accessibilityHidden(true)
            LinePlot(readings, x: .value("时间", \.point.date), y: .value("数值", \.point.value),
                     series: .value("段", \.point.segment))
                .accessibilityLabel(\.label)
                .accessibilityValue(\.spokenValue)
                .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                .foregroundStyle(color)
            if let marker = trend.points.last, marker.date == window.latestDate {
                PointMark(x: .value("时间", marker.date), y: .value("数值", marker.value))
                    .symbolSize(34)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }
        }
        .chartXScale(domain: domain, range: .plotDimension(startPadding: 4, endPadding: 4))
        .chartYScale(domain: 0...scale.maximum, range: .plotDimension(startPadding: 5, endPadding: 5))
        .chartYAxis {
            AxisMarks(values: scale.ticks) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3,3]))
            }
        }
        .chartXAxis {
            AxisMarks(values: tickDates(endingAt: end)) { axis in
                AxisTick(length: 4)
                AxisValueLabel(anchor: .top) {
                    if let date = axis.as(Date.self) {
                        Text(date, format: period == .week ? .dateTime.month(.twoDigits).day(.twoDigits) :
                                         .dateTime.hour().minute())
                            .font(.caption2).monospacedDigit()
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let plot = proxy.plotFrame {
                    let frame = geometry[plot]
                    let origin = frame.minX + 4
                    let width = max(1, frame.width - 8)
                    ForEach(scale.ticks, id: \.self) { value in
                        if let y = proxy.position(forY: value) {
                            Text(Format.decimal(value / scale.divisor, digits: 2) + scale.unit)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.72)
                                .frame(width: scaleWidth, alignment: .leading)
                                .position(x: frame.maxX + scaleWidth * 0.5, y: frame.minY + y)
                                .accessibilityHidden(true)
                        }
                    }
                    // Dragging moves only the overlay. Rebuilding the chart's
                    // marks per event can put its selection behind the labels.
                    if let cursor, let x = proxy.position(forX: cursor) {
                        let column = frame.minX + x
                        let value = trend.points.first(where: { $0.date == cursor })?.value
                        let ordinate = value.flatMap { proxy.position(forY: $0) }
                        Canvas { context, _ in
                            var line = Path()
                            line.move(to: CGPoint(x: column, y: frame.minY))
                            line.addLine(to: CGPoint(x: column, y: frame.maxY))
                            context.stroke(line, with: .color(.pulse), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            if let ordinate {
                                let dot = CGRect(x: column - 5, y: frame.minY + ordinate - 5, width: 10, height: 10)
                                context.fill(Path(ellipseIn: dot.insetBy(dx: -2, dy: -2)), with: .color(.surface))
                                context.fill(Path(ellipseIn: dot), with: .color(color))
                            }
                        }
                        .accessibilityHidden(true)
                    }
                    Rectangle().fill(.clear)
                        .contentShape(.rect)
                        .onTapGesture { location in
                            if frame.contains(location) {
                                inspect((location.x - origin) / width)
                            }
                        }
                        .gesture(ScrubGesture { x in
                            inspect((x - origin) / width)
                        })
                }
            }
        }
        .chartLegend(.hidden)
        .padding(.trailing, scaleWidth)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: wide ? 120 : 160)
        .accessibilityLabel(metric.title(in: dashboard) + "趋势")
        .accessibilityHint("点按或横拖以同步查看各项读数")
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
    let privateAccess: Bool

    var body: some View {
        Menu {
            Picker("时间范围", selection: $period) {
                ForEach(Period.allCases.filter { privateAccess || $0 != .week }, id: \.self) { range in
                    Text(range.label).tag(range)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("近 " + period.label)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .font(.subheadline.weight(.medium))
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel("时间范围")
        .accessibilityValue(period.label)
        .accessibilityIdentifier("period")
    }
}
#endif
