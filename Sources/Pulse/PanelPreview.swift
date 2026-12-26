#if DEBUG && (targetEnvironment(simulator) || os(Android))
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization

// Reserved names and generated metrics only. This code is excluded from every
// release build. The signed-in and visitor views share the same synthetic hub.
enum PanelPreview {
    private static let sites = Mutex<[String: Site]>([:])

    static func response(host: String, request: URLRequest) -> (Int, Data, [String: String])? {
        guard ["komari.test", "k-lock.test", "lite.test", "lite-lock.test",
               "hub.test", "hub-b.test", "hub-lock.test", "partial.test"].contains(host)
        else { return nil }
        return sites.withLock { state in
            if state[host] == nil { state[host] = Site(host) }
            let (code, object, cookie) = state[host]!.reply(request)
            var headers = ["Content-Type": "application/json"]
            if let cookie { headers["Set-Cookie"] = cookie + "; Path=/; Max-Age=1209600; Secure; HttpOnly" }
            return (code, try! JSONSerialization.data(withJSONObject: object), headers)
        }
    }

    private typealias Row = [String: Any]
    private struct Site {
        let host: String
        let hub: Bool
        let lite: Bool
        var isPublic: Bool
        var name = "星河网络"
        var nodes: [Row] = []
        var reads = 0
        var assignment = true
        let probes = [7: "广州联通", 18: "东京骨干网", 46: "香港入口"]

        init(_ host: String) {
            self.host = host
            hub = host.contains("hub") || host == "partial.test"
            lite = host.hasPrefix("lite")
            isPublic = !host.contains("lock")
            let names = lite ? ["台北 · 白昼", "大阪 · 青空", "新加坡 · 海风", "巴黎 · 流萤", "温哥华 · 仓库", "赫尔辛基 · 备用", "伦敦 · 内部"] :
                (hub ? ["首尔 · 计算", "大阪备份", "巴黎 · 冷存储"] : ["东京 · 轻量", "法兰克福", "多伦多 · 内部"])
            let unit = hub ? 1_000_000_000 : 1_073_741_824
            for i in names.indices {
                var node: Row = ["name": names[i], "group": i == 0 ? "生产" : "备份", "cpu_cores": (i + 1) * 2,
                                 "mem_total": 4_294_967_296, "disk_total": 85_899_345_920, "swap_total": 1_073_741_824,
                                 "cpu_name": "Ampere Altra", "os": "Debian 13", "arch": "arm64",
                                 "price": 8 + i * 2, "currency": "USD", "traffic_limit": (i + 1) * 500 * unit]
                let days = 6 + i * 20
                if hub {
                    node.merge(["id": i + 1, "country": ["KR", "JP", "FR"][i], "public": i != 2, "virt": "KVM",
                                "traffic_mode": "up", "traffic_base": 1000, "traffic_reset_day": 5,
                                "expires_in": days, "billing_cycle": "monthly", "agent_version": "1.6",
                                "kernel": "6.12", "online": i != 1] as Row) { _, new in new }
                } else {
                    let region = lite ? ["🇹🇼","🇯🇵","🇸🇬","🇫🇷","🇨🇦","🇫🇮","🇬🇧"][i] : ["JP", "DE", "CA"][i]
                    node.merge(["uuid": "node-\(i)", "region": region, "virtualization": "KVM",
                                "kernel_version": "6.12", "hidden": i == names.count - 1, "traffic_limit_type": "max",
                                "billing_cycle": 30, "auto_renewal": false, "cpu_physical_cores": i + 1,
                                "expired_at": Date.now.addingTimeInterval(Double(days * 86400)).ISO8601Format()] as Row) { _, new in new }
                    if lite {
                        if i == 0 { node["traffic_limit"] = 400 * unit }
                        node["weight"] = 100 - i
                        node["bandwidth"] = "1 Gbps"
                        node["group"] = ["亚太","亚太","亚太","欧洲","北美","欧洲","欧洲"][i]
                        node["traffic_reset_day"] = 1 + i
                        node["traffic_reset_at"] = Date.now.addingTimeInterval(Double(3 + i) * 86400).ISO8601Format()
                        node["remaining_value"] = "3.25"
                        node["remaining_value_currency"] = "USD"
                    }
                }
                nodes.append(node)
            }
        }

