import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import PulseCore

private func serverRow() -> [String: Any] {
    var row = ServerConfiguration().payload
    row["id"] = "first"
    row["name"] = "West"
    row["region"] = "DE"
    row["region_override"] = ""
    row["is_online"] = true
    row["is_hidden"] = "1"
    row["interface"] = "eth0,eth1"
    row["node_3"] = "0"
    row["custom_ct"] = "sample.test:443"
    row["price"] = -1
    row["traffic_limit"] = 500
    row["traffic_alert_percent"] = NSNull()
    row["rx_correction"] = 13.25
    row["note"] = "保留"
    return row
}

private final class CFSMStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let (status, body) = respond()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func respond() -> (Int, Any) {
        let url = request.url!
        let bearer = request.value(forHTTPHeaderField: "Authorization")
        let readKey = request.value(forHTTPHeaderField: "X-App-Password")
        let signed = bearer == "Bearer issued-token"
        let rejected: (Int, Any) = (400, ["error": "unexpectedRequest"])
        let success: (Int, Any) = (200, ["success": true])
        guard request.value(forHTTPHeaderField: "User-Agent") == "Client/1", url.scheme == "https" else { return rejected }
        switch url.path {
        case "/group/api/config": return (200, ["authorization": signed])
        case "/group/api/servers":
            guard readKey == "read" else { return rejected }
            return (200, ["servers": signed ? [["id":"first"], ["id":"hidden"]] : [["id":"first"]]])
        case "/group/api/history/all":
            guard signed, url.query == "id=hidden&hours=168" else { return (401, ["error":"Unauthorized"]) }
            return (200, [["timestamp": 1700000000000]])
        default: break
        }
        guard url.path == "/group/admin/api", request.httpMethod == "POST", url.query == nil,
              request.value(forHTTPHeaderField: "Content-Type") == "application/json",
              let data = request.httpBody,
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let action = body["action"] as? String else { return rejected }
        if action == "login" {
            guard bearer == nil, readKey == "read", body["username"] as? String == "user" else { return rejected }
            switch body["password"] as? String {
            case "local password": return (200, ["success": true, "token": "issued-token"])
            case "challenge": return (403, ["error": "verificationFailed"])
            case "garbled": return (200, ["success": true, "token": "bad\nvalue"])
            default: return (401, ["error": "invalidCredentials"])
            }
        }
        guard readKey == nil else { return rejected }
        guard signed else { return (401, ["error": "Unauthorized"]) }
        switch action {
        case "list":
            var row = serverRow()
            if body["refresh"] as? Bool == true {
                row["is_online"] = false
                if url.host == "changed.test" { row["traffic_limit"] = 700 }
            }
            return (200, ["success": true, "servers": [row]])
        case "edit":
            guard body["id"] as? String == "first", body["name"] as? String == "New name",
                  body["note"] as? String == "保留", body["region"] as? String == "",
                  body["traffic_alert_percent"] as? String == "", body["is_hidden"] as? Bool == true,
                  body["node_3"] as? String == "0", body["custom_ct"] as? String == "sample.test:443",
                  body["rx_correction"] as? String == "13.25", body["price"] as? String == "-1",
                  body["region_override"] == nil, body["is_online"] == nil else { return rejected }
            return success
        case "add":
            guard body["name"] as? String == "New", body["region"] as? String == "JP",
                  body["server_group"] as? String == "Default", body["interface"] as? String == "en0",
                  body.count == 5 else { return rejected }
            return (200, ["success": true, "id": "added"])
        case "save_order": return body["orders"] as? [String] == ["added", "first"] ? success : rejected
        case "delete": return body["id"] as? String == "added" ? success : rejected
        case "logout": return success
        case "get_settings":
            return (200, ["success": true, "api_secret": "excluded",
                          "settings": ["is_public": "true", "app_password": "private", "show_tf": true,
                                       "wss_report_hours": [2,3], "tg_bot_token": "secret", "show_expire": "true",
                                       "custom_ct_name": "线路 A", "cloudflare_token": "hidden"]])
        case "save_settings":
            guard body["settings"] as? [String: String] == ["show_expire": "false"] else { return rejected }
            return success
        case "d1_usage":
            let day = ["workersRequests": 1789, "rowsRead": 11992, "rowsWritten": 945,
                       "durableObjectsRequests": 128, "durableObjectsDuration": 1.4]
            return (200, ["success": true, "usage": ["today": day, "yesterday": day]])
        default: return (400, ["error": "do not show this secret"])
        }
    }
}

private func identity(host: String = "admin.test") throws -> (PanelClient, Panel) {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [CFSMStub.self]
    return (PanelClient(configuration: config), try Panel(address: host + "/group", password: "read", userAgent: "Client/1"))
}

