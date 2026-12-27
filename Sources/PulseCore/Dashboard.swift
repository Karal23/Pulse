import Foundation

package struct Server: Decodable, Identifiable, Equatable, Sendable {
    package fileprivate(set) var id: String
    package let name: String
    package fileprivate(set) var group: String?
    package fileprivate(set) var source: URL?
    package fileprivate(set) var sourceID: String?
    package fileprivate(set) var sourceGroup: String?
    package private(set) var backend: PanelKind = .cf
    package private(set) var publicNote: String?
    package private(set) var virtualization: String?
    package private(set) var isHidden: Bool?
    package private(set) var historyDays: Int?
    package private(set) var todayReceived: Double?
    package private(set) var todaySent: Double?
    package private(set) var physicalCores: Double?
    package private(set) var devices: [GPUDevice]?
    package private(set) var sensors: [TemperatureSensor]?
    package private(set) var trafficCycle: TrafficCycle?
    private var reportedOnline: Bool?
    private var labels: [Probe: String]?
    package private(set) var region: String?
    package let os: String?
    package let arch: String?
    package let cpuModel: String?
    package let agentVersion: String?
    package let kernel: String?
    package let tags: String?
    package let ipv4: Bool?
    package let ipv6: Bool?
    package let networkInterface: String?
    package let connectionMode: String?
    package let pingMode: String?
    package let collectionInterval: Double?
    package let reportInterval: Double?
    package let socketInterval: Double?
    package fileprivate(set) var plan: ServicePlan
    package var cores: Double? { metrics[.cpu_cores] }
    package private(set) var bootedAt: Date?
    package private(set) var latency: [LatencyPoint]
    package private(set) var packetLoss: [LossPoint]
    package private(set) var lastUpdated: Date?
    package private(set) var metrics: Measurements

    init(backend: PanelKind, id: String, name: String, group: String?, region: String?,
         os: String?, arch: String?, cpu: String?, version: String?, kernel: String?, tags: String?,
         virtualization: String?, publicNote: String?, hidden: Bool?, plan: ServicePlan,
         metrics: Measurements, online: Bool, lastUpdated: Date?, uptime: Double?,
         interface: String? = nil, interval: Double? = nil, historyDays: Int? = nil,
         todayReceived: Double? = nil, todaySent: Double? = nil, physicalCores: Double? = nil,
         devices: [GPUDevice]? = nil, sensors: [TemperatureSensor]? = nil) {
        self.backend = backend
        self.id = id
        self.name = name.isEmpty ? id : name
        self.group = group?.nonEmpty
        self.region = region?.nonEmpty?.uppercased()
        self.os = os?.nonEmpty
        self.arch = arch?.nonEmpty
        self.cpuModel = cpu?.nonEmpty
        self.agentVersion = version?.nonEmpty
        self.kernel = kernel?.nonEmpty
        self.tags = tags?.nonEmpty
        self.virtualization = virtualization?.nonEmpty
        self.publicNote = publicNote?.nonEmpty
        self.isHidden = hidden
        self.plan = plan
        self.metrics = metrics
        self.reportedOnline = online
        self.lastUpdated = lastUpdated
        self.historyDays = historyDays
        self.todayReceived = todayReceived
        self.todaySent = todaySent
        self.physicalCores = physicalCores.flatMap { $0 > 0 ? $0 : nil }
        self.devices = devices
        self.sensors = sensors
        self.networkInterface = interface?.nonEmpty
        self.reportInterval = interval
        ipv4 = nil
        ipv6 = nil
        connectionMode = nil
        pingMode = nil
        collectionInterval = nil
        socketInterval = nil
        latency = []
        packetLoss = []
        if let uptime, uptime > 0 { bootedAt = lastUpdated?.addingTimeInterval(-uptime) }
    }

    package init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        guard let id = fields.string("id") else { throw PanelError.invalidData }
        self.id = id
        name = fields.string("name") ?? id
        group = fields.string("server_group")
        region = fields.string("region")?.uppercased()
        os = fields.string("os")
        arch = fields.string("arch")
        cpuModel = fields.string("cpu_info")
        agentVersion = fields.string("agent_version")
        kernel = fields.string("kernel_version")
        tags = fields.string("tags")
        ipv4 = fields.flag("ip_v4")
        ipv6 = fields.flag("ip_v6")
        networkInterface = fields.string("interface")
        connectionMode = fields.string("connection_mode")
        pingMode = fields.string("ping_mode")
        collectionInterval = fields.number("collect_interval")
        reportInterval = fields.number("report_interval")
        socketInterval = fields.number("wss_report_interval")
        plan = ServicePlan(fields)
        bootedAt = fields.date("boot_time")
        lastUpdated = fields.date("last_updated")
        metrics = try Measurements(from: decoder)
        latency = try fields.decodeIfPresent([LatencyPoint].self, forKey: Key("ping"))?
            .sorted { $0.date < $1.date } ?? []
        packetLoss = try fields.decodeIfPresent([LossPoint].self, forKey: Key("loss"))?
            .sorted { $0.date < $1.date } ?? []
    }

    package func isOnline(at now: Date) -> Bool {
        if let reportedOnline { return reportedOnline }
        guard let lastUpdated else { return false }
        return now.timeIntervalSince(lastUpdated) < 300
    }

    func withRetention(_ days: Int?) -> Server {
        var copy = self
        copy.historyDays = days
        return copy
    }

    package func name(for probe: Probe, on dashboard: Dashboard) -> String {
        labels?[probe] ?? dashboard.name(for: probe)
    }

    fileprivate mutating func locate(in panel: Panel, index: Int, title: String, names: [Probe: String]) {
        source = panel.url
        sourceID = id
        id = "\(index):" + id
        sourceGroup = group
        group = title
        labels = names
    }

    mutating func updateStatus(_ status: KomariStatus?) {
        reportedOnline = status?.online ?? false
        guard let status, let date = status.date, lastUpdated.map({ $0 <= date }) ?? true else { return }
        lastUpdated = date
        devices = status.devices
        trafficCycle = status.cycle
        var next = status.readings(cores: cores, graphics: metrics.graphics)
        next.useCapacities(from: metrics)
        metrics = next
        if let uptime = status.uptime, uptime > 0 { bootedAt = date.addingTimeInterval(-uptime) }
    }

    mutating func applyLines(_ lines: ProbeHistory) {
        latency = lines.latency
        packetLoss = lines.loss
        if backend == .monitor || backend == .nezha { metrics.replaceProbes(lines.latest) }
    }

    mutating func configureNezha(group: String?, rule: Nezha.Rule?) {
        self.group = group ?? self.group
        plan.applyNezhaRule(limit: rule?.max, used: rule?.used)
        trafficCycle = rule?.cycle
    }

    fileprivate mutating func keepNezhaMetadata(from previous: Server) {
        group = previous.group
        plan = previous.plan
        trafficCycle = previous.trafficCycle
        publicNote = previous.publicNote
        isHidden = previous.isHidden
        if region == nil { region = previous.region }
    }

    mutating func apply(_ sample: Sample) {
        guard lastUpdated == nil || sample.date >= lastUpdated! else { return }
        lastUpdated = sample.date
        metrics.merge(sample.metrics)
    }

    mutating func keepNewerReadings(from previous: Server) {
        if let time = previous.lastUpdated, lastUpdated.map({ $0 < time }) ?? true {
            if backend == .cf { metrics.keepNewerReadings(from: previous.metrics) }
            else if reportedOnline == true {
                metrics = previous.metrics
                bootedAt = previous.bootedAt
                devices = previous.devices
                trafficCycle = previous.trafficCycle
            } else { return }
            lastUpdated = time
        }
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

package struct LatencyPoint: Decodable, Equatable, Sendable {
    package let date: Date
    package let values: [Probe: Double]

    init(date: Date, values: [Probe: Double]) { self.date = date; self.values = values }

    package init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        guard let date = fields.date("ts") else { throw PanelError.invalidData }
        self.date = date
        var readings: [Probe: Double] = [:]
        for probe in Probe.allCases {
            if let ping = fields.number(probe.rawValue), ping > 0 { readings[probe] = ping }
        }
        values = readings
    }
}

