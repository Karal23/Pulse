import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import PulseCore

private let hubFrame = #"""
{"admin":false,"nodes":[
  {"id":1,"name":"Web","online":true,"last_seen":1700000061,"group":"Lab","country":"JP",
   "cpu_cores":4,"mem_total":4294967296,"swap_total":0,"disk_total":17179869184,
   "day_rx":2,"day_tx":3,"total_rx":2000,"total_tx":4000,"month_rx":30,"month_tx":60,"month_used":53,
   "traffic_mode":"up","traffic_base":1000,"traffic_limit":100,"traffic_reset_day":9,
   "expires_at":"2029-10-29","expires_in":4,"billing_cycle":"3m","price":7.5,"currency":"USD",
   "public":true,"metrics":{"cpu":38.5,"load":[0.1,0.5,1],"mem_used":1073741824,"disk_used":8589934592,
   "uptime":60,"tcp":24,"udp":7,"procs":119,"net_rx":1245,"net_tx":640}},
  {"id":2,"name":"Edge","online":false,"last_seen":1700000060,"metrics":null,"public":true}]}
"""#

private let hubSamples = #"""
{"step":60,
 "metrics":[{"ts":1700000040,"cpu":12.2,"cpu_max":81,"net_rx":40,"net_rx_max":120,"net_tx":31,
    "mem_used":2147483648,"disk_used":4294967296,"tcp":24,"udp":6,"procs":113}],
 "ping":[{"ts":1700000040,"task_id":742,"latency":23},
         {"ts":1700000040,"task_id":75,"latency":null,"loss":100},
         {"ts":1699999980,"task_id":75,"latency":43}],
 "probes":{"742":"同名","75":"同名"},"loss":{"75":2.5}}
"""#

private let komariInventory = #"""
[{"jsonrpc":"2.0","id":2,"result":{"1":{
  "client":"1","time":"2023-11-14T22:14:21.125628901Z","cpu":32.5,
  "ram":1073741824,"ram_total":4294967296,"disk":8589934592,"disk_total":17179869184,
  "load":0.3,"load5":0.5,"load15":0.8,"uptime":1000,"online":true,"connections":37,"connections_udp":7,
  "net_in":40,"net_out":60,"net_total_up":324,"net_total_down":427,
  "traffic_cycle_mode":"fixed_days","traffic_calibrated":true,
  "traffic_cycle_start":"2023-11-01T00:00:00Z","traffic_cycle_end":"2023-12-01T00:00:00Z",
  "gpu_detailed_info":[{"name":"Lab","memory_used":256,"memory_total":1024,"temperature":61,"utilization":22}],
  "ping":{"19":{"name":"东区","latest":0,"loss":0},"781":{"name":"西区","latest":-1,"loss":100}}
}}},
{"jsonrpc":"2.0","id":1,"result":[
  {"uuid":"1","name":"Web","cpu_cores":4,"cpu_physical_cores":2,"group":"Lab","region":"DE","price":2.5,
   "traffic_limit":1200,"traffic_limit_type":"min","billing_cycle":30,"expired_at":"2027-03-02T16:00:00Z"},
  {"uuid":"2","name":"DB","cpu_cores":2,"group":"Lab","hidden":false}
]}]
"""#

private let liteInventory = #"""
[{"id":2,"result":{"a":{"client":"a","time":"2026-12-12T12:00:00Z","online":true,
 "net_total_up":324,"net_total_down":427,"ping":{"12":{"name":"West","latest":-1,"loss":100}}}}},
 {"id":6,"result":{"b":{"uuid":"b","name":"Ace","weight":1},
 "a":{"uuid":"a","name":"Zephyr","region":"🇨🇦","region_override":"🇯🇵","weight":8,
 "traffic_limit":2147483648,"traffic_limit_type":"max","traffic_reset_day":0,
 "effective_traffic_limit":2147483648,"effective_traffic_type":"max","bandwidth":"1 Gbps",
 "expired_at":"2028-04-08T09:28:09+08:00","traffic_reset_at":"2028-04-01T00:00:00+08:00",
 "remaining_value":"3.2500","remaining_value_currency":"USD"}}}]
