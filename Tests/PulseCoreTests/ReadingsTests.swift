import Foundation
import Testing
@testable import PulseCore

private func decode<T: Decodable>(_ json: String, into: T.Type) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(json.utf8))
}

@Test func sparseMeasurementsAndDisabledProbes() throws {
    let data = try decode("""
    {
      "servers":[{"id":"east","last_updated":1700000000000,"boot_time":"1690000000000",
        "ram_used":256,"ram_total":"1024","cpu":0.12,"disk_total":0,"disk_used":0,
        "ping_ct":false,"loss_ct":false,"ping_bd":8,"loss_bd":0,"ping_cu":0,"loss_cu":100,
        "ping":[{"ts":1700000000,"ct":false,"cu":0,"cm":null,"bd":8}]},
        {"id":"pending"}],
      "sysConfig":{"custom_bd_name":"出口"}
    }
    """, into: Dashboard.self)
    let server = try #require(data.server(id: "east"))
    #expect(server.name == "east")
    #expect(server.bootedAt == Date(timeIntervalSince1970: 1690000000))
    #expect(server.metrics.value(.cpu) == 0.12)
    #expect(server.metrics.value(.memory) == 25)
    #expect(server.metrics.value(.disk) == nil)
    #expect(server.metrics.value(.loss(.ct)) == nil)
    #expect(server.metrics.value(.loss(.bd)) == 0)
    #expect(server.metrics.value(.ping(.cu)) == nil)
    #expect(server.metrics.value(.loss(.cu)) == 100)
    #expect(server.latency.first?.values == [.bd: 8])
    #expect(data.name(for: .bd) == "出口")
    #expect(data.name(for: .ct) == "电信")
    #expect(server.isOnline(at: Date(timeIntervalSince1970: 1700000299)))
    #expect(!server.isOnline(at: Date(timeIntervalSince1970: 1700000300)))
    #expect(data.server(id: "pending")?.isOnline(at: .now) == false)
}

