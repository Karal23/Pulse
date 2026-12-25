#if os(iOS)
import SwiftUI
import PulseCore

// The chart moves the observed time interval, never the measurements.
struct TrafficRibbon: View {
    let traffic: Traffic
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let up = traffic.trend(.upload)
        let down = traffic.trend(.download)
        let maximum = max(1, up.peak?.value ?? 0, down.peak?.value ?? 0)
        ZStack {
            Divider()
            if let end = traffic.domain?.upperBound {
                ShiftedPlot(up: up, down: down, end: end.timeIntervalSinceReferenceDate, maximum: maximum)
                    .animation(reduced ? nil : .smooth(duration: 0.45), value: end)
            }
        }
        .frame(height: 82)
        .contentShape(.rect)
        .clipped()
    }

    private struct ShiftedPlot: View, Animatable {
        let up: Trend
        let down: Trend
        var end: Double
        var maximum: Double
        nonisolated var animatableData: AnimatablePair<Double, Double> {
            get { AnimatablePair(end, maximum) }
            set { (end, maximum) = (newValue.first, newValue.second) }
        }

        var body: some View {
            let now = Date(timeIntervalSinceReferenceDate: end)
            let domain = now.addingTimeInterval(-60)...now
            VStack(spacing: 0) {
                MiniTrend(trend: up, color: Metric.upload.tint, timeRange: domain, scale: 0...max(1, maximum), grid: true)
                MiniTrend(trend: down, color: Metric.download.tint, timeRange: domain, scale: 0...max(1, maximum), grid: true, flipped: true)
            }
        }
    }
}

#endif
