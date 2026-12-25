#if os(iOS)
import SwiftUI
import PulseCore

struct LossTimeline: View {
    let survey: LineSurvey
    let index: Int?
    let onEditingChanged: (Bool) -> Void
    let select: (Int) -> Void

    var body: some View {
        let columns = survey.history
        let maximum = columns.map(\.affected).max() ?? 0
        let active = index ?? columns.count - 1
        return GeometryReader { bounds in
            Canvas { context, size in
                let step = size.width / CGFloat(columns.count)
                for (i, value) in columns.enumerated() {
                    let x = (CGFloat(i) + 0.5) * step
                    let width = step * 0.62
                    let available = size.height - 14
                    let height = value.affected > 0 ? 7 + available * Double(value.affected) / Double(max(1, maximum)) : 4
                    let selected = index == i
                    let color: Color = value.observed == 0 ? .secondary : value.affected > 0 ? .amber : .ocean
                    if selected {
                        let rect = CGRect(x: x - step / 2, y: 0, width: step, height: size.height)
                        context.fill(Path(roundedRect: rect, cornerRadius: 5), with: .color(.pulse.opacity(0.18)))
                    }
                    let h = value.observed == 0 ? 1.5 : height
                    let rect = CGRect(x: x - width / 2, y: size.height - h - 3, width: width, height: h)
                    let opacity = index == nil || selected ? 1.0 : 0.46
                    context.fill(Path(roundedRect: rect, cornerRadius: min(4, h / 2)), with: .color(color.opacity(opacity)))
                    if value.fullLoss > 0 {
                        let fullHeight = max(6, height * Double(value.fullLoss) / Double(value.affected))
                        let red = CGRect(x: rect.minX, y: rect.minY, width: width, height: fullHeight)
                        context.fill(Path(roundedRect: red, cornerRadius: 3), with: .color(.alertRed.opacity(opacity)))
                        let slash = CGRect(x: x - width / 3, y: red.minY + 2.5, width: width * 2 / 3, height: 1.4)
                        context.fill(Path(slash), with: .color(.white))
                    }
                }
            }
            .contentShape(.rect)
            .onTapGesture { point in move(point.x, width: bounds.size.width) }
            .gesture(ScrubGesture(onEditingChanged: onEditingChanged) { x in move(x, width: bounds.size.width) })
        }
        .frame(height: 54)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("近 \(survey.window.hours) 小时丢包条数，峰值 \(maximum) 条")
        .accessibilityValue(survey.dates[active].formatted(date: .omitted, time: .shortened) +
            "，丢包 \(columns[active].affected) 条，共 \(columns[active].observed) 条有读数")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: select(min(columns.count - 1, active + 1))
            case .decrement: select(max(0, active - 1))
            @unknown default: break
            }
        }
        .accessibilityIdentifier("lossTimeline")
    }

    private func move(_ x: CGFloat, width: CGFloat) {
        guard width > 0 else { return }
        let column = Int(x / width * CGFloat(survey.history.count))
        select(min(max(column, 0), survey.history.count - 1))
    }
}

private enum SampleState: String, CaseIterable {
    case clear = "无丢包", loss = "丢包", full = "有全丢包", missing = "缺测"

    var color: Color {
        switch self {
        case .clear: .ocean.opacity(0.68)
        case .missing: .secondary
        case .full: .alertRed
        case .loss: .amber
        }
    }

    var height: CGFloat {
        switch self {
        case .clear: 5
        case .missing: 1.5
        case .full: 14
        case .loss: 10
        }
    }
}

struct StatusKey: View {
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                      : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            ForEach(SampleState.allCases, id: \.self) { item in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(item.color).frame(width: 9, height: item.height)
                        .overlay {
                            if item == .full { Rectangle().fill(.white).frame(width: 6, height: 1.5) }
                        }
                    Text(item.rawValue).font(.caption)
                }
            }
        }
    }
}

struct SampleBand: View {
    private let states: [SampleState]
    private let fractions: [Double?]
    private let fullShares: [Double]
    let selection: Int?

    init(history: [LineSurvey.Coverage], selection: Int?) {
        states = history.map { data in
            if data.observed == 0 { return .missing }
            if data.fullLoss > 0 { return .full }
            return data.affected > 0 ? .loss : .clear
        }
        fractions = history.map(\.fraction)
        fullShares = history.map { $0.affected > 0 ? Double($0.fullLoss) / Double($0.affected) : 0 }
        self.selection = selection
    }

    init(values: [LineSurvey.Reading], selection: Int?) {
        states = values.map { value in
            guard let loss = value.loss else { return .missing }
            return loss >= 100 ? .full : loss > 0 ? .loss : .clear
        }
        fractions = values.map { item in item.loss.map { min(1, $0 / 100) } }
        fullShares = values.map { ($0.loss ?? 0) >= 100 ? 1 : 0 }
        self.selection = selection
    }

    var body: some View {
        Canvas { context, size in
            guard !states.isEmpty else { return }
            let step = size.width / CGFloat(states.count)
            for (i, state) in states.enumerated() {
                let x = (CGFloat(i) + 0.5) * step
                let fraction = fractions[i] ?? 0
                let h = fraction > 0 ? 7 + fraction * (size.height - 8) : state.height
                let rect = CGRect(x: x - step * 0.37, y: size.height - h - 0.5, width: step * 0.74, height: h)
                let tint = state == .full && fullShares[i] < 1 ? Color.amber : state.color
                let opacity = selection == nil || i == selection ? 1.0 : 0.45
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5),
                             with: .color(tint.opacity(opacity)))
                if state == .full {
                    let flag = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(5, h * fullShares[i]))
                    context.fill(Path(roundedRect: flag, cornerRadius: 1.5), with: .color(.alertRed.opacity(opacity)))
                    let dash = CGRect(x: x - step / 5, y: flag.midY - 0.7, width: step * 0.4, height: 1.4)
                    context.fill(Path(dash), with: .color(.white))
                }
                if i == selection {
                    let mark = CGRect(x: x - step * 0.5, y: 0, width: step, height: size.height)
                    context.stroke(Path(roundedRect: mark, cornerRadius: 2), with: .color(.primary), lineWidth: 1.5)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
#endif
