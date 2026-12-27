import Foundation

extension Server {
    // An empty key is a real selectable group. nil at the call site means all.
    package var groupKey: String { group == "Default" ? "" : group ?? "" }
}

package struct Cluster: Sendable {
    package let date: Date
    package let billingDay: Date
    package let group: String?
    package let outsideIssues: Int
    package let members: [Server]
    package let online: [Server]
    package let offline: [Server]
    package let attention: [Server]
    package let trafficBase: Int

    package init(_ dashboard: Dashboard, at date: Date, group: String? = nil, ids: Set<String>? = nil) {
        self.date = date
        billingDay = ServicePlan.calendar.startOfDay(for: date)
        self.group = group
        outsideIssues = group.map { key in
            dashboard.servers.filter {
                $0.groupKey != key && (!$0.isOnline(at: date) || $0.metrics.needsAttention)
            }.count
        } ?? 0
        let scoped = group.map { key in dashboard.servers.filter { $0.groupKey == key } } ?? dashboard.servers
        members = ids.map { included in scoped.filter { included.contains($0.id) } } ?? scoped
        online = members.filter { $0.isOnline(at: date) }
        offline = members.filter { !$0.isOnline(at: date) }
        attention = online.filter { $0.metrics.needsAttention }
        // Aggregate raw bytes first. A decimal panel keeps its own unit
        // convention, while a mixed collection uses the app's binary units.
        let reporting = members.lazy.filter {
            $0.plan.showsTraffic && ($0.plan.limit != nil || $0.metrics[.net_rx_monthly] != nil ||
                $0.metrics[.net_tx_monthly] != nil || $0.metrics[.net_rx] != nil || $0.metrics[.net_tx] != nil)
        }
        trafficBase = !reporting.isEmpty && reporting.allSatisfy { $0.plan.trafficBase == 1000 } ? 1000 : 1024
    }

    package func resource(_ metric: Metric) -> ResourceUsage {
        ResourceUsage(metric: metric, servers: online)
    }

    package func transfer(_ metric: Metric) -> Transfer {
        Transfer(metric: metric, servers: online)
    }

    // Directional counters can be absent independently. Keep the reported
    // portion, including each offline machine's last known reading.
    package var monthlyTraffic: (bytes: Double?, complete: Bool) {
        let visible = members.filter { $0.plan.showsTraffic || $0.backend == .nezha }
        let values = visible.flatMap { [$0.metrics[.net_rx_monthly], $0.metrics[.net_tx_monthly]] }
            .compactMap { $0 }
        return (values.isEmpty ? nil : values.reduce(0, +), values.count == visible.count * 2)
    }

    // Nezha's cycle rules do not split traffic by direction. Its cumulative
    // counters are useful on their own, but never add them to period totals.
    package var networkTraffic: (bytes: Double?, complete: Bool, cumulative: Bool) {
        guard !members.isEmpty, members.allSatisfy({ $0.backend == .nezha }) else {
            let period = monthlyTraffic
            return (period.bytes, period.complete, false)
        }
        let counters = members.flatMap { [$0.metrics[.net_rx], $0.metrics[.net_tx]] }.compactMap { $0 }
        return (counters.isEmpty ? nil : counters.reduce(0, +), counters.count == members.count * 2, true)
    }

    package var regions: [(code: String, online: Int, count: Int)] {
        Dictionary(grouping: members, by: { $0.region ?? "" }).map { code, hosts in
            (code: code, online: hosts.count { $0.isOnline(at: date) }, count: hosts.count)
        }.sorted { first, second in
            if first.count == second.count { return first.code < second.code }
            return first.count > second.count
        }
    }

    // An incomplete set of reports can't establish which machine accounts
    // for most of the traffic. A single server or an exact tie isn't news.
    package var mainTransfer: (server: Server, metric: Metric, percent: Double)? {
        guard online.count > 1 else { return nil }
        let flows = [transfer(.download), transfer(.upload)]
        guard let flow = flows.max(by: { ($0.total ?? 0) < ($1.total ?? 0) }),
              flow.nodes.count == online.count, let node = flow.leader,
              let share = flow.share(of: node), share > 50 else { return nil }
        return (node.server, flow.metric, share)
    }

    package func activity(_ metric: Activity) -> Activity.Reading {
        let samples = online.compactMap { server in
            metric.value(server).map { (server: server, value: $0) }
        }
        let peak = samples.max { $0.value < $1.value }
        let total = samples.isEmpty || metric == .wait ? nil : samples.reduce(0) { $0 + $1.value }
        return Activity.Reading(count: samples.count, total: total, peak: peak)
    }
}

