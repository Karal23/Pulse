import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import PulseCore

private let legacyNode = #"""
{"ID":4,"Name":"North","Tag":"Edge","HideForGuest":false,
 "Host":{"Platform":"Debian","PlatformVersion":"13","Arch":"amd64","CPU":["Example 92 4 Virtual Core"],
 "DiskTotal":4294967296,"MemTotal":1073741824,"CountryCode":"JP","GPU":["Display"]},
 "State":{"CPU":0,"MemUsed":536870912,"DiskUsed":1073741824,"Uptime":1000,"NetInTransfer":12345,
 "NetOutTransfer":67890,"NetInSpeed":0,"NetOutSpeed":22,"TcpConnCount":4,"Load1":1,"Load5":2,"Load15":3,
 "GPU":12,"Temperatures":[{"Name":"Core","Temperature":40.5}]},"LastActive":"2026-01-01T00:00:00.123456789Z"}
"""#

private let modernNode = #"""
{"id":4,"name":"North","host":{"platform":"Debian","mem_total":1073741824},
 "state":{"cpu":42,"mem_used":268435456,"net_in_transfer":4600,"net_out_transfer":3600},
 "geoip":{"country_code":"JP"},"last_active":"2026-01-01T00:00:00Z","note":"private",
 "public_note":"{\"billingDataMod\":{\"endDate\":\"2099-06-05\",\"amount\":\"$5.99\",\"cycle\":\"monthly\",\"autoRenewal\":\"1\"}}"}
