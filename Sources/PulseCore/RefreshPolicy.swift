import Foundation

package enum RefreshPolicy {
    // CFSM caches the server inventory for two minutes. Live samples still arrive over WSS.
    package static func dashboardInterval(streamAge: TimeInterval?, empty: Bool,
                                          failures: Int, limited: Bool) -> TimeInterval {
        if failures > 0 {
            let base: TimeInterval = limited ? 60 : 15
            return min(120, base * Double(1 << min(failures - 1, 3)))
        }
        if empty { return 60 }
        if let streamAge, streamAge < 30 { return 120 }
        return 15
    }
}

package struct HistorySeries: Sendable {
    package let period: Period
    package let samples: [Sample]
    package let fetched: Date
    package var lines: ProbeHistory?
    // A hub returns packet loss for the whole requested interval separately
    // from its plot. Only the one-hour timeline belongs in the fleet cache.
    package var probeSummary: Measurements?

    // Match the Worker's history cache windows. A new machine can be empty briefly.
    package var expires: Date {
        let minutes = switch period {
        case .hour: 2
        case .sixHours: 5
        case .day: 15
        case .week: 20
        }
        return fetched.addingTimeInterval(samples.isEmpty ? 60 : TimeInterval(minutes * 60))
    }
}

// Android calls into Swift from worker threads. It has no Swift main run loop.
#if os(Android)
@globalActor package actor MonitorActor {
    package static let shared = MonitorActor()
}
#else
package typealias MonitorActor = MainActor
#endif

// One in-memory store per connection. A second view can join an in-flight load
// even if the first view has already disappeared.
@MonitorActor
package final class HistoryStore {
    private struct Key: Hashable {
        let server: String
        let period: Period
    }

    private var cached: [Key: HistorySeries] = [:]
    private var loading: [Key: Task<HistorySeries, Error>] = [:]
    private let client: PanelClient
    private let panel: Panel

    package init(client: PanelClient, panel: Panel) {
        self.client = client
        self.panel = panel
    }

    package func removeAll() {
        for task in loading.values { task.cancel() }
        cached.removeAll()
        loading.removeAll()
    }

    package func remove(server id: String) {
        for period in Period.allCases {
            let key = Key(server: id, period: period)
            loading.removeValue(forKey: key)?.cancel()
            cached[key] = nil
        }
    }

    package func load(id: String, period: Period, force: Bool, capacities: Measurements? = nil) async throws -> HistorySeries {
        try Task.checkCancellation()
        let key = Key(server: id, period: period)
        if let task = loading[key] { return try await task.value }
        if !force, let series = cached[key], series.expires > Date.now { return series }
        let task = Task { [client, panel] in
            let series = try await client.series(panel, id: id, period: period, capacities: capacities)
            try Task.checkCancellation()
            return series
        }
        loading[key] = task
        defer { if loading[key] == task { loading[key] = nil } }
        do {
            let series = try await task.value
            guard loading[key] == task else { throw CancellationError() }
            cached[key] = series
            if cached.count > 8, let oldest = cached.min(by: { $0.value.fetched < $1.value.fetched }) {
                cached[oldest.key] = nil
            }
            return series
        } catch {
            if (error as? PanelError)?.deniesAccess == true { cached[key] = nil }
            throw error
        }
    }
}
