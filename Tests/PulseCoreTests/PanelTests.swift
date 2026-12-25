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
        if let code = Int(url.host!.split(separator: ".").first!) {
            status = code
            body = "<html>not an API</html>"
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
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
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
