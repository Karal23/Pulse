import Foundation

package enum Period: Int, CaseIterable, Sendable {
    case hour = 1, sixHours = 6, day = 24, week = 168
    package var seconds: TimeInterval { TimeInterval(rawValue) * 3600 }
    package var label: String { self == .week ? "7 天" : "\(rawValue) 小时" }
}

// PanelClient sorts and deduplicates history by date. Keep the earlier
// sample on an exact tie, including across a gap in a particular metric.
private extension Array where Element: Identifiable, Element.ID == Date {
    func nearest(to date: Date) -> Element? {
        var lower = 0
        var upper = count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if self[middle].id < date { lower = middle + 1 }
            else { upper = middle }
        }
        if lower == 0 { return first }
        if lower == count { return last }
        let before = self[lower - 1], after = self[lower]
        return date.timeIntervalSince(before.id) <= after.id.timeIntervalSince(date) ? before : after
    }
}

package struct Trend: Equatable, Sendable {
    package struct Point: Identifiable, Equatable, Sendable {
        package var id: Date { date }
        package let date: Date
        package let value: Double
        package let segment: Int
    }

    package let points: [Point]
    package let mean: Double?
    package private(set) var peak: Point?
    package struct Distribution: Equatable, Sendable {
        package let median: Double
        package let p95: Double
    }
    package private(set) var latencyDistribution: Distribution?

    package init(samples: [Sample], metric: Metric, liveDate: Date? = nil, maximumGap: TimeInterval? = nil) {
        self.init(readings: samples.map { ($0.date, $0.metrics.value(metric)) }, liveDate: liveDate, maximumGap: maximumGap)
        // Monitor Hub's charts use bucket averages, but the peak readout can
        // use the actual maximum reported for that bucket.
        let high: Measurements.Field? = switch metric {
        case .cpu: .cpu_peak
        case .download: .download_peak
        case .upload: .upload_peak
        default: nil
        }
        if let high {
            for sample in samples {
                if let value = sample.metrics[high], value > (peak?.value ?? 0) {
                    peak = Point(date: sample.date, value: value, segment: 0)
                }
            }
        }
        if case .ping = metric, points.count >= 100 {
            let values = points.map(\.value).sorted()
            let n = values.count
            // Each observed value has equal weight. P95 uses nearest rank.
            let median = (values[(n - 1) / 2] + values[n / 2]) / 2
            latencyDistribution = Distribution(median: median, p95: values[(95 * n + 99) / 100 - 1])
        }
    }

    fileprivate static func maximumGap(_ dates: [Date]) -> TimeInterval {
        let steps = zip(dates, dates.dropFirst()).map { $1.timeIntervalSince($0) }.sorted()
        return steps.isEmpty ? 180 : max(180, steps[steps.count / 2] * 3)
    }

    package init(readings: [(date: Date, value: Double?)], liveDate: Date? = nil, breaks: Set<Date> = [],
                 maximumGap: TimeInterval? = nil) {
        let gap = maximumGap ?? Self.maximumGap(readings.map(\.date))
        var points: [Point] = []
        points.reserveCapacity(readings.count)
        var segment = 0
        var previous: Date?
        for sample in readings {
            guard let value = sample.value else {
                previous = nil
                continue
            }
            // Never draw through missing samples or a long reporting interruption.
            if let previous, sample.date != liveDate, !breaks.contains(sample.date) {
                if sample.date.timeIntervalSince(previous) > gap { segment += 1 }
            } else {
                segment += 1
            }
            points.append(Point(date: sample.date, value: value, segment: segment))
            previous = sample.date
        }
        self.points = points
        mean = points.isEmpty ? nil : points.reduce(0) { $0 + $1.value } / Double(points.count)
        peak = points.max { $0.value < $1.value }
    }

    package func closest(to date: Date) -> Point? { points.nearest(to: date) }

    package func point(at date: Date) -> Point? {
        guard let point = closest(to: date), point.date == date else { return nil }
        return point
    }
}

// Keep the zero baseline. Expand small signals without losing the context of
// bounded storage gauges or introducing fractional byte labels.
package struct TrendScale: Equatable, Sendable {
    package let maximum: Double
    package let ticks: [Double]
    package let divisor: Double
    package let unit: String

    package init(metric: Metric, peak: Double) {
        let units = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"]
        var index = 0
        var scale = 1.0
        if metric.isSpeed {
            while index < units.count - 1, peak >= scale * 1024 {
                index += 1
                scale *= 1024
            }
        }
        divisor = scale
        if metric.isSpeed { unit = " " + units[index] }
        else if case .extra(let reading) = metric { unit = reading.unit }
        else { unit = metric.isPercentage ? "%" : " ms" }
        let height: Double
        if peak <= 100 && (metric == .memory || metric == .disk || (metric.isPercentage && peak >= 50)) {
            height = 100
        } else {
            let value = max(peak / scale, metric.isSpeed && index == 0 ? 4 : 1)
            let base = pow(10, floor(log10(value)))
            let multiplier = [1.0, 2, 4, 5, 8, 10].first(where: { $0 * base >= value }) ?? 10
            height = base * multiplier * scale
        }
        maximum = height
        ticks = (0...4).map { height * Double($0) / 4 }
    }
}

