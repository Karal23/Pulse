import Foundation
import Testing
@testable import PulseCore

private let contact = Date(timeIntervalSince1970: 1_800_000_000)

private func samplePanel() throws -> Dashboard {
    try JSONDecoder().decode(Dashboard.self, from: Data("""
    {"servers":[
      {"id":"big","server_group":"A","cpu":10,"cpu_cores":16,"ram_total":8192,"ram_used":2048,
       "disk_total":100,"disk_used":50,"net_in_speed":90,"net_out_speed":0,"last_updated":1800000000},
      {"id":"small","server_group":"A","cpu":100,"cpu_cores":2,"ram_total":2048,"ram_used":2048,
       "disk_total":0,"net_in_speed":10,"last_updated":1799999975},
      {"id":"patchy","cpu":95,"cpu_cores":0,"disk_total":20,"disk_used":10,"last_updated":1799999995},
      {"id":"absent","server_group":"A","cpu":90,"cpu_cores":8,"last_updated":1799999700,
       "net_in_speed":4000,"net_out_speed":1,"disk_total":500,"disk_used":100}
    ]}
    """.utf8))
}

@Test func detailAttentionKeepsDifferentKindsOfLossAndHighReadingsDistinct() throws {
    let readings = try JSONDecoder().decode(Measurements.self, from: Data("""
    {"cpu":90,"ram_total":100,"ram_used":93,"disk_used":20,"disk_total":100,
     "loss_ct":100,"loss_cu":7,"loss_cm":0,"loss_bd":false}
    """.utf8))
    #expect(readings.attentionSummary(elevatedRoutes: 2) ==
            "CPU、内存偏高，1 条线路全丢包，1 条线路丢包，2 条线路延迟升高")
    let normal = Measurements(bytes: [.cpu: 89])
    #expect(normal.attentionSummary(elevatedRoutes: 0) == nil)
    #expect(normal.attentionSummary(elevatedRoutes: 1) == "1 条线路延迟升高")
}

@Test func capacityIsWeightedAndReportsPartialCoverage() throws {
    let data = try samplePanel()
    let all = Cluster(data, at: contact)
    #expect(all.online.count == 3)
    #expect(all.offline.map(\.id) == ["absent"])
    #expect(all.attention.map(\.id) == ["small", "patchy"])
    let cpu = all.resource(.cpu)
    #expect(cpu.nodes.count == 3)
    #expect(cpu.reporting == 2)
    #expect(cpu.capacity == 18)
    #expect(cpu.percent == 20)
    #expect(cpu.free == 14.4)
    #expect(cpu.busiest?.id == "small")
    #expect(cpu.nodes.last?.free == nil)
    #expect(all.resource(.memory).percent == 40)
    #expect(all.resource(.memory).free == 6144)
    #expect(all.resource(.disk).percent == 50)
    #expect(all.resource(.disk).free == 60)
    #expect(data.groups == ["", "A"])
    let group = Cluster(data, at: contact, group: "")
    #expect(group.members.map(\.id) == ["patchy"])
    #expect(group.resource(.cpu).percent == nil)
    #expect(group.resource(.cpu).busiest?.percent == 95)
    #expect(group.transfer(.download).total == nil)
    #expect(Cluster(data, at: contact.addingTimeInterval(300)).online.isEmpty)
}

@Test func transferShareExcludesOfflineAndUndefinedTotals() throws {
    let data = try samplePanel()
    let group = Cluster(data, at: contact, group: "A")
    #expect(group.members.count == 3)
    let down = group.transfer(.download)
    #expect(down.total == 100)
    #expect(down.nodes.count == 2)
    let leader = try #require(down.leader)
    #expect(leader.id == "big")
    #expect(down.share(of: leader) == 90)
    let up = group.transfer(.upload)
    #expect(up.total == 0)
    #expect(up.leader == nil)
    let idle = try #require(up.nodes.first)
    #expect(up.share(of: idle) == nil)
    var trace = Traffic()
    trace.record(data, at: contact, group: "A")
    #expect(trace.rate(.download) == 100)
    trace.record(data, at: contact, group: "")
    #expect(trace.rate(.download) == nil)
}

