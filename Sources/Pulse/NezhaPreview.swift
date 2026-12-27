#if DEBUG && (targetEnvironment(simulator) || os(Android))
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Isolated UI fixture. Public stream, login and history use their own wire
// formats so the app follows the same paths as an actual V1 panel.
enum NezhaPreview {
    private typealias Row = [String: Any]
    private static let names = ["东京 · 日和", "香港 · 星港", "新加坡 · 南风", "法兰克福 · 松林", "圣何塞 · 海岸", "赫尔辛基 · 极夜", "大阪 · 内部"]
    private static let unit = 1_073_741_824
    private static let hosts = ["nezha.test", "nz-lock.test"]

    private static func signed(_ request: URLRequest) -> Bool {
        request.value(forHTTPHeaderField: "Authorization") == "Bearer sample" ||
            request.value(forHTTPHeaderField: "Cookie") == "nz-jwt-vp=fixture"
    }

    static func frame(_ request: URLRequest) -> Data? {
        guard let url = request.url, hosts.contains(url.host() ?? "") else { return nil }
        guard url.path == "/api/v1/ws/server", url.host() != "nz-lock.test" || signed(request) else { return Data() }
        let now = Date.now
        return encode(["now": now.timeIntervalSince1970 * 1000, "online": 1, "servers": nodes(now, signed(request))])
    }

