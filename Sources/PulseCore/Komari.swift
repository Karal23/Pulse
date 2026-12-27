import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

package struct TrafficCycle: Equatable, Sendable {
    package enum Mode: String, Sendable {
        case agent, monthly, manual, fixedDays = "fixed_days", rule
    }
    package let mode: Mode
    package let start: Date?
    package let end: Date?
    package let calibrated: Bool
}

package struct GPUDevice: Decodable, Equatable, Sendable {
    package let name: String
    package let utilization: Double?
    package let memoryPercent: Double?
    package let temperature: Double?

    init(name: String, utilization: Double?) {
        self.name = name
        self.utilization = utilization
        memoryPercent = nil
        temperature = nil
    }

    package init(from decoder: Decoder) throws {
        let f = try decoder.container(keyedBy: Key.self)
        name = f.string("name") ?? "GPU"
        utilization = f.number("utilization")
        temperature = f.number("temperature").flatMap { $0 > 0 ? $0 : nil }
        if let used = f.number("memory_used"), let total = f.number("memory_total"), total > 0 {
            memoryPercent = 100 * used / total
        } else { memoryPercent = nil }
    }
}

// Komari serves the same flat load fields from its live RPC and its history.
// Live connections is TCP + UDP. The record writer stores the counts separately.
package struct KomariStatus: Decodable, Sendable {
    private struct Ping: Decodable {
        let name: String?
        let latest: Double?
        let loss: Double?
    }

    let date: Date?
    let online: Bool
    let uptime: Double?
    let cycle: TrafficCycle?
    let devices: [GPUDevice]?
    private let values: [Measurements.Field: Double?]
    private let load: [Double]?
    private let ping: [String: Ping]

    package init(from decoder: Decoder) throws {
        let f = try decoder.container(keyedBy: Key.self)
        online = f.flag("online") == true
        date = f.isoDate("time")
        uptime = f.number("uptime")
        cycle = f.string("traffic_cycle_mode").flatMap(TrafficCycle.Mode.init).map {
            TrafficCycle(mode: $0, start: f.isoDate("traffic_cycle_start"), end: f.isoDate("traffic_cycle_end"),
                         calibrated: f.flag("traffic_calibrated") == true)
        }
        devices = try? f.decodeIfPresent([GPUDevice].self, forKey: Key("gpu_detailed_info"))
        let tcp = f.number("connections").map { connections in
            f.contains(Key("online")) ? connections - (f.number("connections_udp") ?? 0) : connections
        }
        values = [
            .cpu: f.number("cpu"), .ram_total: f.number("ram_total"), .ram_used: f.number("ram"),
            .swap_total: f.number("swap_total"), .swap_used: f.number("swap"),
            .disk_total: f.number("disk_total"), .disk_used: f.number("disk"),
            .net_in_speed: f.number("net_in"), .net_out_speed: f.number("net_out"),
            .net_rx_monthly: f.number("net_total_down"), .net_tx_monthly: f.number("net_total_up"),
            .processes: f.number("process"), .tcp_conn: tcp, .udp_conn: f.number("connections_udp")
        ]
        if let one = f.number("load") {
            // Stored records only carry the one-minute load.
            if let five = f.number("load5"), let fifteen = f.number("load15") {
                load = [one, five, fifteen]
            } else { load = [one] }
        } else { load = nil }
        ping = try f.decodeIfPresent([String: Ping].self, forKey: Key("ping")) ?? [:]
    }

    func readings(cores: Double? = nil, graphics: [String]? = nil) -> Measurements {
        var fields = values
        fields[.cpu_cores] = cores
        var metrics = Measurements(bytes: fields, load: load, graphics: graphics)
        for (key, p) in ping {
            guard let id = Int(key), id > 0 else { continue }
            metrics.set(.task(id, name: p.name), ping: p.latest, loss: p.loss)
        }
        return metrics
    }
}

struct LiteConfiguration: Decodable {
    let server: Server

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        guard fields.number("traffic_limit") != nil, fields.contains(Key("traffic_limit_type")) else {
            throw AdminError.incomplete
        }
        server = try KomariNode(from: decoder, backend: .lite, configured: true).server
    }
}

private struct KomariNode: Decodable {
    let server: Server
    let weight: Int

    init(from decoder: Decoder) throws {
        try self.init(from: decoder, backend: .komari)
    }

