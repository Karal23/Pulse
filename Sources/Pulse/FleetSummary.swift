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

struct DisclosureArrow: View {
    var body: some View {
        Image(systemName: "chevron.forward")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}

struct ResourceDestination: Hashable {
    let metric: Metric
    let members: Set<String>
}

struct ResourceTotals: View {
    let cluster: Cluster
    let dashboard: Dashboard
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let stacked = type >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 15)) :
            AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return layout {
            ForEach(Metric.resources, id: \.self) { key in
                let usage = cluster.resource(key)
                let value = Format.percent(usage.percent, digits: 1)
                let title = key.title(in: dashboard)
                Button {
                    path.append(ResourceDestination(metric: key, members: Set(cluster.members.map(\.id))))
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 5) {
                            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                            DisclosureArrow()
                        }
                        LiveNumber(value).font(.system(.title2, design: .rounded, weight: .bold))
                        Meter(percent: usage.percent ?? 0)
                        Text(capacity(key, usage)).font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(stacked ? nil : 1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .accessibilityLabel(title + " 合计占用 " + value)
                .accessibilityValue(capacity(key, usage) + "，计入 \(usage.reporting) 台")
                .accessibilityIdentifier("capacity-" + title)
            }
        }
        .buttonStyle(ReadingPress(tint: .pulse))
        .padding(.vertical, 6)
    }

    @Binding var path: NavigationPath

    private func capacity(_ key: Metric, _ usage: ResourceUsage) -> String {
        guard usage.capacity > 0 else { return "未上报" }
        let size = key == .cpu ? Format.decimal(usage.capacity) + " 核" : Format.bytes(usage.capacity * 1048576)
        return "共 " + size
    }
}