// A zero in the loss window is a real measurement. The same value in the ping
// window is unavailable, including when the entire sample was lost.
package struct LossPoint: Decodable, Equatable, Sendable {
    package let date: Date
    package let values: [Probe: Double]

    init(date: Date, values: [Probe: Double]) { self.date = date; self.values = values }

    package init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        guard let date = fields.date("ts") else { throw PanelError.invalidData }
        self.date = date
        var readings: [Probe: Double] = [:]
        for probe in Probe.allCases {
            if let loss = fields.number(probe.rawValue), loss <= 100 { readings[probe] = loss }
        }
        values = readings
    }
}

package struct Report: Decodable, Sendable {
    let serverId: String
    let samples: [Sample]
}

package struct Dashboard: Decodable, Sendable {
    package private(set) var servers: [Server]
    package let window: ProbeWindow
    package private(set) var groups: [String]
    package private(set) var nezhaV1 = false
    package let probeNames: [Probe: String]
    private let positions: [String: Int]

    private enum CodingKeys: CodingKey { case servers, latestReportUpdates, sysConfig }

    init(servers hosts: [Server], window: ProbeWindow = ProbeWindow(hours: 1, points: 60),
         names: [Probe: String] = [:], nezhaV1: Bool = false) throws {
        var positions: [String: Int] = [:]
        for (index, host) in hosts.enumerated() {
            guard positions.updateValue(index, forKey: host.id) == nil else { throw PanelError.invalidData }
        }
        self.positions = positions
        self.nezhaV1 = nezhaV1
        servers = hosts
        groups = Set(hosts.map(\.groupKey)).sorted()
        self.window = window
        probeNames = names
    }

    package init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        var hosts = try fields.decode([Server].self, forKey: .servers)
        let config = try? fields.nestedContainer(keyedBy: Key.self, forKey: .sysConfig)
        if let config {
            for index in hosts.indices { hosts[index].plan.applyVisibility(config) }
        }
        let window = (try? config?.decode(ProbeWindow.self, forKey: Key("latency_window"))) ?? ProbeWindow()
        let names = Dictionary(uniqueKeysWithValues: Probe.allCases.map {
            ($0, config?.string($0.nameKey) ?? $0.defaultName)
        })
        try self.init(servers: hosts, window: window, names: names)
        if let reports = try fields.decodeIfPresent([Report].self, forKey: .latestReportUpdates) {
            apply(reports)
        }
    }

    package static func combined(_ panels: [Panel], dashboards: [URL: Dashboard]) throws -> Dashboard {
        var hosts: [Server] = []
        let counts = Dictionary(grouping: panels, by: \.title)
        // A repeated alias falls back to its address. Reserve all addresses
        // so another alias cannot merge two scopes, even during a partial load.
        let addresses = Set(panels.map(\.addressLabel))
        for (index, panel) in panels.enumerated() {
            guard let dashboard = dashboards[panel.url] else { continue }
            let title = counts[panel.title]?.count == 1 && !addresses.contains(panel.title)
                ? panel.title : panel.addressLabel
            for var host in dashboard.servers {
                host.locate(in: panel, index: index, title: title, names: dashboard.probeNames)
                hosts.append(host)
            }
        }
        return try Dashboard(servers: hosts)
    }

    package mutating func applyLines(_ lines: ProbeHistory, id: String) {
        guard let index = positions[id] else { return }
        servers[index].applyLines(lines)
    }

    package mutating func clearLines(id: String) {
        guard let index = positions[id], servers[index].backend != .cf else { return }
        servers[index].applyLines(ProbeHistory(buckets: [:], totalLoss: [:]))
    }

    mutating func applyKomari(_ statuses: [String: KomariStatus]) {
        for index in servers.indices {
            let id = servers[index].id
            servers[index].updateStatus(statuses[id])
        }
    }

    // V1 streams send public notes just once and omit groups and cycle rules.
    // Carry metadata by ID within this feed, never carry an absent server.
    mutating func keepNezhaMetadata(from previous: Dashboard) {
        for index in servers.indices {
            if let saved = previous.server(id: servers[index].id) {
                servers[index].keepNezhaMetadata(from: saved)
            }
        }
        groups = Set(servers.map(\.groupKey)).sorted()
    }

    package func name(for probe: Probe) -> String { probeNames[probe] ?? probe.defaultName }

    package func server(id: String) -> Server? {
        positions[id].map { servers[$0] }
    }

    // Capture on entry or intentional refresh. Avoid moving rows beneath a
    // finger when a background report crosses a threshold.
    package func priorities(at date: Date) -> [String: Int] {
        var result: [String: Int] = [:]
        for server in servers {
            if !server.isOnline(at: date) { result[server.id] = 0 }
            else if server.metrics.needsAttention { result[server.id] = 1 }
        }
        return result
    }

    package mutating func apply(_ reports: [Report]) {
        for report in reports {
            guard let index = positions[report.serverId] else { continue }
            for sample in report.samples { servers[index].apply(sample) }
        }
    }

    // A refresh can complete after the socket has already delivered a newer reading.
    package mutating func keepNewerReadings(from previous: Dashboard) {
        for host in previous.servers {
            if let index = positions[host.id] { servers[index].keepNewerReadings(from: host) }
        }
    }
}