    init(from decoder: Decoder, backend: PanelKind, configured: Bool = false) throws {
        let f = try decoder.container(keyedBy: Key.self)
        guard let uuid = f.string("uuid") else { throw PanelError.invalidData }
        weight = (try? f.decode(Int.self, forKey: Key("weight"))) ?? 0
        let days = try f.decodeIfPresent(Int.self, forKey: Key("billing_cycle"))
        let cycle = days.flatMap { $0 > 0 ? "\($0) 天" : ($0 == -1 ? "once" : nil) }
        let lite = backend == .lite ? LiteInfo(f, configured: configured) : nil
        let effective = lite == nil ? nil : f.number("effective_traffic_limit").flatMap { $0 > 0 ? $0 : nil }
        let rule = lite == nil ? nil : f.string("effective_traffic_type")
        let region = lite == nil ? f.string("region") : LiteInfo.region(f.string("region_override") ?? f.string("region"))
        let plan = ServicePlan(expiry: f.isoDate("expired_at"), price: f.number("price"),
                               currency: f.string("currency"), cycle: cycle, renews: f.flag("auto_renewal"),
                               limit: effective ?? f.number("traffic_limit"),
                               method: TrafficMethod(rule: rule ?? f.string("traffic_limit_type")),
                               resetDay: lite == nil ? nil : f.number("traffic_reset_day").flatMap(Int.init(exactly:)),
                               lite: lite)
        let metrics = Measurements(bytes: [
            .cpu_cores: f.number("cpu_cores"), .ram_total: f.number("mem_total"),
            .swap_total: f.number("swap_total"), .disk_total: f.number("disk_total")
        ], graphics: f.string("gpu_name").map { [$0] })
        server = Server(backend: backend, id: uuid, name: f.string("name") ?? uuid,
                        group: f.string("group"), region: region, os: f.string("os"),
                        arch: f.string("arch"), cpu: f.string("cpu_name"), version: f.string("version"),
                        kernel: f.string("kernel_version"), tags: f.string("tags"),
                        virtualization: f.string("virtualization"), publicNote: f.string("public_remark"),
                        hidden: f.flag("hidden"), plan: plan, metrics: metrics, online: false,
                        lastUpdated: nil, uptime: nil, physicalCores: f.number("cpu_physical_cores"))
    }
}

private struct KomariPings: Decodable {
    struct Task: Decodable {
        let id: Int
        let name: String?
        let loss: Double?
    }
    struct Record: Decodable {
        let task_id: Int
        let time: String
        let value: Double
    }
    let tasks: [Task]?
    let records: [Record]?

    func history() -> ProbeHistory {
        var buckets = ProbeHistory.Buckets()
        var totalLoss: [Probe: Double] = [:]
        var names: [Int: String] = [:]
        for task in tasks ?? [] {
            names[task.id] = task.name
            totalLoss[.task(task.id, name: task.name)] = task.loss
        }
        // Komari records a negative value per timeout. Group by minute and
        // task before counting, so one missed probe doesn't wipe its peers.
        struct Tally {
            var count = 0
            var lost = 0
            var sum = 0.0
        }
        var minutes: [Date: [Int: Tally]] = [:]
        for row in records ?? [] {
            guard row.task_id > 0, let date = Komari.date(row.time) else { continue }
            let slot = Komari.minute(date)
            var tally = minutes[slot]?[row.task_id] ?? Tally()
            tally.count += 1
            if row.value < 0 { tally.lost += 1 } else { tally.sum += row.value }
            minutes[slot, default: [:]][row.task_id] = tally
        }
        for (time, tasks) in minutes {
            for (id, tally) in tasks {
                let answered = tally.count - tally.lost
                buckets[time, default: [:]][.task(id, name: names[id])] = ProbeHistory.Reading(
                    ping: answered > 0 ? tally.sum / Double(answered) : nil,
                    loss: 100 * Double(tally.lost) / Double(tally.count))
            }
        }
        return ProbeHistory(buckets: buckets, totalLoss: totalLoss)
    }
}

