import Foundation

package enum Probe: String, CaseIterable, Codable, Sendable {
    case ct, cu, cm, bd, node_1, node_2, node_3, node_4

    var nameKey: String {
        (rawValue.hasPrefix("node") ? "" : "custom_") + rawValue + "_name"
    }

    package var defaultName: String {
        switch self {
        case .ct: "电信"
        case .cu: "联通"
        case .cm: "移动"
        case .bd: "BGP"
        default: "节点 " + rawValue.suffix(1)
        }
    }
}

package enum Metric: Hashable, Sendable {
    case cpu, memory, disk, download, upload
    case ping(Probe), loss(Probe)

    package var isPercentage: Bool {
        switch self {
        case .cpu, .memory, .disk, .loss: true
        default: false
        }
    }

    package var isSpeed: Bool { self == .download || self == .upload }

    package static let resources: [Metric] = [.cpu, .memory, .disk]

    package func needsAttention(_ value: Double?) -> Bool {
        guard let value else { return false }
        switch self {
        case .cpu, .memory, .disk: return value >= 90
        case .loss: return value > 0
        default: return false
        }
    }
}

struct Key: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ key: String) { stringValue = key }
    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { return nil }
}

extension KeyedDecodingContainer<Key> {
    func number(_ key: String) -> Double? {
        // A literal false is a disabled probe, never a 0 ms / 0% reading.
        let field = Key(key)
        let value = (try? decode(Double.self, forKey: field)) ?? string(key).flatMap(Double.init)
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }

    func string(_ key: String) -> String? {
        guard let text = try? decode(String.self, forKey: Key(key)), !text.isEmpty else { return nil }
        return text
    }

    func date(_ key: String) -> Date? {
        guard let stamp = number(key), stamp > 0 else { return nil }
        return Date(timeIntervalSince1970: stamp < 10_000_000_000 ? stamp : stamp / 1_000)
    }
}

package struct Measurements: Decodable, Equatable, Sendable {
    package enum Field: String, CaseIterable, Sendable {
        case cpu, cpu_cores, ram_total, ram_used, disk_total, disk_used, swap_total, swap_used
        case net_in_speed, net_out_speed, net_rx_monthly, net_tx_monthly
        case processes, tcp_conn, udp_conn
    }

    private var numbers: [Field: Double] = [:]
    private var probes: [Probe: ProbeValue] = [:]
    package private(set) var diskIO: DiskIO?

    package struct DiskIO: Equatable, Sendable {
        package let read: Double?
        package let write: Double?
        package let wait: Double?

        package var operations: Double? {
            guard let read, let write else { return nil }
            return read + write
        }
    }

    private struct ProbeValue: Equatable, Sendable {
        var ping: Double?
        var loss: Double?
    }

    package init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        for field in Field.allCases {
            numbers[field] = fields.number(field.rawValue)
        }
        let disk = try? fields.nestedContainer(keyedBy: Key.self, forKey: Key("disk"))
        func io(_ name: String) -> Double? {
            if let disk { return disk.number(name) }
            return fields.number("disk_" + name)
        }
        let read = io("read_iops"), write = io("write_iops"), wait = io("await_ms")
        if read != nil || write != nil || wait != nil {
            diskIO = DiskIO(read: read, write: write, wait: wait)
        }
        for probe in Probe.allCases {
            let ping = "ping_" + probe.rawValue
            let loss = "loss_" + probe.rawValue
            if fields.contains(Key(ping)) || fields.contains(Key(loss)) {
                probes[probe] = ProbeValue(
                    ping: fields.number(ping).flatMap { $0 > 0 ? $0 : nil },
                    loss: fields.number(loss).flatMap { $0 <= 100 ? $0 : nil }
                )
            }
        }
    }

    mutating func merge(_ new: Self) {
        // The service omits the I/O object on an idle disk. A fresh disk
        // report must not leave an earlier burst on screen.
        if new.diskIO != nil || new[.disk_used] != nil || new[.disk_total] != nil {
            diskIO = new.diskIO
        }
        numbers.merge(new.numbers) { _, value in value }
        probes.merge(new.probes) { _, value in value }
    }

    package subscript(_ field: Field) -> Double? { numbers[field] }

    package var activeProbes: [Probe] {
        Probe.allCases.filter { probes[$0]?.ping != nil || probes[$0]?.loss != nil }
    }

    package var needsAttention: Bool {
        Metric.resources.contains { $0.needsAttention(value($0)) }
            || activeProbes.contains { Metric.loss($0).needsAttention(value(.loss($0))) }
    }

    package func value(_ metric: Metric) -> Double? {
        switch metric {
        case .cpu: self[.cpu]
        case .memory: percent(.ram_used, of: .ram_total)
        case .disk: percent(.disk_used, of: .disk_total)
        case .download: self[.net_in_speed]
        case .upload: self[.net_out_speed]
        case .ping(let probe): (probes[probe]?.loss ?? 0) >= 100 ? nil : probes[probe]?.ping
        case .loss(let probe): probes[probe]?.loss
        }
    }

    private func percent(_ field: Field, of total: Field) -> Double? {
        guard let used = self[field], let capacity = self[total], capacity > 0 else { return nil }
        return 100 * used / capacity
    }
}

package struct Sample: Decodable, Equatable, Sendable, Identifiable {
    package let date: Date
    package let metrics: Measurements
    package var id: Date { date }

    init(date: Date, metrics: Measurements) {
        self.date = date
        self.metrics = metrics
    }

    package init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        // History rows are flat. Live updates group readings by sampling time.
        if let time = fields.date("ts") {
            date = time
            metrics = try fields.decode(Measurements.self, forKey: Key("data"))
        } else if let time = fields.date("timestamp") {
            date = time
            metrics = try Measurements(from: decoder)
        } else {
            throw PanelError.invalidData
        }
    }
}
