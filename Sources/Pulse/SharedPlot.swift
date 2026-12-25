#if os(iOS)
import SwiftUI
import PulseCore

struct TraceKey: View {
    let index: Int
    static func color(_ index: Int) -> Color {
        [Color.pulse, .purple, .ocean, .pink, .orange, .cyan, .purple, .brown][index % 8]
    }

    static func symbol(_ index: Int) -> String {
        ["circle.fill", "diamond.fill", "square.fill", "triangle.fill"][index % 4]
    }

    var body: some View {
        Image(systemName: Self.symbol(index))
            .font(.system(size: 9)).foregroundStyle(Self.color(index))
            .frame(width: 10)
            .accessibilityHidden(true)
    }
}

// Plot every series against the same clock. Loss occupies one narrow strip
// per probe below the traces, so a percentage never uses the latency axis.
struct SharedPlot: View {
    struct Series {
        let index: Int
        let values: Trend?
        var loss: Trend?
    }

    let series: [Series]
    let domain: ClosedRange<Date>
    let maximum: Double
    var minimum: Double = 0
    let cursor: Date?
    let latest: Date?
    var focused: Int?
    var showsLoss = false
    @Environment(\.accessibilityDifferentiateWithoutColor) private var shapes

    var body: some View {
        Canvas { context, size in
            let span = max(0.01, domain.upperBound.timeIntervalSince(domain.lowerBound))
            let height = max(5, size.height - (showsLoss ? CGFloat(series.count) * 10 + 6 : 0))
            let width = max(1, size.width - 8)
            func x(_ date: Date) -> CGFloat {
                4 + width * date.timeIntervalSince(domain.lowerBound) / span
            }
            func coordinate(_ point: Trend.Point) -> CGPoint {
                let fraction = (maximum - point.value) / (maximum - minimum)
                return CGPoint(x: x(point.date), y: 4 + (height - 8) * min(1, max(0, fraction)))
            }
            func rule(_ a: CGPoint, _ b: CGPoint, color: Color, dashed: Bool) {
                var path = Path()
                path.move(to: a)
                path.addLine(to: b)
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 0.7, dash: dashed ? [2, 3] : []))
            }
            for k in 0...4 {
                let pos = 4 + CGFloat(k) * width / 4
                rule(CGPoint(x: pos, y: 4), CGPoint(x: pos, y: height - 4),
                     color: .secondary.opacity(0.25), dashed: true)
            }
            for k in 0...2 {
                let pos = 4 + CGFloat(k) * (height - 8) / 2
                rule(CGPoint(x: 4, y: pos), CGPoint(x: width + 4, y: pos),
                     color: .secondary.opacity(0.21), dashed: false)
            }
            if let cursor {
                rule(CGPoint(x: x(cursor), y: 0), CGPoint(x: x(cursor), y: size.height),
                     color: .primary.opacity(0.65), dashed: false)
            }
            for (offset, trace) in series.enumerated() {
                let dim = focused != nil && focused != trace.index
                let color = TraceKey.color(trace.index).opacity(dim ? 0.24 : 1)
                if let points = trace.values?.points {
                    var path = Path()
                    for (i, point) in points.enumerated() {
                        let pos = coordinate(point)
                        if i == 0 || points[i - 1].segment != point.segment {
                            path.move(to: pos)
                            if i + 1 == points.count || points[i + 1].segment != point.segment {
                                context.fill(Path(ellipseIn: CGRect(x: pos.x - 1.8, y: pos.y - 1.8, width: 3.6, height: 3.6)),
                                             with: .color(color))
                            }
                        } else {
                            path.addLine(to: pos)
                        }
                    }
                    let dash: [CGFloat] = shapes ? [[], [6,3], [2,3], [7,3,2,3]][trace.index % 4] : []
                    let stroke = StrokeStyle(lineWidth: focused == trace.index ? 2.6 : 1.7,
                                             lineCap: .round, lineJoin: .round, dash: dash)
                    context.stroke(path, with: .color(color), style: stroke)
                    if let time = cursor ?? latest, let point = points.last(where: { $0.date == time }) {
                        let image = Image(systemName: TraceKey.symbol(trace.index))
                        let label = Text(image).font(.system(size: cursor == nil ? 7 : 10)).foregroundStyle(color)
                        context.draw(label, at: coordinate(point))
                    }
                }
                if showsLoss {
                    let y = height + 6 + CGFloat(offset) * 10
                    let key = Image(systemName: TraceKey.symbol(trace.index))
                    let label = Text(key).font(.system(size: 6)).foregroundStyle(color)
                    context.draw(label, at: CGPoint(x: -2, y: y + 2))
                    Self.lossStrip(trace.loss, in: &context, y: y, color: color, x: x, dim: dim)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private static func lossStrip(_ trend: Trend?, in context: inout GraphicsContext, y: CGFloat,
                                  color: Color, x: (Date) -> CGFloat, dim: Bool) {
        guard let points = trend?.points, !points.isEmpty else { return }
        var path = Path()
        for (i, point) in points.enumerated() {
            let position = CGPoint(x: x(point.date), y: y + 2)
            if i == 0 || point.segment != points[i - 1].segment {
                path.move(to: position)
                path.addLine(to: CGPoint(x: position.x + 0.5, y: y + 2))
            } else { path.addLine(to: position) }
        }
        context.stroke(path, with: .color(color.opacity(0.32)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        for point in points where point.value > 0 {
            let full = point.value >= 100
            let h = 4 + 4 * min(1, point.value / 100)
            let rect = CGRect(x: x(point.date) - 1.5, y: y + 2 - h / 2, width: 3, height: h)
            let tint = full ? Color.alertRed : .amber
            context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(tint.opacity(dim ? 0.4 : 1)))
            if full {
                context.fill(Path(CGRect(x: rect.minX, y: rect.midY - 0.6, width: 3, height: 1.2)), with: .color(.white))
            }
        }
    }
}
#endif