@Test func liveSamplesUseOnlyVisibleServersAndNeverRollBack() throws {
    var data = try decode("""
    {"servers":[{"id":"a","cpu":5,"last_updated":1700000000000,"disk_total":50,"disk_used":30},
                {"id":"removed"}],
     "latestReportUpdates":[{"serverId":"a","samples":[{"ts":1700000001,"data":{"cpu":"10","loss_ct":0}}]}]}
    """, into: Dashboard.self)
    #expect(data.server(id: "a")?.metrics.value(.cpu) == 10)
    let event = try decode("""
    {"type":"batchUpdate","updates":[
      {"serverId":"a","samples":[{"ts":1700000003000,"data":{"cpu":21,"loss_ct":false}},
                                   {"ts":1700000002000,"data":{"cpu":11}}]},
      {"serverId":"other","samples":[{"ts":1700000003000,"data":{"cpu":55}}]}]}
    """, into: LiveEvent.self)
    data.apply(try #require(event.updates))
    #expect(data.server(id: "other") == nil)
    let current = try #require(data.server(id: "a"))
    #expect(current.metrics.value(.cpu) == 21)
    #expect(current.metrics.value(.disk) == 60)
    #expect(current.metrics.value(.loss(.ct)) == nil)
    var refresh = try decode(#"{"servers":[{"id":"a","name":"new","last_updated":1700000000000}]}"#,
                             into: Dashboard.self)
    refresh.keepNewerReadings(from: data)
    #expect(refresh.server(id: "a")?.metrics.value(.cpu) == 21)
    #expect(refresh.server(id: "a")?.name == "new")
    #expect(refresh.server(id: "removed") == nil)
}

@Test func subscriptionIncludesVisibleIDs() throws {
    let message = try decode(Subscription.encode(["a","b"]), into: Subscription.self)
    #expect(message.scope == "all")
    #expect(message.type == "subscribe")
    #expect(message.ids == ["a","b"])
    #expect(throws: PanelError.invalidData) { try Subscription.encode([]) }
    #expect(throws: PanelError.invalidData) { try Subscription.encode((0...500).map(String.init)) }
}

@Test func invalidSnapshotsCannotMasqueradeAsEmptyServers() {
    for json in ["{}", #"{"servers":[{}]}"#, #"{"servers":[{"id":"a"},{"id":"a"}]}"#] {
        #expect(throws: (any Error).self) { try decode(json, into: Dashboard.self) }
    }
}

@Test func gapsAndSelection() throws {
    let rows = try decode("""
    [{"timestamp":1700000000,"cpu":5},{"timestamp":1700000060,"cpu":7},{"timestamp":1700000120},
     {"timestamp":1700000180,"cpu":20},{"timestamp":1700000780,"cpu":0},{"timestamp":1700000840,"cpu":3}]
    """, into: [Sample].self)
    let trend = Trend(samples: rows, metric: .cpu)
    #expect(trend.points.map(\.segment) == [1,1,2,3,3])
    #expect(trend.peak?.value == 20)
    #expect(trend.mean == 7)
    #expect(trend.closest(to: Date(timeIntervalSince1970: 1700000790))?.value == 0)
    #expect(Trend(samples: rows, metric: .disk).mean == nil)
}

@Test func meaningfulChartTicks() {
    let network = TrendScale(metric: .download, peak: 17.4 * 1048576)
    #expect(network.ticks.map { $0 / network.divisor } == [0, 5, 10, 15, 20])
    #expect(network.unit == " MB/s")
    #expect(TrendScale(metric: .loss(.ct), peak: 8).maximum == 8)
    #expect(TrendScale(metric: .memory, peak: 32).maximum == 100)
    #expect(TrendScale(metric: .cpu, peak: 0.3).maximum == 1)
    #expect(TrendScale(metric: .cpu, peak: 96).maximum == 100)
}

@Test func trendIncludesCurrentSampleOnlyWhenAtLeastAsFresh() throws {
    let latest = try decode(#"{"id":"a","last_updated":1700000060,"cpu":46}"#, into: Server.self)
    let history = try decode("""
    [{"timestamp":1700000000,"cpu":10},{"timestamp":1700000060,"cpu":20},{"timestamp":1700000120,"cpu":35}]
    """, into: [Sample].self)
    func cpu(_ samples: [Sample]) throws -> Trend {
        let window = HistoryWindow(history: samples, server: latest, period: .hour, fetched: history[2].date)
        return try #require(window.trends[.cpu])
    }
    let sameTime = try cpu(Array(history.prefix(2)))
    #expect(sameTime.points.map(\.value) == [10, 46])
    #expect(sameTime.points.map(\.segment) == [1, 1])
    #expect(sameTime.mean == 28)
    let extra = try cpu([history[0]])
    #expect(extra.points.last?.date == latest.lastUpdated)
    #expect(extra.points.count == 2)
    #expect(extra.points.map(\.segment) == [1, 2])
    let older = try cpu(history)
    #expect(older.points.map(\.value) == [10, 20, 35])
    #expect(try cpu([]).points.isEmpty)
}

@Test func sameTimeReportsKeepHistoricalFieldsAndOrderedProbes() throws {
    let server = try decode("""
    {"id":"a","last_updated":1700000010,"cpu":81,
     "ping":[{"ts":1700000010,"ct":75},{"ts":1700000000,"ct":65}]}
    """, into: Server.self)
    #expect(server.latency.compactMap { $0.values[.ct] } == [65, 75])
    let history = try decode("""
    [{"timestamp":1700000010,"cpu":20,"ping_ct":75,"net_out_speed":400,"net_in_speed":50}]
    """, into: [Sample].self)
    let window = HistoryWindow(history: history, server: server, period: .hour, fetched: history[0].date)
    #expect(window.samples.count == 1)
    #expect(window.probes == [.ct])
    #expect(window.sample(at: 1)?.metrics.value(.cpu) == 81)
    #expect(window.sample(at: 1)?.metrics.value(.ping(.ct)) == 75)
    #expect(window.maximum(for: .download) == 400)
    #expect(window.maximum(for: .upload) == 400)
}

@Test func newerHistoryDrivesReadoutAndMarkerTogether() throws {
    let server = try decode(#"{"id":"a","last_updated":1700000000,"cpu":3,"net_in_speed":800}"#, into: Server.self)
    let history = try decode("""
    [{"timestamp":1700000000,"cpu":3,"net_in_speed":800},{"timestamp":1700000060,"net_in_speed":420}]
    """, into: [Sample].self)
    let window = HistoryWindow(history: history, server: server, period: .hour, fetched: history[1].date)
    #expect(window.latest.value(.download) == 420)
    #expect(window.latestDate == window.trends[.download]?.points.last?.date)
    #expect(window.latest.value(.download) == window.trends[.download]?.points.last?.value)
    #expect(window.latest.value(.cpu) == nil)
    let empty = HistoryWindow(history: [], server: server, period: .hour, fetched: history[1].date)
    #expect(empty.latestDate == server.lastUpdated)
    #expect(empty.latest.value(.download) == 800)
    #expect(empty.trends[.download]?.points.isEmpty == true)
}

@Test func priorityIsAStableSnapshotUntilRefreshed() throws {
    var dashboard = try decode("""
    {"servers":[{"id":"good","last_updated":1700000000,"cpu":37},
                {"id":"high","last_updated":1700000000,"loss_ct":8},
                {"id":"old","last_updated":1699999700,"cpu":99}]}
    """, into: Dashboard.self)
    let now = Date(timeIntervalSince1970: 1700000000)
    let first = dashboard.priorities(at: now)
    let report = try decode("""
    {"serverId":"good","samples":[{"ts":1700000010,"data":{"cpu":94}}]}
    """, into: Report.self)
    dashboard.apply([report])
    #expect(first == ["old": 0, "high": 1])
    #expect(dashboard.priorities(at: now.addingTimeInterval(10))["good"] == 1)
}

@Test func attentionUsesOnlyReportedPressureAndLoss() throws {
    let quiet = try decode(#"{"cpu":89.9,"disk_total":0,"ping_ct":false,"loss_ct":false,"ping_cu":65,"loss_cu":0}"#, into: Measurements.self)
    #expect(!quiet.needsAttention)
    #expect(quiet.activeProbes == [.cu])
    let full = try decode(#"{"ram_used":90,"ram_total":100}"#, into: Measurements.self)
    #expect(full.needsAttention)
    let lost = try decode(#"{"ping_node_2":0,"loss_node_2":100,"loss_ct":0.1}"#, into: Measurements.self)
    #expect(lost.needsAttention)
    #expect(lost.activeProbes == [.ct, .node_2])
    #expect(lost.value(.ping(.node_2)) == nil)
    #expect(!Metric.download.needsAttention(100000000))
}

@Test func sharedCursorPreservesMissingReadings() throws {
    let server = try decode(#"{"id":"a","last_updated":1700000180,"cpu":70,"ram_total":100,"ram_used":42}"#, into: Server.self)
    let history = try decode("""
    [{"timestamp":1699990000,"cpu":33},{"timestamp":1700000000,"cpu":15,"net_in_speed":9},
     {"timestamp":1700000060,"cpu":90},{"timestamp":1700000120,"cpu":20,"net_in_speed":1}]
    """, into: [Sample].self)
    let end = Date(timeIntervalSince1970: 1700000180)
    let window = HistoryWindow(history: history, server: server, period: .hour, fetched: end)
    #expect(window.samples.count == 4)
    let report = try #require(window.sample(at: 1 - 120.0 / 3600))
    #expect(report.metrics.value(.cpu) == 90)
    #expect(report.metrics.value(.download) == nil)
    #expect(window.sample(at: 1)?.metrics.value(.memory) == 42)
    #expect(window.sample(at: -1)?.metrics.value(.download) == 9)
    #expect(HistoryWindow(history: [], server: server, period: .hour, fetched: end).sample(at: 1) == nil)
}

@Test func cursorUsesEarlierTieAndNeverSubstitutesAdjacentValues() throws {
    let history = try decode("""
    [{"timestamp":1799996400,"cpu":20},{"timestamp":1799997000,"disk_read_iops":0},
     {"timestamp":1799998200,"cpu":0},{"timestamp":1800000000,"cpu":9}]
    """, into: [Sample].self)
    let server = try decode(#"{"id":"a"}"#, into: Server.self)
    let window = HistoryWindow(history: history, server: server, period: .hour, fetched: history[3].date)
    let cpu = try #require(window.trends[.cpu])
    #expect(window.additional == [.reads])
    #expect(window.sample(at: -1) == history[0])
    #expect(window.sample(at: 1.2) == history[3])
    #expect(window.sample(at: 1.0 / 3) == history[1])
    #expect(window.sample(at: 0.34) == history[2])
    #expect(cpu.point(at: history[1].date) == nil)
    #expect(cpu.point(at: history[2].date)?.value == 0)
    #expect(cpu.closest(to: history[0].date.addingTimeInterval(900))?.value == 20)
    #expect(window.trends[.disk]?.point(at: history[0].date) == nil)
}

@Test func trafficTracksOnlineRatesWithoutFillingGaps() throws {
    let snapshot = try decode("""
    {"servers":[{"id":"a","last_updated":1700000000,"net_in_speed":200,"net_out_speed":1},
                {"id":"b","last_updated":1700000000,"net_in_speed":20,"net_out_speed":5},
                {"id":"c","last_updated":1699999000,"net_in_speed":900}]}
    """, into: Dashboard.self)
    var traffic = Traffic()
    let now = Date(timeIntervalSince1970: 1700000000)
    for i in 0...70 { traffic.record(snapshot, at: now.addingTimeInterval(Double(i))) }
    traffic.record(snapshot, at: now.addingTimeInterval(70.5))
    #expect(traffic.trend(.download).points.count == 60)
    #expect(traffic.rate(.download) == 220)
    #expect(traffic.rate(.upload) == 6)
    #expect(traffic.domain == now.addingTimeInterval(10.5)...now.addingTimeInterval(70.5))
    traffic.record(snapshot, at: now.addingTimeInterval(105))
    #expect(traffic.trend(.upload).points.first?.date == now.addingTimeInterval(45))
    traffic.record(snapshot, at: now.addingTimeInterval(190))
    #expect(traffic.trend(.upload).points.count == 1)
    traffic.record(snapshot, at: now.addingTimeInterval(300))
    #expect(traffic.rate(.upload) == nil)
    #expect(traffic.trend(.download).points.isEmpty)
}
