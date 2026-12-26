import Foundation

extension Probe {
    package var addressKey: String {
        rawValue.hasPrefix("node") ? rawValue : "custom_" + rawValue
    }
}

extension KeyedDecodingContainer<Key> {
    // D1 can send the same setting as a number or as TEXT, including the "0" sentinel.
    func setting(_ key: String) -> String {
        if let value = string(key) { return value }
        if let value = try? decode(Int.self, forKey: Key(key)) { return String(value) }
        if let value = try? decode(Double.self, forKey: Key(key)) { return String(value) }
        if let value = try? decode(Bool.self, forKey: Key(key)) { return String(value) }
        return ""
    }
}

package struct AdminServer: Identifiable, Equatable, Decodable, Sendable {
    package let id: String
    package let online: Bool
    package let effectiveRegion: String
    package let agentVersion: String
    package let configuration: ServerConfiguration
    package let canEdit: Bool

    package init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        guard let id = fields.string("id") else { throw AdminError.invalidResponse }
        self.id = id
        online = fields.flag("is_online") == true
        effectiveRegion = fields.setting("region")
        agentVersion = fields.setting("agent_version")
        let config = ServerConfiguration(fields)
        configuration = config
        canEdit = fields.contains(Key("region_override")) &&
            config.payload.keys.allSatisfy { fields.contains(Key($0)) }
    }
}

package struct ServerConfiguration: Equatable, Sendable {
    package var name = ""
    package var group = "Default"
    package var region = ""
    package var interfaces = ""
    package var tags = ""
    package var note = ""
    package var price = ""
    package var currency = "¥"
    package var cycle = "month"
    package var renews = false
    package var expiry = ""
    package var limit = ""
    package var method = "total"
    package var alertPercent = ""
    package var resetDay = 1
    package var receiveCorrection = ""
    package var transmitCorrection = ""
    package var collectInterval = 0
    package var reportInterval = 60
    package var socketInterval = 2
    package var connection = "auto"
    package var pingMode = "tcp"
    package var autoUpdate = false
    package var silenceOffline = false
    package var hidden = false
    package var targets: [Probe: String] = [:]

    package init() {}

    init(_ fields: KeyedDecodingContainer<Key>) {
        name = fields.setting("name")
        group = fields.setting("server_group")
        // region may come from the agent. Only the explicit override may be saved.
        region = fields.setting("region_override")
        interfaces = fields.setting("interface")
        tags = fields.setting("tags")
        note = fields.setting("note")
        price = fields.setting("price")
        currency = fields.setting("currency")
        cycle = fields.setting("billing_cycle")
        renews = fields.flag("auto_renewal") == true
        expiry = fields.setting("expire_date")
        limit = fields.setting("traffic_limit")
        method = fields.setting("traffic_calc_type")
        alertPercent = fields.setting("traffic_alert_percent")
        resetDay = Int(fields.setting("reset_day")) ?? -1
        receiveCorrection = fields.setting("rx_correction")
        transmitCorrection = fields.setting("tx_correction")
        collectInterval = Int(fields.setting("collect_interval")) ?? -1
        reportInterval = Int(fields.setting("report_interval")) ?? -1
        socketInterval = Int(fields.setting("wss_report_interval")) ?? -1
        connection = fields.setting("connection_mode")
        pingMode = fields.setting("ping_mode")
        autoUpdate = fields.flag("auto_update") == true
        silenceOffline = fields.flag("offline_notify_disabled") == true
        hidden = fields.flag("is_hidden") == true
        for probe in Probe.allCases { targets[probe] = fields.setting(probe.addressKey) }
    }

    func validateIdentity() throws {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.utf16.count > 100 {
            throw AdminError.input("请填写服务器名称，最多 100 个字符。")
        }
        if region.utf8.count > 16 || !region.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0)
            || (48...57).contains($0) || $0 == 95 || $0 == 45 }) {
            throw AdminError.input("地区代码最多 16 位，可用英文字母、数字、连字符和下划线。")
        }
    }

    func validate() throws {
        try validateIdentity()
        guard note.utf16.count <= 500 else { throw AdminError.input("备注最多 500 个字符。") }
        guard tags.split(separator: ",").count <= 12,
              tags.split(separator: ",").allSatisfy({ $0.utf16.count <= 32 }) else {
            throw AdminError.input("最多填写 12 个标签，每个最多 32 个字符。")
        }
        guard [0, 1, 2, 5, 10].contains(collectInterval), [30, 60, 120, 180].contains(reportInterval),
              (1...5).contains(socketInterval), (0...31).contains(resetDay),
              ["auto", "http"].contains(connection), ["icmp", "tcp"].contains(pingMode) else {
            throw AdminError.input("请检查采集、上报、重置日和探测方式。")
        }
        if !price.isEmpty, price != "-1", Double(price).map({ $0.isFinite && $0 >= 0 }) != true {
            throw AdminError.input("请检查套餐价格。")
        }
        if !limit.isEmpty, Double(limit).map({ $0.isFinite && $0 >= 0 }) != true {
            throw AdminError.input("请检查流量上限。")
        }
        if !alertPercent.isEmpty, !(0...100).contains(Int(alertPercent) ?? -1) {
            throw AdminError.input("流量提醒应为 0 到 100 的整数。")
        }
        for correction in [receiveCorrection, transmitCorrection] where !correction.isEmpty {
            guard let value = Double(correction), (0...1_000_000).contains(value) else {
                throw AdminError.rejection("invalidTrafficCorrection")
            }
        }
    }

    var identity: [String: Any] {
        ["name": name.trimmingCharacters(in: .whitespacesAndNewlines),
         "server_group": group.isEmpty ? "Default" : group, "region": region.uppercased(), "interface": interfaces]
    }

    var payload: [String: Any] {
        var fields: [String: Any] = [
            "tags": tags, "note": note, "price": price, "currency": currency, "billing_cycle": cycle,
            "auto_renewal": renews, "expire_date": expiry, "traffic_limit": limit, "traffic_calc_type": method,
            "traffic_alert_percent": alertPercent, "reset_day": resetDay, "rx_correction": receiveCorrection,
            "tx_correction": transmitCorrection, "collect_interval": collectInterval, "report_interval": reportInterval,
            "wss_report_interval": socketInterval, "connection_mode": connection, "ping_mode": pingMode,
            "auto_update": autoUpdate, "offline_notify_disabled": silenceOffline, "is_hidden": hidden
        ]
        for probe in Probe.allCases { fields[probe.addressKey] = targets[probe] ?? "" }
        fields.merge(identity) { _, value in value }
        return fields
    }
}
