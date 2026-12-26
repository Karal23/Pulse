#if DEBUG && targetEnvironment(simulator)
import Foundation
import Synchronization
import PulseCore

// An offline CFSM fixture. Each host has its own inventory and settings for the process lifetime.
enum AdminPreview {
    private static let sites = Mutex<[String: Site]>([:])

    static func response(to request: URLRequest) -> (Int, Data) {
        let host = request.url!.host()!
        return sites.withLock { state in
            if state[host] == nil { state[host] = Site(privateSite: host == "office.test") }
            let (code, object) = state[host]!.reply(to: request)
            return (code, try! JSONSerialization.data(withJSONObject: object))
        }
    }

    private struct Site {
        var rows: [[String: Any]] = []
        var settings: [String: Any] = [
            "site_title": "演示集群", "show_price": "true", "show_expire": "true", "show_tf": "true",
            "show_three_net_details": "true", "app_password": "sample", "wss_report_enabled": "true",
            "custom_ct_name": "电信", "custom_cu_name": "联通", "notification_timezone": "Asia/Shanghai",
            "long_history_points": "120", "expire_reminder": "3", "traffic_alert_threshold": "85"
        ]
        init(privateSite: Bool) {
            settings["is_public"] = privateSite ? "false" : "true"
            let sample = PreviewProtocol.dashboard(Date.now.timeIntervalSince1970, host: "pulse.test")
            for (index, base) in (sample["servers"] as! [[String: Any]]).prefix(4).enumerated() {
                var row = Self.newRecord(id: "00000000-0000-4000-8000-00000000000\(index)")
                row.merge(base) { current, value in value }
                row["id"] = "00000000-0000-4000-8000-00000000000\(index)"
                row["region_override"] = ""
                row["is_online"] = index != 2
                row["is_hidden"] = index == 1 ? "1" : "0"
                row["custom_ct"] = "edge.test:443"
                row["node_1"] = "0"
                row["name"] = ["东京主机", "内部备份", "西雅图存储", "法兰克福"][index]
                rows.append(row)
            }
        }

        static func newRecord(id: String) -> [String: Any] {
            var row: [String: Any] = [
                "id": id, "name": "", "server_group": "Default", "region": "", "region_override": "",
                "interface": "", "tags": "", "note": "", "price": "", "billing_cycle": "month",
                "currency": "¥", "auto_renewal": "0", "expire_date": "", "traffic_limit": "",
                "traffic_calc_type": "total", "traffic_alert_percent": NSNull(), "reset_day": 1,
                "rx_correction": NSNull(), "tx_correction": NSNull(), "collect_interval": 0,
                "report_interval": 60, "wss_report_interval": 2, "connection_mode": "auto", "ping_mode": "tcp",
                "auto_update": "0", "offline_notify_disabled": "0", "is_hidden": "0", "is_online": false
            ]
            for probe in Probe.allCases { row[probe.addressKey] = "" }
            return row
        }

        mutating func reply(to request: URLRequest) -> (Int, Any) {
            let url = request.url!
            let host = url.host()!
            let token = "preview-session-" + host
            let signed = request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token
            let read = signed || request.value(forHTTPHeaderField: "X-App-Password") == "sample"
            let denied = (401, ["error": "Unauthorized"])
            if url.path.hasSuffix("/api/config") {
                return (200, ["authorization": signed && host != "expire.test"])
            }
            if url.path.hasSuffix("/admin/api") {
                guard request.httpMethod == "POST", let data = Self.body(request),
                      let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let action = body["action"] as? String else { return (400, ["error":"badRequest"]) }
                if action == "login" {
                    guard body["username"] as? String == "operator", body["password"] as? String == "sample" else {
                        return (401, ["error": "invalidCredentials"])
                    }
                    return (200, ["success": true, "token": token])
                }
                guard signed, host != "expire.test" else { return denied }
                return manage(action, body)
            }
            guard read || settings["is_public"] as? String == "true" else { return denied }
            if url.path.hasSuffix("/api/servers") {
                for i in rows.indices where rows[i]["is_online"] as? Bool == true {
                    rows[i]["last_updated"] = Date.now.timeIntervalSince1970 * 1000
                }
            }
            let visible = rows.filter { read || !["1", "true"].contains(String(describing: $0["is_hidden"]!)) }
            if url.path.hasSuffix("/api/servers") {
                return (200, ["servers": visible, "sysConfig": settings])
            }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let hours = Int(query.first { $0.name == "hours" }?.value ?? "") ?? 1
            guard read || hours <= 24 else { return denied }
            guard let id = query.first(where: { $0.name == "id" })?.value,
                  let server = visible.first(where: { $0["id"] as? String == id }),
                  let stamp = server["last_updated"] as? Double else { return (200, [Int]()) }
            return (200, PreviewProtocol.history(Date.now.timeIntervalSince1970, hours: hours,
                                                  latest: server, end: stamp / 1000))
        }

        private static func body(_ request: URLRequest) -> Data? {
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

        private mutating func manage(_ action: String, _ body: [String: Any]) -> (Int, Any) {
            switch action {
            case "list": return (200, ["success": true, "servers": rows])
            case "get_settings": return (200, ["success": true, "settings": settings])
            case "save_settings":
                if let fields = body["settings"] as? [String: Any] { settings.merge(fields) { _, new in new } }
            case "add":
                let id = UUID().uuidString
                var row = Self.newRecord(id: id)
                row.merge(body) { _, value in value }
                row["region_override"] = body["region"]
                rows.append(row)
                return (200, ["success": true, "id": id])
            case "edit", "delete":
                guard let id = body["id"] as? String, let i = rows.firstIndex(where: { $0["id"] as? String == id })
                else { return (400, ["error": "invalidServerId"]) }
                if action == "delete" { rows.remove(at: i) }
                else {
                    let region = rows[i]["region"]
                    rows[i].merge(body) { _, value in value }
                    rows[i]["region_override"] = body["region"]
                    if body["region"] as? String == "" { rows[i]["region"] = region }
                }
            case "save_order":
                if let order = body["orders"] as? [String] {
                    rows = order.compactMap { id in rows.first { $0["id"] as? String == id } }
                }
            case "d1_usage":
                let today = ["workersRequests": 28470, "rowsRead": 1180600, "rowsWritten": 6840,
                             "durableObjectsRequests": 8120, "durableObjectsDuration": 256]
                return (200, ["success": true, "usage": ["today": today, "yesterday": today.mapValues { $0 + 817 }]])
            case "logout": break
            default: return (400, ["error": "invalidAction"])
            }
            return (200, ["success": true])
        }
    }
}
#endif
