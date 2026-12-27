#if os(iOS)
import SwiftUI
import PulseCore

extension PulseTheme.Design.Column {
    var title: String {
        switch self {
        case .cpu: "CPU"
        case .memory: "内存"
        case .disk: "磁盘"
        case .swap: "交换"
        case .quota: "流量"
        case .utilization: "繁忙"
        }
    }

    var fullTitle: String {
        switch self {
        case .swap: "交换空间"
        case .quota: "流量已用"
        case .utilization: "磁盘繁忙度"
        default: title
        }
    }

    func value(_ server: Server) -> Double? {
        switch self {
        case .cpu: server.metrics.value(.cpu)
        case .memory: server.metrics.value(.memory)
        case .disk: server.metrics.value(.disk)
        case .swap: server.metrics.reading(.swap)
        case .quota: server.allowance?.percent
        case .utilization: server.metrics.reading(.utilization)
        }
    }
}

extension PulseTheme.Design.Row {
    var title: String {
        switch self {
        case .speed: "实时网速"
        case .lines: "最高延迟与丢包率"
        case .plan: "流量与到期"
        }
    }
}

struct ReadingBackdrop: View {
    @Environment(\.pulseTheme) private var theme

    var body: some View {
        if let skin = theme.design.skin {
            ThemePage(skin: skin)
        } else { standard }
    }

    private var standard: some View {
        ZStack {
            Color.page
            switch theme.design.backdrop {
            case .glow:
                RadialGradient(colors: [.ocean.opacity(0.16), .clear], center: .topLeading,
                               startRadius: 0, endRadius: 350)
                LinearGradient(colors: [theme.accent.opacity(0.12), theme.accent.opacity(0.035), .clear],
                               startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.48))
            case .flat: EmptyView()
            case .aurora:
                RadialGradient(colors: [theme.accent.opacity(0.23), .clear], center: .topLeading,
                               startRadius: 0, endRadius: 420)
                RadialGradient(colors: [Color.cyan.opacity(0.16), .clear], center: UnitPoint(x: 1, y: 0.3),
                               startRadius: 0, endRadius: 320)
                RadialGradient(colors: [Color.purple.opacity(0.09), .clear], center: .bottomLeading,
                               startRadius: 0, endRadius: 320)
            }
        }
    }
}

