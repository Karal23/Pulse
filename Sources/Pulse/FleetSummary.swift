#if os(iOS)
import SwiftUI
import PulseCore

extension Cluster {
    var scopeTitle: String { group.map { $0.isEmpty ? "未分组" : $0 } ?? "全部分组" }

    var note: String {
        let offline = offline.count
        return "\(online.count) 台在线" + (offline > 0 ? " · \(offline) 台离线未计入" : "")
    }
}

struct FleetSummary: View {
    let cluster: Cluster
    let dashboard: Dashboard
    let survey: LineSurvey
    let showNodes: (NodeFilter) -> Void
    let showLines: (Probe?) -> Void
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var focusedID: String?

    private var wide: Bool { heightClass == .compact && type < .xxLarge }
    private var stacked: Bool { type >= .xxLarge }
    private var healthy: Bool { cluster.offline.isEmpty && cluster.attention.isEmpty }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                SyncNotice()
                if wide && !cluster.online.isEmpty {
                    HStack(alignment: .top, spacing: 24) {
                        VStack(spacing: 20) { status; recent; network }
                        capacity
                    }
                } else {
                    status
                    if !survey.elevated.isEmpty { recent }
                    if !cluster.online.isEmpty { capacity }
                    if survey.elevated.isEmpty { recent }
                    if !cluster.online.isEmpty { network }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 24)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .background(Color.page)
        .refreshable { await monitor.refresh() }
        .sensoryFeedback(.selection, trigger: focusedID)
        .onChange(of: cluster.online.map(\.id)) {
            if !cluster.online.contains(where: { $0.id == focusedID }) { focusedID = nil }
        }
    }

    private var status: some View {
        VStack(spacing: 2) {
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                 : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Button { showNodes(.all) } label: {
                    HStack(spacing: 7) {
                        if healthy {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(monitor.problem == nil ? Color.ocean : .secondary)
                            Text("\(cluster.online.count) 台全部在线")
                        } else {
                            Text("\(cluster.online.count)/\(cluster.members.count) 台在线")
                                .monospacedDigit()
                        }
                        DisclosureArrow()
                    }
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("查看全部节点")
                .accessibilityIdentifier("allNodes")
                if !stacked { Spacer(minLength: 0) }
                Text((monitor.problem == nil ? "" : "上次同步 ") +
                     cluster.date.formatted(date: .omitted, time: .standard))
                    .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let server = cluster.offline.first {
                issue(.offline, count: cluster.offline.count, server: server)
            }
            if !cluster.offline.isEmpty && !cluster.attention.isEmpty { Divider() }
            if let flagged = cluster.attention.max(by: { severity($0) < severity($1) }) {
                issue(.attention, count: cluster.attention.count, server: flagged)
            }
            if cluster.outsideIssues > 0 {
                Button {
                    monitor.selectGroup(nil)
                } label: {
                    HStack {
                        Text("组外还有 \(cluster.outsideIssues) 台异常")
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("查看全部")
                    }
                    .frame(minHeight: 44).font(.subheadline)
                }
                .accessibilityIdentifier("outsideIssues")
            }
        }
        .padding(.horizontal, 6)
    }

    private func severity(_ server: Server) -> Double {
        server.metrics.activeProbes.compactMap { server.metrics.value(.loss($0)) }.max() ?? 0
    }

    private func issue(_ filter: NodeFilter, count: Int, server: Server) -> some View {
        let offline = filter == .offline
        let title = "\(count) 台" + (offline ? "离线" : "需关注")
        let detail = offline ? nil : server.metrics.alerts(in: dashboard).first
        let summary = !offline && count > 1 ? attentionSummary : nil
        let evidence = count == 1 ? [server.name, detail].compactMap { $0 }.joined(separator: " · ") :
            (summary?.detail ?? offlineSummary)
        let overlaps = summary?.overlaps == true
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 12))
        return Button { showNodes(filter) } label: {
            HStack(spacing: 8) {
                layout {
                    HStack(spacing: 6) {
                        Image(systemName: offline ? "minus.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.headline)
                            if overlaps { Text("原因可重叠").font(.caption).foregroundStyle(Color.secondary) }
                        }
                    }
                    .fixedSize(horizontal: !stacked, vertical: true)
                    .foregroundStyle(offline ? Color.alertRed : Color.amber)
                    if !stacked { Spacer(minLength: 0) }
                    Text(evidence)
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(stacked ? .leading : .trailing)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                DisclosureArrow()
            }
            .padding(.vertical, 6)
            .frame(minHeight: 46).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(evidence + (overlaps ? "，原因可重叠" : ""))
        .accessibilityIdentifier(offline ? "offlineFilter" : "attentionFilter")
    }

    private var offlineSummary: String {
        let stamps = cluster.offline.compactMap(\.lastUpdated)
        if let first = stamps.min(), let last = stamps.max(), stamps.count == cluster.offline.count,
           last.timeIntervalSince(first) < 60 {
            let time = first.formatted(date: Calendar.current.isDateInToday(first) ? .omitted : .numeric, time: .shortened)
            return "上次上报均在 " + time + " 左右"
        }
        return cluster.offline.prefix(2).map(\.name).joined(separator: "、") + (cluster.offline.count > 2 ? "等" : "")
    }

    private var attentionSummary: (detail: String, overlaps: Bool) {
        var reasons = [String]()
        var matches = 0
        let loss = cluster.attention.filter { severity($0) > 0 }.count
        matches += loss
        if loss > 0 { reasons.append("丢包 \(loss) 台") }
        for metric in Metric.resources {
            let high = cluster.attention.filter { metric.needsAttention($0.metrics.value(metric)) }.count
            matches += high
            if high > 0 { reasons.append(metric.title(in: dashboard) + " \(high) 台") }
        }
        let overlaps = matches > cluster.attention.count
        if stacked || reasons.count <= 2 { return (reasons.joined(separator: stacked ? "\n" : " · "), overlaps) }
        let detail = reasons.prefix(2).joined(separator: " · ") + "\n" + reasons.dropFirst(2).joined(separator: " · ")
        return (detail, overlaps)
    }

    @ViewBuilder private var recent: some View {
        let up = survey.elevated.first
        if survey.hasLossHistory || up != nil {
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                 : AnyLayout(HStackLayout(spacing: 8))
            Button { showLines(up?.probe) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    layout {
                        HStack {
                            Text(up == nil ? "线路采样" : "延迟升高").font(.title3.bold())
                            DisclosureArrow()
                        }
                        if !stacked { Spacer() }
                        Text(up.map { "\($0.pingCount) 段有效采样" } ?? "近 \(survey.window.hours) 小时")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let up, let increase = up.increase {
                        let name = up.server.name + " · " + dashboard.name(for: up.probe)
                        Text(name).font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        let duration = up.elevatedIntervals >= 2 ? " · 前 \(up.elevatedIntervals) 段也偏高" : ""
                        Text("本次 " + Format.metric(.ping(up.probe), up.latest.ping).replacingOccurrences(of: " ", with: "\u{00a0}") +
                             "，较近 \(survey.window.hours) 小时中位高 " + Format.decimal(increase) + "\u{00a0}ms" + duration)
                            .font(.subheadline).foregroundStyle(Color.pulse)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if survey.hasLossHistory {
                        layout {
                            let scope = cluster.group == nil ? "集群" : "组内"
                            Text(scope + "丢包 \(survey.affectedIntervals)/\(survey.observedIntervals) 段")
                                .font(.subheadline.weight(.medium))
                                .fixedSize(horizontal: !stacked, vertical: true)
                            SampleBand(history: survey.history, selection: nil)
                                .frame(height: 16)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .padding(.horizontal, 6)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lineSummary")
        }
    }

    private var focusPicker: some View {
        let selected = focusedID.flatMap(dashboard.server(id:))
        return Menu {
            if let selected {
                NavigationLink(value: selected.id) {
                    Label("查看该节点", systemImage: "server.rack")
                }
            }
            Picker("对照节点", selection: $focusedID) {
                Text(selected == nil ? "单机最高" : "恢复单机最高").tag(nil as String?)
                ForEach(cluster.online) { server in Text(server.name).tag(Optional(server.id)) }
            }
        } label: {
            HStack(spacing: 4) {
                Circle().fill(Color.pulse).frame(width: 8, height: 8)
                Text(selected?.name ?? "单机最高")
                    .lineLimit(stacked ? nil : 1)
                    .truncationMode(.middle)
                    .frame(maxWidth: selected != nil && !stacked ? 150 : nil, alignment: .trailing)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.footnote.weight(.medium))
            .fixedSize(horizontal: !stacked, vertical: true)
            .frame(minHeight: 44).contentShape(.rect)
        }
        .accessibilityLabel(selected.map { "对照节点 " + $0.name } ?? "单机最高")
        .accessibilityIdentifier("compareNode")
    }

    private var capacity: some View {
        VStack(alignment: .leading, spacing: 10) {
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                 : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Text("资源分布").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: !stacked, vertical: true)
                if !stacked { Spacer() }
                HStack(spacing: 5) {
                    Image(systemName: "arrowtriangle.up.fill").font(.caption2)
                    Text("合计")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
                focusPicker
            }
            .padding(.horizontal, 6)
            .padding(.vertical, stacked ? 0 : -9)
            VStack(spacing: 0) {
                ForEach(Metric.resources, id: \.self) { metric in
                    let usage = cluster.resource(metric)
                    let name = metric.title(in: dashboard)
                    NavigationLink(value: metric) {
                        CapacityRow(name: name, usage: usage, online: cluster.online.count,
                                    focus: focusedID.flatMap(dashboard.server(id:))) { id in
                            if focusedID != id { focusedID = id }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("capacity-" + name)
                }
                if !type.isAccessibilitySize {
                    HStack {
                        Text("0%")
                        Spacer()
                        Text("50%")
                        Spacer()
                        Text("100%")
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .padding(.trailing, 12)
                    .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.surface, in: .rect(cornerRadius: 24))
        }
    }

    private var network: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        let heading = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                              : AnyLayout(HStackLayout(spacing: 8))
        return NavigationLink(value: Metric.download) {
            VStack(alignment: .leading, spacing: 10) {
                heading {
                    HStack(spacing: 6) {
                        Text("网络吞吐").font(.title3.bold())
                        DisclosureArrow()
                    }
                    if !stacked { Spacer() }
                    Text("单机占比最高").font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
                layout {
                    forDirection(.download)
                    Divider()
                    forDirection(.upload)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
                .background(Color.surface, in: .rect(cornerRadius: 24))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("traffic")
    }

    private func forDirection(_ metric: Metric) -> some View {
        let flow = cluster.transfer(metric)
        let leaders = flow.leaders
        let share = flow.leader.flatMap { flow.share(of: $0) }
        let speed = Format.speed(flow.total)
        let down = metric == .download
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: down ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                    .foregroundStyle(metric.tint)
                Text(down ? "下载" : "上传").foregroundStyle(.secondary)
            }
            .font(.subheadline.weight(.medium))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                LiveNumber(speed.value).font(.system(.title2, design: .rounded, weight: .bold))
                    .id(speed.unit + String(speed.value.count))
                Text(speed.unit).font(.footnote)
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            if let leader = leaders.first {
                let row = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                                  : AnyLayout(HStackLayout(spacing: 6))
                row {
                    Text(leaders.count > 1 ? "\(leaders.count) 台并列" : leader.server.name)
                        .lineLimit(stacked ? nil : 1)
                        .foregroundStyle(.secondary)
                    LiveNumber(Format.percent(share)).fontWeight(.semibold).fixedSize()
                }
                .font(.subheadline)
            }
            if flow.nodes.count < cluster.online.count {
                Text("计入 \(flow.nodes.count)/\(cluster.online.count) 台")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct DisclosureArrow: View {
    var body: some View {
        Image(systemName: "chevron.forward")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}

struct Meter: View {
    let percent: Double
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        GeometryReader { proxy in
            let fill = min(100, max(0, percent)) / 100 * proxy.size.width
            Capsule().fill(Color.secondary.opacity(0.15))
            Capsule().fill(color.gradient)
                .frame(width: fill)
                .animation(reduced ? nil : .smooth(duration: 0.35), value: fill)
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

private struct CapacityRow: View {
    let name: String
    let usage: ResourceUsage
    let online: Int
    let focus: Server?
    let select: (String) -> Void
    @Environment(\.dynamicTypeSize) private var type

    @ScaledMetric(relativeTo: .headline) private var labelHeight: CGFloat = 23

    private var top: String {
        if let focus { return focus.name }
        let leaders = usage.leaders
        guard let high = leaders.first else { return "无读数" }
        if leaders.count == 1 { return high.server.name }
        if leaders.count == usage.nodes.count { return "\(leaders.count) 台均为" }
        return "\(leaders.count) 台并列"
    }

    private func difference(_ node: ResourceUsage.Node?) -> String {
        guard let total = usage.percent, let value = node?.percent else { return "无法对照" }
        let delta = ((value * 10).rounded() - (total * 10).rounded()) / 10
        if delta == 0 { return "与合计相同" }
        return (delta > 0 ? "较合计 +" : "较合计 −") + Format.decimal(abs(delta)) + " 个百分点"
    }

    var body: some View {
        let stacked = type >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        let high = focus == nil ? usage.busiest : usage.nodes.first { $0.id == focus?.id }
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 7) {
                layout {
                    layout {
                        Text(name).font(.body.weight(.medium))
                        LiveNumber((stacked ? "合计 " : "") + Format.percent(usage.percent, digits: 1))
                            .font(.system(.headline, design: .rounded, weight: focus == nil && !stacked ? .semibold : .regular))
                            .foregroundStyle(focus == nil && !stacked ? Color.primary : .secondary)
                    }
                    .fixedSize(horizontal: !stacked, vertical: true)
                    if !stacked { Spacer(minLength: 0) }
                    if high != nil || focus != nil {
                        layout {
                            if stacked, let focus { Text(focus.name) }
                            Text(focus == nil ? top : difference(high))
                                .foregroundStyle(.secondary)
                                .font(focus == nil ? .subheadline : .footnote)
                                .lineLimit(stacked ? nil : 1)
                                .minimumScaleFactor(0.84)
                            Text((stacked && focus == nil ? "最高 " : "") + Format.percent(high?.percent, digits: 1))
                                .font(.system(.headline, design: .rounded, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle((high?.percent ?? 0) >= 90 ? Color.amber : .primary)
                                .fixedSize()
                        }
                        .font(.subheadline)
                    }
                }
                .frame(minHeight: stacked ? nil : labelHeight)
                if !usage.nodes.isEmpty {
                    GeometryReader { geometry in
                        Distribution(usage: usage, focused: focus?.id)
                            .contentShape(.rect)
                            .gesture(ScrubGesture { x in
                                let percent = (x - 6) / max(1, geometry.size.width - 12) * 100
                                if let closest = usage.nodes.min(by: { abs($0.percent - percent) < abs($1.percent - percent) }) {
                                    select(closest.id)
                                }
                            })
                    }
                    .frame(height: 36)
                }
                if usage.reporting < online {
                    Text("合计计入 \(usage.reporting)/\(online) 台").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            DisclosureArrow()
        }
        .padding(.vertical, 7)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name + " 合计占用 " + Format.percent(usage.percent, digits: 1))
        .accessibilityValue("计入 \(usage.reporting)/\(online) 台" +
            (high.map { (focus == nil ? "，单机最高 " : "，对照节点 ") + top + " " + Format.percent($0.percent, digits: 1) } ?? "") +
            (focus == nil ? "" : "，" + difference(high)))
        .accessibilityHint("点按查看节点用量，上下轻扫逐台对照")
        .accessibilityAdjustableAction { direction in
            let nodes = usage.nodes.sorted { $0.percent < $1.percent }
            guard let last = nodes.indices.last else { return }
            let index = nodes.firstIndex { $0.id == focus?.id } ?? last
            select(nodes[direction == .increment ? min(last, index + 1) : max(0, index - 1)].id)
        }
    }
}

private struct Distribution: View {
    let usage: ResourceUsage
    let focused: String?

    var body: some View {
        Canvas { context, size in
            let width = size.width - 12
            let mid = 13.0
            func position(_ percent: Double) -> CGFloat { 6 + width * min(1, percent / 100) }
            let base = CGRect(x: 6, y: mid - 1, width: width, height: 2)
            context.fill(Path(base), with: .color(.secondary.opacity(0.2)))
            for i in 0...4 {
                let tick = CGRect(x: 5.5 + CGFloat(i) / 4 * width, y: mid - 4, width: 1, height: 8)
                context.fill(Path(tick), with: .color(.secondary.opacity(0.4)))
            }
            // Preserve the measured x coordinate. Only displace the marks
            // vertically; dark overlapping marks indicate dense regions.
            var occupied = [-10.0, -10, -10]
            let ordered = usage.nodes.sorted { $0.percent < $1.percent }
            let same = ordered.first?.percent == ordered.last?.percent
            let chosen = focused ?? usage.busiest?.id
            var selectedPoint: (CGFloat, CGFloat, Color)?
            for node in same ? Array(ordered.prefix(1)) : ordered {
                let x = position(node.percent)
                let track = occupied.firstIndex { x - $0 >= 9 } ?? 0
                occupied[track] = x
                let y = mid + [0.0, -9, 9][track]
                let point = CGRect(x: x - 4, y: y - 4, width: 8, height: 8)
                let tint = node.percent >= 90 ? Color.amber : Color.pulse
                if node.id == chosen || (same && ordered.contains { $0.id == chosen }) {
                    selectedPoint = (x, y, tint)
                    continue
                }
                context.fill(Path(ellipseIn: point), with: .color(tint.opacity(focused == nil ? 0.66 : 0.3)))
            }
            if let (x, y, tint) = selectedPoint {
                let point = CGRect(x: x - 5, y: y - 5, width: 10, height: 10)
                context.stroke(Path(ellipseIn: point), with: .color(.surface), lineWidth: 3)
                context.fill(Path(ellipseIn: point), with: .color(tint))
            }
            if let percent = usage.percent {
                let x = position(percent)
                var marker = Path()
                marker.move(to: CGPoint(x: x, y: 26))
                marker.addLine(to: CGPoint(x: x - 5, y: 34))
                marker.addLine(to: CGPoint(x: x + 5, y: 34))
                marker.closeSubpath()
                context.fill(marker, with: .color(.primary))
            }
        }
        .accessibilityHidden(true)
    }
}
#endif
