import Foundation

package enum TrafficMethod: String, Sendable {
    case total, dl, ul, max, min

    package func counted(_ metrics: Measurements) -> Double? {
        let incoming = metrics[.net_rx_monthly], outgoing = metrics[.net_tx_monthly]
        switch self {
        case .dl: return incoming
        case .ul: return outgoing
        case .total, .max, .min:
            guard let incoming, let outgoing else { return nil }
            if self == .min { return Swift.min(incoming, outgoing) }
            return self == .total ? incoming + outgoing : Swift.max(incoming, outgoing)
        }
    }
}

package struct ServicePlan: Equatable, Sendable {
    package private(set) var expiry: Date?
    // Keep the provider's actual calendar date for editing. Its countdown
    // may roll over at a different time of day from the device.
    package private(set) var configuredExpiry: Date?
    package private(set) var price: String?
    package private(set) var lite: LiteInfo?
    package let currency: String?
    package let cycle: String?
    package let renews: Bool?
    package private(set) var limit: Double?
    package let method: TrafficMethod
    package let resetDay: Int?
    package let alertPercent: Double?
    package private(set) var showsTraffic = true
    package private(set) var showsExpiry = true
    package private(set) var trafficBase = 1024
    private var billedBytes: Double?

    package func counted(_ metrics: Measurements) -> Double? {
        guard showsTraffic else { return nil }
        return billedBytes ?? method.counted(metrics)
    }

    package static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }()

    // The panel sends a date with no time zone or time of day.
    package static func parse(_ string: String) -> Date? {
        let parts = string.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [4, 2, 2], let year = Int(parts[0]), year > 99,
              let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let components = DateComponents(year: year, month: month, day: day)
        guard components.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: components)
    }

    init(expiry: Date?, price: Double?, currency: String?, cycle: String?, renews: Bool? = nil,
         limit: Double?, method: TrafficMethod, resetDay: Int? = nil, base: Int? = nil,
         billed: Double? = nil, configuredExpiry: Date? = nil, lite: LiteInfo? = nil) {
        self.lite = lite
        self.expiry = expiry.map(Self.calendar.startOfDay(for:))
        self.configuredExpiry = configuredExpiry ?? self.expiry
        if let price, price.isFinite, price > 0 {
            self.price = price.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
                .grouping(.never).precision(.fractionLength(0...6)))
        }
        self.currency = currency
        self.cycle = cycle
        self.renews = renews
        self.limit = limit.flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
        self.method = method
        self.resetDay = resetDay.flatMap { (1...31).contains($0) ? $0 : nil }
        self.alertPercent = nil
        trafficBase = base == 1000 ? 1000 : 1024
        billedBytes = billed.flatMap { $0 >= 0 && $0.isFinite ? $0 : nil }
    }

    init(_ fields: KeyedDecodingContainer<Key>) {
        expiry = fields.string("expire_date").flatMap(Self.parse)
        price = fields.string("price") ?? fields.number("price").map { String($0) }
        currency = fields.string("currency")
        cycle = fields.string("billing_cycle")
        renews = fields.flag("auto_renewal")
        let amount = fields.number("traffic_limit") ?? 0
        let bytes = amount * 1_073_741_824
        limit = bytes.isFinite && bytes > 0 ? bytes : nil
        method = fields.string("traffic_calc_type").flatMap(TrafficMethod.init) ?? .total
        resetDay = fields.number("reset_day").flatMap { (0...31).contains($0) ? Int(exactly: $0) : nil }
        alertPercent = fields.number("traffic_alert_percent").map { min(100, $0) }
    }

    mutating func applyVisibility(_ config: KeyedDecodingContainer<Key>) {
        if config.flag("show_expire") == false { expiry = nil; showsExpiry = false }
        if config.flag("show_price") == false { price = nil }
        if config.flag("show_tf") == false { limit = nil; showsTraffic = false }
    }

    // Nezha's cumulative network counters are independent of its optional
    // cycle alert. Only advertise a plan when the panel supplied one.
    mutating func applyNezhaRule(limit: Double?, used: Double?) {
        self.limit = limit
        billedBytes = used
        showsTraffic = limit != nil && used != nil
        showsExpiry = expiry != nil
    }

    package func daysLeft(at date: Date) -> Int? {
        guard let expiry else { return nil }
        let start = Self.calendar.startOfDay(for: date)
        return Self.calendar.dateComponents([.day], from: start, to: expiry).day
    }

    package func countdown(at date: Date) -> String {
        guard let days = daysLeft(at: date) else { return "未设到期日" }
        if days < 0 { return "已过期 \(-days) 天" }
        if days == 0 { return "今天到期" }
        return "\(days) 天后到期"
    }
}

package struct Allowance: Sendable {
    package let limit: Double
    package let used: Double
    package var remaining: Double { max(0, limit - used) }
    package var overage: Double { max(0, used - limit) }
    package var percent: Double { used / limit * 100 }
}

extension Server {
    package var allowance: Allowance? {
        guard let limit = plan.limit, let used = plan.counted(metrics) else { return nil }
        return Allowance(limit: limit, used: used)
    }
}

package struct PlanSummary: Sendable {
    package let nearest: Server?
    package let lowest: Server?
    package let expiring: Int
    package let expired: Int
    package let dated: Int
    package let limited: Int
    package let measured: Int
    package let remaining: Double?
    package let over: Int
    package let capacity: Double
    package let used: Double

    package init(_ cluster: Cluster) {
        let start = cluster.billingDay
        let through = ServicePlan.calendar.date(byAdding: .day, value: 7, to: start)!
        let deadlines = cluster.members.compactMap { server in
            server.plan.expiry.map { (server: server, date: $0) }
        }
        dated = deadlines.count
        let upcoming = deadlines.filter { $0.date >= start }
        nearest = upcoming.min { $0.date < $1.date }?.server
        expired = dated - upcoming.count
        expiring = upcoming.count { $0.date <= through }
        lowest = cluster.members.compactMap { server in
            server.allowance.map { (server: server, remaining: $0.remaining) }
        }.min { $0.remaining < $1.remaining }?.server
        let values = cluster.members.compactMap(\.allowance)
        limited = cluster.members.count { $0.plan.limit != nil }
        measured = values.count
        remaining = values.isEmpty ? nil : values.reduce(0) { $0 + $1.remaining }
        over = values.count { $0.overage > 0 }
        capacity = values.reduce(0) { $0 + $1.limit }
        used = values.reduce(0) { $0 + $1.used }
    }
}
