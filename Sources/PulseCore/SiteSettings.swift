import Foundation

package struct ResourceRule: Codable, Identifiable, Equatable, Sendable {
    package var id = UUID().uuidString
    package var name = ""
    package var metric = "cpu"
    package var threshold = "80"
    package var servers: [String] = []
    package var intervalMinutes = "5"
    package var mode = "average"

    package init() {}

    package var unit: String {
        switch metric {
        case "netIn", "netOut": "Mbps"
        case "tcpConn", "udpConn": "个"
        default: "%"
        }
    }

    package func validate() throws {
        let maximum: Double = unit == "%" ? 100 : unit == "Mbps" ? 100_000 : 10_000_000
        guard let n = Double(threshold), n > 0, n <= maximum, unit != "个" || n.rounded() == n else {
            throw AdminError.input("请填写大于零且不超过 \(Int(maximum)) \(unit) 的阈值。")
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf16.count <= 80 else {
            throw AdminError.input("请填写规则名称，最多 80 个字符。")
        }
        guard servers.count <= 1000 else { throw AdminError.input("每条规则最多指定 1000 台服务器。") }
    }
}

// get_settings may include deployment secrets. Retain only the fields used here.
package struct SiteSettings: Decodable, Equatable, Sendable {
    package let title: String
    package let appPasswordEnabled: Bool
    package let verification: Bool
    package let loginVerification: Bool
    package let notificationChannel: String
    package var visible: Bool
    package var showPrice: Bool
    package var showExpiry: Bool
    package var showTraffic: Bool
    package var showProbes: Bool
    package var discovery: Bool
    package var sockets: Bool
    package var hours: Set<Int>
    package var historyPoints: Int
    package var timeout: String
    package var offlineMinutes: Int
    package var expiryReminder: String
    package var reminderHour: Int
    package var timezone: String
    package var trafficAlert: Int
    package var probeNames: [Probe: String]
    package var probeTargets: [Probe: String]
    package var rules: [ResourceRule]

    package init(from decoder: Decoder) throws {
        let f = try decoder.container(keyedBy: Key.self)
        title = f.setting("site_title")
        appPasswordEnabled = !f.setting("app_password").isEmpty
        verification = f.flag("turnstile_enabled") == true
        loginVerification = verification || f.flag("turnstile_login_enabled") == true
        if f.flag("notification_webhook_enabled") == true {
            notificationChannel = "Webhook"
        } else if f.setting("tg_bot_token").hasPrefix("smtp://") {
            notificationChannel = "邮件"
        } else {
            notificationChannel = f.setting("tg_bot_token").isEmpty ? "未配置" : "Telegram"
        }
        guard let visible = f.flag("is_public") else { throw AdminError.invalidResponse }
        self.visible = visible
        showPrice = f.flag("show_price") ?? true
        showExpiry = f.flag("show_expire") ?? true
        showTraffic = f.flag("show_tf") ?? true
        showProbes = f.flag("show_three_net_details") ?? true
        discovery = f.flag("auto_discovery") == true
        sockets = f.flag("wss_report_enabled") ?? true
        hours = try f.decodeIfPresent(Set<Int>.self, forKey: Key("wss_report_hours")) ?? Set(0...23)
        historyPoints = Int(f.setting("long_history_points")) ?? 120
        timeout = f.string("frontend_ws_timeout_minutes") ?? "0"
        offlineMinutes = Int(f.setting("tg_notify")) ?? 0
        expiryReminder = f.string("expire_reminder") ?? "0"
        reminderHour = Int(f.setting("expire_notification_time")) ?? 12
        timezone = f.string("notification_timezone") ?? "UTC"
        trafficAlert = Int(f.setting("traffic_alert_threshold")) ?? 0
        probeNames = Dictionary(uniqueKeysWithValues: Probe.allCases.map { ($0, f.setting($0.nameKey)) })
        probeTargets = Dictionary(uniqueKeysWithValues: Probe.allCases.map { ($0, f.setting($0.addressKey)) })
        rules = try f.decodeIfPresent([ResourceRule].self, forKey: Key("resource_alert_rules")) ?? []
    }

    private var values: [String: String] {
        var result = [
            "is_public": String(visible), "show_price": String(showPrice), "show_expire": String(showExpiry),
            "show_tf": String(showTraffic), "show_three_net_details": String(showProbes),
            "auto_discovery": String(discovery), "wss_report_enabled": String(sockets),
            "long_history_points": String(historyPoints), "frontend_ws_timeout_minutes": timeout,
            "tg_notify": String(offlineMinutes), "expire_reminder": expiryReminder,
            "expire_notification_time": String(reminderHour), "notification_timezone": timezone,
            "traffic_alert_threshold": String(trafficAlert)
        ]
        for probe in Probe.allCases {
            result[probe.nameKey] = probeNames[probe]
            result[probe.addressKey] = probeTargets[probe]
        }
        return result
    }

    func changes(from original: Self) throws -> [String: Any] {
        let old = original.values
        var fields: [String: Any] = values.filter { old[$0.key] != $0.value }
        guard (0...1440).contains(Int(timeout) ?? -1) else {
            throw AdminError.input("连接超时应为 0 到 1440 分钟。")
        }
        guard (0...365).contains(Int(expiryReminder) ?? -1) else {
            throw AdminError.input("到期提醒应为 0 到 365 天。")
        }
        if hours != original.hours { fields["wss_report_hours"] = hours.sorted() }
        if rules != original.rules {
            guard rules.count <= 20 else { throw AdminError.input("最多设置 20 条资源提醒。") }
            for rule in rules { try rule.validate() }
            fields["resource_alert_rules"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(rules))
        }
        return fields
    }
}

extension AdminClient {
    package func settings() async throws -> SiteSettings {
        struct Response: Decodable { let settings: SiteSettings }
        let data = try await send("get_settings")
        guard let reply = try? JSONDecoder().decode(Response.self, from: data) else { throw AdminError.invalidResponse }
        return reply.settings
    }

    package func save(_ draft: SiteSettings, replacing original: SiteSettings) async throws {
        let changes = try draft.changes(from: original)
        if !changes.isEmpty { try await send("save_settings", fields: ["settings": changes]) }
    }
}