"""#

private final class NezhaStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let token = request.value(forHTTPHeaderField: "Authorization")
        let viewer = request.value(forHTTPHeaderField: "Cookie") == "custom-vp=fixture"
        var status = 200
        var headers = ["Content-Type": "application/json"]
        var payload = #"{"code":403,"message":"访问受限"}"#
        switch url.path {
        case "/lab/api/v1/server/details":
            if token == nil { payload = #"{"code":403,"message":"访问此接口需要认证"}"# }
            else if token == "Bearer sample" {
                payload = #"{"code":0,"result":[{"id":1,"name":"Hidden","hide_for_guest":true,"tag":"Edge","host":{"CPU":null},"status":{"CPU":13},"last_active":1767225600}]}"#
            }
        case "/lab/api/v1/server/list":
            if token == "Bearer sample" { payload = #"{"code":0,"result":[{"id":4}]}"# }
        case "/lab/api/v1/server-group":
            if url.host == "v0.test" { status = 404 }
            else if token == "Bearer sample" || viewer {
                payload = #"{"success":true,"data":[{"group":{"name":"Edge"},"servers":[4]}]}"#
            }
        case "/lab/api/v1/server" where token == "Bearer sample":
            payload = #"{"success":true,"data":[\#(modernNode)]}"#
        case "/lab/api/v1/service":
            payload = #"""
            {"success":true,"data":{"cycle_transfer_stats":{
              "1":{"max":1000,"transfer":{"4":110,"7":200}},
              "2":{"max":500,"transfer":{"4":310}},
              "3":{"max":100,"transfer":{"4":120},"to":"2020-01-01T00:00:00Z"},
              "4":{"max":12,"transfer":{"4":4},"from":"2099-01-01T00:00:00Z"}}}}
            """#
        case "/lab/api/v1/monitor/4":
            let last = Int(Date.now.timeIntervalSince1970 / 60) * 60000
            payload = #"""
            {"code":0,"result":[
              {"server_id":4,"monitor_id":921,"monitor_name":"Route","created_at":[\#(last-7200000),\#(last-60000),\#(last),\#(last)],"avg_delay":[9,0,10,12]},
              {"server_id":7,"monitor_id":25,"monitor_name":"Other","created_at":[\#(last)],"avg_delay":[99]}]}
            """#
        case "/lab/view-password":
            status = 302
            headers["Set-Cookie"] = "custom-vp=fixture; Path=/; Secure; HttpOnly; Max-Age=86400"
        case "/lab/api/v1/login": status = 404
        default: status = 404
        }
        let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func nezhaClient() -> PanelClient {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [NezhaStub.self]
    return PanelClient(configuration: config)
}

@Test func nezhaLegacyFrameUsesActiveTimeAndCumulativeCounters() throws {
    let frame = Data(#"{"now":1767225603000,"servers":[\#(legacyNode)]}"#.utf8)
    let server = try #require(try Nezha.live(frame, v1: false).server(id: "4"))
    #expect(server.backend == .nezha && server.isOnline(at: .now))
    #expect(server.os == "Debian 13" && server.group == "Edge")
    #expect(server.cores == 4 && server.cpuModel == "Example 92")
    #expect(server.metrics.value(.memory) == 50 && server.metrics.value(.disk) == 25)
    #expect(server.metrics.value(.cpu) == 0 && server.metrics[.net_rx] == 12345)
    #expect(server.metrics[.net_rx_monthly] == nil && server.allowance == nil)
    #expect(!server.plan.showsTraffic && !server.plan.showsExpiry)
    #expect(server.sensors?.first?.temperature == 40.5 && server.devices?.first?.utilization == 12)
    #expect(server.metrics.load == [1, 2, 3])
    let stale = Data(#"{"now":1767226201000,"servers":[\#(legacyNode)]}"#.utf8)
    #expect(try Nezha.live(stale, v1: false).servers.first?.isOnline(at: .now) == false)
    #expect(try Nezha.live(Data(#"{"now":1767225603000}"#.utf8), v1: false).servers.isEmpty)
    #expect(throws: PanelError.invalidData) { try Nezha.live(Data("{}".utf8), v1: true) }
}

@Test func nezhaIdentifiesPrivatePanelsAndScopesCredentialsToTheirOrigin() async throws {
    let client = nezhaClient()
    let input = try Panel(address: "sample.test/lab", userAgent: "Pulse-Demo")
    let (panel, _) = try await client.identify(input, forLogin: false)
    #expect(panel.backend == .nezha)
    await #expect(throws: PanelError.access) { try await client.dashboard(panel) }
    let viewer = try await client.login(panel, username: "", password: "example", viewer: true)
    #expect(try await client.isSignedIn(viewer))
    let ws = viewer.nezhaStream(v1: false)
    #expect(ws.url?.absoluteString == "wss://sample.test/lab/ws")
    #expect(ws.value(forHTTPHeaderField: "Cookie") == "custom-vp=fixture")
    #expect(ws.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(ws.value(forHTTPHeaderField: "User-Agent") == "Pulse-Demo")
    #expect(viewer.password.isEmpty)
    #expect(try viewer.updating(address: "other.test", password: "", userAgent: "").account == nil)
    #expect(try viewer.updating(address: "sample.test/lab", password: "", userAgent: "", backend: .lite).account == nil)
    #expect(NodeManager(client: client, panel: viewer) == nil)
    #expect(viewer.signedOut().nezhaStream(v1: true).value(forHTTPHeaderField: "Cookie") == nil)
}

@Test func nezhaLegacyTokenUsesAuthenticatedDetailsAndRejectsRevocation() async throws {
    let client = nezhaClient()
    let panel = try Panel(address: "v0.test/lab", backend: .nezha)
    let key = try await client.login(panel, username: "", password: "sample", apiKey: true)
    let dashboard = try await client.dashboard(key)
    #expect(!dashboard.nezhaV1)
    #expect(dashboard.servers.first?.isHidden == true)
    #expect(dashboard.servers.first?.metrics[.cpu] == 13)
    #expect(NodeManager(client: client, panel: key) == nil && AdminClient(client: client, panel: key) == nil)
    let revoked = panel.signedIn(as: "API Token", token: "revoked", apiKey: true)
    #expect(try await !client.isSignedIn(revoked))
    await #expect(throws: PanelError.access) { try await client.dashboard(revoked) }
    await #expect(throws: AdminError.self) { try await client.login(panel, username: "demo", password: "example") }
}

@Test func nezhaCycleRulesAndFirstFrameMetadataSurviveStreaming() async throws {
    let client = nezhaClient()
    let panel = try Panel(address: "v1.test/lab", backend: .nezha).signedIn(as: "API Token", token: "sample", apiKey: true)
    var dashboard = try await client.dashboard(panel)
    #expect(dashboard.nezhaV1)
    #expect(dashboard.groups == ["Edge"])
    let before = try #require(dashboard.server(id: "4"))
    #expect(before.plan.price == "5.99" && before.plan.currency == "$" && before.plan.renews == true)
    #expect(before.plan.expiry == ServicePlan.parse("2099-06-05"))
    #expect(before.publicNote == nil)
    #expect(before.allowance?.remaining == 190 && before.plan.limit == 500)
    let frame = Data(#"""
    {"now":1767225612000,"online":29,"servers":[{"id":4,"name":"North","host":{},"state":{"mem_used":2020},"last_active":"2026-01-01T00:00:10Z"}]}
    """#.utf8)
    let change = try #require(try LiveUpdate.decode(frame, backend: .nezha, authenticated: true, retention: 1, nezhaV1: true))
    change.apply(to: &dashboard)
    let after = try #require(dashboard.server(id: "4"))
    #expect(after.plan == before.plan && after.group == before.group && after.region == before.region)
    #expect(after.metrics.value(.cpu) == 0 && after.isOnline(at: .now))
    let removed = try Nezha.live(Data(#"{"now":1767225613000,"online":2}"#.utf8), v1: true)
    LiveUpdate.snapshot(removed).apply(to: &dashboard)
    #expect(dashboard.servers.isEmpty && dashboard.groups.isEmpty)
}

@Test func nezhaHistoryAveragesMinuteDuplicatesWithoutInventingLossOrResourceSamples() async throws {
    let client = nezhaClient()
    let panel = try Panel(address: "v1.test/lab", backend: .nezha).signedIn(as: "API Token", token: "sample", apiKey: true)
    let dashboard = try await client.dashboard(panel)
    let node = try #require(dashboard.server(id: "4"))
    let series = try await client.series(panel, id: "4", period: .hour, capacities: nil)
    let probe = Probe.task(921, name: "Route")
    #expect(series.samples.count == 1 && series.lines?.latest.count == 1)
    #expect(series.samples.first?.metrics.value(.ping(probe)) == 11)
    #expect(series.samples.first?.metrics.value(.loss(probe)) == nil)
    let window = HistoryWindow(history: series.samples, server: node, period: .hour,
                               fetched: series.fetched, probeSummary: series.probeSummary)
    #expect(window.latest[.cpu] == 42 && window.trends[.cpu]?.points.isEmpty == true)
    #expect(window.latest.value(.ping(probe)) == 11 && window.trends[.loss(probe)]?.points.isEmpty == true)
    #expect(try await client.history(panel, id: "4", period: .day).count == 2)
    await #expect(throws: PanelError.historyUnavailable) { try await client.history(panel, id: "4", period: .week) }
    await #expect(throws: PanelError.historyUnavailable) { try await client.lines(panel, id: "../4") }
}

@Test func nezhaTrafficDoesNotInflateOtherPanelsPeriodUsage() throws {
    let cf = try Panel(address: "cf.test")
    let panel = try Panel(address: "v0.test", backend: .nezha)
    let snapshot = try Nezha.live(Data(#"{"now":1767225603000,"servers":[\#(legacyNode)]}"#.utf8), v1: false)
    let single = Cluster(snapshot, at: .now)
    #expect(single.networkTraffic.cumulative && single.networkTraffic.bytes == 80235)
    #expect(single.monthlyTraffic.bytes == nil && PlanSummary(single).limited == 0)
    let other = try JSONDecoder().decode(Dashboard.self, from: Data(#"{"servers":[{"id":"4","net_rx_monthly":25,"net_tx_monthly":55}]}"#.utf8))
    let joined = try Dashboard.combined([cf, panel], dashboards: [cf.url: other, panel.url: snapshot])
    let mixed = Cluster(joined, at: .now)
    #expect(!mixed.networkTraffic.cumulative && !mixed.networkTraffic.complete)
    #expect(mixed.networkTraffic.bytes == other.servers.first?.plan.counted(other.servers[0].metrics))
    #expect(mixed.networkTraffic.bytes != nil && mixed.members.count == 2)
    #expect(Cluster(joined, at: .now, group: panel.title).networkTraffic.bytes == 80235)
}

@Test func nezhaRenewalUsesServerCalendarAcrossShortMonths() throws {
    func plan(end: String, cycle: String, on day: String, renew: String = "1") throws -> ServicePlan {
        let json = modernNode.replacingOccurrences(of: "2099-06-05", with: end)
            .replacingOccurrences(of: "monthly", with: cycle)
            .replacingOccurrences(of: #"autoRenewal\":\"1"#, with: #"autoRenewal\":\"\#(renew)"#)
        let node = try JSONDecoder().decode(NezhaNode.self, from: Data(json.utf8))
        let now = try #require(ServicePlan.parse(day))
        return node.server(at: now).plan
    }

    #expect(try plan(end: "2026-01-31", cycle: "月", on: "2026-01-31").expiry == ServicePlan.parse("2026-01-31"))
    #expect(try plan(end: "2026-01-31", cycle: "月", on: "2026-02-01").expiry == ServicePlan.parse("2026-03-03"))
    #expect(try plan(end: "2026-01-31", cycle: "月", on: "2026-03-04").expiry == ServicePlan.parse("2026-04-03"))
    #expect(try plan(end: "2024-02-29", cycle: "year", on: "2025-02-28", renew: "TRUE").expiry == ServicePlan.parse("2025-03-01"))
    #expect(try plan(end: "2026-01-31", cycle: "月", on: "2026-02-01", renew: "0").expiry == ServicePlan.parse("2026-01-31"))
    #expect(try plan(end: "2026-01-31", cycle: "永久", on: "2026-02-01").expiry == nil)
    #expect(try plan(end: "0000-00-00", cycle: "月", on: "2026-02-01").expiry == nil)
}
