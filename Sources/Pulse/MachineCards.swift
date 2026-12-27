#if os(iOS)
import SwiftUI
import PulseCore

struct MachineHeader: View {
    @Environment(\.pulseTheme) private var theme
    let title: String
    let symbol: String
    let id: String

    init(_ title: String, symbol: String, id: String) {
        self.title = title
        self.symbol = symbol
        self.id = id
    }

    var body: some View {
        Label {
            Text(title).marked(theme.design.skin)
        } icon: {
            Image(systemName: symbol).foregroundStyle(theme.design.skin == nil ? Color.pulse : theme.accent)
        }
        .font(theme.letter(.headline, size: 19, relativeTo: .headline))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(id)
    }
}

private struct Pair: View {
    let left: String
    let first: String?
    let right: String
    let second: String?
    @Environment(\.dynamicTypeSize) private var type

    init(_ left: String, _ first: String?, _ right: String, _ second: String?) {
        self.left = left
        self.first = first
        self.right = right
        self.second = second
    }

    var body: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                       : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        layout {
            if let first { field(left, first) }
            if let second { field(right, second) }
        }
    }

    private func field(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).foregroundStyle(.secondary).font(.footnote)
            Text(value).font(.body.weight(.medium)).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct MachinePlan: View {
    let server: Server
    let date: Date
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    private var plan: ServicePlan { server.plan }
    private var rx: String? { server.metrics[.net_rx_monthly].map(plan.trafficText) }
    private var tx: String? { server.metrics[.net_tx_monthly].map(plan.trafficText) }
    private var period: String { server.backend == .cf ? "本月" : "本期" }
    private var hasUsage: Bool { plan.showsTraffic && (rx != nil || tx != nil || plan.limit != nil) }
    private var hasTerms: Bool { plan.expiry != nil || plan.cost != nil }
    private var hasMore: Bool {
        plan.limit != nil || plan.cost != nil || (hasTerms && plan.renews != nil) ||
            (hasUsage && server.trafficCycle != nil) || plan.lite?.bandwidth != nil ||
            plan.lite?.expires != nil || plan.lite?.nextReset != nil || plan.lite?.residual != nil
    }

    var body: some View {
        if hasUsage || hasTerms {
            VStack(alignment: .leading, spacing: 12) {
                if hasMore {
                    Button {
                        withAnimation(reduced ? nil : .snappy(duration: 0.25, extraBounce: 0)) { expanded.toggle() }
                    } label: {
                        HStack {
                            MachineHeader("流量与续费", symbol: "calendar", id: "planHeader")
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.footnote.bold()).foregroundStyle(.secondary)
                                .rotationEffect(.degrees(expanded ? 180 : 0))
                        }
                        .frame(minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(ReadingPress(tint: .pulse))
                    .accessibilityLabel("流量与续费")
                    .accessibilityValue(expanded ? "已展开" : "已收起")
                    .accessibilityIdentifier("planDetails")
                } else if hasTerms {
                    MachineHeader("流量与续费", symbol: "calendar", id: "planHeader")
                } else {
                    MachineHeader(period + "流量", symbol: "arrow.up.arrow.down", id: "monthlyHeader")
                }
                if let limit = plan.limit {
                    let usage = server.allowance
                    let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                  : AnyLayout(HStackLayout(spacing: 5))
                    layout {
                        Text(server.balanceLabel).foregroundStyle(server.balanceTint)
                            .font(.system(.title3, design: .rounded, weight: .bold))
                        if type < .xxLarge { Spacer(minLength: 0) }
                        Text("共 " + plan.trafficText(limit)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .monospacedDigit().accessibilityElement(children: .combine)
                    .accessibilityIdentifier("balance")
                    if let usage {
                        Meter(percent: usage.percent, height: 8)
                        HStack {
                            Text("已用 " + plan.trafficText(usage.used))
                            Spacer(minLength: 4)
                            Text(usage.overage > 0 ? server.quotaLabel : Format.percent(usage.percent, digits: 1))
                                .foregroundStyle(server.balanceTint)
                        }
                        .font(.footnote.weight(.medium)).monospacedDigit()
                    }
                }
                if hasUsage && (rx != nil || tx != nil) {
                    Pair(period + "下载", rx, period + "上传", tx)
                }
                if plan.expiry != nil {
                    Divider()
                    LabeledContent("到期时间") {
                        Text(plan.countdown(at: date)).foregroundStyle(plan.expiryTint(at: date))
                    }
                    .font(.subheadline.weight(.medium)).accessibilityIdentifier("expiryDate")
                }
                if expanded && hasMore {
                    Divider()
                    details
                }
            }
            .padding(.top, hasMore ? 6 : 16)
            .padding(.bottom, 16)
            .metricGroup()
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if plan.showsTraffic, plan.limit != nil {
                if server.trafficCycle?.mode != .rule {
                    LabeledContent("计量方式", value: plan.rule)
                }
                if let day = plan.resetDay, day > 0, plan.lite?.nextReset == nil {
                    LabeledContent("流量重置", value: "每月 \(day) 日")
                }
                if let alert = plan.alertPercent {
                    LabeledContent("用量提醒", value: alert == 0 ? "未开启" : Format.percent(alert))
                }
            }
            if let lite = plan.lite {
                if let bandwidth = lite.bandwidth { LabeledContent("带宽", value: bandwidth) }
                if let next = lite.nextReset {
                    LabeledContent("下次重置", value: next.formatted(date: .numeric, time: .shortened))
                        .accessibilityIdentifier("liteReset")
                }
                if let expires = lite.expires {
                    LabeledContent("到期时刻", value: expires.formatted(date: .numeric, time: .standard))
                }
                if let residual = lite.residual {
                    LabeledContent("剩余价值", value: residual).accessibilityIdentifier("liteResidual")
                }
            }
            if hasUsage, let cycle = server.trafficCycle {
                let mode = switch cycle.mode {
                case .agent: "探针累计"
                case .monthly: "按月重置"
                case .fixedDays: "固定天数"
                case .manual: "手动重置"
                case .rule: "面板周期流量规则"
                }
                LabeledContent("流量周期", value: mode + (cycle.calibrated ? " · 已校准" : ""))
                    .accessibilityIdentifier("trafficCycle")
                if cycle.start != nil || cycle.end != nil {
                    Pair("本期开始", cycle.start?.formatted(date: .numeric, time: .shortened),
                         "本期结束", cycle.end?.formatted(date: .numeric, time: .shortened))
                }
            }
            if let cost = plan.cost {
                LabeledContent("费用", value: cost)
            }
            if hasTerms, let renews = plan.renews {
                LabeledContent("自动续费", value: renews ? "已开启" : "未开启")
            }
        }
        .font(.subheadline)
        .transition(.opacity)
    }
}
struct MachineInformation: View, Equatable {
    let server: Server
    private let kernel: String?
    private let region: String?
    private let graphics: [String]?
    private let received: Double?
    private let sent: Double?

    // Keep the hardware and agent cards stable while scrubbing CPU or latency.
    // Only these fields from a historical report affect the information cards.
    init(server: Server, sample: Measurements?) {
        self.server = server
        let snapshot = sample ?? server.metrics
        kernel = snapshot.kernel ?? server.kernel
        region = sample?.region
        graphics = snapshot.graphics ?? server.metrics.graphics
        received = snapshot[.net_rx]
        sent = snapshot[.net_tx]
    }

    var body: some View {
        system
        network
        collection
    }

    private var system: some View {
        VStack(alignment: .leading, spacing: 13) {
            MachineHeader("系统与硬件", symbol: "desktopcomputer", id: "systemInfo")
            VStack(alignment: .leading, spacing: 4) {
                Text(server.name).font(.title3.weight(.semibold)).textSelection(.enabled)
                if !server.subtitle.isEmpty { Text(server.subtitle).foregroundStyle(.secondary) }
                if let tags = server.tags { Text(tags).foregroundStyle(.secondary) }
                if let note = server.publicNote { Text(note).foregroundStyle(.secondary).textSelection(.enabled) }
            }
            .font(.subheadline)
            if server.os != nil || server.cpuModel != nil || server.kernel != nil || server.arch != nil {
                Divider()
                if let os = server.os { Text(os).font(.body.weight(.medium)) }
                Pair("架构", server.arch, "内核", kernel)
                if let kind = server.virtualization {
                    LabeledContent("虚拟化", value: kind).font(.subheadline)
                }
                if let region, region != server.region {
                    LabeledContent("采样地区", value: Locale(identifier: "zh-Hans-CN").localizedString(forRegionCode: region) ?? region)
                        .font(.subheadline)
                }
                Pair("处理器", server.cpuModel, "核心数", coreCount)
            }
            if let boot = server.bootedAt, let last = server.lastUpdated, last >= boot {
                Divider()
                Pair("运行时长", Format.uptime(since: boot, at: last),
                     "开机时间", boot.formatted(date: .numeric, time: .shortened))
            }
            if server.metrics[.swap_total] == 0 { LabeledContent("交换空间", value: "未启用").font(.subheadline) }
            if let sensors = server.sensors, !sensors.isEmpty {
                Divider()
                Text("传感器温度").foregroundStyle(.secondary).font(.footnote)
                ForEach(sensors.indices, id: \.self) { index in
                    let sensor = sensors[index]
                    LabeledContent(sensor.name, value: Format.decimal(sensor.temperature) + " ℃")
                        .font(.subheadline).monospacedDigit()
                }
            }
            if let devices = server.devices, !devices.isEmpty {
                Divider()
                Text("GPU").foregroundStyle(.secondary).font(.footnote)
                ForEach(devices.indices, id: \.self) { index in
                    let device = devices[index]
                    VStack(alignment: .leading, spacing: 4) {
                        Text(device.name).font(.body.weight(.medium))
                        let values = [
                            device.utilization.map { "使用率 " + Format.percent($0) },
                            device.memoryPercent.map { "显存 " + Format.percent($0) },
                            device.temperature.map { Format.decimal($0) + " ℃" }
                        ].compactMap { $0 }
                        if !values.isEmpty {
                            Text(values.joined(separator: " · ")).font(.subheadline).monospacedDigit()
                        }
                    }
                }
            } else if let devices = graphics, !devices.isEmpty {
                Divider()
                Text("GPU").foregroundStyle(.secondary).font(.footnote)
                ForEach(devices.indices, id: \.self) { index in
                    Text(devices[index]).font(.subheadline)
                }
            }
        }
        .padding(.vertical, 16)
        .metricGroup()
    }

    private var coreCount: String? {
        guard let count = server.cores else { return nil }
        if let physical = server.physicalCores, physical < count {
            return Format.decimal(physical, digits: 0) + " 核 · " + Format.decimal(count, digits: 0) + " 线程"
        }
        return Format.decimal(count, digits: 0) + " 核"
    }

    @ViewBuilder private var network: some View {
        let rx = received.map(server.plan.trafficText)
        let tx = sent.map(server.plan.trafficText)
        if server.networkInterface != nil || server.ipv4 != nil || server.ipv6 != nil || rx != nil || tx != nil {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    MachineHeader("网络", symbol: "network", id: "networkInfo")
                    if let name = server.networkInterface {
                        Spacer()
                        Text(name).font(.subheadline.monospaced()).foregroundStyle(.secondary)
                    }
                }
                if server.ipv4 != nil || server.ipv6 != nil {
                    HStack(spacing: 16) {
                        if let v4 = server.ipv4 { address("IPv4", enabled: v4) }
                        if let v6 = server.ipv6 { address("IPv6", enabled: v6) }
                    }
                }
                if server.todayReceived != nil || server.todaySent != nil {
                    Pair("今天下载", server.todayReceived.map(server.plan.trafficText),
                         "今天上传", server.todaySent.map(server.plan.trafficText))
                }
                if rx != nil || tx != nil {
                    Divider()
                    Pair("累计下载", rx, "累计上传", tx)
                }
            }
            .padding(.vertical, 16)
            .metricGroup()
        }
    }

    private func address(_ name: String, enabled: Bool) -> some View {
        Label(name, systemImage: enabled ? "checkmark.circle.fill" : "minus.circle")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(enabled ? Color.ocean : Color.secondary)
            .accessibilityValue(enabled ? "已上报" : "未上报")
    }

    private var collection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                MachineHeader("数据采集", symbol: "antenna.radiowaves.left.and.right", id: "agentInfo")
                if let version = server.agentVersion {
                    Spacer()
                    Text("Agent " + version).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Pair("连接方式", server.connectionMode.map { $0 == "auto" ? "自动" : $0.uppercased() },
                 "延迟探测", server.pingMode?.uppercased())
            if let interval = server.collectionInterval { frequency("采集间隔", interval) }
            if let interval = server.reportInterval { frequency("上报间隔", interval) }
            if let interval = server.socketInterval { frequency("实时推送间隔", interval) }
            Divider()
            LabeledContent("上次上报", value: server.lastUpdated?.formatted(date: .numeric, time: .standard) ?? "从未上报")
                .font(.subheadline)
        }
        .padding(.vertical, 16)
        .metricGroup()
    }

    private func frequency(_ title: String, _ seconds: Double) -> some View {
        LabeledContent(title, value: seconds > 0 ? Format.decimal(seconds) + " 秒" : "未指定")
            .font(.subheadline).monospacedDigit()
    }
}
#endif
