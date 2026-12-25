import Foundation

// Totals are observed together, from a single dashboard snapshot. A break in
// observation (for example while in the background) starts a new trace.
package struct Traffic: Sendable {
    private struct Entry: Sendable {
        let date: Date
        let download: Double?
        let upload: Double?
    }

    private var entries: [Entry] = []
    package init() {}

    package mutating func record(_ dashboard: Dashboard, at date: Date) {
        let online = dashboard.servers.filter { $0.isOnline(at: date) }
        func total(_ metric: Metric) -> Double? {
            let rates = online.compactMap { $0.metrics.value(metric) }
            return rates.isEmpty ? nil : rates.reduce(0, +)
        }
        let entry = Entry(date: date, download: total(.download), upload: total(.upload))
        if let last = entries.last {
            let elapsed = date.timeIntervalSince(last.date)
            if elapsed > 45 || elapsed < 0 { entries.removeAll() }
            else if Calendar.current.isDate(date, equalTo: last.date, toGranularity: .second) {
                entries.removeLast()
            }
        }
        entries.append(entry)
        entries.removeAll { date.timeIntervalSince($0.date) > 60 }
        if entries.count > 60 { entries.removeFirst() }
    }

    package var domain: ClosedRange<Date>? {
        guard let end = entries.last?.date else { return nil }
        return end.addingTimeInterval(-60)...end
    }

    package func trend(_ metric: Metric) -> Trend {
        Trend(readings: entries.map { ($0.date, metric == .download ? $0.download : $0.upload) })
    }

    package func rate(_ metric: Metric) -> Double? {
        metric == .download ? entries.last?.download : entries.last?.upload
    }
}
