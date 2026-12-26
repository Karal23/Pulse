import Foundation
import Testing
@testable import PulseCore

@Test func oldSinglePanelBecomesASelectableProfileWithoutSigningOut() throws {
    let old = Data(#"{"panel":{"url":"https://legacy.test","password":"read","account":{"username":"tester","expires":1500000000,"token":"fixture"}},"pins":["node-1"]}"#.utf8)
    var library = try PanelLibrary(data: old)
    let first = try #require(library.active)
    #expect(first.panel.backend == .cf)
    #expect(first.panel.account?.username == "tester")
    #expect(first.panel.request("servers").value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
    #expect(first.pins == ["node-1"])
    library.selectGroup("Asia")
    let second = try Panel(address: "other.test", backend: .komari, nickname: " Tokyo ")
    try library.connect(second, replacing: nil)
    #expect(library.active?.pins == [])
    #expect(library.active?.group == nil)
    #expect(library.active?.panel.title == "Tokyo")
    library.togglePin("node-2", on: second.url)
    try library.select(nil)
    #expect(library.combined)
    #expect(library.visible.count == 2)
    let saved = try JSONEncoder().encode(library)
    library = try PanelLibrary(data: saved)
    #expect(library.combined)
    try library.select(first.id)
    #expect(library.visible.count == 1)
    #expect(library.active?.pins == ["node-1"])
    #expect(library.active?.group == "Asia")
    #expect(library.active?.panel.password == "read")
    library.signOut(first.panel)
    #expect(library.active?.panel.account == nil)
    #expect(library.active?.panel.password == "read")
    library.remove(first.id)
    #expect(library.selected == second.url)
    #expect(library.active?.pins == ["node-2"])
    #expect(!library.combined)
    library.remove(second.url)
    #expect(library.active == nil)
    #expect(library.visible.isEmpty)
}

@Test func duplicateOrFailedPanelEditsAreAtomic() throws {
    var library = PanelLibrary()
    let first = try Panel(address: "alpha.test").signedIn(as: "Tester", token: "fixture")
    let other = try Panel(address: "BETA.test/")
    try library.connect(first, replacing: nil)
    library.togglePin("x", on: first.url)
    try library.connect(other, replacing: nil)
    let before = library
    #expect(throws: PanelError.duplicate) {
        try library.connect(Panel(address: "beta.test"), replacing: first.url)
    }
    #expect(throws: PanelError.duplicate) { try library.connect(first, replacing: nil) }
    #expect(library == before)
    let renamed = try first.updating(address: "alpha.test", password: "", userAgent: "", nickname: "Edge")
    try library.connect(renamed, replacing: first.url)
    #expect(library.active?.panel.account == first.account)
    #expect(library.active?.pins == ["x"])
    let moved = try first.updating(address: "gamma.test", password: "", userAgent: "")
    try library.connect(moved, replacing: first.url)
    #expect(library.active?.pins == [])
    #expect(library.active?.panel.account == nil)
    #expect(library.entries.count == 2)
    #expect(throws: PanelError.storage) { try PanelLibrary(data: Data("{}".utf8)) }
}

