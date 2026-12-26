import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// 极简探针 sends a complete snapshot over HTTP and on every WebSocket tick.
// Decode only the monitoring fields, even when a privileged response also
// contains addresses and private notes.
struct HubSnapshot: Decodable, Sendable {
    let admin: Bool
    private let nodes: [Node]

    func dashboard(authenticated: Bool, historyDays: Int?) throws -> Dashboard {
        guard admin == authenticated else { throw PanelError.access }
        return try Dashboard(servers: nodes.map { $0.server.withRetention(historyDays) })
    }

    private struct Node: Decodable, Sendable {
        let server: Server

        init(from decoder: Decoder) throws {
            let f = try decoder.container(keyedBy: Key.self)
            let number = try f.decode(Int.self, forKey: Key("id"))
            guard number > 0, let online = f.flag("online") else { throw PanelError.invalidData }
            let m = try? f.nestedContainer(keyedBy: Key.self, forKey: Key("metrics"))
            let values: [Measurements.Field: Double?] = [
                .cpu_cores: f.number("cpu_cores"), .cpu: m?.number("cpu"),
                .ram_total: f.number("mem_total"), .ram_used: m?.number("mem_used"),
                .swap_total: f.number("swap_total"), .swap_used: m?.number("swap_used"),
                .disk_total: f.number("disk_total"), .disk_used: m?.number("disk_used"),
                .net_in_speed: m?.number("net_rx"), .net_out_speed: m?.number("net_tx"),
                .net_rx: f.number("total_rx"), .net_tx: f.number("total_tx"),
                .net_rx_monthly: f.number("month_rx"), .net_tx_monthly: f.number("month_tx"),
                .tcp_conn: m?.number("tcp"), .udp_conn: m?.number("udp"), .processes: m?.number("procs")
            ]
            let metrics = Measurements(bytes: values, load: try? m?.decode([Double].self, forKey: Key("load")))
            let calendar = ServicePlan.calendar
            let configured = f.string("expires_at").flatMap(ServicePlan.parse)
            var expiry = configured
            // The hub already counted days on the supplier's billing calendar.
            if let days = try f.decodeIfPresent(Int.self, forKey: Key("expires_in")), (-4_000_000...4_000_000).contains(days) {
                expiry = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: .now))
            }
            var cycle = f.string("billing_cycle")
            if let raw = cycle, raw.hasSuffix("m"), let months = Int(raw.dropLast()) {
                cycle = "\(months) 个月"
            }
            let plan = ServicePlan(expiry: expiry, price: f.number("price"), currency: f.string("currency"),
                cycle: cycle, limit: f.number("traffic_limit"), method: TrafficMethod(rule: f.string("traffic_mode")),
                resetDay: try f.decodeIfPresent(Int.self, forKey: Key("traffic_reset_day")),
                base: try f.decodeIfPresent(Int.self, forKey: Key("traffic_base")), billed: f.number("month_used"),
                configuredExpiry: configured)
            server = Server(backend: .monitor, id: String(number), name: f.string("name") ?? String(number),
                group: f.string("group"), region: f.string("country"), os: f.string("os"), arch: f.string("arch"),
                cpu: f.string("cpu_name"), version: f.string("agent_version"), kernel: f.string("kernel"),
                tags: nil, virtualization: f.string("virt"), publicNote: f.string("public_remark"),
                hidden: f.flag("public").map { !$0 }, plan: plan, metrics: metrics,
                online: online, lastUpdated: f.date("last_seen"), uptime: m?.number("uptime"),
                interface: m?.string("iface"), interval: f.number("interval"),
                todayReceived: f.number("day_rx"), todaySent: f.number("day_tx"))
        }
    }
}

struct HubProfile: Decodable {
    let authed: Bool
    let public_page: Bool
    let history_days: Int?
}

struct HubHistory: Decodable {
    private struct Row: Decodable {
        let ts: Double
        let cpu: Double?
        let mem_used, swap_used, disk_used: Double?
        let net_rx, net_tx, tcp, udp, procs: Double?
        let cpu_max, net_rx_max, net_tx_max: Double?
    }

    private struct Ping: Decodable {
        let ts: Double
        let task_id: Int
        let latency: Double?
        let loss: Double?
    }

    private let metrics: [Row]
    private let ping: [Ping]
    private let probes: [String: String]
    private let loss: [String: Double]?

    var lines: ProbeHistory {
        var buckets = ProbeHistory.Buckets()
        var totalLoss: [Probe: Double] = [:]
        for value in ping where value.ts > 0 && value.task_id > 0 {
            let date = Date(timeIntervalSince1970: value.ts)
            let probe = Probe.task(value.task_id, name: probes[String(value.task_id)])
            let rate = value.loss ?? 0
            guard (0...100).contains(rate) else { continue }
            // Omitted loss means the hub saw no timeouts in this bucket.
            buckets[date, default: [:]][probe] = ProbeHistory.Reading(
                ping: value.latency.flatMap { $0 >= 0 && rate < 100 ? $0 : nil }, loss: rate)
            totalLoss[probe] = loss?[String(value.task_id)] ?? 0
        }
        return ProbeHistory(buckets: buckets, totalLoss: totalLoss)
    }

    func readings(capacities: Measurements?) -> [Date: Measurements] {
        var rows = [Date: Measurements]()
        for row in metrics where row.ts > 0 {
            var values = Measurements(bytes: [
                .cpu: row.cpu, .ram_used: row.mem_used, .disk_used: row.disk_used, .swap_used: row.swap_used,
                .net_in_speed: row.net_rx, .net_out_speed: row.net_tx,
                .tcp_conn: row.tcp, .udp_conn: row.udp, .processes: row.procs,
                .cpu_peak: row.cpu_max, .download_peak: row.net_rx_max, .upload_peak: row.net_tx_max
            ])
            if let capacities { values.useCapacities(from: capacities) }
            rows[Date(timeIntervalSince1970: row.ts)] = values
        }
        return rows
    }

    static func request(_ panel: Panel, id: String, period: Period, onlyLines: Bool) throws -> URLRequest {
        guard let number = Int(id), number > 0, String(number) == id else { throw PanelError.invalidData }
        var query = [URLQueryItem(name: "hours", value: String(period.rawValue)),
                     URLQueryItem(name: "points", value: "720")]
        if onlyLines { query.append(URLQueryItem(name: "series", value: "ping")) }
        return panel.request("nodes/\(number)/metrics", query: query)
    }
}