enum Komari {
    static func minute(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / 60) * 60)
    }

    static func date(_ value: String) -> Date? {
        (try? Date(value, strategy: .iso8601)) ??
            (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    private enum Call: Int, Encodable {
        case nodes = 1, status, identity, load, ping, liteNodes
        var method: String {
            switch self {
            case .nodes: "public:getNodesInformation"
            case .liteNodes: "common:getNodes"
            case .status: "common:getNodesLatestStatus"
            case .identity: "common:getMe"
            case .load: "public:getRecordsByUUID"
            case .ping: "public:getPingRecords"
            }
        }
        func request(_ params: [String: String] = [:]) -> Request {
            Request(method: method, id: rawValue, params: params)
        }
    }

    private struct Request: Encodable {
        let jsonrpc = "2.0"
        let method: String
        let id: Int
        let params: [String: String]
    }

    static func statusRequest() throws -> String {
        String(decoding: try JSONEncoder().encode(Call.status.request()), as: UTF8.self)
    }

    private struct Result: Decodable {
        private enum Keys: String, CodingKey { case id, result, error }
        struct User: Decodable { let logged_in: Bool }
        struct Records: Decodable { let records: [KomariStatus]? }
        var hosts: [KomariNode]?
        var statuses: [String: KomariStatus]?
        var loggedIn: Bool?
        var records: [KomariStatus]?
        var pings: KomariPings?

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            struct Failure: Decodable { let message: String }
            if let error = try fields.decodeIfPresent(Failure.self, forKey: .error) {
                if error.message.contains("Private site") { throw PanelError.access }
                if error.message.contains("Permission denied") { throw PanelError.forbidden }
                throw PanelError.invalidData
            }
            switch Call(rawValue: try fields.decode(Int.self, forKey: .id)) {
            case .nodes: hosts = try fields.decode([KomariNode].self, forKey: .result)
            case .liteNodes:
                struct Item: Decodable {
                    let node: KomariNode
                    init(from decoder: Decoder) throws {
                        node = try KomariNode(from: decoder, backend: .lite)
                    }
                }
                let entries = try fields.decode([String: Item].self, forKey: .result)
                guard entries.allSatisfy({ $0.key == $0.value.node.server.id }) else { throw PanelError.invalidData }
                hosts = entries.values.map(\.node).sorted {
                    if $0.weight != $1.weight { return $0.weight > $1.weight }
                    if $0.server.name != $1.server.name { return $0.server.name < $1.server.name }
                    return $0.server.id < $1.server.id
                }
            case .status: statuses = try fields.decode([String: KomariStatus].self, forKey: .result)
            case .identity: loggedIn = try fields.decode(User.self, forKey: .result).logged_in
            case .load: records = try fields.decode(Records.self, forKey: .result).records ?? []
            case .ping: pings = try fields.decode(KomariPings.self, forKey: .result)
            case nil: throw PanelError.invalidData
            }
        }
    }

    static func live(_ data: Data) throws -> [String: KomariStatus] {
        guard let values = try JSONDecoder().decode(Result.self, from: data).statuses else {
            throw PanelError.invalidData
        }
        return values
    }

    private static func request(_ panel: Panel, calls: [Call], params: [String: String] = [:]) throws -> URLRequest {
        var request = panel.request("rpc2")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let rows = calls.map { $0.request(params) }
        request.httpBody = try rows.count == 1 ? JSONEncoder().encode(rows[0]) : JSONEncoder().encode(rows)
        return request
    }

    static func dashboard(_ panel: Panel, client: PanelClient) async throws -> Dashboard {
        let signedIn = panel.account != nil
        let inventory: Call = panel.backend == .lite ? .liteNodes : .nodes
        let calls: [Call] = signedIn ? [inventory, .status, .identity] : [inventory, .status]
        let answers: [Result] = try await client.fetch(request(panel, calls: calls))
        if signedIn, answers.compactMap(\.loggedIn).first != true { throw PanelError.access }
        guard let nodes = answers.compactMap(\.hosts).first,
              let values = answers.compactMap(\.statuses).first else { throw PanelError.invalidData }
        var dashboard = try Dashboard(servers: nodes.map(\.server))
        dashboard.applyKomari(values)
        return dashboard
    }

    static func authenticated(_ panel: Panel, client: PanelClient) async throws -> Bool {
        let result: Result = try await client.fetch(request(panel, calls: [.identity]))
        return result.loggedIn == true
    }

    static func lines(_ panel: Panel, id: String, client: PanelClient) async throws -> ProbeHistory {
        let result: Result = try await client.fetch(request(panel, calls: [.ping], params: ["uuid": id, "hours": "1"]))
        guard let pings = result.pings else { throw PanelError.invalidData }
        return pings.history()
    }

    static func history(_ panel: Panel, id: String, period: Period, capacities: Measurements?,
                        client: PanelClient) async throws -> HistorySeries {
        let params = ["uuid": id, "hours": String(period.rawValue)]
        let results: [Result] = try await client.fetch(request(panel, calls: [.load, .ping], params: params))
        guard let records = results.compactMap(\.records).first, let pings = results.compactMap(\.pings).first else {
            throw PanelError.invalidData
        }
        var rows: [Date: Measurements] = [:]
        for item in records {
            guard let date = item.date else { continue }
            var metrics = item.readings()
            if let capacities { metrics.useCapacities(from: capacities) }
            rows[minute(date)] = metrics
        }
        let probes = pings.history()
        return HistorySeries(period: period, samples: probes.merging(rows), fetched: .now,
                             lines: period == .hour ? probes : nil)
    }
}
