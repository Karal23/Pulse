import Foundation

// A missing response and a measured timeout are different. Preserve both
// across the fleet view, individual charts and the synchronized cursor.
package struct ProbeHistory: Sendable {
    struct Reading: Sendable {
        let ping: Double?
        let loss: Double?
    }
    typealias Buckets = [Date: [Probe: Reading]]
    private let buckets: Buckets
    let latest: [Probe: Reading]
    let latency: [LatencyPoint]
    let loss: [LossPoint]

    // Build the timeline once on receipt, off the UI thread. An incoming
    // live snapshot can reuse these immutable arrays until the next fetch.
    init(buckets: Buckets, totalLoss: [Probe: Double]) {
        self.buckets = buckets
        let sorted = buckets.sorted { $0.key < $1.key }
        latency = sorted.map { LatencyPoint(date: $0.key, values: $0.value.compactMapValues(\.ping)) }
        loss = sorted.map { LossPoint(date: $0.key, values: $0.value.compactMapValues(\.loss)) }
        var result: [Probe: Reading] = [:]
        for (_, readings) in sorted {
            for (probe, reading) in readings {
                result[probe] = Reading(ping: reading.ping, loss: totalLoss[probe] ?? reading.loss)
            }
        }
        latest = result
    }

    func merging(_ readings: [Date: Measurements]) -> [Sample] {
        var rows = readings
        for (date, probes) in buckets {
            var metrics = rows[date] ?? Measurements()
            for (probe, reading) in probes {
                metrics.set(probe, ping: reading.ping, loss: reading.loss)
            }
            rows[date] = metrics
        }
        return rows.map { Sample(date: $0.key, metrics: $0.value) }.sorted { $0.date < $1.date }
    }
}

extension TrafficMethod {
    init(rule: String?) {
        switch rule {
        case "up": self = .ul
        case "down": self = .dl
        case "max": self = .max
        case "min": self = .min
        default: self = .total
        }
    }
}

extension KeyedDecodingContainer<Key> {
    func isoDate(_ key: String) -> Date? {
        guard let text = string(key), !text.hasPrefix("0001-") else { return nil }
        return (try? Date(text, strategy: .iso8601)) ??
            (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
}
