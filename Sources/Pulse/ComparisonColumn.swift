#if os(iOS)
import SwiftUI
import PulseCore

extension ComparisonSection {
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
        case .expiry: "到期日"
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
        case .used: return server.plan.showsTraffic ? server.plan.method.counted(server.metrics) : nil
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
        case .expiry:
            let parts = ServicePlan.calendar.dateComponents([.month, .day], from: server.plan.expiry!)
            let when = server.plan.daysLeft(at: date) ?? 0
            if when < 0 { return "已过期" }
            if when == 0 { return "今天" }
            if when == 1 { return "明天" }
            if when <= 7 { return "\(when) 天后" }
            return "\(parts.month!)/\(parts.day!)"
        case .metric(.extra(.reads)), .metric(.extra(.writes)), .cores: return Format.decimal(value)
        case .metric(let key): return Format.metric(key, value)
        case .uptime:
            return value < 86400 ? "\(Int(value / 3600)) 小时" : "\(Int(value / 86400)) 天"
        default: return Format.bytes(value)
        }
    }
}

struct ComparisonCell: View {
    let server: Server
    let date: Date
    let key: ComparisonColumn
    let total: Double?
    let maximum: Double?
    let stacked: Bool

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
        return VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 4) {
                if stacked { Text(key.heading).foregroundStyle(.secondary); Spacer() }
                Text(text).foregroundStyle(tint)
                    .lineLimit(stacked ? nil : 1).minimumScaleFactor(0.72)
            }
            .font(.system(.subheadline, design: .rounded, weight: .medium))
            if let share {
                HStack(spacing: 4) {
                    Meter(percent: share, height: 4)
                    Text(Format.percent(share, digits: 1)).font(.caption2).foregroundStyle(.secondary)
                        .fixedSize()
                }
            } else if key == .used, let allowance = server.allowance {
                Meter(percent: allowance.percent, height: 4)
            } else if case .metric(let item) = key, item.isPercentage, let value {
                Meter(percent: value, height: 4)
            } else if let value, let maximum, maximum > 0 {
                GeometryReader { frame in
                    Capsule().fill(Color.pulse.opacity(0.6))
                        .frame(width: frame.size.width * value / maximum)
                }
                .frame(height: 4)
                .background(.quaternary, in: .capsule)
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(key.heading + " " + text + (share.map { "，占 " + Format.percent($0, digits: 1) } ?? ""))
    }
}
#endif