        func metrics(_ i: Int, _ tick: Int, _ now: Double) -> Row {
            let cpu = 15 + 10 * Double(i) + 9 * sin(Double(tick) / 4)
            let download = 200_000 + Int((1 + sin(Double(tick) * 0.21)) * 1_730_000)
            let upload = 150_000 + Int((1 + cos(Double(tick) * 0.47)) * 400_000)
            let ram = 1_800_000_000 + Int(50_000_000 * cos(Double(tick) / 6))
            if hub {
                return ["cpu": cpu, "net_rx": download, "net_tx": upload, "mem_used": ram,
                        "disk_used": 37_000_000_000, "swap_used": 80_000_000, "tcp": 71, "udp": 9,
                        "procs": 163, "uptime": 237133, "load": [0.3, 0.27, 0.42], "ts": now]
            }
            return ["cpu": cpu, "time": Date(timeIntervalSince1970: now).ISO8601Format(), "online": true,
                    "net_in": download, "net_out": upload, "net_total_up": 79_000_000_000, "net_total_down": 272_000_000_000,
                    "ram": ram, "ram_total": 4_294_967_296, "disk": 37_000_000_000, "disk_total": 85_899_345_920,
                    "swap": 18_000_000, "swap_total": 1_073_741_824, "process": 150, "connections": 59,
                    "connections_udp": 5, "uptime": 238920, "load": 0.3, "load5": 0.41, "load15": 0.61]
        }

        func history(_ hours: Int, now: Double) -> (rows: [Row], ping: [Row]) {
            var rows = [Row](), ping = [Row]()
            let size = min(180, hours * 60)
            let duration = hours * 3600 / size
            for i in 0..<size {
                let date = floor(now / 60) * 60 - Double((size - 1 - i) * duration)
                var sample = metrics(0, i, date)
                if !hub {
                    sample["ram_total"] = 0
                    sample["disk_total"] = 0
                    sample["load5"] = nil
                    sample["load15"] = nil
                    sample["online"] = nil
                }
                rows.append(sample)
                guard assignment else { continue }
                for id in probes.keys {
                    let delay = Int(20 + 4 * sin(Double(i) / 2.8)) + id
                    let lost = id == 7 && [21, 22, 57].contains(i)
                    if hub {
                        var value: Row = ["task_id": id, "ts": date, "latency": delay]
                        if lost { value["loss"] = 100; value["latency"] = NSNull() }
                        ping.append(value)
                    } else {
                        ping.append(["task_id": id, "value": lost ? -1 : delay, "time": Date(timeIntervalSince1970: date).ISO8601Format()])
                    }
                }
            }
            return (rows, ping)
        }

