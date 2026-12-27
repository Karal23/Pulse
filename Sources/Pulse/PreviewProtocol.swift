#if DEBUG && (targetEnvironment(simulator) || os(Android))
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PulseCore
import Synchronization

// The isolated simulator has no network. Exercise URLSession and the real decoders
// with synthetic responses, including a panel that requires a read-only password.
final class PreviewProtocol: URLProtocol {
    private static let revocationReads = Mutex(0)
    override class func canInit(with request: URLRequest) -> Bool {
        #if os(Android)
        request.url?.host()?.hasSuffix(".test") == true
        #else
        true
        #endif
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    private var delayed: DispatchWorkItem?

    override func stopLoading() { delayed?.cancel() }

    override func startLoading() {
        if request.url?.host() == "slow.test" {
            let work = DispatchWorkItem { [weak self] in self?.respond() }
            delayed = work
            DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: work)
        } else {
            respond()
        }
    }

    static func body(_ request: URLRequest) -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var bytes = [UInt8](repeating: 0, count: 4096), result = Data()
        while true {
            let count = stream.read(&bytes, maxLength: bytes.count)
            if count <= 0 { return result }
            result.append(contentsOf: bytes.prefix(count))
        }
    }

    private func respond() {
        let url = request.url!
        let host = url.host()
        if let reply = NezhaPreview.response(request) {
            finish(status: reply.0, data: reply.1, headers: reply.2)
            return
        }
        if let host, let reply = PanelPreview.response(host: host, request: request) {
            finish(status: reply.0, data: reply.1, headers: reply.2)
            return
        }
        if host == "team.test" || host == "office.test" || host == "expire.test" {
            let (status, data) = AdminPreview.response(to: request)
            finish(status: status, data: data)
            return
        }
        let privileged = request.value(forHTTPHeaderField: "X-App-Password") == "sample"
        let now = Date.now.timeIntervalSince1970
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let hours = Int(query.first { $0.name == "hours" }?.value ?? "") ?? 1
        let code: Int
        var headers = ["Content-Type": "application/json"]
        var json: Any = [:] as [String: Any]
        switch host {
        case "revoke.test" where url.path.hasSuffix("/api/servers") && Self.revocationReads.withLock({ $0 += 1; return $0 == 2 }):
            // The second request is refused. A third request would restore the dashboard.
            code = 401
        case "gate.test" where request.value(forHTTPHeaderField: "User-Agent") != "Pulse-Test/1.0":
            code = 403
            headers["cf-mitigated"] = "challenge"
        case "turnstile.test" where !privileged:
            code = 403
            json = ["error": "Turnstile verification failed", "code": 403]
        case "private.test" where !privileged, "gate.test" where !privileged,
             _ where hours > 24 && !privileged: code = 401
        case "empty.test":
            code = 200
            json = ["servers": []]
        case "denied.test": code = 403
        case "offline.test": code = 503
        case "pulse.test", "private.test", "gate.test", "turnstile.test", "revoke.test",
             "quiet.test", "slow.test", "live.test", "healthy.test", "fleet.test", "forty.test",
             "outage.test", "sparse.test", "one.test", "change.test", "compare.test", "dates.test", "hidden-plans.test":
            code = 200
            let dashboard = Self.dashboard(now, host: host)
            if url.path.hasSuffix("/api/servers") {
                json = dashboard
            } else if url.path.hasSuffix("/api/history/all") {
                let id = query.first { $0.name == "id" }?.value
                let servers = dashboard["servers"] as? [[String: Any]]
                if host == "quiet.test" {
                    json = []
                } else if let latest = servers?.first(where: { $0["id"] as? String == id }),
                          let time = latest["last_updated"] as? Double {
                    let series = Self.history(now, hours: hours, latest: latest, end: time / 1000)
                    // Exercise the real-time marker when history trails the list by one interval.
                    json = host == "live.test" ? Array(series.dropLast()) : series
                }
            }
        default: code = 404
        }
        finish(status: code, data: try! JSONSerialization.data(withJSONObject: json), headers: headers)
    }

    private func finish(status: Int, data: Data, headers: [String: String] = ["Content-Type": "application/json"]) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    static func dashboard(_ now: Double, host: String?) -> [String: Any] {
        let live = host == "live.test"
        let quiet = host == "quiet.test"
        let healthy = host == "healthy.test" || host == "one.test" || host == "change.test" || host == "compare.test"
        let nodes = [
            ("Tokyo Edge", "JP", "生产", 23.6, 47.0, 36),
            ("新加坡中转", "SG", "边缘", 8.2, 26.0, 58),
            ("Seattle 02", "US", "生产", 0.0, 38.0, 145),
            ("Frankfurt", "DE", "边缘", 78.4, 86.0, 192),
            ("首尔 · 备份", "KR", "存储", 4.7, 19.0, 48),
            ("Sydney Archive", "AU", "存储", 10.0, 61.0, 155),
            ("Amsterdam Long Service Name 03", "NL", "生产", 38.2, 54.0, 206)
        ]
        let servers: [[String: Any]] = nodes.enumerated().map { index, node in
            var row: [String: Any] = [
                "id": "node-\(index)", "name": node.0, "region": node.1, "server_group": node.2,
                "arch": "arm64", "os": "Debian GNU/Linux 13", "cpu_info": "Ampere Altra", "cpu_cores": 4,
                "last_updated": (now - (index == 2 && !healthy ? 3180.0 : 4.0)) * 1000,
                "boot_time": (now - 3246090) * 1000, "cpu": node.3, "ram_total": 4096,
                "ram_used": node.4 * 40.96, "disk_total": 102400, "disk_used": 32571,
                "net_in_speed": index == 0 ? 8102992 : 207360, "net_out_speed": index == 3 ? 1643682 : 63581,
                "net_rx_monthly": 83054370000, "net_tx_monthly": 35387410362, "processes": 188,
                "tcp_conn": 227, "udp_conn": 6
            ]
            if !quiet && host != "one.test" {
                Self.addPlan(&row, index: index, now: now)
                row["load_avg"] = "\(0.2 + Double(index) / 4) 0.74 0.3"
                row["net_rx"] = 240_000_000_000 + index * 113_000_000_000
                row["net_tx"] = 80_000_000_000 + index * 214_000_000_000
                row["ip_v4"] = "1"
                row["ip_v6"] = index % 2 == 0 ? "1" : "0"
                row["kernel_version"] = "6.12.15"
                row["agent_version"] = "1.4"
                row["interface"] = "eth0"
                row["ping_mode"] = "tcp"
                row["connection_mode"] = "auto"
                row["report_interval"] = 60
                row["wss_report_interval"] = 2
                row["collect_interval"] = 5
                row["swap_total"] = index == 1 ? 0 : 2048
                row["swap_used"] = index == 1 ? 0 : 52 + index * 110
                if index == 0 { row["gpu_info"] = [["name": "Example GPU", "temperature": 54, "utilization": 21]] }
            }
            if !quiet {
                row["tcp_conn"] = 93 + (index * 227 % 801)
                row["udp_conn"] = index * 7 % 25
                if index != 5 {
                    row["disk"] = ["read_iops": 4 + index * 72, "write_iops": 6 + index * 29,
                                   "read_bps": index * 32768, "write_bps": (index + 2) * 61373,
                                   "util": index * 11 + 2, "await_ms": index == 1 ? 17.25 : Double(index) * 0.14 + 0.25]
                }
                row["ping_ct"] = node.5
                row["loss_ct"] = index == 3 && !healthy ? 8 : 0
                if host == "change.test", index == 0 {
                    row["loss_ct"] = Int(now / 4).isMultiple(of: 2) ? 8 : 0
                }
                row["ping_cu"] = node.5 + 11
                row["loss_cu"] = 0
                row["ping_cm"] = false
                row["loss_cm"] = false
                let samples: [[String: Any]] = (0..<20).map { i in
                    let noise = Int(6 * sin(Double(i * 4 + index))) + (i % 7 == index ? 11 : 0)
                    return ["ts": (now - Double(20 - i) * 360) * 1000,
                            "ct": node.5 + noise, "cu": node.5 + 8 - noise]
                }
                row["ping"] = samples
            }
            if live {
                let t = now / 4 + Double(index) * 2
                row["server_group"] = "亚太地区服务组"
                row["last_updated"] = (now - 1) * 1000
                row["cpu"] = index == 1 ? 95.2 : 34 + sin(t) * 28
                row["disk_used"] = 12900 + index * 9125
                row["net_in_speed"] = (1 + sin(t * 2)) * (index == 0 ? 23566534 : 102402)
                row["net_out_speed"] = (1 + cos(t)) * (index == 2 ? 7210385 : 24567)
                row["ping_node_1"] = index == 1 ? 0 : node.5 + 22
                row["loss_node_1"] = index == 1 ? 100 : 0
                row["ping"] = (0..<20).map { i in
                    let ripple = Int(5 * sin(Double(i * 6 + index * 3))) + (i % 7 == index ? 11 : 0)
                    return ["ts": (now - Double(20 - i) * 360) * 1000, "ct": node.5 + ripple,
                            "cu": node.5 + 12 - ripple, "node_1": node.5 + 20 + i % 3 * 4] as [String: Any]
                }
            }
            if !quiet && host != "sparse.test" {
                var history: [[String: Any]] = []
                for i in 0..<20 {
                    let spike = !healthy && (i == 11 || i == 13 || (i == 4 && index < 2))
                    var point: [String: Any] = ["ts": (now - Double(20 - i) * 360) * 1000,
                        "ct": spike || (index == 3 && i >= 16 && !healthy) ? 8 : 0,
                        "cu": spike && i == 11 && index == 1 ? 100 : 0]
                    if live { point["node_1"] = index == 1 && i > 9 ? 100 : 0 }
                    if index == 0 && (7...9).contains(i) { point["ct"] = NSNull() }
                    history.append(point)
                }
                row["loss"] = history
            }
            if host == "outage.test" { row["last_updated"] = (now - 3600) * 1000 }
            Self.clearAfterLastReport(&row)
            return row
        }
        if host == "one.test" { return ["servers": Array(servers.prefix(1))] }
        if host == "dates.test" { return ["servers": servers, "sysConfig": ["show_tf": false]] }
        if host == "hidden-plans.test" {
            return ["servers": servers, "sysConfig": ["show_tf": false, "show_expire": false]]
        }
        if host == "compare.test" {
            // Six healthy machines with different billing units, long dates and small network shares.
            var rows = Array(servers.prefix(6))
            let offsets: [Int?] = [28, 1731, nil, 305, 283, 21]
            for index in rows.indices {
                Self.setExpiry(&rows[index], days: offsets[index], now: now)
                rows[index]["traffic_limit"] = [2700, 200, 0, 300, 2400, 300][index]
                rows[index]["traffic_calc_type"] = "dl"
                rows[index]["net_rx_monthly"] = [2.2, 7.3, 20, 160, 258, 8.4][index] * 1_073_741_824
                rows[index]["net_in_speed"] = [1600, 54, 3635, 29696, 34816, 414][index]
                rows[index]["net_out_speed"] = [139, 93, 110, 29696, 34406, 386][index]
            }
            return ["servers": rows]
        }
        if host == "fleet.test" || host == "forty.test" {
            return variedPanel(servers, now: now, large: host == "forty.test")
        }
        if host == "change.test" {
            let title = Int(now / 4).isMultiple(of: 2) ? "华东电信跨地区晚高峰骨干网回程测试线路" : "电信"
            return ["servers": servers, "sysConfig": ["custom_ct_name": title]]
        }
        if live {
            return ["servers": servers, "sysConfig": ["custom_ct_name": "华东电信骨干线路",
                    "custom_cu_name": "华南联通一号线路", "node_1_name": "华北多线接入节点"]]
        }
        return ["servers": servers, "sysConfig": ["custom_ct_name": "电信", "custom_cu_name": "联通"]]
    }


    private static func setExpiry(_ row: inout [String: Any], days: Int?, now: Double) {
        if let days {
            let calendar = ServicePlan.calendar
            let date = calendar.date(byAdding: .day, value: days, to: Date(timeIntervalSince1970: now))!
            let bits = calendar.dateComponents([.year, .month, .day], from: date)
            row["expire_date"] = String(format: "%04d-%02d-%02d", bits.year!, bits.month!, bits.day!)
        } else { row["expire_date"] = nil }
    }

    private static func addPlan(_ row: inout [String: Any], index: Int, now: Double) {
        let offsets: [Int?] = [16, 3, 62, 0, -2, nil, 205]
        setExpiry(&row, days: offsets[index], now: now)
        row["traffic_limit"] = ["200","80","500","128","120","", "1000"][index]
        row["traffic_calc_type"] = ["total","dl","ul","max","total","total","dl"][index]
        row["reset_day"] = index + 1
        row["auto_renewal"] = index == 2 ? "1" : "0"
        row["billing_cycle"] = index == 0 ? "year" : "month"
        row["price"] = index == 0 ? "49.9" : "8.2"
        row["currency"] = index == 0 ? "$" : "¥"
        let delta = [-12,0,8,-4,16,-8,0][index] * 1073741824
        row["net_rx_monthly"] = 83054370000 + delta
        row["net_tx_monthly"] = 35387410362 + delta
    }

    private static func clearAfterLastReport(_ row: inout [String: Any]) {
        guard let last = row["last_updated"] as? Double else { return }
        for key in ["ping", "loss"] {
            guard let samples = row[key] as? [[String: Any]] else { continue }
            row[key] = samples.map { point -> [String: Any] in
                guard let time = point["ts"] as? Double, time > last else { return point }
                return ["ts": time]
            }
        }
    }

    // Exercise unequal machines and a sparse panel with eight custom probes.
    private static func variedPanel(_ templates: [[String: Any]], now: Double, large: Bool) -> [String: Any] {
        let probes = ["ct", "cu", "cm", "bd", "node_1", "node_2", "node_3", "node_4"]
        let routes = [[0, 1, 2], [0, 4, 5], [0, 1, 4], [1, 3, 4], [1, 3, 6], [4, 5, 7]]
        let names = ["华东 · 生产", "Osaka‑01", "沪港中转", "Seattle", "西部存储", "广州 · 双线"]
        let labels = ["华东电信骨干线路", "华东联通骨干线路", "华南移动游戏专线", "北方多线接入主节点",
                      "西南地区多线接入", "亚太备用回程线路", "北美西岸接入", "东京国际中转"]
        var rows = [[String: Any]]()
        for i in 0..<(large ? 40 : 6) {
            var row = templates[i % 6]
            row["id"] = "node-\(i)"
            row["name"] = names[i % 6] + (large ? " \(i + 1)" : "")
            row["region"] = ["CN", "JP", "HK", "US", "CN", "CN"][i % 6]
            row["server_group"] = large ? ["主站", "分发", "亚洲备用中转与存储服务组", "Default"][i % 4] : "Default"
            row["last_updated"] = (now - (large && i % 17 == 0 ? 1800 : 4)) * 1000
            row["cpu_cores"] = [2, 8, 4, 2, 1, 16][i % 6]
            row["cpu"] = large ? i * 17 % 100 : [71, 3, 15, 9, 38, 13][i]
            let memory = [1024, 4096, 8192, 1024, 2048, 16384][i % 6]
            row["ram_total"] = memory
            row["ram_used"] = memory * (large ? (i * 13 + 34) % 100 : [73, 39, 53, 26, 67, 21][i]) / 100
            let disk = i % 6 == 4 ? 1024000 : 81920
            row["disk_total"] = disk
            row["disk_used"] = disk * (large ? (i * 31 + 9) % 100 : [38, 11, 48, 9, 57, 37][i]) / 100
            row["net_in_speed"] = (i * 42197 + 9783) % 1137298
            row["net_out_speed"] = i == 4 ? 10245310 : (i + 2) * 41235
            for field in probes {
                row["ping_" + field] = false
                row["loss_" + field] = false
            }
            let active = routes[i % routes.count]
            var latency = [[String: Any]]()
            var losses = [[String: Any]]()
            let base = [28, 82, 36, 155, 47, 24][i % 6]
            let lossEvent = large && i % 9 == 0
            for p in active {
                let severe = lossEvent && p == active.first
                row["ping_" + probes[p]] = severe ? 0 : (i == 1 && p == 0 ? 154 : base + p * 5)
                row["loss_" + probes[p]] = severe ? 100 : 0
            }
            for k in 0..<20 {
                let time = (now - Double(20 - k) * 360) * 1000
                var ping: [String: Any] = ["ts": time]
                var loss: [String: Any] = ["ts": time]
                for p in active {
                    if p == 0 && i == 0 && (2...5).contains(k) { continue }
                    let lossCount = (p == 0 && (8...11).contains(k)) || (i == 1 && p == 5 && k == 15)
                    ping[probes[p]] = base + p * 5 + (i + k * 7 + p) % 11
                    loss[probes[p]] = lossEvent && k == 19 ? 100 : lossCount ? 8 : 0
                }
                latency.append(ping)
                losses.append(loss)
            }
            row["ping"] = latency
            row["loss"] = losses
            clearAfterLastReport(&row)
            rows.append(row)
        }
        var config: [String: Any] = ["latency_window": ["points": 20, "hours": 2]]
        for (index, probe) in probes.enumerated() {
            config[(index < 4 ? "custom_" : "") + probe + "_name"] = labels[index]
        }
        return ["servers": rows, "sysConfig": config]
    }

    static func history(_ now: Double, hours: Int, latest: [String: Any], end: Double) -> [[String: Any]] {
        (0...119).compactMap { i -> [String: Any]? in
            let time = end - Double(119 - i) * Double(hours) * 30
            guard time >= now - Double(hours) * 3600 else { return nil }
            if i == 119 {
                var row = latest
                row["timestamp"] = time * 1000
                return row
            }
            let x = Double(i)
            let wave = sin(x * 0.25) * 6 + cos(x * 0.58) * 3 + sin(x * 4) * 3
            let burst = 48 * exp(-pow((x - 77) / 3, 2)) + 31 * exp(-pow((x - 33) / 6, 2))
            let cpu = 23.0 + wave + burst
            let memory = (latest["ram_used"] as? Double ?? 1949) - (119 - x) * 3 + wave * 6
            var row: [String: Any] = [
                "timestamp": time * 1000, "cpu": cpu, "ram_used": memory, "ram_total": 4096,
                "disk_used": 32021 + 550 * x / 119, "disk_total": 102400,
                "net_in_speed": 240013 * cpu, "net_out_speed": 630000 + (burst - wave) * 32000,
                "ping_ct": Double(latest["ping_ct"] as? Int ?? 36) + wave, "loss_ct": i % 23 == 0 ? 8 : 0,
                "ping_cu": Double(latest["ping_cu"] as? Int ?? 54) - wave, "loss_cu": 0
            ]
            row["processes"] = 50 + i
            row["tcp_conn"] = 120 + i * 3
            row["udp_conn"] = 8 + i % 7
            row["load_avg"] = "\(0.15 + cpu / 100) 0.18 0.24"
            row["disk_read_bps"] = 23600 * x
            row["disk_write_bps"] = 12300 * (119 - x)
            row["disk_read_iops"] = 5 + i % 9
            row["disk_write_iops"] = 10 + i % 7
            row["disk_await_ms"] = 2.2
            row["disk_util"] = 8 + i % 11
            row["swap_total"] = latest["swap_total"]
            row["swap_used"] = latest["swap_used"]
            // The varied fleet has different capacities and probe assignments.
            if let total = latest["ram_total"] as? Int, let used = latest["ram_used"] as? Int {
                row["ram_total"] = total
                row["ram_used"] = min(Double(total), max(0, Double(used) + wave * Double(total) / 100))
                row["disk_total"] = latest["disk_total"]
                row["disk_used"] = max(0, Double(latest["disk_used"] as? Int ?? 0) - (119 - x) * 4)
                let samples = latest["ping"] as? [[String: Any]] ?? []
                let sample = samples.last { ($0["ts"] as? Double ?? 0) <= time * 1000 }
                for probe in ["ct", "cu", "cm", "bd", "node_1", "node_2", "node_3", "node_4"] {
                    guard let ping = latest["ping_" + probe] as? Int else {
                        row["ping_" + probe] = nil
                        row["loss_" + probe] = nil
                        continue
                    }
                    let base = sample?[probe] as? Int ?? ping
                    row["ping_" + probe] = Double(max(16, base)) + wave
                    row["loss_" + probe] = i % 23 == 0 ? 8 : 0
                }
            } else if let ping = latest["ping_node_1"] as? Int {
                row["ping_node_1"] = ping == 0 && i > 112 ? 0 : Double(max(45, ping)) + wave
                row["loss_node_1"] = ping == 0 && i > 112 ? 100 : 0
            }
            return row
        }
    }
}
#endif