// Keep related readings on the same line whenever both fit at the user's text size.
struct ComparisonLine<Leading: View, Trailing: View>: View {
    let leading: Leading
    let trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                leading.fixedSize()
                Spacer(minLength: 0)
                trailing.fixedSize()
            }
            VStack(alignment: .leading, spacing: 5) {
                leading
                trailing
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ComparisonHeader: View {
    @Environment(\.pulseTheme) private var theme
    let section: ComparisonSection
    let symbol: String
    let detail: String?
    var title: String?

    var body: some View {
        let heading = HStack(spacing: 9) {
            Image(systemName: symbol).foregroundStyle(.tint)
                .frame(minWidth: 22).accessibilityHidden(true)
            Text(title ?? section.rawValue).marked(theme.design.skin, color: 1)
        }
        .font(theme.letter(.headline, size: 20, relativeTo: .headline))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("table-" + section.prefix)
        if let detail {
            let note = Text(detail).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                .accessibilityIdentifier("summary-" + section.prefix)
            ComparisonLine(leading: heading, trailing: note)
        } else {
            heading
        }
    }
}

struct PlanTotals: View {
    let cluster: Cluster
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let plans = PlanSummary(cluster)
        let stacked = type >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        ComparisonHeader(section: .plans, symbol: cluster.planColumns.contains(.expiry) ? "calendar" : "chart.pie",
                         detail: coverage(plans), title: cluster.planHeading)
        VStack(alignment: .leading, spacing: 12) {
            if let left = plans.remaining {
                layout {
                    fact("计量已用", Format.bytes(plans.used, base: cluster.trafficBase))
                    fact("剩余流量", Format.bytes(left, base: cluster.trafficBase))
                    fact(plans.limited == plans.measured ? "总限额" : "计入限额", Format.bytes(plans.capacity, base: cluster.trafficBase))
                }
                Meter(percent: (1 - left / plans.capacity) * 100)
            } else if plans.limited > 0 {
                Text("缺少流量读数").font(.subheadline).foregroundStyle(.secondary)
            }
            if plans.dated > 0 {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { deadlines(plans, vertical: false) }
                    VStack(spacing: 6) { deadlines(plans, vertical: true) }
                }
            } else if plans.limited == 0, let plan = cluster.members.first?.plan {
                Text(!plan.showsExpiry ? "未设置流量限额" : !plan.showsTraffic ? "未设置到期日" : "未设置限额和到期日")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planTotals")
    }

    private func coverage(_ plans: PlanSummary) -> String? {
        guard plans.limited > 0 else { return nil }
        let count = plans.measured == plans.limited ? "\(plans.limited) 台有限额" : "已统计 \(plans.measured)/\(plans.limited) 台限额"
        return count + (plans.over > 0 ? " · \(plans.over) 台超额" : "")
    }

    @ViewBuilder private func deadlines(_ plans: PlanSummary, vertical: Bool) -> some View {
        deadline("7 天内到期", plans.expiring, color: .amber, vertical: vertical)
        if !vertical { Spacer(minLength: 0) }
        deadline("已过期", plans.expired, color: .alertRed, vertical: vertical)
        if !vertical { Spacer(minLength: 0) }
        deadline("未设日期", cluster.members.count - plans.dated, color: .primary, vertical: vertical)
    }

    private func deadline(_ title: String, _ count: Int, color: Color, vertical: Bool) -> some View {
        HStack(spacing: 5) {
            Text(title).foregroundStyle(.secondary)
            if vertical { Spacer(minLength: 4) }
            Text("\(count) 台").monospacedDigit().fontWeight(.semibold)
                .foregroundStyle(count == 0 ? Color.secondary : color)
        }
        .font(.footnote)
        .fixedSize(horizontal: !vertical, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func fact(_ label: String, _ value: String) -> some View {
        let caption = Text(label).font(.footnote).foregroundStyle(.secondary)
        let number = Text(value).monospacedDigit().font(.system(.title3, design: .rounded, weight: .semibold))
        if type >= .xxLarge {
            ComparisonLine(leading: caption, trailing: number.lineLimit(1).minimumScaleFactor(0.8))
        } else {
            VStack(alignment: .leading, spacing: 3) {
                caption
                number.lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct NetworkTotals: View {
    let cluster: Cluster
    let wholeScope: Bool
    @Binding var path: NavigationPath
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let total = cluster.networkTraffic
        let detail = total.bytes.map {
            (total.cumulative ? "累计" : cluster.trafficPeriod) +
                (total.complete ? "收发 " : "收发（部分）") + Format.bytes($0, base: cluster.trafficBase)
        }
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                      : AnyLayout(HStackLayout(alignment: .top, spacing: 20))
        let traffic = monitor.traffic
        let down = traffic.trend(.download)
        let up = traffic.trend(.upload)
        let scale = max(1, down.peak?.value ?? 0, up.peak?.value ?? 0)
        ComparisonHeader(section: .network, symbol: "arrow.up.arrow.down", detail: detail)
        VStack(alignment: .leading, spacing: 6) {
            layout {
                rate(.download, trend: down, maximum: scale)
                rate(.upload, trend: up, maximum: scale)
            }
            if let leader = cluster.mainTransfer {
                Button { path.append(leader.server.id) } label: {
                    HStack(spacing: 6) {
                        Text(leader.server.name).fontWeight(.medium).lineLimit(type.isAccessibilitySize ? nil : 2)
                        Spacer(minLength: 0)
                        Text(leader.metric == .upload ? "上传占比" : "下载占比").foregroundStyle(.secondary)
                        Text(Format.share(leader.percent)).fontWeight(.semibold).foregroundStyle(leader.metric.tint)
                        DisclosureArrow()
                    }
                    .font(.subheadline).frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(ReadingPress(tint: .pulse)).accessibilityIdentifier("flowInsight")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("traffic")
    }

    private func rate(_ key: Metric, trend: Trend, maximum: Double) -> some View {
        let up = key == .upload
        let value = Format.metric(key, cluster.transfer(key).total)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: up ? "arrow.up" : "arrow.down")
                    .fontWeight(.semibold)
                    .accessibilityHidden(true)
                Text(up ? "上传" : "下载").fontWeight(.medium)
            }
            .font(.subheadline).foregroundStyle(key.tint)
            LiveNumber(value).font(.system(.title3, design: .rounded, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.78)
            if wholeScope, !trend.points.isEmpty, let end = monitor.traffic.domain?.upperBound {
                TrafficRibbon(trend: trend, metric: key, end: end, maximum: maximum)
                if let peak = trend.peak {
                    Text("60 秒峰值 " + Format.metric(key, peak.value))
                        .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                        .lineLimit(type.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.8)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(up ? "total-upload" : "total-download")
    }
}
#endif