// Keep all tabs on the same observation. Navigation and sheet changes don't
// rebuild the cluster, and selected history remains a value snapshot.
package struct DashboardSnapshot: Sendable {
    package private(set) var dashboard: Dashboard
    package private(set) var cluster: Cluster
    package private(set) var survey: LineSurvey

    package init(_ dashboard: Dashboard, at date: Date, group: String?) {
        self.dashboard = dashboard
        cluster = Cluster(dashboard, at: date, group: group)
        survey = LineSurvey(cluster: cluster, window: dashboard.window)
    }

    package mutating func apply(_ reports: [Report], at date: Date) {
        dashboard.apply(reports)
        let previous = cluster
        cluster = Cluster(dashboard, at: date, group: previous.group)
        survey.update(from: previous, to: cluster, dashboard: dashboard, changed: Set(reports.map(\.serverId)))
    }

    // Snapshot feeds replace the live values, but the historical buckets
    // remain identical until a REST refresh, assignment change or eviction.
    package mutating func updateLive(_ data: Dashboard, at date: Date) {
        let previous = cluster
        dashboard = data
        cluster = Cluster(data, at: date, group: previous.group)
        guard previous.members.count == cluster.members.count,
              zip(previous.members, cluster.members).allSatisfy({ old, new in
                  old.id == new.id && old.latency.count == new.latency.count && old.packetLoss.count == new.packetLoss.count
              }) else {
            survey = LineSurvey(cluster: cluster, window: data.window)
            return
        }
        survey.update(from: previous, to: cluster, dashboard: dashboard, changed: Set(cluster.members.map(\.id)))
    }
}
