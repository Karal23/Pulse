#if os(iOS)
import SwiftUI
import Charts
import PulseCore

struct HistoryCard: View {
    let dashboard: Dashboard
    let server: Server
    @Binding var period: Period
    @Binding var metric: Metric
    @State private var selected: Date?
    let window: HistoryWindow
    let loaded: Bool
    let issue: String?
    let privateAccess: Bool
    let retry: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass

    private var wide: Bool { heightClass == .compact && typeSize < .xxLarge }

    var body: some View {
        let trend = window.trends[metric] ?? Trend(readings: [])
        let inspected = selected.flatMap(trend.closest)
        Group {
            if wide {
                HStack(spacing: 26) {
                    VStack(alignment: .leading, spacing: 10) {
                        reading(inspected)
                        statistics(trend)
                    }
                    .frame(width: 196)
                    VStack(spacing: 12) {
                        periodPicker
                        graph(trend, inspected: inspected)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    periodPicker
                    reading(inspected)
                    graph(trend, inspected: inspected)
                    statistics(trend)
                }
            }
        }
        .padding(.vertical, wide ? 4 : 10)
        .onChange(of: metric) { selected = nil }
        .onChange(of: period) { selected = nil }
    }

    private var periodPicker: some View {
        PeriodPicker(period: $period, privateAccess: privateAccess)
    }

    private func reading(_ inspected: Trend.Point?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            metricPicker
            let value = inspected?.value ?? server.metrics.value(metric)
            let stacked = wide || typeSize >= .xxLarge
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                 : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            layout {
                Text(Format.metric(metric, value))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .accessibilityIdentifier("chartValue")
                if !stacked { Spacer(minLength: 0) }
                if let inspected {
                    Text(inspected.date, format: .dateTime.month().day().hour().minute())
                        .monospacedDigit()
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("sampleTime")
                } else {
                    Text("最近上报").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func graph(_ trend: Trend, inspected: Trend.Point?) -> some View {
        if let issue {
            VStack(spacing: 12) {
                Text(issue).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("重试", action: retry).buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, minHeight: 170)
        } else if loaded, !trend.points.isEmpty {
            plot(trend, inspected: inspected, end: window.domain.upperBound)
        } else if loaded {
            Text("该时段没有采样数据").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 170)
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 170)
        }
    }

    @ViewBuilder private func statistics(_ trend: Trend) -> some View {
        let ready = issue == nil && !trend.points.isEmpty
        Divider().opacity(ready ? 1 : 0)
        let layout = wide || typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading))
                                                  : AnyLayout(HStackLayout(spacing: 12))
        layout {
            summary("平均", trend.mean)
            summary("峰值", trend.peak?.value)
        }
        .opacity(ready ? 1 : 0)
        .accessibilityHidden(!ready)
    }

    private func summary(_ name: String, _ value: Double?) -> some View {
        HStack(spacing: 6) {
            Text(name).foregroundStyle(.secondary)
            Text(Format.metric(metric, value)).fontWeight(.medium).monospacedDigit()
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var metricPicker: some View {
        Menu {
            Picker("指标", selection: $metric) {
                ForEach([Metric.cpu, .memory, .disk, .download, .upload], id: \.self) { metric in
                    Text(metric.title(in: dashboard)).tag(metric)
                }
                ForEach(window.probes, id: \.self) { probe in
                    Text(Metric.ping(probe).title(in: dashboard)).tag(Metric.ping(probe))
                    Text(Metric.loss(probe).title(in: dashboard)).tag(Metric.loss(probe))
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(metric.title(in: dashboard))
                    .font(.headline)
                Image(systemName: "chevron.down.circle.fill").font(.subheadline).symbolRenderingMode(.hierarchical)
            }
            .foregroundStyle(metric.tint)
            .frame(minHeight: 44)
        }
        .accessibilityIdentifier("chartMetric")
    }

    private func plot(_ trend: Trend, inspected: Trend.Point?, end: Date) -> some View {
        let color = metric.tint
        let scale = TrendScale(metric: metric, peak: trend.peak?.value ?? 0)
        let domain = end.addingTimeInterval(-period.seconds)...end
        return Chart {
            ForEach(trend.points) { point in
                AreaMark(x: .value("时间", point.date), yStart: .value("基线", 0),
                         yEnd: .value("数值", point.value), series: .value("段", point.segment))
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true)
                LineMark(x: .value("时间", point.date), y: .value("数值", point.value),
                         series: .value("段", point.segment))
                    .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(color)
                    .accessibilityLabel(Text(point.date, format: .dateTime.month().day().hour().minute().second()))
                    .accessibilityValue(Format.metric(metric, point.value))
            }
            if let inspected {
                RuleMark(x: .value("时间", inspected.date)).foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .accessibilityHidden(true)
            }
            if let marker = inspected ?? trend.points.last {
                PointMark(x: .value("时间", marker.date), y: .value("数值", marker.value))
                    .symbolSize(inspected == nil ? 36 : 72)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...scale.maximum)
        .chartYAxis {
            AxisMarks(position: .trailing, values: scale.ticks) { axis in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3,3]))
                AxisValueLabel {
                    if let value = axis.as(Double.self) {
                        Text(Format.decimal(value / scale.divisor, digits: 2) + scale.unit).font(.caption2)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: tickDates(endingAt: end)) { _ in
                AxisValueLabel(format: period == .week ? .dateTime.month(.twoDigits).day(.twoDigits) :
                                .dateTime.hour().minute())
            }
        }
        .chartXSelection(value: $selected)
        .chartLegend(.hidden)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: 170)
        .accessibilityLabel(metric.title(in: dashboard) + "趋势")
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
        Picker("时间范围", selection: $period) {
            ForEach(Period.allCases.filter { privateAccess || $0 != .week }, id: \.self) { range in
                Text(range.label).tag(range)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("period")
    }
}
#endif
