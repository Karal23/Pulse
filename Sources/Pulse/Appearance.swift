#if os(iOS)
import SwiftUI
import PulseCore

enum AppAppearance: String, CaseIterable {
    case system, light, dark

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        }
    }
}

extension Color {
    static let gauge = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.63, green: 0.75, blue: 0.88, alpha: 1)
            : UIColor(red: 0.29, green: 0.43, blue: 0.59, alpha: 1)
    })
    static let pulse = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.30, green: 0.69, blue: 1, alpha: 1)
            : UIColor(red: 0.02, green: 0.37, blue: 0.89, alpha: 1)
    })
    static let ocean = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.14, green: 0.86, blue: 0.76, alpha: 1)
            : UIColor(red: 0.0, green: 0.48, blue: 0.42, alpha: 1)
    })
    static let amber = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.68, blue: 0.27, alpha: 1)
            : UIColor(red: 0.72, green: 0.31, blue: 0, alpha: 1)
    })
    static let alertRed = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.42, blue: 0.4, alpha: 1)
            : UIColor(red: 0.8, green: 0.15, blue: 0.14, alpha: 1)
    })
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let page = Color(uiColor: .systemGroupedBackground)
}

extension Metric {
    func title(in dashboard: Dashboard, for server: Server? = nil) -> String {
        switch self {
        case .extra(let reading): reading.title
        case .cpu: "CPU"
        case .memory: "内存"
        case .disk: "磁盘"
        case .download: "下载"
        case .upload: "上传"
        case .ping(let probe): (server?.name(for: probe, on: dashboard) ?? dashboard.name(for: probe)) + "延迟"
        case .loss(let probe): (server?.name(for: probe, on: dashboard) ?? dashboard.name(for: probe)) + "丢包率"
        }
    }

    var tint: Color {
        switch self {
        case .extra(let reading): reading.isPercentage ? .ocean : .pulse
        case .memory: .purple
        case .upload: .indigo
        case .cpu, .download: .pulse
        case .disk, .ping: .ocean
        case .loss: .amber
        }
    }

    func traceColor(for trend: Trend) -> Color {
        if case .loss = self, trend.peak?.value == 0 { return .secondary }
        return tint
    }
}

extension Server {
    var hasLatencyHistory: Bool {
        guard latency.count > 1 else { return false }
        return metrics.activeProbes.contains { probe in latency.contains { $0.values[probe] != nil } }
    }

    var probesByLoss: [Probe] {
        metrics.activeProbes.sorted { (metrics.value(.loss($0)) ?? 0) > (metrics.value(.loss($1)) ?? 0) }
    }

    var location: String? {
        guard let region else { return nil }
        return Locale(identifier: "zh-Hans-CN").localizedString(forRegionCode: region) ?? region
    }

    var subtitleParts: [String] { [location, group == "Default" ? nil : group].compactMap { $0 } }
    var subtitle: String { subtitleParts.joined(separator: " · ") }
}

extension Measurements {
    func alerts(in dashboard: Dashboard, includingResources: Bool = true) -> [String] {
        let resources = (includingResources ? Metric.resources : []).compactMap { metric -> String? in
            let number = value(metric)
            guard metric.needsAttention(number) else { return nil }
            return metric.title(in: dashboard) + " " + Format.percent(number, digits: 1)
        }
        let lines = activeProbes.compactMap { probe -> String? in
            let number = value(.loss(probe))
            guard Metric.loss(probe).needsAttention(number) else { return nil }
            return dashboard.name(for: probe) + ((number ?? 0) >= 100 ? "全丢包" : "丢包 " + Format.percent(number, digits: 1))
        }
        return resources + lines
    }
}

extension Activity {
    func formatted(_ value: Double?) -> String {
        guard let value else { return "无记录" }
        switch self {
        case .io: return Format.decimal(value) + " 次/秒"
        case .wait: return Format.decimal(value, digits: 2) + " ms"
        case .tcp, .udp: return Format.decimal(value, digits: 0)
        }
    }
}

enum Format {
    static func decimal(_ input: Double, digits: Int = 1) -> String {
        input.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never))
    }

    static func percent(_ input: Double?, digits: Int = 0) -> String {
        guard let input else { return "—" }
        if input > 0, input < (digits == 0 ? 1 : 0.1) { return digits == 0 ? "<1%" : "<0.1%" }
        return decimal(input, digits: digits) + "%"
    }

    static func share(_ input: Double) -> String {
        if input > 99, input < 100 { return ">99%" }
        return percent(input)
    }

    static func speed(_ input: Double?) -> (value: String, unit: String) {
        guard var amount = input else { return ("—", "") }
        var index = 0
        let units = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"]
        while amount >= 1024, index < units.count - 1 {
            amount /= 1024
            index += 1
        }
        let digits = index == 0 || amount >= 100 ? 0 : (amount >= 10 ? 1 : 2)
        return (decimal(amount, digits: digits), units[index])
    }

    static func bytes(_ input: Double, base: Int = 1024) -> String {
        let size = byteParts(input, base: Double(base))
        return size.value + " " + size.unit
    }

    static func byteParts(_ input: Double, base: Double = 1024) -> (value: String, unit: String) {
        var amount = input
        var index = 0
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        while amount >= base, index < units.count - 1 {
            amount /= base
            index += 1
        }
        return (decimal(amount, digits: amount >= 100 ? 0 : 1), units[index])
    }

    static func metric(_ metric: Metric, _ input: Double?) -> String {
        guard let input else { return "—" }
        if metric.isPercentage { return percent(input, digits: 1) }
        if metric.isSpeed {
            let rate = speed(input)
            return rate.value + " " + rate.unit
        }
        if case .extra(let reading) = metric {
            return decimal(input, digits: 2) + reading.unit
        }
        return decimal(input) + " ms"
    }

    static func uptime(since boot: Date, at now: Date) -> String {
        let hours = Int(max(0, now.timeIntervalSince(boot)) / 3600)
        if hours >= 24 { return "\(hours / 24) 天 \(hours % 24) 小时" }
        if hours == 0 { return "不足 1 小时" }
        return "\(hours) 小时"
    }
}
#endif
