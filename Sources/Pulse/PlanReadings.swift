#if os(iOS)
import SwiftUI
import PulseCore

extension AdditionalReading {
    var title: String {
        switch self {
        case .load1: "1 分钟负载"
        case .load5: "5 分钟负载"
        case .load15: "15 分钟负载"
        case .swap: "交换空间"
        case .processes: "进程"
        case .tcp: "TCP 连接"
        case .udp: "UDP 连接"
        case .readBytes: "读取速度"
        case .writeBytes: "写入速度"
        case .reads: "读取次数"
        case .writes: "写入次数"
        case .wait: "磁盘等待"
        case .utilization: "磁盘繁忙度"
        }
    }
}

extension ServicePlan {
    func trafficText(_ bytes: Double) -> String {
        Format.bytes(bytes, base: trafficBase)
    }

    var rule: String {
        switch method {
        case .total: "上传与下载之和"
        case .dl: "仅下载"
        case .ul: "仅上传"
        case .max: "上传与下载取较大值"
        case .min: "上传与下载取较小值"
        }
    }

    var cost: String? {
        guard let price else { return nil }
        let period = switch cycle {
        case "month": "月"
        case "quarter": "季"
        case "half_year": "半年"
        case "year": "年"
        case "two_years": "2 年"
        case "three_years": "3 年"
        case "four_years": "4 年"
        case "five_years": "5 年"
        case "monthly": "月"
        case "quarterly": "季"
        case "semiannual": "半年"
        case "yearly": "年"
        case "biennial": "2 年"
        case "triennial": "3 年"
        case "once": "一次性"
        default: cycle.flatMap { $0.hasSuffix("天") || $0.hasSuffix("个月") ? $0 : nil } ?? ""
        }
        guard Double(price) != nil else { return price }
        return (currency ?? "") + price + (period.isEmpty ? "" : " / " + period)
    }

    func expiryTint(at date: Date, normal: Color = .secondary) -> Color {
        guard let days = daysLeft(at: date), days <= 7 else { return normal }
        return days <= 0 ? .alertRed : .amber
    }
}

extension Server {
    var balanceLabel: String {
        guard let allowance else { return plan.limit == nil ? "未设限额" : "余量未知" }
        return "剩余 " + plan.trafficText(allowance.remaining)
    }

    var quotaLabel: String {
        if let allowance, allowance.overage > 0 { return "超出 " + plan.trafficText(allowance.overage) }
        return balanceLabel
    }

    var balanceTint: Color {
        guard let allowance else { return .secondary }
        if allowance.percent >= 100 { return .alertRed }
        let threshold = plan.alertPercent ?? 90
        if threshold > 0, allowance.percent >= threshold { return .amber }
        return .primary
    }
}

struct HomePlans: View {
    @Environment(\.pulseTheme) private var theme
    let plans: PlanSummary
    let date: Date
    let trafficBase: Int
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let stacked = type >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                             : AnyLayout(HStackLayout(spacing: 16))
        return VStack(alignment: .leading, spacing: 9) {
            layout {
                if plans.limited > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("剩余流量").font(theme.letter(.subheadline, size: 17, relativeTo: .subheadline))
                            .marked(theme.design.skin, color: 1).foregroundStyle(theme.design.skin?.text ?? Color.secondary)
                        Text(plans.remaining.map { Format.bytes($0, base: trafficBase) } ?? "未知")
                            .font(.system(.title3, design: .rounded, weight: .bold)).monospacedDigit()
                        Text(plans.measured == plans.limited ? "\(plans.limited) 台有限额" : "已统计 \(plans.measured)/\(plans.limited) 台")
                            .foregroundStyle(.secondary).font(.footnote)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if plans.limited > 0 && plans.dated > 0 { Divider() }
                if plans.dated > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text("最近到期").font(theme.letter(.subheadline, size: 17, relativeTo: .subheadline))
                                .marked(theme.design.skin, color: 2).foregroundStyle(theme.design.skin?.text ?? Color.secondary)
                            Spacer(minLength: 0)
                            DisclosureArrow()
                        }
                        .foregroundStyle(.secondary).font(.subheadline)
                        if let server = plans.nearest {
                            Text(server.plan.countdown(at: date))
                                .font(.system(.headline, design: .rounded, weight: .bold))
                                .foregroundStyle(server.plan.expiryTint(at: date, normal: .primary))
                            Text(server.name).foregroundStyle(.secondary).font(.footnote)
                        } else {
                            Text("\(plans.expired) 台已过期").font(.headline).foregroundStyle(Color.alertRed)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if plans.over > 0 || (plans.expired > 0 && plans.nearest != nil) {
                Divider()
                layout {
                    if plans.over > 0 { Label("\(plans.over) 台流量超额", systemImage: "exclamationmark.triangle.fill") }
                    if plans.expired > 0 && plans.nearest != nil { Label("\(plans.expired) 台已过期", systemImage: "calendar.badge.exclamationmark") }
                }
                .foregroundStyle(Color.alertRed).font(.footnote.weight(.medium))
            } else if let server = plans.lowest, let allowance = server.allowance, plans.measured > 1 {
                Divider()
                layout {
                    Text("余量最少").foregroundStyle(.secondary)
                    Text(server.name).fontWeight(.medium)
                    if !stacked { Spacer(minLength: 0) }
                    Text(server.plan.trafficText(allowance.remaining)).fontWeight(.semibold)
                        .foregroundStyle(server.balanceTint)
                }
                .font(.footnote)
            }
        }
        .lineLimit(stacked ? nil : 1).minimumScaleFactor(0.78)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
        .readingSurface(radius: 20)
        .contentShape(.rect)
    }
}

struct Meter: View {
    @Environment(\.pulseTheme) private var theme
    static let stops: [Gradient.Stop] = [
        .init(color: Color(red: 0.02, green: 0.56, blue: 0.31), location: 0),
        .init(color: .green, location: 0.35),
        .init(color: Color(red: 0.91, green: 0.73, blue: 0.11), location: 0.65),
        .init(color: .orange, location: 0.80),
        .init(color: .red, location: 0.95)
    ]
    let percent: Double
    var height: CGFloat = 6
    @Environment(\.accessibilityReduceMotion) private var reduced

    // Animate only the filled path. Its gradient keeps the full track's
    // coordinate space without a geometry reader or a separate alpha mask.
    private struct Fill: Shape {
        var fraction: Double
        var curve: ThemeSkin.Curve?
        var animatableData: Double {
            get { fraction }
            set { fraction = newValue }
        }

        func path(in rect: CGRect) -> Path {
            let width = rect.width * min(1, max(0, fraction))
            let area = CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height)
            return curve.map { ThemeShape(curve: $0).path(in: area) } ?? Capsule().path(in: area)
        }
    }

    // The color positions belong to the full 0–100 scale. A 10% bar
    // only reveals the green part of that scale.
    var body: some View {
        let fraction = min(100, max(0, percent)) / 100
        ZStack(alignment: .leading) {
            Capsule().fill(Color.secondary.opacity(0.14))
            Fill(fraction: fraction, curve: theme.design.skin?.mark).fill(LinearGradient(stops: Self.stops, startPoint: .leading, endPoint: .trailing))
            .animation(reduced ? nil : .smooth(duration: 0.32), value: fraction)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
#endif