package enum Activity: Sendable {
    case io, wait, tcp, udp

    package struct Reading: Sendable {
        package let count: Int
        package let total: Double?
        package let peak: (server: Server, value: Double)?
    }

    package func value(_ server: Server) -> Double? {
        switch self {
        case .io: server.metrics.diskIO?.operations
        case .wait: server.metrics.diskIO?.wait
        case .tcp: server.metrics[.tcp_conn]
        case .udp: server.metrics[.udp_conn]
        }
    }
}

package struct ResourceUsage: Sendable {
    package struct Node: Identifiable, Sendable {
        package var id: String { server.id }
        package let server: Server
        package let percent: Double
        package let capacity: Double?
        package var used: Double? { capacity.map { $0 * percent / 100 } }
        package var free: Double? { capacity.map { $0 * (100 - percent) / 100 } }
    }

    package let metric: Metric
    package let nodes: [Node]
    package let reporting: Int
    package let used: Double
    package let capacity: Double
    package var percent: Double? { capacity > 0 ? used / capacity * 100 : nil }
    package var free: Double? { capacity > 0 ? capacity - used : nil }
    package var busiest: Node? { nodes.max { $0.percent < $1.percent } }

    package var leaders: [Node] {
        guard let high = busiest else { return [] }
        return nodes.filter { ($0.percent * 10).rounded() == (high.percent * 10).rounded() }
    }

    fileprivate init(metric: Metric, servers: [Server]) {
        self.metric = metric
        // Preserve a hot CPU reading without a core count. It belongs in the
        // per-host comparison, but not in the capacity-weighted total.
        nodes = servers.compactMap { server -> Node? in
            guard let value = server.metrics.value(metric) else { return nil }
            let total: Double?
            switch metric {
            case .cpu: total = server.cores
            case .memory: total = server.metrics[.ram_total]
            case .disk: total = server.metrics[.disk_total]
            default: return nil
            }
            return Node(server: server, percent: value,
                        capacity: total.flatMap { $0 > 0 && value <= 100 ? $0 : nil })
        }
        let totals = nodes.compactMap(\.capacity)
        reporting = totals.count
        capacity = totals.reduce(0, +)
        used = nodes.compactMap(\.used).reduce(0, +)
    }
}

package struct Transfer: Sendable {
    package struct Node: Identifiable, Sendable {
        package var id: String { server.id }
        package let server: Server
        package let rate: Double
    }

    package let metric: Metric
    package let nodes: [Node]
    package let total: Double?
    package var leader: Node? {
        guard let total, total > 0 else { return nil }
        return nodes.max { $0.rate < $1.rate }
    }
    package var leaders: [Node] {
        guard let high = leader else { return [] }
        return nodes.filter { $0.rate == high.rate }
    }

    package func share(of node: Node) -> Double? {
        share(rate: node.rate)
    }

    package func share(rate: Double?) -> Double? {
        guard let rate, let total, total > 0 else { return nil }
        return rate / total * 100
    }

    fileprivate init(metric: Metric, servers: [Server]) {
        self.metric = metric
        nodes = servers.compactMap { server in
            server.metrics.value(metric).map { Node(server: server, rate: $0) }
        }
        total = nodes.isEmpty ? nil : nodes.reduce(0) { $0 + $1.rate }
    }
}
