#if os(iOS)
import SwiftUI
import PulseCore

struct ResourceDetail: View {
    let usage: ResourceUsage
    let cluster: Cluster
    let dashboard: Dashboard
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var type
    @State private var order: Order = .used
    @State private var ranks: [String: Int] = [:]

    private enum Order: String {
        case used = "占用最高", free = "剩余最少", io = "读写最多", wait = "等待最长"
    }

    private var isDisk: Bool { usage.metric == .disk }
    private var stacked: Bool { type >= .xxLarge }
    private var layout: AnyLayout {
        stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) : AnyLayout(HStackLayout(spacing: 8))
    }

    private func amount(_ value: Double?) -> String {
        guard let value else { return "—" }
        if usage.metric == .cpu { return Format.decimal(value) + " 核" }
        return Format.bytes(value * 1_048_576)
    }

    private func sortNodes() {
        let current = monitor.dashboard.map {
            Cluster($0, at: monitor.lastContact ?? cluster.date, group: cluster.group)
        } ?? cluster
        let nodes = current.resource(usage.metric).nodes
        let values = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        func rank(_ server: Server) -> Double {
            let value: Double? = switch order {
            case .used: values[server.id]?.percent
            case .free: values[server.id]?.free.map { -$0 }
            case .io: Activity.io.value(server)
            case .wait: Activity.wait.value(server)
            }
            return value ?? -.infinity
        }
        let sorted = current.online.sorted { rank($0) > rank($1) }
        ranks = Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1.id, $0) })
    }

    var body: some View {
        let name = usage.metric.title(in: dashboard)
        let values = Dictionary(uniqueKeysWithValues: usage.nodes.map { ($0.id, $0) })
        let rows = cluster.online.sorted { (ranks[$0.id] ?? .max) < (ranks[$1.id] ?? .max) }
        return List {
            if monitor.problem != nil { SyncNotice() }
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text("合计占用").font(.subheadline).foregroundStyle(.secondary)
                    LiveNumber(Format.percent(usage.percent, digits: 1))
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    if let percent = usage.percent {
                        Meter(percent: percent, color: percent >= 90 ? .amber : .pulse)
                    }
                    layout {
                        Text("总计 " + amount(usage.capacity > 0 ? usage.capacity : nil))
                        if !stacked { Spacer(minLength: 0) }
                        Text("剩余 " + amount(usage.free))
                    }
                    .font(.subheadline).monospacedDigit()
                    if isDisk { diskSummary }
                }
                .padding(.vertical, 6)
            } footer: {
                Text(coverage)
            }
            Section {
                ForEach(rows) { server in
                    NavigationLink(value: server.id) {
                        row(server, node: values[server.id])
                    }
                    .accessibilityIdentifier("usage-" + server.id)
                }
            } header: {
                HStack {
                    if !type.isAccessibilitySize { Text("节点").font(.headline).foregroundStyle(.primary) }
                    Spacer()
                    Menu {
                        Picker("排序", selection: $order) {
                            Text("占用率从高到低").tag(Order.used)
                            Text("剩余量从少到多").tag(Order.free)
                            if isDisk {
                                Text(Order.io.rawValue).tag(Order.io)
                                Text(Order.wait.rawValue).tag(Order.wait)
                            }
                        }
                    } label: {
                        Label(order.rawValue, systemImage: "arrow.up.arrow.down")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("usageOrder")
                }
                .textCase(nil)
            }
        }
        .navigationTitle(name + "用量")
        .navigationSubtitle(cluster.group == nil ? "" : cluster.scopeTitle)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: order) { sortNodes() }
        .onChange(of: cluster.online.map(\.id), initial: true) { sortNodes() }
        .refreshable { await monitor.refresh(); sortNodes() }
    }

    private var coverage: String {
        var text = cluster.note + "。" + (usage.metric == .cpu ? "按核数加权，剩余核数为估算值。" : "按容量加权。")
        let n = cluster.online.count
        if usage.reporting < n { text += "合计计入 \(usage.reporting)/\(n) 台。" }
        if isDisk {
            let io = cluster.activity(.io).count, wait = cluster.activity(.wait).count
            if io < n || wait < n {
                text += io == wait ? "读写和等待各计入 \(io)/\(n) 台。" : "读写计入 \(io) 台，等待计入 \(wait) 台。"
            }
        }
        return text
    }

    @ViewBuilder private var diskSummary: some View {
        Divider()
        VStack(alignment: .leading, spacing: 5) {
            if let peak = cluster.activity(.wait).peak, peak.value > 0 {
                if stacked {
                    Text(peak.server.name + " 等待最长").font(.subheadline.weight(.medium))
                    Text(Activity.wait.formatted(peak.value)).font(.headline)
                } else {
                    Text(peak.server.name + " 等待最长 · " + Activity.wait.formatted(peak.value))
                        .font(.subheadline.weight(.semibold))
                }
            }
            Text((stacked ? "合计读写\n" : "合计读写 ") + Activity.io.formatted(cluster.activity(.io).total))
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("disk-summary")
    }

    private func row(_ server: Server, node: ResourceUsage.Node?) -> some View {
        let high = (node?.percent ?? 0) >= 90
        return VStack(alignment: .leading, spacing: 9) {
            layout {
                Text(server.name).font(.headline)
                if !stacked { Spacer(minLength: 0) }
                LiveNumber(node == nil ? "无记录" : Format.percent(node?.percent, digits: 1))
                    .font(.system(.headline, design: .rounded, weight: .semibold))
                    .foregroundStyle(high ? Color.amber : Color.primary)
                    .fixedSize(horizontal: !stacked, vertical: true)
            }
            if let node {
                Meter(percent: node.percent, color: high ? .amber : .pulse)
                if node.capacity != nil {
                    layout {
                        if stacked {
                            Text("已用 " + amount(node.used))
                            Text("总计 " + amount(node.capacity))
                        } else {
                            Text(amount(node.used) + " / " + amount(node.capacity))
                        }
                        if !stacked { Spacer(minLength: 0) }
                        Text("剩余 " + amount(node.free)).fontWeight(order == .free ? .semibold : .regular)
                    }
                    .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if isDisk {
                layout {
                    Text((type.isAccessibilitySize ? "读写\n" : "读写 ") + Activity.io.formatted(Activity.io.value(server)))
                        .fontWeight(order == .io ? .semibold : .regular)
                    if !stacked { Spacer(minLength: 0) }
                    Text((type.isAccessibilitySize ? "等待\n" : "等待 ") + Activity.wait.formatted(Activity.wait.value(server)))
                        .fontWeight(order == .wait ? .semibold : .regular)
                }
                .font(.subheadline).monospacedDigit()
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}
#endif
