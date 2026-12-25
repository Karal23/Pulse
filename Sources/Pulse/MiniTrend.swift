#if os(iOS)
import SwiftUI
import PulseCore

// The chart's row exposes its values to VoiceOver. The canvas is only the
// visual trace; every plotted point comes from a time-stamped observation.
struct MiniTrend: View {
    let trend: Trend
    let color: Color
    var timeRange: ClosedRange<Date>?
    var scale: ClosedRange<Double>?
    var cursor: Date?
    var grid = false
    var markLatest = true
    var flipped = false

    var body: some View {
        Canvas { context, size in
            guard let first = trend.points.first, let last = trend.points.last else { return }
            let time = timeRange ?? first.date...last.date
            let duration = max(0.001, time.upperBound.timeIntervalSince(time.lowerBound))
            let bounds = scale ?? 0...max(1, trend.peak?.value ?? 1)
            let range = max(0.001, bounds.upperBound - bounds.lowerBound)
            let margin: CGFloat = 4
            let height = size.height - margin * 2
            let bottom = flipped ? margin : size.height - margin
            func x(_ date: Date) -> CGFloat {
                let offset = date.timeIntervalSince(time.lowerBound) / duration
                return margin + CGFloat(offset) * (size.width - margin * 2)
            }
            func position(_ point: Trend.Point) -> CGPoint {
                let fraction = (point.value - bounds.lowerBound) / range
                return CGPoint(x: x(point.date), y: bottom + (flipped ? 1 : -1) * CGFloat(fraction) * height)
            }
            if grid {
                var ticks = Path()
                for i in 1...3 {
                    let tick = margin + CGFloat(i) * (size.width - margin * 2) / 4
                    ticks.move(to: CGPoint(x: tick, y: margin))
                    ticks.addLine(to: CGPoint(x: tick, y: size.height - margin))
                }
                context.stroke(ticks, with: .color(.secondary.opacity(0.24)),
                               style: StrokeStyle(lineWidth: 0.7, dash: [2, 3]))
            }
            let fill = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [color.opacity(0.34), color.opacity(0.035)]),
                startPoint: CGPoint(x: 0, y: size.height - bottom), endPoint: CGPoint(x: 0, y: bottom)
            )
            func dot(_ point: CGPoint, radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                       width: radius * 2, height: radius * 2))
            }
            var line = Path()
            var start = position(first)
            var previous = first
            func drawSegment() {
                let end = position(previous)
                if start.x == end.x {
                    context.fill(dot(start, radius: 1.8), with: .color(color))
                    return
                }
                var shade = line
                shade.addLine(to: CGPoint(x: end.x, y: bottom))
                shade.addLine(to: CGPoint(x: start.x, y: bottom))
                shade.closeSubpath()
                context.fill(shade, with: fill)
                context.stroke(line, with: .color(color),
                               style: StrokeStyle(lineWidth: grid ? 1.9 : 1.55, lineCap: .round, lineJoin: .round))
            }
            line.move(to: start)
            for point in trend.points.dropFirst() {
                if point.segment != previous.segment {
                    drawSegment()
                    start = position(point)
                    line = Path()
                    line.move(to: start)
                } else {
                    line.addLine(to: position(point))
                }
                previous = point
            }
            drawSegment()
            if let cursor {
                var rule = Path()
                rule.move(to: CGPoint(x: x(cursor), y: 0))
                rule.addLine(to: CGPoint(x: x(cursor), y: size.height))
                context.stroke(rule, with: .color(.primary.opacity(0.55)), lineWidth: 1)
                if let point = trend.points.first(where: { $0.date == cursor }) {
                    context.fill(dot(position(point), radius: 5), with: .color(.surface))
                    context.fill(dot(position(point), radius: 3.5), with: .color(color))
                }
            } else if markLatest {
                context.fill(dot(position(last), radius: 3), with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

struct LiveNumber: View {
    let value: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ value: String) { self.value = value }

    var body: some View {
        Text(value)
            .monospacedDigit()
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.26), value: value)
    }
}
#endif
