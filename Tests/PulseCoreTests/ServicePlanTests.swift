import Foundation
import Testing
@testable import PulseCore

private func panel(_ rows: String, config: String = "{}") throws -> Dashboard {
    try JSONDecoder().decode(Dashboard.self, from: Data("""
    {"servers":[\(rows)],"sysConfig":\(config)}
    """.utf8))
}

@Test func allowanceUsesEachPlanAndNeverBorrowsFromOtherHosts() throws {
    let data = try panel("""
    {"id":"a","traffic_limit":"1.5","net_rx_monthly":1073741824,"net_tx_monthly":"1073741824"},
    {"id":"b","traffic_limit":" 1 ","traffic_calc_type":"dl","net_rx_monthly":0},
    {"id":"c","traffic_limit":1,"traffic_calc_type":"ul","net_tx_monthly":536870912},
    {"id":"d","traffic_limit":3,"traffic_calc_type":"max","net_rx_monthly":1073741824,"net_tx_monthly":2147483648},
    {"id":"e","traffic_limit":"0","net_rx_monthly":1,"net_tx_monthly":1},
    {"id":"f","traffic_limit":"50","net_tx_monthly":20},
    {"id":"g","traffic_limit":1,"traffic_calc_type":"max","net_rx_monthly":0}
    """)
    let gb = 1_073_741_824.0
    #expect(data.servers.map { $0.allowance?.remaining } == [0, gb, gb/2, gb, nil, nil, nil])
    #expect(data.servers[0].allowance?.overage == gb/2)
    #expect(data.servers[3].allowance?.used == 2 * gb)
    let plans = PlanSummary(Cluster(data, at: .now))
    #expect(plans.remaining == 2.5 * gb)
    #expect(plans.over == 1)
    #expect(plans.limited == 6)
    #expect(plans.measured == 4)
    #expect(plans.capacity == 6.5 * gb)
    #expect(plans.used == 4.5 * gb)
}

@Test func planDatesUseShanghaiCalendarAndSeparateExpiredFromUpcoming() throws {
    let data = try panel("""
    {"id":"past","expire_date":"2026-12-30","server_group":"one"},
    {"id":"today","expire_date":"2026-12-31","auto_renewal":"1","server_group":"one"},
    {"id":"next","expire_date":"2027-01-07","server_group":"two","currency":"¥","price":"10","billing_cycle":"year"},
    {"id":"later","expire_date":"2027-01-08","server_group":"two"},
    {"id":"invalid","expire_date":"2027-02-29"},
    {"id":"leap","expire_date":"2028-02-29"}
    """)
    let now = try Date.ISO8601FormatStyle().parse("2026-12-30T16:00:00Z")
    var snapshot = DashboardSnapshot(data, at: now.addingTimeInterval(-1), group: nil)
    #expect(snapshot.cluster.billingDay < now)
    snapshot.apply([], at: now)
    #expect(snapshot.cluster.billingDay == now)
    #expect(PlanSummary(snapshot.cluster).nearest?.id == "today")
    let plans = PlanSummary(Cluster(data, at: now))
    #expect(data.servers.map { $0.plan.daysLeft(at: now) }.prefix(5) == [-1,0,7,8,nil])
    #expect(data.servers[1].plan.daysLeft(at: now.addingTimeInterval(-1)) == 1)
    #expect(data.servers[1].plan.renews == true)
    #expect(data.servers[0].plan.renews == nil)
    #expect(plans.nearest?.id == "today")
    #expect(plans.dated == 5)
    #expect(plans.expired == 1)
    #expect(plans.expiring == 2)
    #expect(plans.remaining == nil)
    let group = PlanSummary(Cluster(data, at: now, group: "two"))
    #expect(group.nearest?.id == "next" && group.expiring == 1)
    #expect(group.nearest?.plan.price == "10")
    #expect(PlanSummary(Cluster(data, at: now.addingTimeInterval(86400), group: "one")).nearest == nil)
}

