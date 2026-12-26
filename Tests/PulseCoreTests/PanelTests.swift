import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import PulseCore

@Test func panelAddressAndCredentialScope() throws {
    let panel = try Panel(address: "  EDGE.test:8443/watch///  ", password: "  abc/+=  ")
    #expect(panel.title == "edge.test:8443/watch")
    #expect(panel == (try Panel(address: "https://edge.test:8443/watch/#/", password: "abc/+=")))
    let request = panel.request("servers")
    #expect(request.httpMethod == "GET")
    #expect(request.url?.absoluteString == "https://edge.test:8443/watch/api/servers")
    #expect(request.value(forHTTPHeaderField: "X-App-Password") == "abc/+=")
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    let socket = panel.request("ws", webSocket: true)
    #expect(socket.url?.absoluteString == "wss://edge.test:8443/watch/api/ws")
    #expect(socket.value(forHTTPHeaderField: "X-App-Password") == panel.password)
    let open = try Panel(address: "example.test")
    #expect(open.request("servers").value(forHTTPHeaderField: "X-App-Password") == nil)
    #expect(try Panel(address: "https://[::1]:8080/").title == "[::1]:8080")
}

@Test(arguments: ["", "  ", "https://", "not a host", "https://example.test:66000",
                  "https://a@b.test", "https://a:p@b.test", "https://example.test/x?a=123",
                  "https://example.test/#/admin", "https://host\\x", "http://example.test", "file:///logs"])
func rejectsUnsafeAddresses(_ text: String) {
    #expect(throws: PanelError.self) { try Panel(address: text) }
}

@Test func rejectsInvalidHeaders() {
    #expect(throws: PanelError.invalidPassword) { try Panel(address: "example.test", password: "a\nb") }
    for value in ["Pulse\r\nX-Test: 1", "pulse\tapp", "客户端", "test%2Fapp", String(repeating: "a", count: 101)] {
        #expect(throws: PanelError.invalidUserAgent) { try Panel(address: "example.test", userAgent: value) }
    }
}

@Test func panelHeadersFollowTheDestination() throws {
    let custom = "Node-UI/3.1 (iOS) _.,:;+=@#*?~"
    for password in ["", "local-read-only-01"] {
        for value in ["", custom, String(repeating: "A", count: 100)] {
            let panel = try Panel(address: "edge.test", password: password, userAgent: " \(value) ")
            for request in [panel.request("servers"), panel.request("history/all"), panel.request("ws", webSocket: true)] {
                #expect(request.value(forHTTPHeaderField: "User-Agent") == (value.isEmpty ? Panel.defaultUserAgent : value))
                #expect(request.value(forHTTPHeaderField: "X-App-Password") == (password.isEmpty ? nil : password))
                #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
                #expect(request.url?.query == nil)
            }
            #expect(try JSONDecoder().decode(Panel.self, from: JSONEncoder().encode(panel)) == panel)
        }
    }
}

@Test func oldPanelKeepsReadAccessWithDefaultUserAgent() throws {
    let data = Data(#"{"url":"https://private.test","password":"read"}"#.utf8)
    let panel = try JSONDecoder().decode(Panel.self, from: data)
    #expect(panel == (try Panel(address: "private.test", password: "read")))
    #expect(panel.request("servers").value(forHTTPHeaderField: "User-Agent") == Panel.defaultUserAgent)
}

private final class Stub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        if url.host == "disconnected.test" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let status: Int
        var body = ""
        var headers: [String: String] = [:]
        if let code = Int(url.host!.split(separator: ".").first!) {
            status = code
            body = "<html>not an API</html>"
        } else if url.host == "challenge.test" {
            status = 403
            headers["CF-Mitigated"] = "challenge"
        } else if url.host == "turnstile.test" {
            status = 403
            body = #"{"code":403,"error":"Turnstile verification failed"}"#
        } else if url.host == "public.test" {
            status = request.value(forHTTPHeaderField: "User-Agent") == Panel.defaultUserAgent
                && request.value(forHTTPHeaderField: "X-App-Password") == nil ? 200 : 403
            body = #"{"servers":[]}"#
        } else if url.host == "gate.test", request.value(forHTTPHeaderField: "User-Agent") != "Local Test/1.0" {
            status = 403
        } else if request.value(forHTTPHeaderField: "X-App-Password") != "read" {
            status = 401
        } else if url.path == "/prefix/api/servers" {
            status = 200
            body = #"{"servers":[]}"#
        } else if url.path == "/prefix/api/history/all", url.query == "id=a%2Bb%26c&hours=168" {
            status = 200
            body = #"[{"timestamp":1700000002000},{"timestamp":1700000000000},{"timestamp":1700000000000}]"#
        } else {
            status = 404
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func stubClient() -> PanelClient {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [Stub.self]
    return PanelClient(configuration: configuration)
}

@Test func readsThroughURLSession() async throws {
    let client = stubClient()
    let panel = try Panel(address: "edge.test/prefix", password: "read")
    let response = try await client.dashboard(panel)
    #expect(response.servers.isEmpty)
    let history = try await client.history(panel, id: "a+b&c", period: .week)
    #expect(history.map(\.date.timeIntervalSince1970) == [1700000000, 1700000002])
    await #expect(throws: PanelError.access) { try await client.dashboard(Panel(address: "edge.test")) }
}

@Test func oneClientSeparatesPrivateAndPublicPanels() async throws {
    let client = stubClient()
    let gated = try Panel(address: "gate.test/prefix", password: "read", userAgent: "Local Test/1.0")
    _ = try await client.dashboard(gated)
    _ = try await client.history(gated, id: "a+b&c", period: .week)
    _ = try await client.dashboard(Panel(address: "public.test"))
    await #expect(throws: PanelError.forbidden) {
        try await client.dashboard(Panel(address: "gate.test/prefix", password: "read"))
    }
}

@Test func separatesPanelVerificationFromCloudflareChallenge() async throws {
    let client = stubClient()
    for (host, expected) in [("challenge.test", PanelError.challenge), ("turnstile.test", .turnstile)] {
        let panel = try Panel(address: host)
        await #expect(throws: expected) { try await client.dashboard(panel) }
        await #expect(throws: expected) { try await client.history(panel, id: "1", period: .day) }
        #expect(expected.deniesAccess)
    }
    #expect(!PanelError.timedOut.deniesAccess)
}

@Test func communicatesHTTPFailures() async throws {
    let client = stubClient()
    for (code, expected) in [(200, PanelError.invalidData), (302, .redirect), (401, .access), (403, .forbidden),
                             (404, .missing), (409, .historyUnavailable), (429, .status(429)), (503, .status(503))] {
        let panel = try Panel(address: "\(code).test")
        await #expect(throws: expected) { try await client.dashboard(panel) }
    }
}

@Test func reportsMissingConnectivityWithoutAnHTTPResponse() async throws {
    let panel = try Panel(address: "disconnected.test")
    await #expect(throws: PanelError.network) { try await stubClient().dashboard(panel) }
}
