#if os(iOS)
import SwiftUI
import PulseCore

extension Server {
    func matches(_ query: String) -> Bool {
        [name, region, group, location].compactMap { $0 }.contains { $0.localizedStandardContains(query) }
    }
}

struct ServerLink: View {
    enum Style { case home(Namespace.ID), compact, complete }

    let server: Server
    let online: Bool
    let dashboard: Dashboard
    let style: Style
    let rise: LineSurvey.Line?
    @Binding var path: NavigationPath
    @Environment(Monitor.self) private var monitor

    private var pinned: Bool { monitor.pins.contains(server.id) }

    var body: some View {
        Group {
            if online && server.hasLatencyHistory {
                link.contextMenu {
                    Button("查看详情", systemImage: "chart.xyaxis.line") { path.append(server.id) }
                    pinButton
                } preview: {
                    LatencyPreview(server: server, dashboard: dashboard)
                }
            } else {
                link.contextMenu { pinButton }
            }
        }
        .navigationLinkIndicatorVisibility(.hidden)
        .accessibilityIdentifier("server-" + server.id)
        .swipeActions(edge: .leading) { pinButton }
        .accessibilityAction(named: pinned ? "取消置顶" : "置顶") { monitor.togglePin(server.id) }
    }

    @ViewBuilder private var link: some View {
        let content = ServerRow(server: server, online: online, pinned: pinned,
                                dashboard: dashboard, style: style, rise: rise)
        if case .home(let cards) = style {
            NavigationLink(value: HomeRoute.server(server.id)) {
                content.padding(.horizontal, 16)
                    .background(Color.surface, in: .rect(cornerRadius: 23))
                    .contentShape(.rect(cornerRadius: 23))
            }
                .buttonStyle(ServerPress())
                .matchedTransitionSource(id: server.id, in: cards) { source in
                    source.background(Color.surface).clipShape(.rect(cornerRadius: 22))
                }
        } else {
            NavigationLink(value: server.id) { content }
        }
    }

    private var pinButton: some View {
        Button(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.slash" : "pin.fill") {
            monitor.togglePin(server.id)
        }
        .tint(.pulse)
    }
}

private struct ServerPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduced && configuration.isPressed ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(reduced ? nil : .snappy(duration: 0.20), value: configuration.isPressed)
    }
}

