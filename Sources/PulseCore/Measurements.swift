import Foundation

package struct Probe: Hashable, Comparable, Sendable {
    package let rawValue: String
    package let defaultName: String
    private let order: Int

    private init(_ key: String, _ name: String, _ order: Int) {
        self.rawValue = key
        self.defaultName = name
        self.order = order
    }

    // CF slots have a fixed wire format. Task IDs on the other panels are
    // sparse and unbounded, and two distinct tasks can have the same name.
    package static let ct = Probe("ct", "电信", -8)
    package static let cu = Probe("cu", "联通", -7)
    package static let cm = Probe("cm", "移动", -6)
    package static let bd = Probe("bd", "BGP", -5)
    package static let node_1 = Probe("node_1", "节点 1", -4)
    package static let node_2 = Probe("node_2", "节点 2", -3)
    package static let node_3 = Probe("node_3", "节点 3", -2)
    package static let node_4 = Probe("node_4", "节点 4", -1)
    package static let allCases: [Self] = [.ct, .cu, .cm, .bd, .node_1, .node_2, .node_3, .node_4]

    static func task(_ id: Int, name: String?) -> Self {
        let label = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Self("task_\(id)", label.isEmpty ? "线路 \(id)" : label, id)
    }

    package static func < (lhs: Self, rhs: Self) -> Bool { (lhs.order, lhs.rawValue) < (rhs.order, rhs.rawValue) }
    package static func == (lhs: Self, rhs: Self) -> Bool { lhs.rawValue == rhs.rawValue }
    package func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }

    var nameKey: String {
        (rawValue.hasPrefix("node") ? "" : "custom_") + rawValue + "_name"
    }

}

