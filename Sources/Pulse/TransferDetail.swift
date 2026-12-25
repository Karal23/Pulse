#if os(iOS)
import SwiftUI
import PulseCore

struct TransferDetail: View {
    let cluster: Cluster
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var type
    @State private var order: Order
    @State private var ranks = [String: Int]()

    private enum Order: String, CaseIterable {
        case download = "下载占比", upload = "上传占比", tcp = "TCP 连接", udp = "UDP 连接"

        func value(_ server: Server) -> Double? {
            switch self {
            case .download: server.metrics.value(.download)
            case .upload: server.metrics.value(.upload)
            case .tcp: Activity.tcp.value(server)
            case .udp: Activity.udp.value(server)
            }
        }
    }

    init(cluster: Cluster) {
        self.cluster = cluster
        let upload = cluster.transfer(.upload).total ?? 0
        let download = cluster.transfer(.download).total ?? 0
        _order = State(initialValue: upload > download ? .upload : .download)
    }

    private var stacked: Bool { type >= .xxLarge }

    var body: some View {
        let upload = cluster.transfer(.upload)
        let download = cluster.transfer(.download)
        let rows = cluster.online.sorted { (ranks[$0.id] ?? .max) < (ranks[$1.id] ?? .max) }
        return List {
            if monitor.problem != nil { SyncNotice() }
            Section {
                graph
            } footer: {
                Text(coverage(upload, download))
            }
            Section {
                ForEach(rows) { server in
                    NavigationLink(value: server.id) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(server.name).font(.headline)
                            direction(server, transfer: upload)
                            direction(server, transfer: download)
                            connections(Activity.tcp.value(server), Activity.udp.value(server))
                        }
                        .padding(.vertical, 5)
                        .accessibilityElement(children: .combine)
                    }
                    .accessibilityIdentifier("network-" + server.id)
                }
            } header: {
                HStack {
                    if !type.isAccessibilitySize { Text("节点").font(.headline).foregroundStyle(.primary) }
                    Spacer()
                    Menu {
                        Picker("从高到低", selection: $order) {
                            ForEach(Order.allCases, id: \.self) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                    } label: {
                        Label(order.rawValue, systemImage: "arrow.up.arrow.down").frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("networkOrder")
                }
                .textCase(nil)
            }
            Section {
                reported(.net_rx_monthly, name: "下载")
                reported(.net_tx_monthly, name: "上传")
            } header: {
                Text("月流量读数")
            } footer: {
                Text("按节点上报值相加，含离线节点的最后读数。各节点的统计周期可能不同。")
            }
        }
        .navigationTitle("网络吞吐")
        .navigationSubtitle(cluster.group == nil ? "" : cluster.scopeTitle)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: order) { sort() }
        .onChange(of: cluster.online.map(\.id), initial: true) { sort() }
        .refreshable { await monitor.refresh(); sort() }
    }

    private func sort() {
        let current = monitor.dashboard.map {
            Cluster($0, at: monitor.lastContact ?? cluster.date, group: cluster.group)
        } ?? cluster
        let sorted = current.online.sorted { (order.value($0) ?? -1) > (order.value($1) ?? -1) }
        ranks = Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1.id, $0) })
    }

    private func coverage(_ upload: Transfer, _ download: Transfer) -> String {
        var note = cluster.note + "。最近 60 秒，上下行共用量程。"
        if monitor.traffic.contributorsChanged { note += "计入节点有变化，曲线已断开。" }
        let counts = [("上传", upload.nodes.count), ("下载", download.nodes.count),
                      ("TCP", cluster.activity(.tcp).count), ("UDP", cluster.activity(.udp).count)]
        let missing = counts.filter { $0.1 < cluster.online.count }.map { "\($0.0)计入 \($0.1) 台" }
        return note + (missing.isEmpty ? "" : missing.joined(separator: "，") + "。")
    }

    private var graph: some View {
        let traffic = monitor.traffic
        let upload = traffic.trend(.upload)
        let download = traffic.trend(.download)
        return VStack(alignment: .leading, spacing: 7) {
            total(.upload, peak: upload.peak)
            if max(upload.points.count, download.points.count) > 1 {
                TrafficRibbon(traffic: traffic)
            } else if !cluster.online.isEmpty {
                Text("收到下一次上报后显示曲线")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            total(.download, peak: download.peak)
            Divider().padding(.vertical, 4)
            connections(cluster.activity(.tcp).total, cluster.activity(.udp).total, totals: true)
        }
        .padding(.vertical, 8)
    }

    private func total(_ metric: Metric, peak: Trend.Point?) -> some View {
        let stacked = type >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 4))
        return layout {
            Label(metric == .upload ? "上传" : "下载", systemImage: metric == .upload ? "arrow.up" : "arrow.down")
                .labelStyle(.titleAndIcon).foregroundStyle(metric.tint).font(.subheadline.weight(.semibold))
            LiveNumber(Format.metric(metric, monitor.traffic.rate(metric)))
                .font(.system(.headline, design: .rounded, weight: .semibold))
            if !stacked { Spacer(minLength: 4) }
            if let peak {
                Text("峰值 " + Format.metric(metric, peak.value))
                    .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func connections(_ tcp: Double?, _ udp: Double?, totals: Bool = false) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(spacing: 20))
        return layout {
            if totals { Text("连接数").fontWeight(.medium) }
            Text("TCP " + Activity.tcp.formatted(tcp))
                .fontWeight(order == .tcp && !totals ? .semibold : .regular)
            Text("UDP " + Activity.udp.formatted(udp))
                .fontWeight(order == .udp && !totals ? .semibold : .regular)
        }
        .foregroundStyle(totals || order == .tcp || order == .udp ? Color.primary : .secondary)
        .font(totals ? .subheadline : .footnote)
        .monospacedDigit()
    }

    private func direction(_ server: Server, transfer: Transfer) -> some View {
        let metric = transfer.metric
        let rate = server.metrics.value(metric)
        let share = transfer.share(rate: rate)
        let up = metric == .upload
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                             : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(spacing: 5) {
                Image(systemName: up ? "arrow.up" : "arrow.down")
                    .font(.footnote.bold()).foregroundStyle(metric.tint)
                    .accessibilityLabel(up ? "上传" : "下载")
                Text(rate == nil ? "无记录" : Format.metric(metric, rate))
            }
            .frame(width: stacked ? nil : 110, alignment: .leading)
            if let share {
                Meter(percent: share, color: metric.tint)
            } else if !stacked {
                Spacer(minLength: 0)
            }
            Text(Format.percent(share, digits: 1))
                .fontWeight(order == (up ? .upload : .download) ? .semibold : .regular)
                .frame(minWidth: stacked ? nil : 60, alignment: .trailing)
        }
        .monospacedDigit().font(.subheadline)
    }

    private func reported(_ field: Measurements.Field, name: String) -> some View {
        let seen = cluster.members.compactMap { $0.metrics[field] }
        return LabeledContent {
            Text(seen.isEmpty ? "—" : Format.bytes(seen.reduce(0, +))).monospacedDigit()
        } label: {
            Text(name)
            Text("\(seen.count)/\(cluster.members.count) 台")
        }
    }
}