private struct ServerRow: View {
    let server: Server
    let online: Bool
    let pinned: Bool
    let dashboard: Dashboard
    let style: ServerLink.Style
    let rise: LineSurvey.Line?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .headline) private var onlineDotSize: CGFloat = 9

    private var flagged: Bool { online && server.metrics.needsAttention }
    private var probes: [Probe] { server.metrics.activeProbes }
    private var stacked: Bool { typeSize >= .xxLarge }

    var body: some View {
        Group {
            switch style {
            case .compact: comparison
            case .home: expanded(showLines: false)
            case .complete: expanded(showLines: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([server.name, pinned ? "置顶" : "", online ? "在线" : "离线",
                             flagged ? "需关注" : "", server.subtitle].filter { !$0.isEmpty }.joined(separator: "，"))
        .accessibilityValue(spokenValue)
    }

    private func expanded(showLines: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            let alerts = flagged ? server.metrics.alerts(in: dashboard, includingResources: showLines) : []
            if !alerts.isEmpty {
                Text(alerts.joined(separator: typeSize.isAccessibilitySize ? "\n" : " · "))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            delayNotice
            if typeSize.isAccessibilitySize { subtitle }
            if online {
                measurements
                if showLines && !probes.isEmpty { lines.padding(.top, 4) }
            } else {
                offline
            }
        }
        .padding(.vertical, 14)
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: flagged)
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: rise != nil)
    }

    private var comparison: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        if !online || flagged || pinned {
                            Image(systemName: !online ? "minus.circle.fill" : flagged ? "exclamationmark.triangle.fill" : "pin.fill")
                                .foregroundStyle(!online ? Color.alertRed : flagged ? Color.amber : Color.pulse)
                                .font(.caption.weight(.semibold))
                        }
                        Text(server.name).font(.subheadline.weight(.semibold))
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    if !server.subtitle.isEmpty {
                        Text(server.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.trailing, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                if online {
                    ForEach(Metric.resources, id: \.self) { metric in
                        let number = server.metrics.value(metric)
                        let high = metric.needsAttention(number)
                        LiveNumber(Format.percent(number))
                            .font(.system(.subheadline, design: .rounded, weight: high ? .bold : .medium))
                            .foregroundStyle(high ? Color.amber : Color.primary)
                            .lineLimit(1).minimumScaleFactor(0.78)
                            .frame(width: 44, height: 34)
                            .background {
                                if let number {
                                    let tint: Color = high ? .amber : .pulse
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(tint.opacity(scheme == .dark
                                            ? 0.09 + min(100, number) * 0.0048
                                            : 0.04 + min(100, number) * 0.0026))
                                }
                            }
                            .frame(width: 48)
                    }
                    VStack(alignment: .trailing, spacing: 4) {
                        compactRate(.download)
                        compactRate(.upload)
                    }
                    .frame(width: 96, alignment: .trailing)
                } else {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("离线").font(.subheadline.bold()).foregroundStyle(Color.alertRed)
                        if let last = server.lastUpdated {
                            Text("\(Text(last, style: .relative))前上报")
                        } else { Text("从未上报") }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            if flagged {
                Text(server.metrics.alerts(in: dashboard).joined(separator: " · "))
                    .font(.footnote.weight(.medium)).foregroundStyle(Color.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            delayNotice
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
    }

    private var delay: String? {
        guard let rise, let difference = rise.increase else { return nil }
        let name = dashboard.name(for: rise.probe)
        if case .home = style {
            return name + "延迟升至 " + Format.metric(.ping(rise.probe), rise.latest.ping)
        }
        return name + " 延迟较中位高 " + Format.decimal(difference) + "\u{00a0}ms"
    }

    @ViewBuilder private var delayNotice: some View {
        if let delay {
            Text(delay).font(.footnote.weight(.medium)).foregroundStyle(Color.amber)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func compactRate(_ metric: Metric) -> some View {
        HStack(spacing: 3) {
            Image(systemName: metric == .download ? "arrow.down" : "arrow.up")
                .font(.caption2.bold()).foregroundStyle(metric.tint)
            LiveNumber(Format.metric(metric, server.metrics.value(metric)))
                .font(.system(.footnote, design: .rounded, weight: .medium))
        }
        .lineLimit(1).minimumScaleFactor(0.8)
    }

    private var header: some View {
        HStack(alignment: typeSize.isAccessibilitySize ? .firstTextBaseline : .center, spacing: 8) {
            Image(systemName: !online ? "minus.circle.fill" : flagged || rise != nil ? "exclamationmark.triangle.fill" : "circle.fill")
                .font(online && !flagged && rise == nil ? .system(size: onlineDotSize) : .footnote.bold())
                .foregroundStyle(!online ? Color.alertRed : flagged || rise != nil ? Color.amber : Color.ocean)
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
            if pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(Color.pulse)
                    .transition(.scale.combined(with: .opacity)) }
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
                rate(.download)
                rate(.upload)
            }
            .frame(width: stacked ? nil : 109, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func resource(_ metric: Metric) -> some View {
        let value = server.metrics.value(metric)
        let high = metric.needsAttention(value)
        let tint = high ? Color.amber : Color.gauge
        let layout = typeSize.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 6))
                                                   : AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
        return VStack(alignment: .leading, spacing: 5) {
            layout {
                Text(metric.title(in: dashboard)).foregroundStyle(.secondary).font(.footnote)
                if typeSize.isAccessibilitySize { Spacer() }
                LiveNumber(Format.percent(value))
                    .font(.system(.body, design: .rounded, weight: high ? .bold : .semibold))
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
        return (items.map { $0.title(in: dashboard) + " " + Format.metric($0, server.metrics.value($0)) } + [delay].compactMap { $0 })
            .joined(separator: "，")
    }
}
#endif
