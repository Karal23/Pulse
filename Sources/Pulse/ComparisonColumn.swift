#if os(iOS)
import SwiftUI
import PulseCore

extension Cluster {
    var trafficPeriod: String { members.contains { $0.backend != .cf } ? "本期" : "本月" }

    // Within a combined view one source can hide fields another shares.
    var planColumns: [ComparisonColumn] {
        var columns: [ComparisonColumn] = members.contains(where: \.plan.showsTraffic) ? [.used, .balance] : []
        if members.contains(where: \.plan.showsExpiry) { columns.append(.expiry) }
        return columns
    }

    var planHeading: String {
        if !planColumns.contains(.expiry) { return "套餐流量" }
        if !planColumns.contains(.used) { return "到期时间" }
        return ComparisonSection.plans.rawValue
    }

    var planOrder: ComparisonColumn? {
        if members.contains(where: { $0.plan.expiry != nil }) { return .expiry }
        if members.contains(where: { $0.allowance != nil }) { return .balance }
        return nil
    }
}

extension ComparisonSection {
    var columnSpacing: CGFloat {
        switch self {
        case .network, .plans: 12
        default: 6
        }
    }

    var columns: [ComparisonColumn] {
        switch self {
        case .resources: [.metric(.cpu), .metric(.memory), .metric(.disk)]
        case .plans: [.used, .balance, .expiry]
        case .network: [.metric(.download), .metric(.upload)]
        case .connections: [.metric(.extra(.tcp)), .metric(.extra(.udp)), .metric(.extra(.processes))]
        case .load: [.metric(.extra(.load1)), .metric(.extra(.load5)), .metric(.extra(.load15))]
        case .disk: [.metric(.extra(.readBytes)), .metric(.extra(.writeBytes)), .metric(.extra(.utilization))]
        case .operations: [.metric(.extra(.reads)), .metric(.extra(.writes)), .metric(.extra(.wait))]
        case .system: [.cores, .metric(.extra(.swap)), .uptime]
        case .monthly: [.incomingMonth, .outgoingMonth]
        case .transfer: [.incoming, .outgoing]
        }
    }

    var prefix: String {
        switch self {
        case .plans: "plan"
        case .network: "network"
        default: rawValue
        }
    }
}

enum ComparisonColumn: Hashable {
    case metric(Metric), used, balance, expiry, incoming, outgoing, incomingMonth, outgoingMonth, cores, uptime

    var heading: String {
        switch self {
        case .metric(.cpu): "CPU"
        case .metric(.memory): "内存"
        case .metric(.disk): "磁盘"
        case .metric(.upload), .outgoing, .outgoingMonth: "上传"
        case .metric(.download), .incoming, .incomingMonth: "下载"
        case .metric(.extra(let item)):
            switch item {
            case .tcp: "TCP"
            case .udp: "UDP"
            case .load1: "1 分钟"
            case .load5: "5 分钟"
            case .load15: "15 分钟"
            case .readBytes: "读取"
            case .writeBytes: "写入"
            case .reads: "读/秒"
            case .writes: "写/秒"
            case .wait: "等待"
            case .utilization: "繁忙度"
            case .processes: "进程"
            case .swap: "交换"
            }
        case .metric(.ping), .metric(.loss): "线路"
        case .balance: "剩余"
        case .expiry: "到期时间"
        case .used: "已用"
        case .cores: "核数"
        case .uptime: "运行"
        }
    }

    var ascending: Bool { self == .balance || self == .expiry }

    func value(_ server: Server, at date: Date) -> Double? {
        switch self {
        case .metric(let key):
            return server.isOnline(at: date) ? server.metrics.value(key) : nil
        case .balance: return server.allowance?.remaining
        case .used: return server.plan.counted(server.metrics)
        case .expiry: return server.plan.expiry?.timeIntervalSinceReferenceDate
        case .incoming: return server.metrics[.net_rx]
        case .outgoing: return server.metrics[.net_tx]
        case .incomingMonth: return server.plan.showsTraffic ? server.metrics[.net_rx_monthly] : nil
        case .outgoingMonth: return server.plan.showsTraffic ? server.metrics[.net_tx_monthly] : nil
        case .cores: return server.cores
        case .uptime:
            guard let boot = server.bootedAt, let last = server.lastUpdated, last >= boot,
                  server.isOnline(at: date) else { return nil }
            return last.timeIntervalSince(boot)
        }
    }