    private static func encode(_ value: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: value)
    }

    static func response(_ request: URLRequest) -> (Int, Data, [String: String])? {
        guard let url = request.url, hosts.contains(url.host() ?? "") else { return nil }
        let now = Date.now
        let headers = ["Content-Type": "application/json"]
        let authenticated = signed(request)
        let count = authenticated ? names.count : names.count - 1
        let path = url.path
        let input = PreviewProtocol.body(request).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
        func reply(_ data: Any) -> (Int, Data, [String: String]) {
            (200, encode(["success": true, "data": data]), headers)
        }
        switch path {
        case "/api/v1/server/details", "/api/v1/server/list":
            if authenticated { return (200, encode(["code": 0, "result": [["id": 1]]]), headers) }
            return (200, encode(["code": 403, "message": "访问此接口需要认证"]), headers)
        case "/view-password":
            if input?["Password"] == "sample" {
                return (302, Data(), ["Set-Cookie": "nz-jwt-vp=fixture; Path=/; Max-Age=86400; Secure; HttpOnly"])
            }
            return (200, Data(), headers)
        case _ where !path.hasPrefix("/api/v1/"): return (404, Data(), headers)
        case _ where url.host() == "nz-lock.test" && !authenticated:
            return (200, encode(["code": 403, "message": "访问受限"]), headers)
        case "/api/v1/login":
            guard input?["username"] == "demo", input?["password"] == "sample" else { return (400, Data(), headers) }
            return reply(["token": "sample", "expire": now.addingTimeInterval(259200).ISO8601Format()])
        case "/api/v1/server": return reply(nodes(now, authenticated))
        case "/api/v1/server-group":
            return reply([["group": ["name": "亚太"], "servers": authenticated ? [1, 2, 3, 7] : [1, 2, 3]],
                          ["group": ["name": "欧洲"], "servers": [4, 6]],
                          ["group": ["name": "美洲"], "servers": [5]]] as [Row])
        case "/api/v1/service":
            let usage = [317, 425, 121, 360, 80, 109, 124]
            let totals = Dictionary(uniqueKeysWithValues: (1...count).map { (String($0), usage[$0-1] * unit) })
            let start = Calendar.current.startOfDay(for: now).addingTimeInterval(-13 * 86400)
            let cycle: Row = ["name": "本期流量", "max": 500 * unit, "min": 0, "transfer": totals,
                              "from": start.ISO8601Format(), "to": start.addingTimeInterval(30 * 86400).ISO8601Format()]
            return reply(["cycle_transfer_stats": ["1": cycle]])
        case _ where path.hasPrefix("/api/v1/monitor/"):
            guard let id = Int(url.lastPathComponent), (1...count).contains(id) else { return (404, Data(), headers) }
            return (200, encode(["code": 0, "result": history(id, at: now)]), headers)
        default: return (404, Data(), headers)
        }
    }

    private static func nodes(_ now: Date, _ full: Bool) -> [Row] {
        let regions = ["JP", "HK", "SG", "DE", "US", "FI", "JP"]
        let deadlines = [29, 5, 47, 96, 14, 21, 32]
        let processors = [4, 2, 4, 8, 2, 4, 2]
        let cpu = [26.4, 18.2, 48.6, 12.5, 6.2, 24.8, 28.5]
        let ram = [57, 38, 71, 42, 22, 32, 40]
        let drive = [24, 50, 36, 58, 46, 29, 34]
        let calendar = Calendar(identifier: .gregorian)
        let count = full ? names.count : names.count - 1
        return (0..<count).map { index -> Row in
            let active = now.addingTimeInterval(index == 5 ? -4200 : -3)
            let due = calendar.date(byAdding: .day, value: deadlines[index], to: now)!
            let price: Row = ["amount": "$5.99", "endDate": due.ISO8601Format(), "cycle": "monthly", "autoRenewal": index == 0]
            let note = String(decoding: encode(["billingDataMod": price, "countryCode": regions[index]]), as: UTF8.self)
            let cores = processors[index]
            let host: Row = ["platform": "Debian", "platform_version": "13", "arch": "amd64",
                             "cpu": ["AMD EPYC 9B14 \(cores) Virtual Core"], "mem_total": cores * unit,
                             "disk_total": 16 * cores * unit, "swap_total": unit, "virtualization": "KVM", "version": "0.20.1"]
            let state: Row = ["cpu": cpu[index], "mem_used": cores * unit * ram[index] / 100,
                              "disk_used": 16 * cores * unit * drive[index] / 100, "swap_used": 16_777_216,
                              "net_in_speed": 3_892_113 / (index + 1), "net_out_speed": 1_537_638 / (index + 1),
                              "net_in_transfer": (284 + index * 47) * unit, "net_out_transfer": (129 + index * 21) * unit,
                              "process_count": 129 + index * 8, "tcp_conn_count": 368 - index * 25,
                              "udp_conn_count": 26 + index * 4, "load_1": cpu[index] / 24,
                              "load_5": cpu[index] / 27, "load_15": cpu[index] / 35, "uptime": 1_261_236 + index * 72815,
                              "temperatures": [["Name": "CPU", "Temperature": 42.5]]]
            return ["id": index + 1, "name": names[index], "display_index": names.count - index,
                    "host": host, "state": state, "country_code": regions[index], "public_note": note,
                    "last_active": active.ISO8601Format(), "hide_for_guest": index == 6]
        }
    }

    private static func history(_ id: Int, at now: Date) -> [Row] {
        let times = (0..<1440).map { (Int(now.timeIntervalSince1970 / 60) - 1439 + $0) * 60000 }
        return ["上海电信", "广州联通", "北京移动"].enumerated().map { index, label -> Row in
            let delays = times.indices.map { minute -> Double in
                let x = Double(minute) + Double(3 * id + index * 8)
                let base = Double([32, 18, 45, 157, 139, 183, 38][id - 1] + index * 22)
                let wave = 4 * sin(x / 4.6) + 2.9 * sin(x / 1.9) + 1.6 * cos(x / 0.47)
                let surge = id == 2 && index == 1 && minute > 1436 ? 37.0 : 0
                return base + wave + surge + (minute % (29 + index * 4) == 4 ? 13.0 : 0)
            }
            return ["server_id": id, "monitor_id": 10 + index, "monitor_name": label, "created_at": times, "avg_delay": delays]
        }
    }
}
#endif
