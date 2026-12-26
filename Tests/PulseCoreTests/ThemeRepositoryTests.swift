import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import PulseCore

private final class GitHubFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let path = url.path
        let raw = path.hasSuffix(".pulsetheme") || path.hasSuffix("theme.json")
        let clean = url.scheme == "https" && url.host == "api.github.com" && request.httpMethod == "GET" &&
            request.value(forHTTPHeaderField: "Accept") == (raw ? "application/vnd.github.raw+json" : "application/vnd.github+json") &&
            request.value(forHTTPHeaderField: "User-Agent") == "Pulse-Theme" &&
            ["Authorization", "Cookie", "X-App-Password"].allSatisfy { request.value(forHTTPHeaderField: $0) == nil }
        var status = 200
        var data = Data()
        if !clean { status = 400 }
        else {
            switch path {
            case "/repos/Lab/pulse/contents":
                data = Data(#"[{"name":"README.md","type":"file"},{"name":"Themes","type":"dir"}]"#.utf8)
            case "/repos/Lab/pulse/contents/Themes":
                data = Data(#"[{"name":"../x.pulsetheme","type":"file"},{"name":"小岛.pulsetheme","type":"file"},{"name":"A.pulsetheme","type":"file"},{"name":"link.pulsetheme","type":"symlink"}]"#.utf8)
            case "/repos/Lab/pulse/contents/Themes/小岛.pulsetheme":
                data = try! PulseTheme.lagoon.document()
            case "/repos/Lab/one/contents":
                data = Data(#"[{"name":"theme.json","type":"file","download_url":"https://ignored.test/doc"}]"#.utf8)
            case "/repos/Lab/one/contents/theme.json":
                if url.query != nil { status = 400 }
                data = try! PulseTheme.orbit.document()
            case "/repos/Lab/version/contents/Blue sky.pulsetheme":
                if url.query != "ref=stable" { status = 400 }
                data = try! PulseTheme.orbit.document()
            case "/repos/Lab/limited/contents": status = 429
            case "/repos/Lab/missing/contents": status = 404
            case "/repos/Lab/locked/contents": status = 403
            case "/repos/Lab/redirect/contents": status = 302
            case "/repos/Lab/empty/contents": data = Data("[]".utf8)
            case "/repos/Lab/large/contents/theme.json": data = Data(count: 32769)
            case "/repos/Lab/bad/contents/theme.json": data = Data(#"{"version":1,"panel":"x"}"#.utf8)
            case "/repos/Lab/offline/contents":
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            default: status = 400
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data.prefix(60))
        client?.urlProtocol(self, didLoad: data.dropFirst(60))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite struct ThemeRepositoryTests {
    @Test func repositoryOrFile() async throws {
        for source in ["https://github.com/Lab/one/", "github.com/Lab/one.git", "Lab/one", " Lab/one\n",
                       "https://github.com/Lab/one?tab=readme-ov-file#header",
                       "https://github.com/Lab/version/blob/stable/Blue%20sky.pulsetheme",
                       "https://raw.githubusercontent.com/Lab/version/refs/heads/stable/Blue%20sky.pulsetheme",
                       "https://raw.githubusercontent.com/Lab/version/stable/Blue%20sky.pulsetheme"] {
            let value = try await ThemeRepository(source).load(using: GitHubFixture.self)
            #expect(value == .theme(.orbit))
        }
    }

    @Test func multipleThemes() async throws {
        let repo = try ThemeRepository("Lab/pulse")
        let result = try await repo.load(using: GitHubFixture.self)
        guard case .choices(let choices) = result else {
            Issue.record("Expected a picker for two files")
            return
        }
        #expect(choices.map(\.path) == ["Themes/A.pulsetheme", "Themes/小岛.pulsetheme"])
        #expect(choices.map(\.title) == ["A", "小岛"])
        let island = try #require(choices.last)
        let theme = try await repo.load(choice: island.path, using: GitHubFixture.self)
        #expect(theme == .theme(.lagoon))
        for file in ["another/sub.pulsetheme", "../test.pulsetheme", "Themes/.git", "a.txt"] {
            await #expect(throws: ThemeRepository.Issue.address) {
                try await repo.load(choice: file, using: GitHubFixture.self)
            }
        }
    }

    @Test func pickerKeepsAmbiguousFilenamesDistinct() {
        let files = ["Themes/Blue.pulsetheme", "Themes/Blue.PULSETHEME"]
        #expect(ThemeRepository.Choice.list(files).map(\.title) == ["Blue.pulsetheme", "Blue.PULSETHEME"])
        let nested = ["deep/path/A.B.PULSETHEME", "deep/path/.pulsetheme", "deep/path/theme.json"]
        #expect(ThemeRepository.Choice.list(nested).map(\.title) == ["A.B", ".pulsetheme", "theme.json"])
    }

    @Test func onlyPublicGitHubSources() {
        for source in ["", "https://github.com", "http://github.com/a/b", "https://github.com.example.test/a/b",
                       "https://user@github.com/a/b", "https://github.com:9090/a/b",
                       "https://github.com/a/b/blob/ref/%2E%2E/test.pulsetheme", "github.com/a//b",
                       "https://github.com/a/b/tree/main/x%2Fy", "a/..", "a/b/releases", "a/b/blob/ref/README.md"] {
            #expect(throws: ThemeRepository.Issue.address) { try ThemeRepository(source) }
        }
    }

    @Test func failuresStayDistinct() async throws {
        let failures: [(String, ThemeRepository.Issue)] = [
            ("limited", .limited), ("locked", .notFound), ("missing", .notFound), ("empty", .noThemes),
            ("redirect", .response), ("offline", .network)
        ]
        for (name, issue) in failures {
            let repo = try ThemeRepository("Lab/" + name)
            await #expect(throws: issue) { try await repo.load(using: GitHubFixture.self) }
        }
        for (name, issue): (String, PulseTheme.Issue) in [("large", .size), ("bad", .format)] {
            let repo = try ThemeRepository("github.com/Lab/\(name)/blob/main/theme.json")
            await #expect(throws: issue) { try await repo.load(using: GitHubFixture.self) }
        }
    }
}