"""#

private let komariSamples = #"""
[{"id":5,"result":{"tasks":[{"id":99,"name":"North","loss":33.3333}],
"records":[{"task_id":99,"time":"2023-11-14T22:14:15Z","value":25},
           {"task_id":99,"time":"2023-11-14T22:14:00.200Z","value":-1},
           {"task_id":99,"time":"2023-11-14T22:14:56Z","value":35}]}},
{"id":4,"result":{"records":[{"time":"2023-11-14T22:14:00Z","cpu":42,"connections":15,"connections_udp":7,
"ram":2147483648,"ram_total":4294967296,"disk":8589934592,"disk_total":0,"load":0.42}]}}]
"""#

private final class ProviderStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        var headers = ["Content-Type": "application/json"]
        var response = ""
        var code = 200
        switch (url.host, url.path) {
        case ("cf.test", "/api/servers"): response = #"{"servers":[]}"#
        case ("komari.test", "/api/servers"): response = "<html></html>"
        case ("lite.test", "/api/version"):
            response = #"{"data":{"version":"2.4.0","deployment":"linux"}}"#
        case ("lite.test", "/api/admin/client/a"):
            guard request.value(forHTTPHeaderField: "Cookie") == "session_token=fixture" else {
                code = 401
                break
            }
            response = #"{"uuid":"a","name":"Zephyr","traffic_limit":1073741824,"traffic_limit_type":"up","effective_traffic_limit":2147483648,"effective_traffic_type":"max","expired_at":"2028-04-08T09:28:09+08:00","traffic_reset_day":0}"#
        case ("lite.test", "/api/login"):
            code = 401
            response = #"{"message":"2FA code is required"}"#
        case ("lite.test", "/api/rpc2"):
            let payload = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            if request.value(forHTTPHeaderField: "Origin") != "https://lite.test" { code = 403 }
            else if payload.contains("common:getNodes\"") && payload.contains("common:getNodesLatestStatus") {
                response = liteInventory
            } else if payload.contains("common:getMe") {
                let key = request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture"
                response = #"{"id":3,"result":{"logged_in":\#(key)}}"#
            } else { code = 400 }
        case ("lite.test", "/api/me"), ("komari.test", "/api/me"), ("bad.test", "/api/me"), ("gone.test", "/api/me"):
            response = #"{"username":"Guest","logged_in":false}"#
        case ("hub.test", "/api/me"):
            response = #"{"public_page":true,"authed":false,"history_days":3}"#
        case ("hub.test", "/api/nodes"):
            response = hubFrame
        case ("hub.test", "/api/nodes/1/metrics"):
            response = hubSamples
        case ("komari.test", "/api/login"):
            let body = request.httpBody.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
            if body?["2fa_code"] == "test" {
                headers["Set-Cookie"] = "session_token=fixture; Path=/; HttpOnly; Secure; Max-Age=2592000"
                response = #"{"status":"success"}"#
            } else {
                code = 401
                response = #"{"requires_2fa":true}"#
            }
        case ("hub.test", "/api/auth/login"):
            headers["Set-Cookie"] = "monitor_session=fixture; HttpOnly; Path=/; Max-Age=1209600"
            response = #"{"ok":true}"#
        case ("bad.test", "/api/login"):
            headers["Set-Cookie"] = "another_cookie=wrong; Path=/"
            response = #"{"status":"success"}"#
        case ("gone.test", "/api/rpc2"):
            response = #"[{"id":3,"result":{"logged_in":false}},{"id":2,"result":{}},{"id":1,"result":[]}]"#
        case ("komari.test", "/api/rpc2"):
            let payload = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            if payload.contains("common:getMe") {
                let key = request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture"
                response = #"{"id":3,"result":{"logged_in":\#(key)}}"#
            } else if payload.contains("public:getRecordsByUUID") && payload.contains("public:getPingRecords") {
                response = komariSamples
            } else if payload.contains("public:getNodesInformation") && payload.contains("common:getNodesLatestStatus") {
                response = komariInventory
            } else { code = 400 }
        default: code = 404
        }
        let http = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(response.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func transport() -> PanelClient {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [ProviderStub.self]
    return PanelClient(configuration: cfg)
}

@Test func detectsAnonymousPanelsAndReusesCFResponse() async throws {
    let client = transport()
    let (cf, first) = try await client.identify(Panel(address: "cf.test"), forLogin: false)
    #expect(cf.backend == .cf)
    #expect(first?.servers.isEmpty == true)
    let (ko, _) = try await client.identify(Panel(address: "komari.test"), forLogin: false)
    #expect(ko.backend == .komari)
    let (hub, _) = try await client.identify(Panel(address: "hub.test"), forLogin: false)
    #expect(hub.backend == .monitor)
    let (login, _) = try await client.identify(Panel(address: "hub.test"), forLogin: true)
    #expect(login.backend == .monitor)
    await #expect(throws: PanelError.missing) {
        try await client.identify(Panel(address: "absent.test"), forLogin: false)
    }
}

@Test func liteIdentifiesTheServiceBeforeLoginAndSeparatesTemporaryAllowance() async throws {
    let client = transport()
    let input = try Panel(address: "lite.test")
    for signingIn in [true, false] {
        let (kind, first) = try await client.identify(input, forLogin: signingIn)
        #expect(kind.backend == .lite && first == nil)
    }
    let lite = try Panel(address: "lite.test", backend: .lite)
    let dashboard = try await client.dashboard(lite)
    #expect(dashboard.servers.map(\.id) == ["a", "b"])
    let host = try #require(dashboard.servers.first)
    #expect(host.backend == .lite && host.region == "JP")
    #expect(host.plan.method == .max && host.allowance?.remaining == 2_147_483_221)
    #expect(host.plan.lite?.residual == "USD 3.25")
    #expect(host.plan.lite?.nextReset == ServicePlan.parse("2028-04-01"))
    #expect(host.plan.lite?.bandwidth == "1 Gbps")
    let route = try #require(host.metrics.activeProbes.first)
    #expect(host.metrics.value(.loss(route)) == 100 && host.metrics.value(.ping(route)) == nil)
    let signed = lite.signedIn(as: "Tester", token: "fixture")
    let manager = try #require(NodeManager(client: client, panel: signed))
    await #expect(throws: AdminError.incomplete) { try await manager.save(NodeSettings(host), replacing: host) }
    let settings = try await manager.configuration(for: host)
    let initial = NodeSettings(settings)
    #expect(initial.limit == "1" && initial.method == .ul && initial.resetDay == 0)
    var updated = initial
    updated.expiry = ServicePlan.parse("2028-04-09")
    updated.resetDay = 31
    let patch = try updated.patch(from: initial, backend: .lite)
    #expect(patch["expired_at"] as? String == "2028-04-09T01:28:09Z")
    #expect(patch["traffic_reset_day"] as? Int == 31)
    #expect(patch.count == 2)
    #expect(NodeSettings(dashboard.servers[1]).limit.isEmpty)
    await #expect(throws: AdminError.input("请输入两步验证码。")) {
        try await client.login(lite, username: "Tester", password: "fixture")
    }
    let keyed = try await client.login(lite, username: "", password: "fixture", apiKey: true)
    #expect(keyed.account?.usesAPIKey == true)
    #expect(NodeManager(client: client, panel: keyed) == nil)
}

@Test func normalizeKomariLiveHistoryAndTimeouts() async throws {
    let panel = try Panel(address: "komari.test", backend: .komari)
    let client = transport()
    let data = try await client.dashboard(panel)
    let server = try #require(data.server(id: "1"))
    #expect(server.metrics[.cpu] == 32.5)
    #expect(server.isOnline(at: .now))
    #expect(data.server(id: "2")?.isOnline(at: .now) == false)
    #expect(server.metrics[.ram_total] == 4096)
    #expect(server.metrics[.disk_total] == 16_384)
    #expect(server.metrics.value(.disk) == 50)
    #expect(server.metrics.value(.memory) == 25)
    #expect(server.metrics[.tcp_conn] == 30)
    #expect(server.metrics[.udp_conn] == 7)
    #expect(server.metrics.load == [0.3, 0.5, 0.8])
    #expect(server.physicalCores == 2)
    #expect(server.trafficCycle?.mode == .fixedDays)
    #expect(server.trafficCycle?.calibrated == true)
    #expect(server.trafficCycle?.end == Date(timeIntervalSince1970: 1_701_388_800))
    #expect(server.devices?.first?.memoryPercent == 25)
    #expect(server.devices?.first?.utilization == 22)
    #expect(server.devices?.first?.temperature == 61)
    #expect(server.allowance?.remaining == 876)
    #expect(server.plan.price == "2.5")
    #expect(server.plan.expiry == ServicePlan.parse("2027-03-03"))
    let probes = server.metrics.activeProbes
    #expect(probes.map(\.defaultName) == ["东区", "西区"])
    #expect(server.metrics.value(.ping(probes[0])) == 0)
    #expect(server.metrics.value(.ping(probes[1])) == nil)
    #expect(server.metrics.value(.loss(probes[1])) == 100)
    let history = try await client.history(panel, id: "1", period: .hour)
    #expect(history.count == 1)
    let sample = try #require(history.first)
    #expect(sample.metrics[.tcp_conn] == 15)
    #expect(sample.metrics.value(.memory) == 50)
    #expect(sample.metrics.value(.disk) == nil)
    #expect(sample.metrics.reading(.load1) == 0.42)
    #expect(sample.metrics.reading(.load5) == nil)
    #expect(sample.metrics.reading(.load15) == nil)
    // The record's own positive totals take precedence over the current machine.
    let capacities = Measurements(bytes: [.ram_total: 8_589_934_592, .disk_total: 17_179_869_184])
    let restored = try await client.history(panel, id: "1", period: .hour, capacities: capacities)
    #expect(restored.first?.metrics.value(.memory) == 50)
    #expect(restored.first?.metrics.value(.disk) == 50)
    let task = try #require(sample.metrics.activeProbes.first)
    #expect(task.defaultName == "North")
    #expect(sample.metrics.value(.ping(task)) == 30)
    #expect(abs((sample.metrics.value(.loss(task)) ?? 0) - 100.0 / 3) < 0.000001)
}

@Test func monitorUsesHubCalendarReportedUsageAndLiveOnlineFlag() async throws {
    let panel = try Panel(address: "hub.test", backend: .monitor)
    let dashboard = try await transport().dashboard(panel)
    let node = try #require(dashboard.server(id: "1"))
    #expect(node.isOnline(at: .now))
    #expect(dashboard.server(id: "2")?.isOnline(at: Date(timeIntervalSince1970: 1_700_000_061)) == false)
    #expect(node.historyDays == 3)
    #expect(node.metrics[.ram_total] == 4096)
    #expect(node.metrics.value(.memory) == 25)
    #expect(node.metrics[.net_rx] == 2000)
    #expect(node.metrics[.net_in_speed] == 1245)
    #expect(node.todayReceived == 2)
    #expect(node.allowance?.remaining == 47)
    #expect(node.plan.method == .ul)
    #expect(node.plan.trafficBase == 1000)
    #expect(Cluster(dashboard, at: .now).trafficBase == 1000)
    #expect(node.plan.daysLeft(at: .now) == 4)
    #expect(node.plan.configuredExpiry == ServicePlan.parse("2029-10-29"))
    #expect(node.plan.cycle == "3 个月")
    #expect(node.bootedAt == Date(timeIntervalSince1970: 1_700_000_001))
}

@Test func hubCombinesResourcesAndTaskBucketsWithoutInventingPings() async throws {
    let panel = try Panel(address: "hub.test", backend: .monitor)
    let client = transport()
    var dashboard = try await client.dashboard(panel)
    let host = try #require(dashboard.server(id: "1"))
    let series = try await client.series(panel, id: host.id, period: .hour, capacities: host.metrics)
    let rows = series.samples
    #expect(rows.count == 2)
    let last = try #require(rows.last)
    #expect(last.metrics.value(.memory) == 50)
    #expect(last.metrics.value(.disk) == 25)
    #expect(Trend(samples: rows, metric: .cpu).peak?.value == 81)
    #expect(Trend(samples: rows, metric: .download).peak?.value == 120)
    let probes = last.metrics.activeProbes
    #expect(probes.count == 2)
    #expect(probes[0] != probes[1])
    #expect(probes[0].defaultName == probes[1].defaultName)
    #expect(last.metrics.value(.ping(probes[0])) == nil)
    #expect(last.metrics.value(.loss(probes[0])) == 100)
    #expect(last.metrics.value(.loss(probes[1])) == 0)
    dashboard.applyLines(try #require(series.lines), id: host.id)
    let latest = try #require(dashboard.server(id: host.id))
    #expect(latest.metrics.value(.loss(probes[0])) == 2.5)
    let survey = DashboardSnapshot(dashboard, at: last.date, group: nil).survey
    #expect(survey.lines.count == 2)
    #expect(survey.lines[0].history.last?.loss == 100)
    dashboard.clearLines(id: host.id)
    #expect(dashboard.server(id: host.id)?.metrics.activeProbes.isEmpty == true)
    #expect(dashboard.server(id: host.id)?.latency.isEmpty == true)
    #expect(throws: PanelError.invalidData) {
        try HubHistory.request(panel, id: "../settings", period: .hour, onlyLines: false)
    }
}

@Test func mixedFeedRefreshKeepsOriginsLinesAndBillingUnitsSeparate() async throws {
    let first = try Panel(address: "hub.test", backend: .monitor)
    let second = try Panel(address: "komari.test", backend: .komari)
    let sources = [first, second]
    let client = transport()
    var hub = try await client.dashboard(first)
    var komari = try await client.dashboard(second)
    let history = try await client.series(first, id: "1", period: .hour, capacities: nil)
    hub.applyLines(try #require(history.lines), id: "1")
    let both = try Dashboard.combined(sources, dashboards: [first.url: hub, second.url: komari])
    let time = Date(timeIntervalSince1970: 1_700_000_045)
    var snapshot = DashboardSnapshot(both, at: time, group: nil)
    #expect(snapshot.cluster.trafficBase == 1024)
    #expect(Cluster(both, at: time, group: first.title).trafficBase == 1000)
    let combinedAllowance = PlanSummary(snapshot.cluster).remaining
    #expect(combinedAllowance == 923)
    #expect(snapshot.survey.lines.count == 4)
    #expect(snapshot.survey.current.affected == 2)
    snapshot.updateLive(both, at: time.addingTimeInterval(1))
    #expect(snapshot.survey.lines[0].history.last?.loss == 100)
    komari.applyKomari([:])
    let offline = try Dashboard.combined(sources, dashboards: [first.url: hub, second.url: komari])
    snapshot.updateLive(offline, at: time.addingTimeInterval(2))
    #expect(snapshot.cluster.online.map(\.id) == ["0:1"])
    #expect(snapshot.survey.current.affected == 1)
    hub.clearLines(id: "1")
    let remaining = try Dashboard.combined(sources, dashboards: [first.url: hub])
    snapshot.updateLive(remaining, at: time.addingTimeInterval(3))
    #expect(snapshot.cluster.members.count == 2)
    #expect(snapshot.survey.lines.isEmpty)
    #expect(snapshot.cluster.trafficBase == 1000)
}

@Test func hubDetailKeepsItsPeriodLossWhenTheOneHourOverviewIsNotLoaded() async throws {
    let panel = try Panel(address: "hub.test", backend: .monitor)
    let client = transport()
    let dashboard = try await client.dashboard(panel)
    let host = try #require(dashboard.server(id: "1"))
    #expect(host.metrics.activeProbes.isEmpty)
    let day = try await client.series(panel, id: host.id, period: .day, capacities: host.metrics)
    #expect(day.lines == nil)
    let window = HistoryWindow(history: day.samples, server: host, period: .day,
                               fetched: Date(timeIntervalSince1970: 1_700_000_068), probeSummary: day.probeSummary)
    let task = try #require(window.probes.first)
    #expect(window.latest.value(.loss(task)) == 2.5)
    #expect(window.latest.value(.cpu) == host.metrics[.cpu])
    #expect(window.samples.last?.metrics.value(.loss(task)) == nil)
    #expect(window.samples.dropLast().last?.metrics.value(.loss(task)) == 100)
}

@Test func hubLossSummarySurvivesANewerMinuteBucketWithoutChangingTheCursor() async throws {
    let frame = hubFrame.replacingOccurrences(of: "1700000061", with: "1700000039")
    var hub = try JSONDecoder().decode(HubSnapshot.self, from: Data(frame.utf8))
        .dashboard(authenticated: false, historyDays: 3)
    let history = try JSONDecoder().decode(HubHistory.self, from: Data(hubSamples.utf8))
    let lines = history.lines
    hub.applyLines(lines, id: "1")
    let server = try #require(hub.server(id: "1"))
    let rows = lines.merging(history.readings(capacities: server.metrics))
    let window = HistoryWindow(history: rows, server: server, period: .hour, fetched: Date(timeIntervalSince1970: 1_700_000_044))
    let task = Probe.task(75, name: "同名")
    #expect(window.latest.value(.loss(task)) == 2.5)
    #expect(window.samples.last?.metrics.value(.loss(task)) == 100)
    #expect(window.latest.value(.cpu) == 12.2)
}

@Test func providerLoginUsesExpectedCookieAndNeverPersistsThePassword() async throws {
    let client = transport()
    let ko = try Panel(address: "komari.test", backend: .komari)
    await #expect(throws: AdminError.input("请输入两步验证码或恢复码。")) {
        try await client.login(ko, username: "Test", password: "dummy-secret")
    }
    let user = try await client.login(ko, username: "Test", password: "dummy-secret", code: "test")
    #expect(user.account?.username == "Test")
    #expect(user.request("rpc2").value(forHTTPHeaderField: "Cookie") == "session_token=fixture")
    let encoded = String(decoding: try JSONEncoder().encode(user), as: UTF8.self)
    #expect(!encoded.contains("dummy-secret"))
    let hub = try Panel(address: "hub.test", backend: .monitor)
    let session = try await client.login(hub, username: "", password: "sample")
    #expect(session.request("nodes").value(forHTTPHeaderField: "Cookie") == "monitor_session=fixture")
    #expect(user.signedOut().request("nodes").value(forHTTPHeaderField: "Cookie") == nil)
    #expect(hub.request("nodes").value(forHTTPHeaderField: "Cookie") == nil)
    let wrong = try Panel(address: "bad.test", backend: .komari)
    await #expect(throws: AdminError.invalidResponse) {
        try await client.login(wrong, username: "Test", password: "example")
    }
    let key = try await client.login(ko, username: "", password: "fixture", apiKey: true)
    #expect(key.account?.usesAPIKey == true)
    #expect(key.request("rpc2").value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
    await #expect(throws: AdminError.input("API Key 无效或已过期。")) {
        try await client.login(ko, username: "", password: "no", apiKey: true)
    }
    let revoked = try Panel(address: "gone.test", backend: .komari).signedIn(as: "Test", token: "expired")
    await #expect(throws: PanelError.access) { try await client.dashboard(revoked) }
}

@Test func rejectedLiveAudienceAndAuthoritativeOfflineStates() async throws {
    let bytes = Data(hubFrame.utf8)
    #expect(throws: PanelError.access) {
        try LiveUpdate.decode(bytes, backend: .monitor, authenticated: true, retention: 14)
    }
    let frame = try #require(try LiveUpdate.decode(bytes, backend: .monitor, authenticated: false, retention: 14))
    var view = try Dashboard(servers: [])
    frame.apply(to: &view)
    #expect(view.servers.count == 2)
    #expect(view.servers[0].historyDays == 14)
    let panel = try Panel(address: "komari.test", backend: .komari)
    var dashboard = try await transport().dashboard(panel)
    let update = try #require(try LiveUpdate.decode(Data(#"{"id":2,"result":{}}"#.utf8), backend: .komari,
                                              authenticated: false, retention: nil))
    update.apply(to: &dashboard)
    #expect(!dashboard.servers[0].isOnline(at: .now))
    #expect(dashboard.servers[0].metrics[.cpu] == 32.5)
    #expect(throws: PanelError.invalidData) {
        try Dashboard(servers: [dashboard.servers[0], dashboard.servers[0]])
    }
}

@Test func taskIDsAreNotLimitedToTheCFSlots() throws {
    var values = Measurements()
    for id in 1...14 { values.set(.task(id, name: "Probe"), ping: Double(id), loss: 0) }
    #expect(values.activeProbes.count == 14)
    #expect(values.activeProbes.last?.rawValue == "task_14")
    #expect(values.value(.ping(.task(11, name: "Renamed"))) == 11)
    #expect(Probe.allCases.count == 8)
}

@Test func differentMeteringRulesCountOnlyTheirOwnDirections() {
    let values = Measurements(bytes: [.net_rx_monthly: 30, .net_tx_monthly: 60])
    #expect(TrafficMethod(rule: "min").counted(values) == 30)
    #expect(TrafficMethod(rule: "max").counted(values) == 60)
    #expect(TrafficMethod(rule: "sum").counted(values) == 90)
    #expect(TrafficMethod(rule: "up").counted(values) == 60)
    #expect(TrafficMethod(rule: "down").counted(values) == 30)
    #expect(TrafficMethod.min.counted(Measurements(bytes: [.net_rx_monthly: 1])) == nil)
}

@Test func managementPatchesOnlyEditedFieldsAndPreservesProviderUnits() async throws {
    let client = transport()
    let panel = try Panel(address: "hub.test", backend: .monitor)
    let dashboard = try await client.dashboard(panel)
    let node = try #require(dashboard.server(id: "1"))
    let original = NodeSettings(node)
    var settings = original
    settings.name = "Only a name"
    let rename = try settings.patch(from: original, backend: .monitor)
    #expect(rename.count == 1)
    #expect(rename["name"] as? String == "Only a name")
    settings.limit = "24.5"
    settings.hidden = true
    settings.method = .max
    settings.expiry = nil
    let changed = try settings.patch(from: original, backend: .monitor)
    #expect(changed["traffic_limit"] as? Int64 == 24_500_000_000)
    #expect(changed["public"] as? Bool == false)
    #expect(changed["traffic_mode"] as? String == "max")
    #expect(changed["expires_at"] is NSNull)
    #expect(changed["token"] == nil)
    settings.limit = "-1"
    #expect(throws: AdminError.self) { try settings.patch(from: original, backend: .monitor) }
    let komari = try await client.dashboard(Panel(address: "komari.test", backend: .komari))
    let baseline = NodeSettings(komari.servers[0])
    var draft = baseline
    draft.limit = "4"
    draft.expiry = ServicePlan.parse("2029-10-10")
    draft.hidden = true
    let patch = try draft.patch(from: baseline, backend: .komari)
    #expect(patch["traffic_limit"] as? Int64 == 4_294_967_296)
    #expect(patch["hidden"] as? Bool == true)
    #expect(patch["expired_at"] as? String == "2029-10-09T16:00:00Z")
}