@Test func homeSeparatesMonthlyCountersFromLiveRates() throws {
    let data = try JSONDecoder().decode(Dashboard.self, from: Data("""
    {"servers":[
      {"id":"a","server_group":"A","last_updated":1800000000,"net_in_speed":10,"net_out_speed":90,
        "net_tx_monthly":100,"net_rx_monthly":200},
      {"id":"b","server_group":"A","last_updated":1800000000,"net_in_speed":50,"net_out_speed":10,
        "net_tx_monthly":0,"net_rx_monthly":20},
      {"id":"c","server_group":"B","last_updated":1799999000,"net_in_speed":500,"net_rx_monthly":15}
    ]}
    """.utf8))
    let all = Cluster(data, at: contact)
    #expect(all.monthlyTraffic.bytes == 335)
    #expect(!all.monthlyTraffic.complete)
    #expect(all.mainTransfer?.metric == .upload)
    #expect(all.mainTransfer?.server.id == "a")
    #expect(all.mainTransfer?.percent == 90)
    let a = Cluster(data, at: contact, group: "A")
    #expect(a.monthlyTraffic.bytes == 320)
    #expect(a.monthlyTraffic.complete)
    #expect(Cluster(data, at: contact, group: "B").mainTransfer == nil)
    let partial = Cluster(try samplePanel(), at: contact)
    #expect(partial.monthlyTraffic.bytes == nil)
    #expect(partial.mainTransfer == nil)
}

@Test func homeAvoidsRankingAnIdleOrTiedPair() throws {
    let data = try JSONDecoder().decode(Dashboard.self, from: Data("""
    {"servers":[
      {"id":"a","server_group":"A","last_updated":1800000000,"net_in_speed":100,"net_out_speed":0},
      {"id":"b","server_group":"B","last_updated":1800000000,"net_in_speed":100,"net_out_speed":0}
    ]}
    """.utf8))
    #expect(Cluster(data, at: contact).mainTransfer == nil)
    #expect(Cluster(data, at: contact, group: "A").mainTransfer == nil)
}

@Test func alignProbeWindowsWithoutInventingLossOrLatency() throws {
    let panel = try JSONDecoder().decode(Dashboard.self, from: Data("""
    {"sysConfig":{"latency_window":{"points":4,"hours":1},"custom_ct_name":"同名","custom_cu_name":"同名"},
     "servers":[
       {"id":"a","last_updated":1800000000,"ping_ct":65,"loss_ct":4,"ping_cu":0,"loss_cu":100,
         "ping":[{"ts":1799996400,"ct":30},{"ts":1799997300,"ct":50},{"ts":1799998200,"ct":10},
                 {"ts":1799999100,"ct":60,"cu":42}],
         "loss":[{"ts":1799996400,"ct":0},{"ts":1799998200,"ct":8,"cu":false},
                 {"ts":1799999100,"ct":0,"cu":100}]},
       {"id":"b","last_updated":1800000000,"ping_ct":48,"loss_ct":0,"ping_cu":false,"loss_cu":false,
         "loss":[{"ts":1799995500,"ct":22},{"ts":1799997310,"ct":null},{"ts":1799998220,"ct":10}]},
       {"id":"c","last_updated":1799999250,"loss_ct":100,"loss":[{"ts":1799999100,"ct":100}]}
     ]}
    """.utf8))
    let survey = LineSurvey(cluster: Cluster(panel, at: contact), window: panel.window)
    #expect(survey.lines.filter(\.active).count == 3)
    #expect(survey.lines.count == 4)
    #expect(survey.current.observed == 3)
    #expect(survey.current.affected == 2)
    #expect(survey.dates.first?.timeIntervalSince1970 == 1_799_996_400)
    #expect(survey.history.map(\.observed) == [1, 0, 2, 3])
    #expect(survey.history.map(\.affected) == [0, 0, 2, 2])
    #expect(survey.history.map(\.fullLoss) == [0, 0, 0, 2])
    #expect(survey.lines[3].latest.loss == nil)
    #expect(!survey.lines[3].active)
    #expect(survey.lines[3].history.last?.loss == 100)
    #expect(survey.affectedIntervals == 2)
    #expect(survey.observedIntervals == 3)
    #expect(survey.lines[0].increase == 25)
    #expect(survey.elevated.isEmpty)
    #expect(survey.history[1].fraction == nil)
    #expect(survey.history[2].fraction == 1)
    #expect(survey.lines[0].median == 40)
    #expect(survey.lines[0].pingCount == 4)
    #expect(survey.lines[0].affected == 1)
    #expect(survey.lines[0].lossCount == 3)
    #expect(survey.lines[0].consecutive == 0)
    #expect(survey.lines[0].history.map(\.loss) == [0,nil,8,0])
    #expect(survey.lines[1].latest.ping == nil)
    #expect(survey.lines[1].consecutive == 1)
    #expect(survey.lines[1].needsInspection(at: 3))
    #expect(survey.lines[1].history.last?.ping == nil)
    #expect(survey.lines[2].median == nil)
    #expect(survey.lines[2].history.map(\.loss) == [nil,nil,10,nil])
}

