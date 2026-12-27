#if os(Android)
import Foundation
import PulseCore

// Keep protocol details and all billing calculations on the Swift side.
// Do not serialize Panel, PanelLibrary, request headers, or login tokens here.
@MonitorActor enum AndroidViewData {
    private static let measurements: [(String, Metric)] = [
        ("cpu", .cpu), ("memory", .memory), ("disk", .disk),
        ("down", .download), ("up", .upload)
    ]

    private static let otherReadings: [(String, AdditionalReading)] = [
        ("load0", .load1), ("load1", .load5), ("load2", .load15),
        ("processes", .processes), ("tcp_conn", .tcp), ("udp_conn", .udp), ("swap", .swap),
        ("readBytes", .readBytes), ("writeBytes", .writeBytes), ("read", .reads), ("write", .writes),
        ("wait", .wait), ("utilization", .utilization)
    ]

    static func state(_ monitor: Monitor) -> Object {
        let panels: [Object] = monitor.library.entries.map { entry in
            let panel = entry.panel
            return ["id": entry.id.absoluteString, "title": panel.title,
                    "backend": panel.backend.rawValue, "kind": panel.backend.title,
                    "agent": panel.userAgent ?? "", "address": panel.addressLabel, "nickname": panel.nickname ?? "",
                    "readOnly": !panel.password.isEmpty, "signedIn": panel.account != nil, "user": panel.account?.username ?? ""]
        }
        var root: Object = ["panels": panels, "title": monitor.title,
                            "combined": monitor.combined, "session": monitor.sessionID.uuidString]
        root["selected"] = monitor.panel?.url.absoluteString
        root["manager"] = !monitor.combined && monitor.panel.map { monitor.admin != nil || NodeManager(client: monitor.client, panel: $0) != nil } == true
        root["problem"] = monitor.problem.map { monitor.panel?.message(for: $0) ?? $0.localizedDescription }
        if monitor.combined, !monitor.failures.isEmpty { root["partial"] = monitor.scopeSubtitle(fallback: "") }
        guard let snapshot = monitor.snapshot else { return root }
        let dashboard = snapshot.dashboard, scope = snapshot.cluster, survey = snapshot.survey
        let plan = PlanSummary(scope)
        root["timestamp"] = scope.date.timeIntervalSince1970
        root["groups"] = dashboard.groups
        root["group"] = scope.group
        root["outside"] = scope.outsideIssues
        root["base"] = scope.trafficBase
        root["monthlyTitle"] = scope.members.contains { $0.backend != .cf } ? "本期流量" : "本月流量"
        root["online"] = scope.online.count
        root["alert"] = scope.attention.count
        let traffic = scope.networkTraffic
        if traffic.cumulative { root["cumulative"] = traffic.bytes }
        else { root["monthly"] = traffic.bytes }
        root["monthlyPartial"] = traffic.bytes != nil && !traffic.complete
        root["remaining"] = plan.remaining
        root["limited"] = plan.limited
        root["measured"] = plan.measured
        root["lowest"] = plan.lowest?.id
        root["used"] = plan.used
        root["capacity"] = plan.capacity
        root["expired"] = plan.expired
        root["expiring"] = plan.expiring
        root["over"] = plan.over
        root["nearest"] = plan.nearest?.id
        for (name, metric) in measurements {
            if metric.isSpeed {
                root[name] = scope.transfer(metric).total
                root[name + "Trend"] = monitor.traffic.trend(metric).points.map(\.value)
            } else {
                let resource = scope.resource(metric)
                root[name] = resource.percent
                root[name + "Total"] = resource.capacity
            }
        }
        let probes = Dictionary(grouping: survey.lines, by: { $0.server.id })
        let pins = monitor.pins
        let priority = dashboard.priorities(at: scope.date)
        root["servers"] = scope.members.map { server in
            var row = self.server(server, scope: scope)
            row["pinned"] = pins.contains(server.id)
            row["priority"] = priority[server.id]
            if let panel = monitor.context(for: server)?.panel {
                row["week"] = switch panel.backend {
                case .cf: panel.account != nil || !panel.password.isEmpty
                case .monitor: (server.historyDays ?? 0) >= 7
                case .nezha: false
                case .komari, .lite: true
                }
            }
            let lines = probes[server.id] ?? []
            let rises = lines.count { $0.elevated }
            if server.isOnline(at: scope.date), rises > 0 || server.metrics.needsAttention {
                row["attention"] = server.metrics.attentionSummary(elevatedRoutes: rises)
            }
            row["lines"] = lines.map { line -> Object in
                var reading: Object = ["label": server.name(for: line.probe, on: dashboard),
                    "probe": line.probe.rawValue, "elevated": line.elevated, "active": line.active,
                    "pingHistory": line.history.map(\.ping), "lossHistory": line.history.map(\.loss),
                    "elevatedHistory": line.history.map(line.isElevated)]
                reading["ping"] = line.latest.ping
                reading["loss"] = line.latest.loss
                reading["median"] = line.median
                return reading
            }
            return row
        }
        root["intervals"] = survey.dates.map(\.timeIntervalSince1970)
        root["intervalSeconds"] = survey.window.duration
        return root
    }