@Test func threeOriginsNeverShareAuthentication() throws {
    let cf = try Panel(address: "shared.test/sub", password: "reader").signedIn(as: "Tester", token: "a")
    let komari = try cf.updating(address: cf.url.absoluteString, password: "reader", userAgent: "", backend: .komari)
    #expect(komari.account == nil)
    #expect(komari.password.isEmpty)
    let user = komari.signedIn(as: "Test", token: "k")
    let key = komari.signedIn(as: "Key", token: "key", apiKey: true)
    let hub = try Panel(address: "shared.test:8443/v2", backend: .monitor).signedIn(as: "Test", token: "m")
    for request in [user.request("nodes"), user.request("rpc2", webSocket: true)] {
        #expect(request.value(forHTTPHeaderField: "Cookie") == "session_token=k")
        #expect(request.value(forHTTPHeaderField: "X-App-Password") == nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }
    #expect(user.request("rpc2", webSocket: true).value(forHTTPHeaderField: "Origin") == "https://shared.test")
    #expect(key.request("rpc2").value(forHTTPHeaderField: "Authorization") == "Bearer key")
    #expect(key.request("rpc2").value(forHTTPHeaderField: "Cookie") == nil)
    #expect(hub.origin == "https://shared.test:8443")
    #expect(hub.request("ws", webSocket: true).value(forHTTPHeaderField: "Cookie") == "monitor_session=m")
    #expect(hub.signedOut().request("nodes").value(forHTTPHeaderField: "Cookie") == nil)
    #expect(komari.signedIn(as: "Test", token: "stale", expires: .distantPast)
        .request("rpc2").value(forHTTPHeaderField: "Cookie") == nil)
    let client = PanelClient()
    #expect(AdminClient(client: client, panel: user) == nil)
    #expect(NodeManager(client: client, panel: key) == nil)
    #expect(NodeManager(client: client, panel: hub.signedOut()) == nil)
    #expect(NodeManager(client: client, panel: cf) == nil)
}

@Test func combinedReadingsKeepEqualHostIDsSeparateWhenAPanelDisappears() throws {
    let sites = try ["one.test", "two.test", "three.test"].map { try Panel(address: $0, nickname: "Rack") }
    let first = try JSONDecoder().decode(Dashboard.self, from: Data(#"{"servers":[{"id":"1","name":"Web","server_group":"A","cpu":20,"cpu_cores":4,"last_updated":1700000000,"ping_ct":41}],"sysConfig":{"custom_ct_name":"Shanghai","show_tf":false}}"#.utf8))
    let second = try JSONDecoder().decode(Dashboard.self, from: Data(#"{"servers":[{"id":"1","name":"Web","cpu":80,"cpu_cores":2,"last_updated":1700000000,"ping_ct":74}],"sysConfig":{"custom_ct_name":"Tokyo"}}"#.utf8))
    let both = try Dashboard.combined(sites, dashboards: [sites[0].url: first, sites[2].url: second])
    #expect(both.servers.map(\.id) == ["0:1", "2:1"])
    #expect(both.servers.map(\.sourceID) == ["1", "1"])
    #expect(both.groups == ["one.test", "three.test"])
    #expect(both.server(id: "0:1")?.sourceGroup == "A")
    #expect(both.server(id: "0:1")?.name(for: .ct, on: both) == "Shanghai")
    #expect(both.server(id: "2:1")?.name(for: .ct, on: both) == "Tokyo")
    let snapshot = DashboardSnapshot(both, at: Date(timeIntervalSince1970: 1_700_000_001), group: nil)
    #expect(snapshot.cluster.online.count == 2)
    #expect(snapshot.cluster.resource(.cpu).capacity == 6)
    #expect(snapshot.survey.lines.count == 2)
    let remaining = try Dashboard.combined(sites, dashboards: [sites[2].url: second])
    #expect(remaining.servers.map(\.id) == ["2:1"])
    #expect(remaining.server(id: "2:1")?.source == sites[2].url)
}

@Test func panelAliasCannotCombineTwoDistinctAddressGroups() throws {
    let sites = try [
        Panel(address: "one.test", nickname: "Rack"),
        Panel(address: "two.test", nickname: "Rack"),
        Panel(address: "three.test", nickname: "one.test")
    ]
    let data = try JSONDecoder().decode(Dashboard.self, from: Data(#"{"servers":[{"id":"1","name":"Web"}]}"#.utf8))
    let combined = try Dashboard.combined(sites, dashboards: [sites[0].url: data, sites[2].url: data])
    #expect(combined.groups == ["one.test", "three.test"])
    #expect(Cluster(combined, at: .now, group: "one.test").members.map(\.source) == [sites[0].url])
}