@Test func missingHistoryRemainsLiveOnly() throws {
    let panel = try JSONDecoder().decode(Dashboard.self, from: Data("""
    {"servers":[{"id":"a","last_updated":1800000000,"ping_cm":3,"loss_ct":100}]}
    """.utf8))
    let live = LineSurvey(cluster: Cluster(panel, at: contact), window: panel.window)
    #expect(live.current.observed == 1)
    #expect(live.current.affected == 1)
    #expect(live.lines.count == 2)
    #expect(live.dates.isEmpty)
    #expect(!live.hasLossHistory)
}

@Test func coverageChangesBreakRatesEvenWithTheSameNumberOfNodes() throws {
    let original = try samplePanel()
    let replacement = try JSONDecoder().decode(Dashboard.self, from: Data("""
    {"servers":[{"id":"new","last_updated":1800000001,"net_in_speed":90,"net_out_speed":0},
                {"id":"small","last_updated":1800000001,"net_in_speed":10}]}
    """.utf8))
    var traffic = Traffic()
    traffic.record(original, at: contact)
    traffic.record(replacement, at: contact.addingTimeInterval(1))
    traffic.record(replacement, at: contact.addingTimeInterval(1.5))
    traffic.record(replacement, at: contact.addingTimeInterval(2))
    #expect(traffic.contributorsChanged)
    #expect(traffic.trend(.download).points.map(\.segment) == [1,2,2])
    #expect(traffic.trend(.upload).points.map(\.segment) == [1,2,2])
}

@Test func groupedIssuesAndTiedContributors() throws {
    let panel = try JSONDecoder().decode(Dashboard.self, from: Data("""
    {"servers":[{"id":"a","last_updated":1800000000,"cpu":34,"cpu_cores":2,"net_in_speed":10},
                {"id":"b","last_updated":1800000000,"cpu":34,"cpu_cores":2,"net_in_speed":10},
                {"id":"c","last_updated":1800000000,"server_group":"other","loss_ct":5,"cpu":97},
                {"id":"d","server_group":"other","cpu":99}]}
    """.utf8))
    let scoped = Cluster(panel, at: contact, group: "")
    #expect(scoped.outsideIssues == 2)
    #expect(scoped.attention.isEmpty)
    #expect(scoped.transfer(.download).leaders.count == 2)
    #expect(scoped.resource(.cpu).leaders.count == 2)
}

