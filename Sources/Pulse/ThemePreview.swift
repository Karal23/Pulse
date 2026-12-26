#if os(iOS) || os(Android)
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PulseCore

extension ThemeRepository {
    static func download(_ address: String, choice: String? = nil) async throws -> Result {
        #if DEBUG && (targetEnvironment(simulator) || os(Android))
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if input == "github.test/lab/slow" {
            try await Task.sleep(for: .seconds(8))
            return .theme(.lagoon)
        }
        for prefix in ["github.test/", "https://github.test/"] where input.hasPrefix(prefix) {
            let source = "https://github.com/" + input.dropFirst(prefix.count)
            return try await ThemeRepository(source).load(choice: choice, using: ThemePreviewProtocol.self)
        }
        #endif
        return try await ThemeRepository(address).load(choice: choice)
    }
}

#if DEBUG && (targetEnvironment(simulator) || os(Android))
private final class ThemePreviewProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        var status = 200
        let data: Data
        switch url.path {
        case "/repos/lab/collection/contents":
            data = Data(#"[{"name":"Themes","type":"dir"}]"#.utf8)
        case "/repos/lab/collection/contents/Themes":
            data = Data(#"[{"name":"岛屿.pulsetheme","type":"file"},{"name":"折光.pulsetheme","type":"file"}]"#.utf8)
        case "/repos/lab/collection/contents/Themes/岛屿.pulsetheme":
            data = (try? PulseTheme.lagoon.document()) ?? Data()
        case "/repos/lab/orbit/contents", "/repos/lab/invalid/contents":
            data = Data(#"[{"name":"theme.json","type":"file"}]"#.utf8)
        case "/repos/lab/orbit/contents/theme.json", "/repos/lab/collection/contents/Themes/折光.pulsetheme":
            var sample = PulseTheme.orbit
            sample.name = "折光"
            sample.light = "#006E66"
            sample.dark = "#53DBC5"
            sample.design.surface = .outline
            sample.design.history = .step
            sample.design.metrics = [.cpu, .memory, .quota]
            sample.design.rows = [.lines, .plan]
            data = (try? sample.document()) ?? Data()
        case "/repos/lab/invalid/contents/theme.json":
            data = Data(#"{"version":2,"name":"无法导入","script":"rejected"}"#.utf8)
        default:
            status = 404
            data = Data()
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
#endif
#endif