    private static func server(_ server: Server, scope: Cluster) -> Object {
        let metrics = server.metrics, plan = server.plan
        var row: Object = ["id": server.id, "name": server.name, "kind": server.backend.title,
            "online": server.isOnline(at: scope.date), "alert": metrics.needsAttention,
            "group": server.groupKey, "base": plan.trafficBase, "traffic": plan.showsTraffic,
            "expiry": plan.showsExpiry, "method": plan.method.rawValue]
        if server.backend == .nezha { row["latencyOnly"] = true }
        row["os"] = server.os
        row["kernel"] = server.kernel
        row["arch"] = server.arch
        row["processor"] = server.cpuModel
        row["physical"] = server.physicalCores
        row["agent"] = server.agentVersion
        row["tag"] = server.tags
        row["region"] = server.region
        row["note"] = server.publicNote
        row["virtualization"] = server.virtualization
        row["nic"] = server.networkInterface
        row["ipv4"] = server.ipv4
        row["ipv6"] = server.ipv6
        row["connection"] = server.connectionMode
        row["probeMode"] = server.pingMode
        row["sampleInterval"] = server.collectionInterval
        row["reportInterval"] = server.reportInterval
        row["socketInterval"] = server.socketInterval
        row["graphics"] = metrics.graphics
        row["sensors"] = server.sensors?.map { ["name": $0.name, "temperature": $0.temperature] as Object }
        row["devices"] = server.devices?.map { device -> Object in
            var item: Object = ["name": device.name]
            item["utilization"] = device.utilization
            item["memory"] = device.memoryPercent
            item["temperature"] = device.temperature
            return item
        }
        row["updated"] = server.lastUpdated?.timeIntervalSince1970
        row["booted"] = server.bootedAt?.timeIntervalSince1970
        for (key, metric) in measurements { row[key] = metrics.value(metric) }
        for field in Measurements.Field.allCases {
            if !plan.showsTraffic && server.backend != .nezha &&
                [.net_rx, .net_tx, .net_rx_monthly, .net_tx_monthly].contains(field) { continue }
            row[field.rawValue] = metrics[field]
        }
        for (key, reading) in otherReadings { row[key] = metrics.reading(reading) }
        row["price"] = plan.price
        row["cycle"] = plan.cycle
        row["currency"] = plan.currency
        if let lite = plan.lite {
            row["bandwidth"] = lite.bandwidth
            row["resetAt"] = lite.nextReset?.timeIntervalSince1970
            row["expiresAt"] = lite.expires?.timeIntervalSince1970
            row["residual"] = lite.residual
        }
        if plan.showsTraffic {
            row["todayReceived"] = server.todayReceived
            row["todaySent"] = server.todaySent
            row["reset"] = plan.resetDay
            row["cycleMode"] = server.trafficCycle?.mode.rawValue
            row["calibrated"] = server.trafficCycle?.calibrated
            row["periodStart"] = server.trafficCycle?.start?.timeIntervalSince1970
            row["periodEnd"] = server.trafficCycle?.end?.timeIntervalSince1970
        }
        if plan.showsExpiry { row["renews"] = plan.renews }
        row["days"] = plan.daysLeft(at: scope.billingDay)
        row["countdown"] = plan.expiry == nil ? nil : plan.countdown(at: scope.billingDay)
        row["remaining"] = server.allowance?.remaining
        row["used"] = plan.counted(metrics)
        row["percent"] = server.allowance?.percent
        row["limit"] = plan.limit
        row["alertPercent"] = plan.alertPercent
        return row
    }

    static func history(_ series: HistorySeries, server: Server, dashboard: Dashboard,
                        probe: String?, interval: DateInterval?) -> Object {
        let window = HistoryWindow(history: series.samples, server: server, period: series.period,
            fetched: series.fetched, probeSummary: series.probeSummary)
        var result: Object = ["id": server.id, "hours": series.period.rawValue,
            "expires": series.expires.timeIntervalSince1970,
            "start": window.domain.lowerBound.timeIntervalSince1970,
            "end": window.domain.upperBound.timeIntervalSince1970,
            "dates": window.samples.map { $0.date.timeIntervalSince1970 }]
        if let interval, let target = window.probes.first(where: { $0.rawValue == probe }) {
            result["arrival"] = window.lastSample(for: target, in: interval)?.date.timeIntervalSince1970
        }
        func append(_ key: String, _ metric: Metric, _ trend: Trend) {
            result[key] = window.samples.map { $0.metrics.value(metric) }
            result[key + "Mean"] = trend.mean
            if let peak = trend.peak {
                let scale = TrendScale(metric: metric, peak: peak.value)
                result[key + "Peak"] = peak.value
                result[key + "PeakAt"] = peak.date.timeIntervalSince1970
                result[key + "Scale"] = scale.maximum
                result[key + "Divisor"] = scale.divisor
                result[key + "Unit"] = scale.unit
            }
        }
        for (key, metric) in measurements {
            if let trend = window.trends[metric] { append(key, metric, trend) }
        }
        for (key, reading) in otherReadings where window.additional.contains(reading) {
            append(key, .extra(reading), Trend(samples: window.samples, metric: .extra(reading)))
        }
        result["latencyMin"] = window.latencyRange?.lowerBound
        result["latencyMax"] = window.latencyRange?.upperBound
        result["lines"] = window.probes.map { probe -> Object in
            var item: Object = ["probe": probe.rawValue, "label": server.name(for: probe, on: dashboard),
             "ping": window.samples.map { $0.metrics.value(.ping(probe)) },
             "loss": window.samples.map { $0.metrics.value(.loss(probe)) }]
            let trend = window.trends[.ping(probe)]
            let distribution = trend?.latencyDistribution
            item["mean"] = trend?.mean
            item["peak"] = trend?.peak?.value
            item["median"] = distribution?.median
            item["p95"] = distribution?.p95
            return item
        }
        return result
    }
}
#endif