@Test func visitorAndLoginShareOneScopedIdentity() async throws {
    let (client, guest) = try identity()
    #expect(AdminClient(client: client, panel: guest) == nil)
    let open = try await client.dashboard(guest)
    #expect(open.servers.count == 1)
    let panel = try await AdminClient.login(client: client, panel: guest, username: " user ", password: "local password")
    let profile = try JSONEncoder().encode(panel)
    #expect(!String(decoding: profile, as: UTF8.self).contains("local password"))
    let restored = try JSONDecoder().decode(Panel.self, from: profile)
    #expect(restored == panel)
    #expect(restored.account?.username == "user")
    #expect(try await client.isSignedIn(restored))
    #expect(try await client.dashboard(restored).servers.map(\.id) == ["first", "hidden"])
    #expect(try await client.history(restored, id: "hidden", period: .week).count == 1)
    let stream = restored.request("ws", webSocket: true)
    #expect(stream.url?.absoluteString == "wss://admin.test/group/api/ws")
    #expect(stream.value(forHTTPHeaderField: "Authorization") == "Bearer issued-token")
    #expect(stream.value(forHTTPHeaderField: "User-Agent") == "Client/1")
    #expect(stream.value(forHTTPHeaderField: "X-App-Password") == "read")
    let same = try restored.updating(address: "ADMIN.test/group/", password: "", userAgent: "changed")
    #expect(same.account == panel.account)
    for address in ["other.test/group", "admin.test/other", "admin.test:8443/group"] {
        let other = try restored.updating(address: address, password: "", userAgent: "")
        #expect(other.account == nil)
        #expect(other.request("servers").value(forHTTPHeaderField: "Authorization") == nil)
    }
    let admin = try #require(AdminClient(client: client, panel: restored))
    try await admin.logout()
    #expect(restored.signedOut() == guest)
    #expect(try await client.dashboard(restored.signedOut()).servers.count == 1)
    await #expect(throws: PanelError.access) { try await client.history(guest, id: "hidden", period: .week) }
}

@Test func adminLoginAndSessionErrorsStayDistinct() async throws {
    let (client, guest) = try identity()
    for (input, error) in [("bad", AdminError.credentials), ("challenge", .verification), ("garbled", .invalidResponse)] {
        await #expect(throws: error) {
            try await AdminClient.login(client: client, panel: guest, username: "user", password: input)
        }
    }
    let revoked = guest.signedIn(as: "user", token: "revoked-token")
    #expect(try await !client.isSignedIn(revoked))
    let expired = try #require(AdminClient(client: client, panel: revoked))
    await #expect(throws: AdminError.expired) { try await expired.servers() }
    let old = Data(#"{"url":"https://admin.test/group","password":"read","account":{"username":"user","expires":0,"token":"issued-token"}}"#.utf8)
    let stale = try JSONDecoder().decode(Panel.self, from: old)
    #expect(stale.request("servers").value(forHTTPHeaderField: "Authorization") == nil)
    let admin = try #require(AdminClient(client: client, panel: guest.signedIn(as: "user", token: "issued-token")))
    await #expect(throws: AdminError.rejected) { try await admin.send("unknown") }
    #expect(AdminError.rejection("cloudflareTokenRequired") == .usageSetup)
}

@Test func adminServerMutationsKeepUneditedFieldsAndCheckForConflicts() async throws {
    let (client, guest) = try identity()
    let admin = try #require(AdminClient(client: client, panel: guest.signedIn(as: "user", token: "issued-token")))
    let nodes = try await admin.servers()
    let first = try #require(nodes.first)
    #expect(first.online && first.canEdit)
    #expect(first.effectiveRegion == "DE")
    #expect(first.configuration.region.isEmpty)
    var draft = first.configuration
    draft.name = "New name"
    try await admin.save(draft, replacing: first)
    let (_, changed) = try identity(host: "changed.test")
    let other = try #require(AdminClient(client: client, panel: changed.signedIn(as: "user", token: "issued-token")))
    await #expect(throws: AdminError.conflict) { try await other.save(draft, replacing: first) }
    var partial = serverRow()
    partial.removeValue(forKey: "node_3")
    let incomplete = try JSONDecoder().decode(AdminServer.self, from: JSONSerialization.data(withJSONObject: partial))
    #expect(!incomplete.canEdit)
    await #expect(throws: AdminError.incomplete) { try await admin.save(draft, replacing: incomplete) }
    var add = ServerConfiguration()
    add.name = " New "
    add.region = "jp"
    add.interfaces = "en0"
    let added = try await admin.add(add)
    #expect(added == "added")
    try await admin.reorder([added, first.id])
    await #expect(throws: AdminError.conflict) { try await admin.reorder([first.id, first.id]) }
    try await admin.remove(id: added)
}

@Test func adminPartialSettingsNeverEchoCredentials() async throws {
    let (client, guest) = try identity()
    let admin = try #require(AdminClient(client: client, panel: guest.signedIn(as: "user", token: "issued-token")))
    let current = try await admin.settings()
    #expect(current.visible && current.showExpiry && current.showTraffic && current.appPasswordEnabled)
    #expect(current.probeNames[.ct] == "线路 A")
    #expect(current.notificationChannel == "Telegram")
    #expect(try current.changes(from: current).isEmpty)
    var draft = current
    draft.showExpiry = false
    try await admin.save(draft, replacing: current)
    var rule = ResourceRule()
    rule.name = "带宽"
    rule.metric = "netIn"
    rule.threshold = "250"
    draft.rules.append(rule)
    draft.hours = [18, 3, 4]
    let fields = try draft.changes(from: current)
    #expect(fields.count == 3)
    #expect(fields["wss_report_hours"] as? [Int] == [3, 4, 18])
    let rules = try #require(fields["resource_alert_rules"] as? [[String: Any]])
    #expect(rules.first?["threshold"] as? String == "250")
    #expect(rules.first?["intervalMinutes"] as? String == "5")
    draft.rules[0].threshold = "0"
    #expect(throws: AdminError.self) { try draft.changes(from: current) }
    let usage = try await admin.usage()
    #expect(usage.today.workersRequests == 1789 && usage.yesterday.durableObjectsDuration == 1.4)
}
