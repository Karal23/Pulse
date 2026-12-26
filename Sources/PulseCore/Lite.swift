import Foundation

/// Values that Lite attaches to its common:getNodes projection. It can
/// provision extra quota for just this period, independent of the base plan.
package struct LiteInfo: Sendable, Equatable {
    package let bandwidth: String?
    package let nextReset: Date?
    package let residual: String?
    package let expires: Date?
    let configured: Bool
    let baseLimit: Double?
    let baseMethod: TrafficMethod

    static func matches(_ data: Data) -> Bool {
        struct Version: Decodable {
            struct Info: Decodable { let version: String; let deployment: String }
            let data: Info
        }
        guard let info = try? JSONDecoder().decode(Version.self, from: data).data else { return false }
        return !info.version.isEmpty && !info.deployment.isEmpty
    }

    init(_ f: KeyedDecodingContainer<Key>, configured: Bool) {
        self.configured = configured
        bandwidth = f.string("bandwidth")
        nextReset = f.isoDate("traffic_reset_at")
        expires = f.isoDate("expired_at")
        baseLimit = f.number("traffic_limit").flatMap { $0 > 0 ? $0 : nil }
        baseMethod = TrafficMethod(rule: f.string("traffic_limit_type"))
        if let amount = f.number("remaining_value"), let currency = f.string("remaining_value_currency") {
            let text = amount.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
                .grouping(.never).precision(.fractionLength(2...4)))
            residual = currency + " " + text
        } else { residual = nil }
    }

    static func region(_ value: String?) -> String? {
        guard let value else { return nil }
        let units = value.unicodeScalars
        guard units.count == 2, units.allSatisfy({ (0x1F1E6...0x1F1FF).contains($0.value) }) else {
            return value
        }
        return String(decoding: units.map { UInt8($0.value - 0x1F1E6 + 65) }, as: UTF8.self)
    }
}
