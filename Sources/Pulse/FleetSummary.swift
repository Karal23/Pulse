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

struct PlanTotals: View {
    let cluster: Cluster
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let plans = PlanSummary(cluster)
        let stacked = type >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return VStack(alignment: .leading, spacing: 12) {
            if let left = plans.remaining {
                layout {
                    fact("计量已用", Format.bytes(plans.used))
                    fact("剩余流量", Format.bytes(left))
                    fact(plans.limited == plans.measured ? "总限额" : "计入限额", Format.bytes(plans.capacity))
                }
                Meter(percent: (1 - left / plans.capacity) * 100)
                let coverage = plans.measured == plans.limited ? "\(plans.measured) 台有限额" : "统计了 \(plans.measured)/\(plans.limited) 台限额"
                Text(coverage + (plans.over > 0 ? " · \(plans.over) 台超额" : ""))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if plans.dated > 0 {
                if plans.limited > 0 && plans.remaining == nil {
                    Text("已设置流量限额，缺少用量读数").font(.footnote).foregroundStyle(.secondary)
                }
                if plans.limited > 0 { Divider() }
                layout {
                    fact("7 天内到期", "\(plans.expiring) 台")
                    fact("已过期", "\(plans.expired) 台")
                    fact("未设日期", "\(cluster.members.count - plans.dated) 台")
                }
            }
            if plans.dated == 0 && plans.remaining == nil {
                Text(plans.limited > 0 ? "缺少流量读数" : "未设置限额和到期日")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planTotals")
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.footnote).foregroundStyle(.secondary)
            Text(value).monospacedDigit().font(.headline)
                .lineLimit(1).minimumScaleFactor(0.74)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct NetworkTotals: View {
    let cluster: Cluster
    let wholeScope: Bool
    @Binding var path: NavigationPath
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let total = cluster.monthlyTraffic
        return VStack(alignment: .leading, spacing: 9) {
            rate(.upload)
            if wholeScope && monitor.traffic.domain != nil {
                TrafficRibbon(traffic: monitor.traffic)
            }
            rate(.download)
            if let leader = cluster.mainTransfer {
                Divider()
                Button { path.append(leader.server.id) } label: {
                    HStack(spacing: 4) {
                        Text(leader.server.name).fontWeight(.medium)
                        Text(leader.metric == .upload ? "上传占比" : "下载占比").foregroundStyle(.secondary)
                        Spacer()
                        Text(Format.share(leader.percent)).fontWeight(.semibold).foregroundStyle(leader.metric.tint)
                        DisclosureArrow()
                    }
                    .font(.subheadline).frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(ReadingPress(tint: .pulse)).accessibilityIdentifier("flowInsight")
            }
            if let amount = total.bytes {
                Divider()
                LabeledContent(total.complete ? "本月收发" : "本月收发（部分）", value: Format.bytes(amount))
                    .font(.subheadline).monospacedDigit()
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("traffic")
    }

    private func rate(_ key: Metric) -> some View {
        let flow = cluster.transfer(key)
        let up = key == .upload
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                      : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            Label(up ? "上传" : "下载", systemImage: up ? "arrow.up" : "arrow.down")
                .font(.subheadline.weight(.semibold)).foregroundStyle(key.tint)
            LiveNumber(Format.metric(key, flow.total)).font(.headline)
            if type < .xxLarge { Spacer(minLength: 0) }
            if wholeScope, let peak = monitor.traffic.trend(key).peak {
                Text("60 秒峰值 " + Format.metric(key, peak.value)).foregroundStyle(.secondary)
                    .font(.footnote).monospacedDigit()
            }
        }
    }
}
#endif