// The chart moves the observed time interval, never the measurements.
private struct TrafficRibbon: View {
    let traffic: Traffic
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let up = traffic.trend(.upload)
        let down = traffic.trend(.download)
        let maximum = max(1, up.peak?.value ?? 0, down.peak?.value ?? 0)
        ZStack {
            Divider()
            if let end = traffic.domain?.upperBound {
                ShiftedPlot(up: up, down: down, end: end.timeIntervalSinceReferenceDate, maximum: maximum)
                    .animation(reduced ? nil : .smooth(duration: 0.45), value: end)
            }
        }
        .frame(height: 124)
        .contentShape(.rect)
        .clipped()
    }

    private struct ShiftedPlot: View, Animatable {
        let up: Trend
        let down: Trend
        var end: Double
        var maximum: Double
        nonisolated var animatableData: AnimatablePair<Double, Double> {
            get { AnimatablePair(end, maximum) }
            set { (end, maximum) = (newValue.first, newValue.second) }
        }

        var body: some View {
            let now = Date(timeIntervalSinceReferenceDate: end)
            let domain = now.addingTimeInterval(-60)...now
            VStack(spacing: 0) {
                MiniTrend(trend: up, color: Metric.upload.tint, timeRange: domain, scale: 0...max(1, maximum), grid: true)
                MiniTrend(trend: down, color: Metric.download.tint, timeRange: domain, scale: 0...max(1, maximum), grid: true, flipped: true)
            }
        }
    }
}

#endif
