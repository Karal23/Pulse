#if os(Android)
import Foundation
import PulseCore

// Only the editable values and status flags cross the bridge. In particular,
// notification credentials and the App password stay on the Swift side.
private func probeFields(names: [Probe: String]? = nil, targets: [Probe: String]) -> Object {
    var result: Object = ["probes": Probe.allCases.map { ["id": $0.rawValue, "title": $0.defaultName] }]
    for probe in Probe.allCases {
        if let names { result["label." + probe.rawValue] = names[probe] ?? "" }
        result["address." + probe.rawValue] = targets[probe] ?? ""
    }
    return result
}

extension ServerConfiguration {
    var reportingFields: Object {
        var fields = probeFields(targets: targets)
        fields["collectInterval"] = collectInterval
        fields["reportInterval"] = reportInterval
        fields["socketInterval"] = socketInterval
        fields["connection"] = connection
        fields["pingMode"] = pingMode
        fields["autoUpdate"] = autoUpdate
        fields["silenceOffline"] = silenceOffline
        fields["receiveCorrection"] = receiveCorrection
        fields["transmitCorrection"] = transmitCorrection
        return fields
    }

    mutating func editReporting(_ args: [String: String]) {
        collectInterval = args["collectInterval"].flatMap(Int.init) ?? collectInterval
        reportInterval = args["reportInterval"].flatMap(Int.init) ?? reportInterval
        socketInterval = args["socketInterval"].flatMap(Int.init) ?? socketInterval
        connection = args["connection"] ?? connection
        pingMode = args["pingMode"] ?? pingMode
        autoUpdate = args["autoUpdate"].flatMap(Bool.init) ?? autoUpdate
        silenceOffline = args["silenceOffline"].flatMap(Bool.init) ?? silenceOffline
        receiveCorrection = args["receiveCorrection"] ?? receiveCorrection
        transmitCorrection = args["transmitCorrection"] ?? transmitCorrection
        for probe in Probe.allCases {
            if let address = args["address." + probe.rawValue] { targets[probe] = address }
        }
    }
}

extension SiteSettings {
    func editorFields() throws -> Object {
        var fields = probeFields(names: probeNames, targets: probeTargets)
        fields["name"] = title
        fields["appPasswordEnabled"] = appPasswordEnabled
        fields["verification"] = verification
        fields["loginVerification"] = loginVerification
        fields["visible"] = visible
        fields["showPrice"] = showPrice
        fields["showTraffic"] = showTraffic
        fields["showExpiry"] = showExpiry
        fields["showProbes"] = showProbes
        fields["discovery"] = discovery
        fields["sockets"] = sockets
        fields["hours"] = hours.sorted()
        fields["historyPoints"] = historyPoints
        fields["timeout"] = timeout
        fields["notificationChannel"] = notificationChannel
        fields["offlineMinutes"] = offlineMinutes
        fields["trafficAlert"] = trafficAlert
        fields["expiryReminder"] = expiryReminder
        fields["reminderHour"] = reminderHour
        fields["timezone"] = timezone
        fields["rules"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(rules))
        return fields
    }

    mutating func edit(_ args: [String: String], servers: [AdminServer]) throws {
        func number(_ key: String, _ original: Int, _ allowed: (Int) -> Bool) throws -> Int {
            guard let text = args[key] else { return original }
            guard let n = Int(text), allowed(n) else { throw AdminError.input("请检查时段和提醒阈值。") }
            return n
        }
        visible = args["visible"].flatMap(Bool.init) ?? visible
        showPrice = args["showPrice"].flatMap(Bool.init) ?? showPrice
        showExpiry = args["showExpiry"].flatMap(Bool.init) ?? showExpiry
        showTraffic = args["showTraffic"].flatMap(Bool.init) ?? showTraffic
        showProbes = args["showProbes"].flatMap(Bool.init) ?? showProbes
        discovery = args["discovery"].flatMap(Bool.init) ?? discovery
        sockets = args["sockets"].flatMap(Bool.init) ?? sockets
        timeout = args["timeout"] ?? timeout
        historyPoints = try number("historyPoints", historyPoints) { [60, 120, 180, 240].contains($0) }
        if let encoded = args["hours"] {
            guard let values = try? JSONDecoder().decode([Int].self, from: Data(encoded.utf8)),
                  values.allSatisfy((0...23).contains) else { throw AdminError.input("请检查上报时段。") }
            hours = Set(values)
        }
        for probe in Probe.allCases {
            if let label = args["label." + probe.rawValue] { probeNames[probe] = label }
            if let address = args["address." + probe.rawValue] { probeTargets[probe] = address }
        }
        offlineMinutes = try number("offlineMinutes", offlineMinutes) { $0 == 0 || (2...30).contains($0) }
        trafficAlert = try number("trafficAlert", trafficAlert, (0...100).contains)
        expiryReminder = args["expiryReminder"] ?? expiryReminder
        reminderHour = try number("reminderHour", reminderHour, (0...23).contains)
        if let zone = args["timezone"] {
            guard ["Asia/Shanghai", "UTC", timezone].contains(zone) else { throw AdminError.input("请检查提醒时区。") }
            timezone = zone
        }
        if let encoded = args["rules"] {
            guard let next = try? JSONDecoder().decode([ResourceRule].self, from: Data(encoded.utf8)),
                  Set(next.map(\.id)).count == next.count else { throw AdminError.input("请检查资源提醒规则。") }
            let ids = Set(servers.map(\.id))
            for rule in next {
                let original = rules.first { $0.id == rule.id }
                guard !rule.id.isEmpty, ["cpu", "ram", "disk", "netIn", "netOut", "tcpConn", "udpConn"].contains(rule.metric),
                      (5...10).contains(Int(rule.intervalMinutes) ?? -1), ["average", "continuous"].contains(rule.mode),
                      Set(rule.servers).isSubset(of: ids.union(original?.servers ?? []))
                else { throw AdminError.input("请检查指标、观察时长和服务器范围。") }
                try rule.validate()
            }
            rules = next
        }
    }
}
#endif
