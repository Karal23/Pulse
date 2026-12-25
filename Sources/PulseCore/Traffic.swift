import Foundation

// Totals are observed together, from a single dashboard snapshot. A break in
// observation (for example while in the background) starts a new trace.
package struct Traffic: Sendable {
    private struct Entry: Sendable {
        let date: Date
        let download: Double?
        let upload: Double?
        var changed: Bool
    }

    private var entries: [Entry] = []
    private var contributors: [Metric: Set<String>] = [:]
    package init() {}

    package mutating func record(_ dashboard: Dashboard, at date: Date, group: String? = nil) {
        let online = dashboard.servers.filter { $0.isOnline(at: date) && (group == nil || $0.groupKey == group) }
        var changed = false
        func total(_ metric: Metric) -> Double? {
            let ids = Set(online.compactMap { $0.metrics.value(metric) == nil ? nil : $0.id })
            if let previous = contributors.updateValue(ids, forKey: metric), ids != previous { changed = true }
            let rates = online.compactMap { $0.metrics.value(metric) }
            return rates.isEmpty ? nil : rates.reduce(0, +)
        }
        let download = total(.download)
        let upload = total(.upload)
        if let last = entries.last {
            let elapsed = date.timeIntervalSince(last.date)
            if elapsed > 45 || elapsed < 0 { entries.removeAll() }
            else if Calendar.current.isDate(date, equalTo: last.date, toGranularity: .second) {
                changed = changed || last.changed
                entries.removeLast()
            }
        }
        entries.append(Entry(date: date, download: download, upload: upload, changed: changed && !entries.isEmpty))
        entries.removeAll { date.timeIntervalSince($0.date) > 60 }
        if entries.count > 60 { entries.removeFirst() }
    }

    package var domain: ClosedRange<Date>? {
        guard let end = entries.last?.date else { return nil }
        return end.addingTimeInterval(-60)...end
    }

    package func trend(_ metric: Metric) -> Trend {
        Trend(readings: entries.map { ($0.date, metric == .download ? $0.download : $0.upload) },
              breaks: Set(entries.filter(\.changed).map(\.date)))
    }

    package var contributorsChanged: Bool { entries.dropFirst().contains(where: \.changed) }

    package func rate(_ metric: Metric) -> Double? {
        metric == .download ? entries.last?.download : entries.last?.upload
    }
}
