import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization
import Testing
@testable import PulseCore

@Test func dashboardPollingKeepsFallbackAndBacksOffFailures() {
    func interval(age: Double? = nil, empty: Bool = false, failures: Int = 0, limited: Bool = false) -> Double {
        RefreshPolicy.dashboardInterval(streamAge: age, empty: empty, failures: failures, limited: limited)
    }
    #expect(interval(age: 4) == 120)
    #expect(interval(age: 30) == 15)
    #expect(interval() == 15)
    #expect(interval(empty: true) == 60)
    #expect(interval(failures: 1, limited: true) == 60)
    #expect(interval(age: 6, failures: 2) == 30)
    #expect(interval(failures: 98) == 120)
}

@Test func historyTracksWorkerCacheIntervals() throws {
    let samples = try JSONDecoder().decode([Sample].self, from: Data(#"[{"timestamp":1700000000000}]"#.utf8))
    for (period, seconds) in [(Period.hour, 120.0), (.sixHours, 300), (.day, 900), (.week, 1200)] {
        let now = Date.now
        let series = HistorySeries(period: period, samples: samples, fetched: now)
        #expect(series.expires.timeIntervalSince(now) == seconds)
        #expect(HistorySeries(period: period, samples: [], fetched: now).expires.timeIntervalSince(now) == 60)
    }
}

private final class CountedHistory: URLProtocol {
    static let reads = Mutex(0)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.reads.withLock { $0 += 1 }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"[{"timestamp":1700000000000}]"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor @Test func historySharesRequestsAndHonorsRefreshAndRemoval() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [CountedHistory.self]
    let client = PanelClient(configuration: configuration)
    let panel = try Panel(address: "history.test")
    let store = HistoryStore(client: client, panel: panel)
    func reads() -> Int { CountedHistory.reads.withLock { $0 } }
    CountedHistory.reads.withLock { $0 = 0 }
    async let first = store.load(id: "a", period: .hour, force: false)
    async let second = store.load(id: "a", period: .hour, force: false)
    let (one, two) = try await (first, second)
    #expect(one.fetched == two.fetched)
    _ = try await store.load(id: "a", period: .hour, force: false)
    #expect(reads() == 1)
    _ = try await store.load(id: "a", period: .hour, force: true)
    _ = try await store.load(id: "a", period: .day, force: false)
    _ = try await store.load(id: "b", period: .hour, force: false)
    #expect(reads() == 4)
    store.remove(server: "a")
    _ = try await store.load(id: "a", period: .day, force: false)
    _ = try await store.load(id: "b", period: .hour, force: false)
    #expect(reads() == 5)
    store.removeAll()
    _ = try await store.load(id: "b", period: .hour, force: false)
    let next = HistoryStore(client: client, panel: try Panel(address: "history.test", password: "new"))
    _ = try await next.load(id: "b", period: .hour, force: false)
    #expect(reads() == 7)
}
