#if os(iOS)
import SwiftUI
import PulseCore

struct ServerRow: View {
    let server: Server
    let online: Bool
    let pinned: Bool
    let dashboard: Dashboard
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var flagged: Bool { online && server.metrics.needsAttention }
    private var probes: [Probe] { server.metrics.activeProbes }
    private var large: Bool { typeSize >= .xxLarge }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if online {
                let layout = large ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 16))
                layout {
                    ForEach(Metric.resources, id: \.self) { resource($0) }
                }
                let rates = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                        : AnyLayout(HStackLayout(spacing: 16))
                rates {
                    rate(.download)
                    rate(.upload)
                }
                if !probes.isEmpty {
                    Divider()
                    lines
                }
            } else {
                HStack {
                    Text("离线").foregroundStyle(Color.alertRed).fontWeight(.semibold)
                    Spacer()
                    if let last = server.lastUpdated {
                        Text("\(Text(last, style: .relative))前上报").foregroundStyle(.secondary)
                    } else {
                        Text("从未上报").foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
            }
        }
        .padding(.vertical, 15)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([server.name, pinned ? "置顶" : "", online ? "在线" : "离线",
                             flagged ? "需关注" : "", server.subtitle].filter { !$0.isEmpty }.joined(separator: "，"))
        .accessibilityValue(spokenValue)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: !online ? "minus.circle.fill" : flagged ? "exclamationmark.triangle.fill" : "circle.fill")
                .font(online && !flagged ? .system(size: 10) : .footnote.bold())
                .foregroundStyle(!online ? Color.alertRed : flagged ? Color.amber : Color.ocean)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    name.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    subtitle.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 4) {
                    name
                    subtitle
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
    }

    private var name: some View {
        HStack(spacing: 6) {
            Text(server.name).font(.headline).lineLimit(2)
            if pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.orange) }
        }
    }

    @ViewBuilder private var subtitle: some View {
        if !server.subtitle.isEmpty {
            Text(server.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
        }
    }

    private func resource(_ metric: Metric) -> some View {
        let value = server.metrics.value(metric)
        let high = metric.needsAttention(value)
        let tint = high ? Color.amber : metric.tint
        return VStack(spacing: 6) {
            HStack(spacing: 3) {
                Text(metric.title(in: dashboard)).foregroundStyle(.secondary).font(.footnote)
                Spacer(minLength: 0)
                LiveNumber(Format.percent(value))
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(high ? Color.amber : Color.primary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            GeometryReader { proxy in
                if let value {
                    Capsule().fill(tint.opacity(0.13))
                    Capsule().fill(tint)
                        .frame(width: proxy.size.width * min(1, value / 100))
                        .animation(reduceMotion ? nil : .smooth(duration: 0.36), value: value)
                } else {
                    Capsule().fill(.quaternary)
                }
            }
            .frame(height: 4)
        }
        .frame(maxWidth: .infinity)
    }

    private func rate(_ metric: Metric) -> some View {
        let rate = Format.speed(server.metrics.value(metric))
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: metric == .download ? "arrow.down" : "arrow.up")
                .font(.footnote.bold()).foregroundStyle(metric.tint)
            Text(rate.value).font(.system(.subheadline, design: .rounded, weight: .medium)).monospacedDigit()
            Text(rate.unit).font(.footnote).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var lines: some View {
        let columns = min(probes.count, large ? 1 : 3)
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(stride(from: 0, to: probes.count, by: columns)), id: \.self) { start in
                HStack(alignment: .top, spacing: 16) {
                    ForEach(probes[start..<min(start + columns, probes.count)], id: \.self) { probe in
                        line(probe)
                    }
                }
            }
        }
    }

    private func line(_ probe: Probe) -> some View {
        let loss = server.metrics.value(.loss(probe))
        let losing = Metric.loss(probe).needsAttention(loss)
        let delay = server.metrics.value(.ping(probe))
        let color = losing ? Color.amber : .ocean
        let trace = Trend(readings: server.latency.map { ($0.date, $0.values[probe]) })
        return VStack(alignment: .leading, spacing: 3) {
            Text(dashboard.name(for: probe)).font(.caption).foregroundStyle(.primary.opacity(0.67))
                .lineLimit(2).minimumScaleFactor(0.9)
            HStack(spacing: 6) {
                LiveNumber(delay.map { Format.decimal($0, digits: 0) + " ms" } ?? "—")
                    .font(.system(.footnote, design: .rounded, weight: .medium))
                    .fixedSize()
                if let low = trace.points.map(\.value).min(), let high = trace.peak?.value,
                   trace.points.count > 1 {
                    let padding = max(1, (10 - (high - low)) / 2)
                    MiniTrend(trend: trace, color: color, scale: max(0, low - padding)...(high + padding))
                        .frame(height: large ? 30 : 20)
                }
            }
            if losing {
                Text("丢包 \(Format.percent(loss, digits: 1))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.amber)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var spokenValue: String {
        guard online else {
            return server.lastUpdated.map { "上次上报 " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "从未上报"
        }
        let items = Metric.resources + [.download, .upload] + probes.flatMap { [Metric.ping($0), .loss($0)] }
        return items.map { $0.title(in: dashboard) + " " + Format.metric($0, server.metrics.value($0)) }
            .joined(separator: "，")
    }
}
#endif