struct ComparisonReading: View {
    let value: Double?
    @Environment(\.pulseTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let style = theme.design.comparison
        VStack(spacing: 3) {
            LiveNumber(Format.percent(value))
                .font(.system(.subheadline, design: .rounded, weight: (value ?? 0) >= 90 ? .bold : .medium))
                .lineLimit(1).minimumScaleFactor(0.78)
            if style == .bars {
                Meter(percent: value ?? 0, height: 4).padding(.horizontal, 2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 34)
        .background {
            if style == .heat, let value {
                let hue = (1 - min(1, value / 95)) * 0.42
                let color = Color(hue: hue, saturation: 0.9, brightness: scheme == .dark ? 1 : 0.8)
                RoundedRectangle(cornerRadius: 8)
                    .fill(color.opacity(scheme == .dark ? 0.28 : 0.19 + min(100, value) * 0.001))
            }
        }
    }
}

struct ReadingRing: View {
    let value: Double?
    var small = false
    var digits = 0
    @Environment(\.pulseTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let fraction = min(1, max(0, (value ?? 0) / 100))
        let width: CGFloat = small ? 3.5 : 4.5
        ZStack {
            if let skin = theme.design.skin, let path = skin.ring {
                ThemeShape(curve: path).stroke(skin.text.opacity(0.23), lineWidth: width * 0.76)
                ThemeShape(curve: path).trim(from: 0, to: fraction)
                    .stroke(AngularGradient(stops: Meter.stops, center: .center,
                                            startAngle: .degrees(-90), endAngle: .degrees(270)),
                            style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .animation(reduced ? nil : .smooth(duration: 0.32), value: fraction)
                ThemeShape(curve: path).stroke(skin.text.opacity(0.66), lineWidth: skin.border * 0.58)
                    .padding(-width * 0.46)
            } else {
                Circle().stroke(Color.secondary.opacity(0.14), lineWidth: width)
                Circle().trim(from: 0, to: fraction)
                    .stroke(AngularGradient(stops: Meter.stops, center: .center),
                            style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduced ? nil : .smooth(duration: 0.32), value: fraction)
            }
            LiveNumber(Format.percent(value, digits: digits))
                .font(.system(small ? .caption : .subheadline, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.68).padding(.horizontal, width)
                .foregroundStyle(value == nil ? Color.secondary : Color.primary)
        }
        .padding(width * 0.5)
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: small ? 48 : 57)
    }
}

/// The editor passes sample readings. A missing live value stays missing.
struct CardInstruments: View {
    let server: Server?
    let date: Date
    let grid: Bool
    var secondSample = false
    @Environment(\.pulseTheme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    private var design: PulseTheme.Design { theme.design }
    private var inlineSpeed: Bool { !grid && type < .xxLarge && design.rows.first == .speed }

    private func value(_ key: PulseTheme.Design.Column) -> Double? {
        if let server { return key.value(server) }
        let demo: [PulseTheme.Design.Column: Double] = secondSample
            ? [.cpu: 16, .memory: 42, .disk: 51, .swap: 3, .quota: 83, .utilization: 26]
            : [.cpu: 71, .memory: 65, .disk: 38, .swap: 13, .quota: 52, .utilization: 5]
        return demo[key]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.compact ? 8 : 11) {
            HStack(spacing: 14) {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8))
                    : AnyLayout(HStackLayout(spacing: grid ? 6 : 12))
                layout {
                    ForEach(design.metrics, id: \.self) { key in
                        gauge(key, value: value(key))
                    }
                }
                if inlineSpeed {
                    Divider()
                    rates(vertical: true).frame(width: 109, alignment: .leading)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            ForEach(design.rows, id: \.self) { row in
                switch row {
                case .speed:
                    if !inlineSpeed { rates(vertical: type >= .xxLarge) }
                case .lines: lineRow
                case .plan: planRow
                }
            }
        }
    }

    private func gauge(_ key: PulseTheme.Design.Column, value: Double?) -> some View {
        let ring = design.gauge == .ring && !type.isAccessibilitySize
        let alignment: HorizontalAlignment = grid || ring ? .center : .leading
        return VStack(alignment: alignment, spacing: 4) {
            if ring { ReadingRing(value: value, small: grid) }
            Text(key.title)
                .font(theme.letter(grid ? .caption : .footnote, size: grid ? 14 : 16, relativeTo: .footnote))
                .foregroundStyle(theme.design.skin?.text ?? Color.secondary)
            if !ring {
                LiveNumber(Format.percent(value))
                    .font(.system(grid ? .subheadline : .body, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle((value ?? 0) >= 90 ? Color.amber : Color.primary)
                if design.gauge != .value {
                    Meter(percent: value ?? 0, height: 4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore).accessibilityLabel(key.fullTitle)
        .accessibilityValue(Format.percent(value))
    }

    private func rates(vertical: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) : AnyLayout(HStackLayout(spacing: 5))
        return layout {
            rate(.download)
            if !vertical { Spacer(minLength: 0) }
            rate(.upload)
        }
    }

    private func rate(_ key: Metric) -> some View {
        let example = key == .download ? (secondSample ? 29000 : 94400.0) : (secondSample ? 122800 : 16200.0)
        let speed = Format.speed(server == nil ? example : server?.metrics.value(key))
        return HStack(alignment: .firstTextBaseline, spacing: grid ? 2 : 4) {
            Image(systemName: key == .download ? "arrow.down" : "arrow.up").font(.caption.bold())
                .foregroundStyle(key.tint)
            Text(speed.value + (grid ? "" : " ") + speed.unit)
                .font(.system(grid ? .caption : .subheadline, design: .rounded, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.74).monospacedDigit()
        }
    }

    private var lineRow: some View {
        let metrics = server?.metrics
        let probes = metrics?.activeProbes ?? []
        let ping = server == nil ? 42 : probes.compactMap { metrics?.value(.ping($0)) }.max()
        let loss = server == nil ? 0 : probes.compactMap { metrics?.value(.loss($0)) }.max()
        let latencyOnly = server?.backend == .nezha
        let delay = ping.map { Format.decimal($0, digits: 0) + " ms" } ?? "—"
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                      : AnyLayout(HStackLayout(spacing: 5))
        return layout {
            HStack(spacing: 4) {
                Image(systemName: "waveform.path.ecg").font(.caption2)
                Text(latencyOnly ? "最高延迟" : delay)
            }
            if type < .xxLarge { Spacer(minLength: 0) }
            if latencyOnly {
                Text(delay)
            } else {
                Text("丢包 " + Format.percent(loss, digits: 1)).foregroundStyle((loss ?? 0) > 0 ? Color.amber : .secondary)
            }
        }
        .font(grid ? .caption : .footnote).monospacedDigit().lineLimit(1).minimumScaleFactor(0.76)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private var planRow: some View {
        let quota = server == nil ? (secondSample ? "剩余 34 GB" : "剩余 114 GB")
                                 : (server?.plan.limit == nil ? nil : server?.quotaLabel)
        let expiry = server == nil ? (secondSample ? "28 天后到期" : "16 天后到期")
                                  : (server?.plan.expiry == nil ? nil : server?.plan.countdown(at: date))
        if quota != nil || expiry != nil {
            let layout = grid || type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                  : AnyLayout(HStackLayout(spacing: 8))
            layout {
                if let quota {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.arrow.down").font(.caption2).frame(minWidth: 14)
                        Text(quota)
                    }.foregroundStyle(server?.balanceTint ?? .primary)
                }
                if !grid && type < .xxLarge { Spacer(minLength: 0) }
                if let expiry {
                    HStack(spacing: 5) {
                        Image(systemName: "calendar").font(.caption2).frame(minWidth: 14)
                        Text(expiry)
                    }.foregroundStyle(server?.plan.expiryTint(at: date) ?? .secondary)
                }
            }
            .font((grid ? Font.caption : .footnote).weight(.medium)).monospacedDigit()
            .lineLimit(type.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.8)
        }
    }
}
#endif
