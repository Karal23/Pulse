#if DEBUG && targetEnvironment(simulator)
import Foundation

// The isolated simulator has no network. Exercise URLSession and the real decoders
// with synthetic responses, including a panel that requires a read-only password.
final class PreviewProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    private var delayed: DispatchWorkItem?

    override func stopLoading() { delayed?.cancel() }

    override func startLoading() {
        if request.url?.host() == "slow.test" {
            let work = DispatchWorkItem { [weak self] in self?.respond() }
            delayed = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
        } else {
            respond()
        }
    }

    private func respond() {
        let url = request.url!
        let host = url.host()
        let privileged = request.value(forHTTPHeaderField: "X-App-Password") == "sample"
        let now = Date.now.timeIntervalSince1970
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let hours = Int(query.first { $0.name == "hours" }?.value ?? "") ?? 1
        let code: Int
        var json: Any = [:] as [String: Any]
        switch host {
        case "private.test" where !privileged, _ where hours > 24 && !privileged: code = 401
        case "empty.test":
            code = 200
            json = ["servers": []]
        case "denied.test": code = 403
        case "offline.test": code = 503
        case "pulse.test", "private.test", "quiet.test", "slow.test", "live.test", "healthy.test":
            code = 200
            let dashboard = Self.dashboard(now, quiet: host == "quiet.test", live: host == "live.test",
                                           healthy: host == "healthy.test")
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
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func dashboard(_ now: Double, quiet: Bool, live: Bool, healthy: Bool) -> [String: Any] {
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
            if !quiet {
                row["ping_ct"] = node.5
                row["loss_ct"] = index == 3 && !healthy ? 8 : 0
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
            return row
        }
        if live {
            return ["servers": servers, "sysConfig": ["custom_ct_name": "华东电信骨干线路",
                    "custom_cu_name": "华南联通一号线路", "node_1_name": "华北多线接入节点"]]
        }
        return ["servers": servers, "sysConfig": ["custom_ct_name": "电信", "custom_cu_name": "联通"]]
    }

    private static func history(_ now: Double, hours: Int, latest: [String: Any], end: Double) -> [[String: Any]] {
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
            if let ping = latest["ping_node_1"] as? Int {
                row["ping_node_1"] = ping == 0 && i > 112 ? 0 : Double(max(45, ping)) + wave
                row["loss_node_1"] = ping == 0 && i > 112 ? 100 : 0
            }
            return row
        }
    }
}
#endif
