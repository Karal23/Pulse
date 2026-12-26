#if os(iOS)
import SwiftUI
import PulseCore

// Both directions share a moving 60-second time window and the same speed scale.
struct TrafficRibbon: View {
    let trend: Trend
    let metric: Metric
    let end: Date
    let maximum: Double
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        ShiftedPlot(trend: trend, color: metric.tint, end: end.timeIntervalSinceReferenceDate, maximum: maximum)
            .animation(reduced ? nil : .smooth(duration: 0.45), value: end)
            .frame(height: 42)
            .clipped()
    }

    private struct ShiftedPlot: View, Animatable {
        let trend: Trend
        let color: Color
        var end: Double
        var maximum: Double
        nonisolated var animatableData: AnimatablePair<Double, Double> {
            get { AnimatablePair(end, maximum) }
            set { end = newValue.first; maximum = newValue.second }
        }

        var body: some View {
            let now = Date(timeIntervalSinceReferenceDate: end)
            MiniTrend(trend: trend, color: color, timeRange: now.addingTimeInterval(-60)...now,
                      scale: 0...max(1, maximum), grid: true)
        }
    }
}
#endif