@Test func liveSurveyTracksProbeChangesWithoutMovingInspectedHistory() throws {
    let data = try JSONDecoder().decode(Dashboard.self, from: Data("""
    {"servers":[
      {"id":"a","last_updated":1800000000,"ping_ct":28,"loss_ct":0,
       "ping":[{"ts":1799998200,"ct":26},{"ts":1799998560,"ct":28},{"ts":1799998920,"ct":27},
               {"ts":1799999280,"ct":26},{"ts":1799999640,"ct":25}],"loss":[{"ts":1799999640,"ct":8}]},
      {"id":"b","last_updated":1800000000,"server_group":"other","loss_cu":0}]}
    """.utf8))
    var live = DashboardSnapshot(data, at: contact, group: "")
    let inspected = live.survey

    func send(_ time: Int, _ metrics: String, server: String = "a") throws {
        let event = try JSONDecoder().decode(Report.self, from: Data("""
        {"serverId":"\(server)","samples":[{"ts":\(time),"data":{\(metrics)}}]}
        """.utf8))
        live.apply([event], at: Date(timeIntervalSince1970: Double(time)))
        let reference = LineSurvey(cluster: live.cluster, window: data.window)
        #expect(live.survey.lines.map(\.id) == reference.lines.map(\.id))
        #expect(live.survey.lines.map(\.latest) == reference.lines.map(\.latest))
        #expect(live.survey.lines.map(\.history) == reference.lines.map(\.history))
        #expect(live.survey.current.observed == reference.current.observed)
    }

    try send(1800000001, #""ping_ct":70,"loss_ct":10,"cpu":91"#)
    #expect(live.survey.elevated.first?.server.metrics.value(.cpu) == 91)
    #expect(live.survey.current.affected == 1)
    #expect(inspected.current.affected == 0 && inspected.lines.first?.latest.ping == 28)
    #expect(live.survey.history.last?.affected == 1)
    try send(1800000002, #""loss_ct":100"#)
    #expect(live.survey.elevated.isEmpty && live.survey.current.fullLoss == 1)
    try send(1800000003, #""loss_ct":false,"loss_cu":0"#)
    #expect(live.survey.lines.map(\.active) == [false, true])
    try send(1800000303, #""loss_cu":20"#, server: "b")
    #expect(live.cluster.outsideIssues == 1)
    #expect(live.survey.lines.map(\.active) == [false])
    try send(1800000304, #""ping_ct":23,"loss_ct":0"#)
    #expect(live.survey.lines.first?.latest.ping == 23)
}

@Test func drillDownRequiresTheSameLineInsideTheSelectedBucket() throws {
    let data = try samplePanel()
    let server = try #require(data.server(id: "big"))
    let samples = try JSONDecoder().decode([Sample].self, from: Data("""
        [{"timestamp":1799998200,"ping_ct":18},
         {"timestamp":1799998290,"loss_ct":100},
         {"timestamp":1799998300,"ping_cu":23},
         {"timestamp":1799998500,"loss_ct":0}]
        """.utf8))
    let graph = HistoryWindow(history: samples, server: server, period: .hour, fetched: contact)
    let range = DateInterval(start: Date(timeIntervalSince1970: 1799998200), duration: 300)
    #expect(graph.lastSample(for: .ct, in: range) == samples[1])
    #expect(graph.lastSample(for: .cu, in: range) == samples[2])
    #expect(graph.lastSample(for: .cm, in: range) == nil)
}

@Test func elevatedLatencyUsesEachLineAndBreaksOnMissingSamples() throws {
    let json = """
    {"servers":[{"id":"a","last_updated":1800000000,"ping_ct":84,"ping_cu":236,"ping_bd":12,
      "ping":[{"ts":1799997120,"ct":36,"cu":200,"bd":5},{"ts":1799997480,"ct":34,"cu":200,"bd":5},
              {"ts":1799997840,"ct":36,"cu":200,"bd":5},{"ts":1799998200,"ct":35,"cu":200,"bd":5},
              {"ts":1799998560,"ct":37,"cu":200,"bd":5},{"ts":1799998920,"cu":200},
              {"ts":1799999280,"ct":67},{"ts":1799999640,"ct":71}]},
      {"id":"b","last_updated":1800000000,"ping_ct":96,
       "ping":[{"ts":1799997125,"ct":34},{"ts":1799997485,"ct":32},{"ts":1799997845,"ct":35},
               {"ts":1799998205,"ct":36},{"ts":1799998565,"ct":30}]}]}
    """
    let data = try JSONDecoder().decode(Dashboard.self, from: Data(json.utf8))
    let survey = LineSurvey(cluster: Cluster(data, at: contact), window: data.window)
    #expect(survey.elevated.map(\.server.id) == ["b","a"])
    #expect(survey.elevated.map(\.elevatedIntervals) == [0,2])
    #expect(survey.elevated.map(\.increase) == [62,48])
    #expect(survey.lines.filter { $0.needsInspection(at: nil) }.count == 2)
    #expect(survey.lines.filter { $0.needsInspection(at: 19) }.map(\.server.id) == ["a"])
    #expect(!survey.lines.contains { $0.needsInspection(at: 17) })
    #expect(survey.elevated.first?.history[12].timestamp?.timeIntervalSince1970 == 1799997125)
    #expect(!survey.hasLossHistory)
}

@Test func ioAndConnectionCountsUseIndependentCoverage() throws {
    var data = try JSONDecoder().decode(Dashboard.self, from: Data("""
    {"servers":[
      {"id":"io","disk":{"read_iops":"301.5","write_iops":2,"await_ms":0.3},
       "tcp_conn":15,"udp_conn":0,"last_updated":1800000000},
      {"id":"long","disk_read_iops":0,"disk_write_iops":0,"disk_await_ms":11,
       "tcp_conn":22,"last_updated":1800000000},
      {"id":"partial","disk":{"read_iops":5,"write_iops":false,"await_ms":-1},
       "loss_ct":105,"last_updated":1800000000},
      {"id":"off","tcp_conn":1000,"disk":{"read_iops":800,"write_iops":100,"await_ms":55}}
    ]}
    """.utf8))
    let cluster = Cluster(data, at: contact)
    #expect(cluster.activity(.tcp).count == 2)
    #expect(cluster.activity(.tcp).total == 37)
    #expect(cluster.activity(.udp).total == 0)
    #expect(cluster.activity(.udp).count == 1)
    #expect(cluster.activity(.io).total == 303.5)
    #expect(cluster.activity(.io).count == 2)
    #expect(cluster.activity(.io).peak?.server.id == "io")
    #expect(cluster.activity(.wait).peak?.server.id == "long")
    #expect(cluster.activity(.wait).peak?.value == 11)
    #expect(cluster.activity(.wait).total == nil)
    #expect(cluster.attention.isEmpty)
    let patch = try JSONDecoder().decode(Report.self, from: Data("""
    {"serverId":"io","samples":[{"ts":1800000015,"data":{"cpu":1,"disk_used":42}}]}
    """.utf8))
    data.apply([patch])
    #expect(data.server(id: "io")?.metrics.diskIO == nil)
    #expect(Cluster(data, at: contact.addingTimeInterval(400)).activity(.tcp).total == nil)
}

@Test func latencyDistributionUsesOnlyValidReadingsAndNearestRank() throws {
    let points = (1...102).map { i in
        #"{"timestamp":\#(1800000000 + i),"ping_ct":\#(i),"loss_ct":\#(i == 102 ? 100 : 0)}"#
    }
    let rows = try JSONDecoder().decode([Sample].self, from: Data(("[" + points.joined(separator: ",") + "]").utf8))
    let all = Trend(samples: rows, metric: .ping(.ct))
    #expect(all.points.count == 101)
    #expect(all.latencyDistribution?.median == 51)
    #expect(all.latencyDistribution?.p95 == 96)
    let even = Trend(samples: Array(rows.prefix(100)), metric: .ping(.ct))
    #expect(even.latencyDistribution?.median == 50.5)
    #expect(even.latencyDistribution?.p95 == 95)
    #expect(Trend(samples: Array(rows.prefix(99)), metric: .ping(.ct)).latencyDistribution == nil)
    #expect(Trend(samples: rows, metric: .loss(.ct)).latencyDistribution == nil)
}

@Test func simultaneousLossCountsUniqueHostsAndProbeSlots() throws {
    let data = try JSONDecoder().decode(Dashboard.self, from: Data("""
    {"servers":[
      {"id":"one","last_updated":1800000000,"loss_ct":8,"loss_cu":100,
       "loss":[{"ts":1799999640,"ct":12,"cu":0}]},
      {"id":"two","last_updated":1800000000,"loss_ct":0,
       "loss":[{"ts":1799999640,"ct":15}]}
    ]}
    """.utf8))
    let survey = LineSurvey(cluster: Cluster(data, at: contact), window: data.window)
    #expect(survey.lossImpact(at: nil) == (1, 2))
    #expect(survey.lossImpact(at: 19) == (2, 1))
    #expect(survey.lossImpact(at: 0) == (0, 0))
}