        mutating func reply(_ request: URLRequest) -> (Int, Any, String?) {
            let url = request.url!
            let now = Date.now.timeIntervalSince1970
            let method = request.httpMethod ?? "GET"
            let path = url.path
            let cookie = (hub ? "monitor_session=" : "session_token=") + "fixture-" + host
            let signed = request.value(forHTTPHeaderField: "Cookie") == cookie ||
                (!hub && request.value(forHTTPHeaderField: "Authorization") == "Bearer sample-key")
            let object = PreviewProtocol.body(request).flatMap { try? JSONSerialization.jsonObject(with: $0) }
            let body = object as? Row ?? [:]
            let denied = (401, [:] as Row, nil as String?)
            let done = (200, ["status": "success", "ok": true] as Row, nil as String?)
            if path == "/api/servers" { return (404, [:], nil) }
            if path == "/api/version" {
                return (200, ["data": lite ? ["version": "2.4.0", "deployment": "linux"] : ["version": "1.7.0"]], nil)
            }
            if path == "/api/me" {
                if hub { return (200, ["authed": signed, "site_name": name, "public_page": isPublic, "history_days": 14], nil) }
                return (200, ["logged_in": signed, "username": signed ? "Tester" : "Guest"], nil)
            }
            if path == "/api/public" {
                return (200, ["data": ["sitename": name, "private_site": !isPublic]], nil)
            }
            if path == (hub ? "/api/auth/login" : "/api/login") {
                guard body["password"] as? String == "sample" else { return denied }
                if host == "lite-lock.test" && (body["2fa_code"] as? String) != "111111" {
                    return (401, ["message": "2FA code is required"], nil)
                }
                if host == "k-lock.test" && (body["2fa_code"] as? String) != "111111" {
                    return (401, ["requires_2fa": true], nil)
                }
                return (200, ["status": "success", "ok": true], cookie)
            }
            if !isPublic && !signed { return denied }
            let visible = nodes.filter { signed || (hub ? $0["public"] as? Bool == true : $0["hidden"] as? Bool != true) }
            if hub && path == "/api/nodes" && method == "GET" {
                reads += 1
                if host == "partial.test" && reads > 1 { return (503, [:], nil) }
                let current = visible.enumerated().map { index, node in
                    var row = node
                    let online = node["online"] as? Bool == true
                    row["last_seen"] = now - (online ? 3 : 2400)
                    row["month_tx"] = 182_000_000_000
                    row["month_rx"] = 93_000_000_000
                    row["month_used"] = 182_000_000_000
                    row["day_rx"] = 83_000_000
                    row["day_tx"] = 125_000_000
                    row["total_rx"] = 473_000_000_000
                    row["total_tx"] = 282_000_000_000
                    if online { row["metrics"] = metrics(index, 59, now) }
                    return row
                }
                return (200, ["admin": signed, "nodes": current], nil)
            }
            if hub && path.hasSuffix("/metrics") {
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                let hours = Int(query?.first { $0.name == "hours" }?.value ?? "") ?? 1
                let values = history(hours, now: now)
                let totalLoss = 300.0 / Double(values.rows.count)
                return (200, ["metrics": values.rows, "ping": values.ping, "loss": ["7": totalLoss],
                              "probes": Dictionary(uniqueKeysWithValues: probes.map { (String($0.key), $0.value) })], nil)
            }
            if !hub && path == "/api/rpc2" {
                let requests = object as? [Row] ?? [body]
                let replies: [Row] = requests.map { call in
                    var result: Any = [:] as Row
                    let parameters = call["params"] as? [String: String]
                    let hours = Int(parameters?["hours"] ?? "") ?? 1
                    switch call["method"] as? String {
                    case "public:getNodesInformation": result = visible
                    case "common:getNodes":
                        var nodesByID: Row = [:]
                        for var node in visible {
                            if node["uuid"] as? String == "node-0", let quota = node["traffic_limit"] as? Int {
                                node["traffic_limit"] = quota + 100 * 1_073_741_824
                            }
                            if let id = node["uuid"] as? String { nodesByID[id] = node }
                        }
                        result = nodesByID
                    case "common:getMe": result = ["logged_in": signed]
                    case "common:getNodesLatestStatus":
                        var map: Row = [:]
                        for (i, node) in visible.enumerated() {
                            var data = metrics(i, 59, now)
                            if lite && node["uuid"] as? String == "node-5" { continue }
                            data["traffic_cycle_mode"] = lite ? nil : "fixed_days"
                            data["traffic_cycle_start"] = Date.now.addingTimeInterval(-24 * 86400).ISO8601Format()
                            data["traffic_cycle_end"] = Date.now.addingTimeInterval(6 * 86400).ISO8601Format()
                            if i == 0 {
                                data["gpu_detailed_info"] = [["name": "NVIDIA L4", "memory_used": 1024, "memory_total": 24576,
                                                              "temperature": 49, "utilization": 32] as Row]
                            }
                            if assignment {
                                var lines: Row = [:]
                                for (task, name) in probes {
                                    lines[String(task)] = ["name": name, "latest": 20 + task, "loss": task == 7 && i == 0 ? 5 : 0] as Row
                                }
                                data["ping"] = lines
                            }
                            map[node["uuid"] as! String] = data
                        }
                        result = map
                    case "public:getRecordsByUUID": result = ["records": history(hours, now: now).rows]
                    case "public:getPingRecords":
                        result = ["records": history(hours, now: now).ping, "tasks": probes.map { ["id": $0.key, "name": $0.value] as Row }]
                    default: break
                    }
                    return ["jsonrpc": "2.0", "id": call["id"]!, "result": result]
                }
                if requests.count == 1 { return (200, replies[0], nil) }
                return (200, replies, nil)
            }
            guard signed else { return denied }
            if lite && method == "GET" && path.hasPrefix("/api/admin/client/") {
                guard var node = nodes.first(where: { $0["uuid"] as? String == url.lastPathComponent }) else {
                    return (404, [:], nil)
                }
                node["traffic_limit"] = node["traffic_limit"] ?? 0
                node["traffic_limit_type"] = node["traffic_limit_type"] ?? "sum"
                return (200, node, nil)
            }
            if path.hasSuffix("/settings") {
                if let value = body["site_name"] as? String ?? body["sitename"] as? String { name = value }
                if let value = body["public_page"] as? String { isPublic = value == "on" }
                if let value = body["private_site"] as? Bool { isPublic = !value }
            } else if path == "/api/nodes" || path.hasSuffix("/client/add") {
                var new: Row = ["name": body["name"] ?? "Fixture"]
                if hub { new["id"] = 20 + nodes.count; new["online"] = false; new["public"] = true }
                else { new["uuid"] = "node-" + String(nodes.count); new["hidden"] = false }
                nodes.append(new)
            } else if path == "/api/ping-tasks" {
                return (200, ["tasks": [["id": 7, "name": "广州联通", "interval": 60, "nodes": assignment ? [1] : []] as Row]], nil)
            } else if path.hasSuffix("/admin/ping") {
                let task: Row = ["id": 7, "name": "广州联通", "interval": 60, "type": "tcp", "default_on": false,
                                 "weight": 0, "target": "example.test:443", "clients": assignment ? ["node-0"] : []]
                return (200, ["status": "success", "data": [task]], nil)
            } else if path.hasSuffix("/ping-tasks") || path.hasSuffix("/ping/edit") {
                assignment.toggle()
            } else if let i = nodes.firstIndex(where: {
                let id = hub ? String($0["id"] as! Int) : $0["uuid"] as! String
                return url.pathComponents.contains(id)
            }) {
                if method == "DELETE" || path.hasSuffix("/remove") { nodes.remove(at: i) }
                else { nodes[i].merge(body) { _, new in new } }
            }
            return done
        }
    }
}
#endif
