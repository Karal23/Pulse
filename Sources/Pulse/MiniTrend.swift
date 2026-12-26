#if os(iOS)
import SwiftUI
import PulseCore

// The chart's row exposes its values to VoiceOver. The line is only the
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
    @Environment(\.pulseTheme) private var theme

    var body: some View {
        if let first = trend.points.first, let last = trend.points.last {
            let axes = TrendGeometry(time: timeRange ?? first.date...last.date,
                                 bounds: scale ?? 0...max(1, trend.peak?.value ?? 1), flipped: flipped)
            MiniTrace(points: trend.points, color: color, axes: axes, grid: grid, style: theme.design.history)
                .equatable()
                .overlay {
                    Canvas { context, size in
                        if let cursor {
                            let x = axes.x(cursor, in: size)
                            var rule = Path()
                            rule.move(to: CGPoint(x: x, y: 0))
                            rule.addLine(to: CGPoint(x: x, y: size.height))
                            context.stroke(rule, with: .color(.primary.opacity(0.55)), lineWidth: 1)
                        }
                        let point = if let cursor { trend.point(at: cursor) } else { markLatest ? last : nil }
                        if let point {
                            let position = axes.position(point, in: size)
                            let radius: CGFloat = cursor == nil ? 3 : 3.5
                            let rect = CGRect(x: position.x - radius, y: position.y - radius,
                                              width: radius * 2, height: radius * 2)
                            if cursor != nil {
                                context.fill(Path(ellipseIn: rect.insetBy(dx: -1.5, dy: -1.5)), with: .color(.surface))
                            }
                            context.fill(Path(ellipseIn: rect), with: .color(color))
                        }
                    }
                    .allowsHitTesting(false)
                }
                .accessibilityHidden(true)
        } else {
            Color.clear
        }
    }
}

struct TrendGeometry: Equatable {
    let time: ClosedRange<Date>
    let bounds: ClosedRange<Double>
    let flipped: Bool

    func bottom(_ size: CGSize) -> CGFloat { flipped ? 4 : size.height - 4 }

    func x(_ date: Date, in size: CGSize) -> CGFloat {
        let duration = max(0.001, time.upperBound.timeIntervalSince(time.lowerBound))
        let offset = date.timeIntervalSince(time.lowerBound) / duration
        return 4 + offset * (size.width - 8)
    }

    func y(_ value: Double, in size: CGSize) -> CGFloat {
        let range = max(0.001, bounds.upperBound - bounds.lowerBound)
        let fraction = min(1, max(0, (value - bounds.lowerBound) / range))
        return bottom(size) + (flipped ? 1 : -1) * fraction * (size.height - 8)
    }

    func position(_ point: Trend.Point, in size: CGSize) -> CGPoint {
        CGPoint(x: x(point.date, in: size), y: y(point.value, in: size))
    }

    // Share the exact geometry and gaps between compact and expanded charts.
    func paths(for points: [Trend.Point], in size: CGSize, style: PulseTheme.Design.History) -> (line: Path, fill: Path, dots: Path) {
        var line = Path(), fill = Path(), dots = Path()
        let base = bottom(size)
        for i in points.indices {
            let point = points[i]
            let start = i == 0 || points[i - 1].segment != point.segment
            let end = i + 1 == points.count || points[i + 1].segment != point.segment
            let position = self.position(point, in: size)
            if start && end {
                dots.addEllipse(in: CGRect(x: position.x - 1.8, y: position.y - 1.8, width: 3.6, height: 3.6))
                continue
            }
            if start {
                line.move(to: position)
                fill.move(to: CGPoint(x: position.x, y: base))
            } else {
                if style == .step {
                    let corner = CGPoint(x: position.x, y: y(points[i - 1].value, in: size))
                    line.addLine(to: corner)
                    fill.addLine(to: corner)
                }
                line.addLine(to: position)
            }
            fill.addLine(to: position)
            if end {
                fill.addLine(to: CGPoint(x: position.x, y: base))
                fill.closeSubpath()
            }
        }
        return (line, fill, dots)
    }
}

private struct MiniTrace: View, Equatable {
    let points: [Trend.Point]
    let color: Color
    let axes: TrendGeometry
    let grid: Bool
    let style: PulseTheme.Design.History

    var body: some View {
        // Canvas supplies the interpolated size while the scale inset changes.
        Canvas { context, size in
            let paths = axes.paths(for: points, in: size, style: style)
            if grid {
                var ticks = Path()
                for i in 1...3 {
                    let x = 4 + CGFloat(i) * (size.width - 8) / 4
                    ticks.move(to: CGPoint(x: x, y: 4))
                    ticks.addLine(to: CGPoint(x: x, y: size.height - 4))
                }
                context.stroke(ticks, with: .color(.secondary.opacity(0.24)),
                               style: StrokeStyle(lineWidth: 0.7, dash: [2, 3]))
            }
            let bottom = axes.bottom(size)
            context.fill(paths.fill, with: .linearGradient(
                Gradient(colors: [color.opacity(style == .area ? 0.43 : 0.34), color.opacity(0.035)]),
                startPoint: CGPoint(x: 0, y: size.height - bottom), endPoint: CGPoint(x: 0, y: bottom)
            ))
            context.stroke(paths.line, with: .color(color),
                           style: StrokeStyle(lineWidth: grid ? 1.9 : 1.55, lineCap: .round, lineJoin: .round))
            context.fill(paths.dots, with: .color(color))
        }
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
