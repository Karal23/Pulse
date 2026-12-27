#if os(iOS)
import SwiftUI
import PulseCore

extension Server {
    func matches(_ query: String) -> Bool {
        [name, region, group, sourceGroup, location].compactMap { $0 }.contains { $0.localizedStandardContains(query) }
    }
}

struct ScopedServerName: View {
    let server: Server

    var body: some View {
        if server.source != nil, let site = server.group {
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name)
                Text(site).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        } else {
            Text(server.name)
        }
    }
}

struct ServerLink: View {
    enum Style: Equatable { case home(Namespace.ID, grid: Bool, sticker: Int), compact, complete }

    let server: Server
    let online: Bool
    let day: Date
    let dashboard: Dashboard
    let style: Style
    let rise: LineSurvey.Line?
    @Binding var path: NavigationPath
    @Environment(Monitor.self) private var monitor
    @Environment(\.accessibilityReduceMotion) private var reduced

    @Environment(\.pulseTheme) private var theme
    private var pinned: Bool { monitor.pins.contains(server.id) }
    private var paired: Bool {
        if case .home(_, true, _) = style { return true }
        return false
    }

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
        .swipeActions(edge: .leading) { if !paired { pinButton } }
        .accessibilityAction(named: pinned ? "取消置顶" : "置顶") { monitor.togglePin(server.id) }
    }

    @ViewBuilder private var link: some View {
        let content = ServerRow(server: server, online: online, pinned: pinned,
                                dashboard: dashboard, style: style, rise: rise, date: day)
            .equatable()
        if case .home(let cards, let grid, let sticker) = style {
            let tile = content.padding(.horizontal, grid ? 12 : 16)
                .frame(maxWidth: .infinity, maxHeight: grid ? .infinity : nil, alignment: .topLeading)
                .readingSurface(radius: 23, sticker: sticker)
                .contentShape(.rect(cornerRadius: 23))
            let route = HomeRoute.server(server.id, zoom: !reduced)
            let control = Group {
                if grid {
                    // Two NavigationLinks in the same List cell both handle a row activation.
                    Button { path.append(route) } label: { tile }
                } else {
                    NavigationLink(value: route) { tile }
                }
            }
            .buttonStyle(ReadingPress())
            if theme.design.skin != nil {
                control.matchedTransitionSource(id: server.id, in: cards)
            } else {
                control.matchedTransitionSource(id: server.id, in: cards) { source in
                    source.background(Color.surface).clipShape(.rect(cornerRadius: 22))
                }
            }
        } else {
            NavigationLink(value: server.id) {
                content.comparisonReading(server.id, reduced: reduced)
            }
        }
    }

    private var pinButton: some View {
        Button(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.slash" : "pin.fill") {
            monitor.togglePin(server.id)
        }
        .tint(.pulse)
    }
}

