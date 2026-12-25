import Foundation

package struct ProbeWindow: Decodable, Sendable {
    package let hours: Int
    package let points: Int

    package init(hours: Int = 2, points: Int = 20) {
        self.hours = hours
        self.points = points
    }

    package var duration: TimeInterval {
        TimeInterval(hours) * 3600 / TimeInterval(points)
    }
}

// Each row is one (host, configured probe) pair. Endpoints may differ even when
// a panel gives two probes the same display name.
package struct LineSurvey: Sendable {
    package struct Reading: Hashable, Sendable {
        package let ping: Double?
        package let loss: Double?
        package let timestamp: Date?

        init(ping: Double? = nil, loss: Double? = nil, timestamp: Date? = nil) {
            self.loss = loss
            self.ping = (loss ?? 0) >= 100 ? nil : ping
            self.timestamp = timestamp
        }
    }

    package struct Line: Identifiable, Sendable {
        package struct ID: Hashable, Sendable {
            package let server: String
            package let probe: Probe
        }

        package var id: ID { ID(server: server.id, probe: probe) }
        package let server: Server
        package let probe: Probe
        package let active: Bool
        package let latest: Reading
        package let history: [Reading]
        package let median: Double?
        package let pingCount: Int
        package let lossCount: Int
        package let affected: Int
        package let consecutive: Int

        package var increase: Double? {
            guard let ping = latest.ping, let median else { return nil }
            return ping - median
        }

        // Local comparison only, never a diagnosis or a panel alarm.
        package var elevated: Bool { isElevated(latest) }

        package func isElevated(_ reading: Reading) -> Bool {
            guard pingCount >= 5, let ping = reading.ping, let median else { return false }
            return ping - median >= max(20, median * 0.25)
        }

        package func needsInspection(at index: Int?) -> Bool {
            let reading = index.map { history[$0] } ?? latest
            return (reading.loss ?? 0) > 0 || isElevated(reading)
        }

        package var elevatedIntervals: Int {
            guard elevated, let median else { return 0 }
            let threshold = median + max(20, median * 0.25)
            return history.reversed().prefix { ($0.ping ?? 0) >= threshold }.count
        }

        init(server: Server, probe: Probe, active: Bool, history: [Reading]) {
            self.server = server
            self.probe = probe
            self.active = active
            latest = active ? Reading(ping: server.metrics.value(.ping(probe)), loss: server.metrics.value(.loss(probe))) : Reading()
            self.history = history
            let values = history.compactMap(\.ping).sorted()
            pingCount = values.count
            lossCount = history.compactMap(\.loss).count
            affected = history.filter { ($0.loss ?? 0) > 0 }.count
            consecutive = history.reversed().prefix { ($0.loss ?? 0) > 0 }.count
            if values.count >= 3 {
                median = (values[(values.count - 1) / 2] + values[values.count / 2]) / 2
            } else {
                median = nil
            }
        }
    }

    package struct Coverage: Sendable {
        package private(set) var observed = 0
        package private(set) var affected = 0
        package private(set) var fullLoss = 0
        package var fraction: Double? {
            observed == 0 ? nil : Double(affected) / Double(observed)
        }

        mutating func add(_ value: Reading) {
            guard let loss = value.loss else { return }
            observed += 1
            if loss > 0 { affected += 1 }
            if loss >= 100 { fullLoss += 1 }
        }
    }

    package struct Summary: Sendable {
        package let current: Coverage
        package let history: [Coverage]

        package init(_ lines: [Line]) {
            var now = Coverage()
            var past = Array(repeating: Coverage(), count: lines.first?.history.count ?? 0)
            for line in lines {
                now.add(line.latest)
                for (i, reading) in line.history.enumerated() { past[i].add(reading) }
            }
            current = now
            history = past
        }
    }

    package let lines: [Line]
    package let dates: [Date]
    package let window: ProbeWindow
    private let summary: Summary
    package var current: Coverage { summary.current }
    package var history: [Coverage] { summary.history }
    package var hasLossHistory: Bool { history.contains { $0.observed > 0 } }
    package var elevated: [Line] {
        lines.filter(\.elevated).sorted { ($0.increase ?? 0) > ($1.increase ?? 0) }
    }
    // Count configured probe slots, not assumed common destinations.
    package func lossImpact(at index: Int?) -> (hosts: Int, probes: Int) {
        var hosts = Set<String>()
        var probes = Set<Probe>()
        for line in lines {
            let reading = index.map { line.history[$0] } ?? line.latest
            if (reading.loss ?? 0) > 0 {
                hosts.insert(line.server.id)
                probes.insert(line.probe)
            }
        }
        return (hosts.count, probes.count)
    }

    private init(lines: [Line], dates: [Date], window: ProbeWindow) {
        self.lines = lines
        self.dates = dates
        self.window = window
        summary = Summary(lines)
    }

    // Filtering must not shift a selected bucket when the newest host
    // is removed from the results.
    package func filtered(to servers: Set<String>) -> Self {
        Self(lines: lines.filter { servers.contains($0.server.id) }, dates: dates, window: window)
    }

    package var observedIntervals: Int { history.filter { $0.observed > 0 }.count }
    package var affectedIntervals: Int { history.filter { $0.affected > 0 }.count }

    package init(cluster: Cluster, window: ProbeWindow) {
        let spec = (1...168).contains(window.hours) && (1...240).contains(window.points) ? window : ProbeWindow()
        self.window = spec
        // REST timestamps label the beginning of a sparse time bucket. The
        // panel may cache different hosts at different times. Align by actual
        // timestamps, never by positions in two arrays or by interpolation.
        let latest = cluster.members.compactMap {
            [$0.latency.last?.date, $0.packetLoss.last?.date].compactMap { $0 }.max()
        }.max()
        let step = spec.duration
        let count = latest == nil ? 0 : spec.points
        let origin = (latest ?? cluster.date).addingTimeInterval(-Double(count - 1) * step)
        dates = (0..<count).map { origin.addingTimeInterval(Double($0) * step) }
        func slot(_ time: Date) -> Int? {
            let index = (time.timeIntervalSince(origin) / step).rounded()
            return index >= 0 && index < Double(count) ? Int(index) : nil
        }
        var rows: [Line] = []
        for server in cluster.members {
            let online = server.isOnline(at: cluster.date)
            let active = online ? server.metrics.activeProbes : []
            var present = Set(active)
            var pings = Array(repeating: [Probe: Double](), count: count)
            var losses = pings
            var timestamps = Array<Date?>(repeating: nil, count: count)
            for point in server.latency {
                if let index = slot(point.date) {
                    pings[index] = point.values
                    timestamps[index] = point.date
                    present.formUnion(point.values.keys)
                }
            }
            for point in server.packetLoss {
                if let index = slot(point.date) {
                    losses[index] = point.values
                    timestamps[index] = point.date
                    present.formUnion(point.values.keys)
                }
            }
            for probe in Probe.allCases where present.contains(probe) {
                let samples = (0..<count).map { index in
                    Reading(ping: pings[index][probe], loss: losses[index][probe], timestamp: timestamps[index])
                }
                let line = Line(server: server, probe: probe, active: active.contains(probe), history: samples)
                rows.append(line)
            }
        }
        lines = rows
        summary = Summary(rows)
    }
}
