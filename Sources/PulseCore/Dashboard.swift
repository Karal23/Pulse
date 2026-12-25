import Foundation

package struct Server: Decodable, Identifiable, Sendable {
    package let id: String
    package let name: String
    package let group: String?
    package let region: String?
    package let os: String?
    package let arch: String?
    package let cpuModel: String?
    package var cores: Double? { metrics[.cpu_cores] }
    package let bootedAt: Date?
    package let latency: [LatencyPoint]
    package let packetLoss: [LossPoint]
    package private(set) var lastUpdated: Date?
    package private(set) var metrics: Measurements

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
        bootedAt = fields.date("boot_time")
        lastUpdated = fields.date("last_updated")
        metrics = try Measurements(from: decoder)
        latency = try fields.decodeIfPresent([LatencyPoint].self, forKey: Key("ping"))?
            .sorted { $0.date < $1.date } ?? []
        packetLoss = try fields.decodeIfPresent([LossPoint].self, forKey: Key("loss"))?
            .sorted { $0.date < $1.date } ?? []
    }

    package func isOnline(at now: Date) -> Bool {
        guard let lastUpdated else { return false }
        return now.timeIntervalSince(lastUpdated) < 300
    }

    mutating func apply(_ sample: Sample) {
        guard lastUpdated == nil || sample.date >= lastUpdated! else { return }
        lastUpdated = sample.date
        metrics.merge(sample.metrics)
    }

    mutating func keepNewerReadings(from previous: Server) {
        if let time = previous.lastUpdated, lastUpdated.map({ $0 < time }) ?? true {
            metrics = previous.metrics
            lastUpdated = time
        }
    }
}

package struct LatencyPoint: Decodable, Sendable {
    package let date: Date
    package let values: [Probe: Double]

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
package struct LossPoint: Decodable, Sendable {
    package let date: Date
    package let values: [Probe: Double]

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
    private let names: [Probe: String]
    private let positions: [String: Int]

    private enum CodingKeys: CodingKey { case servers, latestReportUpdates, sysConfig }

    package init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let hosts = try fields.decode([Server].self, forKey: .servers)
        var positions: [String: Int] = [:]
        for (index, host) in hosts.enumerated() {
            guard positions.updateValue(index, forKey: host.id) == nil else { throw PanelError.invalidData }
        }
        self.positions = positions
        servers = hosts
        let config = try? fields.nestedContainer(keyedBy: Key.self, forKey: .sysConfig)
        window = (try? config?.decode(ProbeWindow.self, forKey: Key("latency_window"))) ?? ProbeWindow()
        names = Dictionary(uniqueKeysWithValues: Probe.allCases.map {
            ($0, config?.string($0.nameKey) ?? $0.defaultName)
        })
        if let reports = try fields.decodeIfPresent([Report].self, forKey: .latestReportUpdates) {
            apply(reports)
        }
    }

    package func name(for probe: Probe) -> String { names[probe] ?? probe.defaultName }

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