private struct ServerRow: View, Equatable {
    let server: Server
    let online: Bool
    let pinned: Bool
    let dashboard: Dashboard
    let style: ServerLink.Style
    let rise: LineSurvey.Line?
    let date: Date
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pulseTheme) private var theme
    @ScaledMetric(relativeTo: .headline) private var onlineDotSize: CGFloat = 9

    // The only panel-wide input to this row is the probe labels. Reports
    // from other servers must not rebuild its measurements or VoiceOver text.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.server == rhs.server && lhs.online == rhs.online && lhs.pinned == rhs.pinned &&
            lhs.style == rhs.style && lhs.rise == rhs.rise && lhs.date == rhs.date &&
            lhs.dashboard.probeNames == rhs.dashboard.probeNames
    }

    private var flagged: Bool { online && server.metrics.needsAttention }
    private var probes: [Probe] { server.metrics.activeProbes }
    private var stacked: Bool { typeSize >= .xxLarge }

    var body: some View {
        Group {
            switch style {
            case .compact: comparison
            case .home(_, let grid, _):
                if grid || theme.design.gauge != .meter || theme.design.metrics != [.cpu, .memory, .disk] ||
                    theme.design.rows != [.speed, .plan] {
                    configured(grid: grid)
                } else {
                    expanded(showLines: false)
                }
            case .complete: expanded(showLines: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([server.name, pinned ? "置顶" : "", online ? "在线" : "离线",
                             flagged || rise != nil ? "需关注" : "", server.subtitle].filter { !$0.isEmpty }.joined(separator: "，"))
        .accessibilityValue(spokenValue)
    }

    private func configured(grid: Bool) -> some View {
        VStack(alignment: .leading, spacing: theme.compact ? 9 : 12) {
            if grid {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        let warning = flagged || rise != nil
                        Image(systemName: !online ? "minus.circle.fill" : warning ? "exclamationmark.triangle.fill" : "circle.fill")
                            .font(.system(size: online && !warning ? 9 : 13, weight: .semibold))
                            .frame(width: 14, height: 15)
                            .foregroundStyle(!online ? Color.alertRed : warning ? Color.amber : Color.ocean)
                        name
                    }
                    if !server.subtitle.isEmpty { subtitle.padding(.leading, 19) }
                }
            } else {
                header
                if typeSize.isAccessibilitySize { subtitle }
            }
            if online {
                CardInstruments(server: server, date: date, grid: grid)
            } else {
                offline
                if grid, let skin = theme.design.skin, skin.illustrations, let drawing = skin.offline {
                    ThemeIllustration(drawing: drawing).frame(height: 65)
                        .frame(maxWidth: .infinity)
                }
                if theme.design.rows.contains(.plan) && (server.plan.limit != nil || server.plan.expiry != nil) {
                    plan
                }
            }
        }
        .padding(.vertical, grid ? 13 : theme.compact ? 8 : 12)
    }

    private func expanded(showLines: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            let alerts = showLines && flagged ? server.metrics.alerts(in: dashboard) : []
            if !alerts.isEmpty {
                Text(alerts.joined(separator: typeSize.isAccessibilitySize ? "\n" : " · "))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showLines { delayNotice }
            if typeSize.isAccessibilitySize { subtitle }
            if online {
                measurements
                if showLines && !probes.isEmpty { lines.padding(.top, 4) }
            } else {
                offline
            }
            if server.plan.limit != nil || server.plan.expiry != nil {
                plan
            }
        }
        .padding(.vertical, theme.compact ? 8 : 12)
    }

    private var plan: some View {
        let stacked = self.stacked || {
            if case .home(_, true, _) = style { return true }
            return false
        }()
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            if server.plan.showsTraffic {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.arrow.down").font(.caption2.weight(.semibold))
                    Text(server.quotaLabel)
                        .monospacedDigit()
                        .foregroundStyle(server.balanceTint)
                }
            }
            if !stacked { Spacer(minLength: 0) }
            if server.plan.showsExpiry {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                    Text(server.plan.countdown(at: date))
                }
                .foregroundStyle(server.plan.expiryTint(at: date))
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(stacked ? nil : 1).minimumScaleFactor(0.8)
    }

    private var comparison: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                let warning = flagged || rise != nil
                if !online || warning || pinned {
                    Image(systemName: !online ? "minus.circle.fill" : warning ? "exclamationmark.triangle.fill" : "pin.fill")
                        .foregroundStyle(!online ? Color.alertRed : warning ? Color.amber : Color.pulse)
                        .font(.caption.weight(.semibold))
                }
                ScopedServerName(server: server).font(theme.letter(.subheadline.weight(.semibold), size: 16, relativeTo: .subheadline))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if online {
                ForEach(Metric.resources, id: \.self) { metric in
                    let number = server.metrics.value(metric)
                    ComparisonReading(value: number).frame(width: 56)
                }
            } else {
                Text("离线").font(.subheadline.bold()).foregroundStyle(Color.alertRed)
                    .frame(width: 180, alignment: .trailing)
            }
        }
        .frame(minHeight: 46)
        .contentShape(.rect)
    }

    private var delay: String? {
        guard let rise, let difference = rise.increase else { return nil }
        let name = server.name(for: rise.probe, on: dashboard)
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

    private var header: some View {
        HStack(alignment: typeSize.isAccessibilitySize ? .firstTextBaseline : .center, spacing: 8) {
            let warning = flagged || rise != nil
            Image(systemName: !online ? "minus.circle.fill" : warning ? "exclamationmark.triangle.fill" : "circle.fill")
                .font(.system(size: online && !warning ? onlineDotSize : onlineDotSize + 5, weight: .semibold))
                .frame(width: onlineDotSize + 7, height: onlineDotSize + 7)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .foregroundStyle(!online ? Color.alertRed : warning ? Color.amber : Color.ocean)
                .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: warning)
            if typeSize.isAccessibilitySize {
                name.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                headerText
            }
            Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
    }

    private var headerText: some View {
        HStack(spacing: 6) {
            name.layoutPriority(1)
            Spacer(minLength: 0)
            subtitle
        }
    }

    private var name: some View {
        HStack(spacing: 6) {
            Text(server.name).font(theme.letter(.headline, size: 19, relativeTo: .headline)).lineLimit(typeSize.isAccessibilitySize ? nil : 1).truncationMode(.middle)
            if pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(Color.pulse)
                    .transition(.scale.combined(with: .opacity)) }
        }
    }

    @ViewBuilder private var subtitle: some View {
        if !server.subtitle.isEmpty {
            Text(server.subtitleParts.joined(separator: typeSize.isAccessibilitySize ? "\n" : " · "))
                .font(.subheadline).foregroundStyle(.secondary)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .truncationMode(.middle)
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
            if let value { Meter(percent: value, height: 4) }
            else { Capsule().fill(.quaternary).frame(height: 4) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rate(_ metric: Metric) -> some View {
        let rate = Format.speed(server.metrics.value(metric))
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: metric == .download ? "arrow.down" : "arrow.up")
                .font(.footnote.bold()).foregroundStyle(metric.tint)
            LiveNumber(rate.value).font(.system(.subheadline, design: .rounded, weight: .medium))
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
                        let label = Text(server.name(for: probe, on: dashboard)).foregroundStyle(.primary.opacity(0.67))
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
        var items = [String]()
        if online {
            let metrics = Metric.resources + [.download, .upload] + probes.flatMap {
                server.backend == .nezha ? [Metric.ping($0)] : [Metric.ping($0), .loss($0)]
            }
            items = metrics.map { $0.title(in: dashboard, for: server) + " " + Format.metric($0, server.metrics.value($0)) }
            if case .home = style {
                for column in theme.design.metrics where ![.cpu, .memory, .disk].contains(column) {
                    items.append(column.fullTitle + " " + Format.percent(column.value(server)))
                }
            }
            if let delay { items.append(delay) }
        } else {
            items.append(offlineTime)
        }
        if server.plan.showsTraffic { items.append(server.quotaLabel) }
        if server.plan.showsExpiry { items.append(server.plan.countdown(at: date)) }
        return items.joined(separator: "，")
    }

    private var offlineTime: String {
        server.lastUpdated.map { "上次上报 " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "从未上报"
    }
}
#endif
