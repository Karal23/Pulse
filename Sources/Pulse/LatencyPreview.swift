#if os(iOS)
import SwiftUI
import PulseCore

// A read-only preview of the timeline already returned by the list endpoint.
struct LatencyPreview: View {
    let server: Server
    let dashboard: Dashboard

    var body: some View {
        if let first = server.latency.first, let last = server.latency.last {
            let end = max(last.date, server.lastUpdated ?? last.date)
            let probes = server.probesByLoss
            let traces = probes.map { trend(for: $0, last: last.date) }
            let values = traces.flatMap { $0.points.map(\.value) }
            let low = max(0, floor(((values.min() ?? 0) - 3) / 10) * 10)
            let high = max(low + 40, ceil(((values.max() ?? 0) + 3) / 10) * 10)
            VStack(alignment: .leading, spacing: 12) {
                Text(server.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("线路延迟")
                    Spacer()
                    Text(first.date, style: .time)
                    Text("–")
                    Text(end, style: .time)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                Divider()
                ForEach(probes.indices, id: \.self) { index in
                    let probe = probes[index]
                    let loss = server.metrics.value(.loss(probe)) ?? 0
                    let tint: Color = loss > 0 ? .amber : .ocean
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(server.name(for: probe, on: dashboard)).font(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(loss >= 100 ? "全丢包" : Format.metric(.ping(probe), server.metrics.value(.ping(probe))))
                                .font(.headline)
                                .foregroundStyle(loss > 0 ? Color.amber : .primary)
                            if loss > 0 && loss < 100 {
                                Text("丢包 " + Format.percent(loss, digits: 1))
                                    .font(.caption).foregroundStyle(tint)
                            }
                        }
                        .frame(width: 122, alignment: .leading)
                        MiniTrend(trend: traces[index], color: tint, timeRange: first.date...end, scale: low...high,
                                  grid: true, markLatest: loss < 100 && server.metrics.value(.ping(probe)) != nil)
                            .frame(height: 46)
                    }
                }
                Text(Format.decimal(low, digits: 0) + " – " + Format.decimal(high, digits: 0) + " ms")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .monospacedDigit()
            .padding(18)
            .frame(width: 316)
            .background(Color.surface)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }

    private func trend(for probe: Probe, last: Date) -> Trend {
        var readings = server.latency.map { (date: $0.date, value: $0.values[probe]) }
        if let time = server.lastUpdated, time >= last {
            if time == last { readings.removeLast() }
            let lost = (server.metrics.value(.loss(probe)) ?? 0) >= 100
            readings.append((time, lost ? nil : server.metrics.value(.ping(probe))))
        }
        return Trend(readings: readings)
    }
}
#endif