    func text(_ server: Server, at date: Date) -> String {
        if self == .balance, server.plan.limit == nil { return server.plan.showsTraffic ? "未设限额" : "—" }
        guard let value = value(server, at: date) else { return "—" }
        switch self {
        case .expiry: return server.plan.countdown(at: date)
        case .metric(.extra(.reads)), .metric(.extra(.writes)), .cores: return Format.decimal(value)
        case .metric(let key): return Format.metric(key, value)
        case .uptime:
            return value < 86400 ? "\(Int(value / 3600)) 小时" : "\(Int(value / 86400)) 天"
        default: return server.plan.trafficText(value)
        }
    }
}

struct PlanComparisonRow: View {
    let server: Server
    let date: Date
    let width: CGFloat

    var body: some View {
        HStack(spacing: ComparisonSection.plans.columnSpacing) {
            VStack(alignment: .leading, spacing: 3) {
                ScopedServerName(server: server).font(.subheadline.weight(.semibold))
                    .lineLimit(2).truncationMode(.middle)
                if server.plan.showsExpiry {
                    Text(server.plan.countdown(at: date))
                        .font(.footnote).monospacedDigit()
                        .foregroundStyle(server.plan.expiryTint(at: date))
                        .lineLimit(1).minimumScaleFactor(0.82)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 7) {
                HStack(spacing: ComparisonSection.plans.columnSpacing) {
                    amount(.used, color: .primary)
                    amount(.balance, color: server.balanceTint)
                }
                if let allowance = server.allowance {
                    Meter(percent: allowance.percent, height: 5)
                }
            }
            .frame(width: width * 2 + ComparisonSection.plans.columnSpacing)
        }
        .padding(.vertical, 3)
    }

    private func amount(_ column: ComparisonColumn, color: Color) -> some View {
        let text = column.text(server, at: date)
        return LiveNumber(text)
            .font(.system(.subheadline, design: .rounded, weight: .medium))
            .foregroundStyle(color)
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: width, alignment: .trailing)
            .accessibilityLabel(column.heading + " " + text)
    }
}

struct ComparisonCell: View {
    let server: Server
    let date: Date
    let key: ComparisonColumn
    let total: Double?
    let maximum: Double?
    let stacked: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var tint: Color {
        switch key {
        case .balance: server.balanceTint
        case .expiry: server.plan.expiryTint(at: date)
        case .metric(.download): .pulse
        case .metric(.upload): .indigo
        default: .primary
        }
    }

    var body: some View {
        let value = key.value(server, at: date)
        let text = key.text(server, at: date)
        let share = value.flatMap { rate in total.flatMap { $0 > 0 ? rate * 100 / $0 : nil } }
        let speed = key == .metric(.download) || key == .metric(.upload)
        return VStack(alignment: .trailing, spacing: speed && !stacked ? 1 : 4) {
            let number = LiveNumber(text).foregroundStyle(speed && !stacked ? .primary : tint)
            Group {
                if stacked {
                    ComparisonLine(leading: Text(key.heading).foregroundStyle(.secondary), trailing: number)
                } else {
                    number.lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .font(.system(.subheadline, design: .rounded, weight: .medium))
            if let share {
                HStack(spacing: 6) {
                    if stacked { Meter(percent: share, height: 5) }
                    Text(Format.percent(share, digits: 1)).font(.caption)
                        .foregroundStyle(Color.primary.opacity(0.68)).fixedSize()
                }
            } else if key == .used, let allowance = server.allowance {
                Meter(percent: allowance.percent, height: 4)
            } else if case .metric(let item) = key, item.isPercentage, let value {
                Meter(percent: value, height: 4)
            } else if let value, let maximum, maximum > 0 {
                GeometryReader { frame in
                    Capsule().fill(Color.pulse.opacity(0.6))
                        .frame(width: frame.size.width * value / maximum)
                        .animation(reduced ? nil : .smooth(duration: 0.3), value: value / maximum)
                }
                .frame(height: 4)
                .background(.quaternary, in: .capsule)
            }
        }
        .monospacedDigit()
        .padding(.horizontal, speed && !stacked ? 7 : 0)
        .frame(maxWidth: .infinity, minHeight: speed && !stacked ? 43 : 0, alignment: .trailing)
        .background {
            if !stacked, let share {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(tint.opacity(0.045 + min(100, share) * 0.0026))
                    .animation(reduced ? nil : .smooth(duration: 0.3), value: share)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(key.heading + " " + text + (share.map { "，占 " + Format.percent($0, digits: 1) } ?? ""))
    }
}
#endif
