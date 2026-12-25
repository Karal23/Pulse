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
    private var stacked: Bool { typeSize >= .xxLarge }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if flagged {
                Text(server.metrics.alerts(in: dashboard).joined(separator: typeSize.isAccessibilitySize ? "\n" : " · "))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if typeSize.isAccessibilitySize { subtitle }
            if online {
                measurements
                if !probes.isEmpty { lines.padding(.top, 4) }
            } else {
                offline
            }
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([server.name, pinned ? "置顶" : "", online ? "在线" : "离线",
                             flagged ? "需关注" : "", server.subtitle].filter { !$0.isEmpty }.joined(separator: "，"))
        .accessibilityValue(spokenValue)
    }

    private var header: some View {
        HStack(alignment: typeSize.isAccessibilitySize ? .firstTextBaseline : .center, spacing: 8) {
            Image(systemName: !online ? "minus.circle.fill" : flagged ? "exclamationmark.triangle.fill" : "circle.fill")
                .font(online && !flagged ? .system(size: 9) : .footnote.bold())
                .foregroundStyle(!online ? Color.alertRed : flagged ? Color.amber : Color.ocean)
            if typeSize.isAccessibilitySize {
                name.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                headerText
            }
            Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
    }

    private var headerText: some View {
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
    }

    private var name: some View {
        HStack(spacing: 6) {
            Text(server.name).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            if pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(Color.pulse) }
        }
    }

    @ViewBuilder private var subtitle: some View {
        if !server.subtitle.isEmpty {
            Text(server.subtitleParts.joined(separator: typeSize.isAccessibilitySize ? "\n" : " · "))
                .font(.subheadline).foregroundStyle(.secondary)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        }
    }

    private var offline: some View {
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

    private var measurements: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                             : AnyLayout(HStackLayout(spacing: 16))
        let resources = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8))
                                                     : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            resources {
                ForEach(Metric.resources, id: \.self) { resource($0) }
            }
            if !stacked { Divider() }
            VStack(alignment: .leading, spacing: 5) {
                rate(.upload)
                rate(.download)
            }
            .frame(width: stacked ? nil : 109, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func resource(_ metric: Metric) -> some View {
        let value = server.metrics.value(metric)
        let high = metric.needsAttention(value)
        let tint = high ? Color.amber : metric.tint
        let layout = typeSize.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 6))
                                                   : AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
        return VStack(alignment: .leading, spacing: 5) {
            layout {
                Text(metric.title(in: dashboard)).foregroundStyle(.secondary).font(.footnote)
                if typeSize.isAccessibilitySize { Spacer() }
                LiveNumber(Format.percent(value))
                    .font(.system(.body, design: .rounded, weight: .semibold))
                    .foregroundStyle(high ? Color.amber : Color.primary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            GeometryReader { proxy in
                if let value {
                    Capsule().fill(tint.opacity(0.13))
                    Capsule().fill(tint)
                        .frame(width: proxy.size.width * min(1, value / 100))
                        .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: value)
                } else {
                    Capsule().fill(.quaternary)
                }
            }
            .frame(height: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        .minimumScaleFactor(0.82)
    }

    private var lines: some View {
        let columns = min(probes.count, stacked ? 1 : 2)
        let ordered = server.probesByLoss
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(stride(from: 0, to: probes.count, by: columns)), id: \.self) { start in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(ordered[start..<min(start + columns, ordered.count)], id: \.self) { probe in
                        let loss = server.metrics.value(.loss(probe)) ?? 0
                        let label = Text(dashboard.name(for: probe)).foregroundStyle(.primary.opacity(0.67))
                        let delay = Text(loss >= 100 ? "全丢包" : Format.metric(.ping(probe), server.metrics.value(.ping(probe))))
                            .monospacedDigit().fontWeight(.medium)
                            .foregroundStyle(loss > 0 ? Color.amber : Color.primary)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 5) { label.fixedSize(); delay.fixedSize() }
                            VStack(alignment: .leading, spacing: 2) { label; delay }
                        }
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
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