@Test func hiddenAndInvalidPlanFieldsDontLeakIntoSummary() throws {
    let data = try panel("""
    {"id":"a","traffic_limit":1,"net_rx_monthly":0,"net_tx_monthly":0,"price":"9","expire_date":"2028-02-29"}
    """, config: #"{"show_expire":false,"show_price":false,"show_tf":false}"#)
    let server = data.servers[0]
    #expect(server.plan.limit == nil)
    #expect(server.plan.price == nil)
    #expect(server.plan.expiry == nil)
    #expect(server.allowance == nil)
    let invalid = try panel(#"{"id":"b","traffic_limit":"NaN","reset_day":32,"expire_date":"0000-00-00"}"#)
    #expect(invalid.servers[0].plan.resetDay == nil)
    #expect(invalid.servers[0].plan.expiry == nil)
    #expect(invalid.servers[0].plan.limit == nil)
}

@Test func expiryCountdownKeepsDayUnitsAcrossMonthsAndYears() throws {
    let start = try Date.ISO8601FormatStyle().parse("2026-12-30T16:00:00Z")
    let value = try panel(#"{"id":"example","expire_date":"2026-12-31"},{"id":"unset"}"#)
    let plan = value.servers[0].plan
    for days in [1, 7, 8, 31, 32, 62, 205, 1096] {
        let date = start.addingTimeInterval(-Double(days) * 86400)
        #expect(plan.countdown(at: date) == "\(days) 天后到期")
    }
    #expect(plan.countdown(at: start.addingTimeInterval(-1)) == "1 天后到期")
    #expect(plan.countdown(at: start) == "今天到期")
    #expect(plan.countdown(at: start.addingTimeInterval(86399)) == "今天到期")
    #expect(plan.countdown(at: start.addingTimeInterval(172800)) == "已过期 2 天")
    #expect(value.servers[1].plan.countdown(at: start) == "未设到期日")
}

@Test func monthlyResetSurvivesInterleavedSocketReports() throws {
    let old = try panel("""
    {"id":"a","last_updated":1700000001,"cpu":12,"net_tx_monthly":200,"net_rx_monthly":300}
    """)
    var current = try panel("""
    {"id":"a","last_updated":1700000000,"traffic_limit":"2","net_tx_monthly":0,"net_rx_monthly":1}
    """)
    current.keepNewerReadings(from: old)
    #expect(current.servers[0].metrics.value(.cpu) == 12)
    #expect(current.servers[0].allowance?.used == 1)
}

@Test func additionalMeasurementsAcceptBothHistoryAndCurrentShapes() throws {
    let data = try panel("""
    {"id":"a","ip_v4":"1","ip_v6":"0","net_tx":1200,"net_rx":800,"load_avg":"0.42 0.35 0.1",
     "swap_total":256,"swap_used":64,"disk":{"read_bps":100,"write_bps":200,"util":63.5},
     "gpu_info":[{"name":"A","temperature":64}],"kernel_version":"6.10","agent_version":"1.2.3"}
    """)
    let server = data.servers[0]
    #expect(server.ipv4 == true && server.ipv6 == false)
    #expect(server.metrics.graphics?.first?.contains("64") == true)
    #expect(server.metrics.load == [0.42,0.35,0.1])
    #expect(server.metrics.value(.extra(.swap)) == 25)
    #expect(server.metrics.value(.extra(.readBytes)) == 100)
    #expect(server.metrics.value(.extra(.utilization)) == 63.5)
    #expect(server.metrics[.net_rx] == 800)
    let sample = try JSONDecoder().decode(Sample.self, from: Data(#"""
    {"timestamp":1700000000,"load":"1 2 3","gpu_info":"[{\"name\":\"gpu\"}]",
     "disk_read_bps":"321","disk_write_bps":11,"disk_await_ms":1.4,"disk_util":49,"swap_total":0}
    """#.utf8))
    #expect(sample.metrics.reading(.load15) == 3)
    #expect(sample.metrics.reading(.wait) == 1.4)
    #expect(sample.metrics.reading(.swap) == nil)
    #expect(sample.metrics.graphics == ["型号 gpu"])
    #expect(sample.metrics.reading(.writeBytes) == 11)
}
@Test func sharedLatencyRangeIgnoresFullLossAndLeavesGapsInEachTrace() throws {
    let server = try panel(#"{"id":"x"}"#).servers[0]
    let history = try JSONDecoder().decode([Sample].self, from: Data("""
    [
      {"timestamp":1700000000,"ping_ct":195,"loss_ct":0,"ping_cu":204,"ping_cm":215,"loss_cm":0},
      {"timestamp":1700000030,"ping_ct":196,"loss_ct":8,"ping_cu":201,"ping_cm":999,"loss_cm":100},
      {"timestamp":1700000060,"ping_ct":197,"loss_ct":0,"ping_cu":205,"ping_cm":212,"loss_cm":0}
    ]
    """.utf8))
    let window = HistoryWindow(history: history, server: server, period: .hour, fetched: history[2].date)
    #expect(window.latencyRange == 190...220)
    #expect(window.probes == [.ct, .cu, .cm])
    #expect(window.trends[.ping(.cm)]?.points.map(\.segment) == [1, 2])
    #expect(window.trends[.loss(.cm)]?.peak?.date == history[1].date)
    #expect(window.sample(at: 1 - 30.0 / 3600)?.metrics.value(.loss(.ct)) == 8)
    #expect(HistoryWindow(history: [], server: server, period: .hour, fetched: .now).latencyRange == nil)
}
@Test func regionAndTransferCountsRespectTheCurrentSelection() throws {
    let dashboard = try panel("""
    {"id":"a","region":"jp","last_updated":1700000010,"net_tx_monthly":200,"net_rx_monthly":300},
    {"id":"b","region":"JP","last_updated":1699995000,"net_tx_monthly":600,"net_rx_monthly":700},
    {"id":"c","region":"DE","last_updated":1700000020,"net_tx_monthly":200}
    """)
    let date = Date(timeIntervalSince1970: 1700000030)
    let whole = Cluster(dashboard, at: date)
    #expect(whole.regions.map(\.code) == ["JP", "DE"])
    #expect(whole.regions.map(\.count) == [2, 1])
    #expect(whole.regions.map(\.online) == [1, 1])
    #expect(whole.monthlyTraffic.bytes == 2000 && !whole.monthlyTraffic.complete)
    let subset = Cluster(dashboard, at: date, ids: ["a", "b"])
    #expect(subset.regions.map(\.count) == [2])
    #expect(subset.monthlyTraffic.bytes == 1800 && subset.monthlyTraffic.complete)
    let hidden = try panel(#"{"id":"d","net_rx_monthly":10,"net_tx_monthly":10}"#, config: #"{"show_tf":false}"#)
    #expect(Cluster(hidden, at: date).monthlyTraffic.bytes == nil)
}
@Test func lineSearchChangesCoverageWithoutMovingTheSamplingClock() throws {
    let data = try panel("""
    {"id":"a","last_updated":1700000010,"ping_ct":42,"loss_ct":8,"loss":[{"ts":1700000000,"ct":8}]},
    {"id":"b","last_updated":1700000015,"ping_ct":88,"loss_ct":0,"loss":[{"ts":1699999640,"ct":0}]},
    {"id":"c","last_updated":1700000015}
    """)
    let cluster = Cluster(data, at: Date(timeIntervalSince1970: 1700000020))
    let all = LineSurvey(cluster: cluster, window: ProbeWindow())
    let second = all.filtered(to: ["b"])
    #expect(all.current.affected == 1 && all.current.observed == 2)
    #expect(second.current.affected == 0 && second.current.observed == 1)
    #expect(second.dates == all.dates)
    #expect(second.history.last?.observed == 0 && second.history[18].observed == 1)
    let noProbe = all.filtered(to: ["c"])
    #expect(noProbe.lines.isEmpty && !noProbe.hasLossHistory)
    #expect(noProbe.lossImpact(at: 19).hosts == 0)
}
@Test func exhaustedQuotaIsZeroAndStillCountsAsTheLowestBalance() throws {
    let data = try panel("""
    {"id":"unused","traffic_limit":1,"net_rx_monthly":0,"net_tx_monthly":0},
    {"id":"full","traffic_limit":1,"net_rx_monthly":1073741824,"net_tx_monthly":0,"traffic_alert_percent":0}
    """)
    let plans = PlanSummary(Cluster(data, at: .now))
    #expect(plans.lowest?.id == "full")
    #expect(plans.lowest?.plan.alertPercent == 0)
    #expect(plans.over == 0 && plans.measured == 2)
}