// All small charts use the same timeline. A cursor selects one report, even
// when a particular measurement is missing from that report.
package struct HistoryWindow: Sendable {
    package let samples: [Sample]
    package let domain: ClosedRange<Date>
    package let probes: [Probe]
    package let trends: [Metric: Trend]
    package let additional: Set<AdditionalReading>
    package let latencyRange: ClosedRange<Double>?
    package let latest: Measurements
    package let latestDate: Date?

    package init(history: [Sample], server: Server, period: Period, fetched: Date, probeSummary: Measurements? = nil) {
        let end = max(fetched, history.last?.date ?? fetched, server.lastUpdated ?? fetched)
        let range = end.addingTimeInterval(-period.seconds)...end
        var rows = history.filter { range.contains($0.date) }
        // Count a live report only once, keeping any extra fields stored at that time.
        var liveDate: Date?
        if server.backend != .nezha, let last = rows.last, let date = server.lastUpdated, date >= last.date {
            var metrics = server.metrics
            // The hub has no instantaneous probe reading. The loss value
            // attached to its live server is an hour summary, not a bucket.
            if server.backend == .monitor { metrics.replaceProbes([:]) }
            if date == last.date {
                var recorded = rows.removeLast().metrics
                recorded.merge(metrics)
                metrics = recorded
            } else {
                // An instantaneous report isn't another interval average.
                // Keep it as a dot instead of a spurious near-vertical spike.
                liveDate = date
            }
            rows.append(Sample(date: date, metrics: metrics))
        }
        domain = range
        samples = rows
        // The history request can finish with a newer observation than the
        // dashboard. Its last row supplies both the readout and end marker.
        let last = server.backend == .nezha ? server.metrics : rows.last?.metrics ?? server.metrics
        let probesNow = probeSummary ?? server.metrics
        latest = server.backend == .cf ? last : last.withLatestProbes(from: probesNow)
        latestDate = rows.last?.date ?? server.lastUpdated
        var available = Set(probesNow.activeProbes)
        for row in rows { available.formUnion(row.metrics.activeProbes) }
        let probes = available.sorted()
        self.probes = probes
        let metrics = Metric.resources + [.upload, .download]
            + probes.flatMap { [Metric.ping($0), .loss($0)] }
        // All series use the same reporting cadence, even if some values are missing.
        let gap = Trend.maximumGap(rows.map(\.date))
        let trends = Dictionary(uniqueKeysWithValues: metrics.map {
            ($0, Trend(samples: rows, metric: $0, liveDate: liveDate, maximumGap: gap))
        })
        self.trends = trends
        // Disclosure controls can query availability repeatedly while dragging.
        // Build the optional charts themselves only when they are opened.
        additional = Set(AdditionalReading.allCases.filter { key in
            rows.contains { $0.metrics.reading(key) != nil }
        })
        // Close-valued probes need a shared range around their observations.
        // Round outwards and keep it fixed during inspection.
        let pings = probes.compactMap { trends[.ping($0)] }
        if let low = pings.compactMap({ $0.points.lazy.map(\.value).min() }).min(),
           let high = pings.compactMap({ $0.peak?.value }).max() {
            let padding = max(5, (high - low) / 10)
            let lower = max(0, floor((low - padding) / 10) * 10)
            latencyRange = lower...(ceil((high + padding) / 10) * 10)
        } else {
            latencyRange = nil
        }
    }

    package func maximum(for metric: Metric) -> Double {
        let metrics: [Metric]
        switch metric {
        case .extra: metrics = [metric]
        case .cpu, .memory, .disk: return 100
        case .download, .upload: metrics = [.download, .upload]
        case .ping: metrics = probes.map(Metric.ping)
        case .loss: metrics = probes.map(Metric.loss)
        }
        return max(1, metrics.compactMap { trends[$0]?.peak?.value }.max() ?? 0)
    }

    package func sample(at fraction: Double) -> Sample? {
        let span = domain.upperBound.timeIntervalSince(domain.lowerBound)
        let time = domain.lowerBound.addingTimeInterval(min(max(fraction, 0), 1) * span)
        return samples.nearest(to: time)
    }

    package func lastSample(for probe: Probe, in interval: DateInterval) -> Sample? {
        samples.last {
            $0.date >= interval.start && $0.date < interval.end &&
                ($0.metrics.value(.loss(probe)) != nil || $0.metrics.value(.ping(probe)) != nil)
        }
    }
}