package enum Metric: Hashable, Sendable {
    case cpu, memory, disk, download, upload
    case ping(Probe), loss(Probe)
    case extra(AdditionalReading)

    package var isPercentage: Bool {
        switch self {
        case .cpu, .memory, .disk, .loss: true
        case .extra(let reading): reading.isPercentage
        default: false
        }
    }

    package var isSpeed: Bool {
        if case .extra(let reading) = self { return reading.isRate }
        return self == .download || self == .upload
    }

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
    func flag(_ key: String) -> Bool? {
        if let value = try? decode(Bool.self, forKey: Key(key)) { return value }
        if let value = number(key) { return value == 1 }
        switch string(key) {
        case "true": return true
        case "false": return false
        default: return nil
        }
    }

    func number(_ key: String) -> Double? {
        // A literal false is a disabled probe, never a 0 ms / 0% reading.
        let field = Key(key)
        let value = (try? decode(Double.self, forKey: field)) ?? string(key).flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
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
        case net_in_speed, net_out_speed, net_rx, net_tx, net_rx_monthly, net_tx_monthly
        case processes, tcp_conn, udp_conn
        case cpu_peak, download_peak, upload_peak
    }

    private var numbers: [Field: Double] = [:]
    private var probes: [Probe: ProbeValue] = [:]
    package private(set) var diskIO: DiskIO?
    package private(set) var load: [Double]?
    package private(set) var graphics: [String]?
    package private(set) var kernel: String?
    package private(set) var region: String?

    package struct DiskIO: Equatable, Sendable {
        package let read: Double?
        package let write: Double?
        package let wait: Double?
        package let readBytes: Double?
        package let writeBytes: Double?
        package let utilization: Double?

        package var operations: Double? {
            guard let read, let write else { return nil }
            return read + write
        }
    }

    private struct ProbeValue: Equatable, Sendable {
        var ping: Double?
        var loss: Double?
    }

    init(bytes values: [Field: Double?] = [:], load: [Double]? = nil, graphics: [String]? = nil) {
        numbers = values.compactMapValues { value in
            guard let value, value.isFinite, value >= 0 else { return nil }
            return value
        }
        // The shared CF resource model stores capacity and usage in MiB.
        // Network counters and rates stay in bytes and bytes per second.
        for field in [Field.ram_total, .ram_used, .swap_total, .swap_used, .disk_total, .disk_used] {
            if let number = numbers[field] { numbers[field] = number / 1_048_576 }
        }
        if let load, load.count == 1 || load.count == 3, load.allSatisfy({ $0.isFinite && $0 >= 0 }) {
            self.load = load
        }
        self.graphics = graphics
    }

    mutating func set(_ probe: Probe, ping: Double?, loss: Double?) {
        probes[probe] = ProbeValue(ping: ping.flatMap { $0 >= 0 && $0.isFinite ? $0 : nil },
                                   loss: loss.flatMap { (0...100).contains($0) ? $0 : nil })
    }

    mutating func replaceProbes(_ readings: [Probe: ProbeHistory.Reading]) {
        probes.removeAll(keepingCapacity: true)
        for (probe, reading) in readings { set(probe, ping: reading.ping, loss: reading.loss) }
    }

    func withLatestProbes(from live: Self) -> Self {
        guard !live.probes.isEmpty else { return self }
        var current = self
        current.probes = live.probes
        return current
    }

    mutating func useCapacities(from current: Self) {
        // Komari can use zero for missing totals in its historical records.
        for field in [Field.ram_total, .swap_total, .disk_total] where (self[field] ?? 0) == 0 {
            if let capacity = current[field], capacity > 0 { numbers[field] = capacity }
        }
    }

    package init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        for field in Field.allCases {
            numbers[field] = fields.number(field.rawValue)
        }
        if let text = fields.string("load") ?? fields.string("load_avg") {
            let values = text.split { $0 == "," || $0.isWhitespace }.compactMap { Double($0) }
            if values.count == 3, values.allSatisfy({ $0.isFinite && $0 >= 0 }) { load = values }
        }
        graphics = GraphicsInfo.read(fields)
        kernel = fields.string("kernel_version")
        region = fields.string("region")?.uppercased()
        let disk = try? fields.nestedContainer(keyedBy: Key.self, forKey: Key("disk"))
        func io(_ name: String) -> Double? {
            if let disk { return disk.number(name) }
            return fields.number("disk_" + name)
        }
        let read = io("read_iops"), write = io("write_iops"), wait = io("await_ms")
        let input = io("read_bps"), output = io("write_bps"), busy = io("util")
        if [read, write, wait, input, output, busy].contains(where: { $0 != nil }) {
            diskIO = DiskIO(read: read, write: write, wait: wait,
                            readBytes: input, writeBytes: output, utilization: busy)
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
        if let load = new.load { self.load = load }
        if let graphics = new.graphics { self.graphics = graphics }
        if let kernel = new.kernel { self.kernel = kernel }
        if let region = new.region { self.region = region }
        numbers.merge(new.numbers) { _, value in value }
        probes.merge(new.probes) { _, value in value }
    }

    mutating func keepNewerReadings(from newer: Self) {
        // Socket broadcasts omit these columns. Keep the counters from
        // the newly received REST snapshot, including a monthly reset.
        var overlay = newer
        for field in [Field.net_rx_monthly, .net_tx_monthly, .cpu_cores] where self[field] != nil {
            overlay.numbers[field] = nil
        }
        merge(overlay)
    }

    package subscript(_ field: Field) -> Double? { numbers[field] }

    package var activeProbes: [Probe] {
        probes.compactMap { $0.value.ping != nil || $0.value.loss != nil ? $0.key : nil }.sorted()
    }

    package var needsAttention: Bool {
        Metric.resources.contains { $0.needsAttention(value($0)) }
            || probes.contains { Metric.loss($0.key).needsAttention($0.value.loss) }
    }

    /// Describe current readings only. A delayed route is relative to this
    /// machine's history and does not by itself change its online state.
    package func attentionSummary(elevatedRoutes: Int) -> String? {
        var notes = [String]()
        let high = [(Metric.cpu, "CPU"), (.memory, "内存"), (.disk, "磁盘")].compactMap { metric, name in
            metric.needsAttention(value(metric)) ? name : nil
        }
        if !high.isEmpty { notes.append(high.joined(separator: "、") + "偏高") }
        let drops = probes.values.compactMap(\.loss).filter { $0 > 0 }
        let full = drops.count { $0 >= 100 }
        if full > 0 { notes.append("\(full) 条线路全丢包") }
        if drops.count > full { notes.append("\(drops.count - full) 条线路丢包") }
        if elevatedRoutes > 0 { notes.append("\(elevatedRoutes) 条线路延迟升高") }
        return notes.isEmpty ? nil : notes.joined(separator: "，")
    }

    package func value(_ metric: Metric) -> Double? {
        switch metric {
        case .cpu: self[.cpu]
        case .extra(let key): reading(key)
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
