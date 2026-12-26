import Foundation

// These samples come from the same report as CPU and network activity.
package enum AdditionalReading: String, CaseIterable, Sendable {
    case load1, load5, load15, swap, processes, tcp, udp
    case readBytes, writeBytes, reads, writes, wait, utilization

    package var isRate: Bool { self == .readBytes || self == .writeBytes }
    package var isPercentage: Bool { self == .swap || self == .utilization }
    package var unit: String {
        switch self {
        case .reads, .writes: " 次/秒"
        case .wait: " ms"
        case .swap, .utilization: "%"
        default: ""
        }
    }
}

extension Measurements {
    package func reading(_ reading: AdditionalReading) -> Double? {
        switch reading {
        case .load1: return load?.first
        case .load5: return load?.dropFirst().first
        case .load15: return load?.dropFirst(2).first
        case .swap:
            guard let used = self[.swap_used], let total = self[.swap_total], total > 0 else { return nil }
            return used / total * 100
        case .processes: return self[.processes]
        case .tcp: return self[.tcp_conn]
        case .udp: return self[.udp_conn]
        case .readBytes: return diskIO?.readBytes
        case .writeBytes: return diskIO?.writeBytes
        case .reads: return diskIO?.read
        case .writes: return diskIO?.write
        case .wait: return diskIO?.wait
        case .utilization: return diskIO?.utilization
        }
    }
}

// The service stores GPU arrays as JSON text in history and can pass
// them directly in live samples. The fields inside depend on the agent.
struct GraphicsInfo: Decodable {
    let description: String

    init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            description = name
            return
        }
        let data = try decoder.container(keyedBy: Key.self)
        let labels = ["name": "型号", "temperature": "温度", "utilization": "使用率",
                      "memory_used": "已用显存", "memory_total": "总显存", "power": "功耗"]
        description = data.allKeys.map(\.stringValue).sorted().compactMap { key in
            let text = data.string(key) ?? data.number(key).map { $0.formatted(.number.grouping(.never)) }
            return text.map { (labels[key] ?? key) + " " + $0 }
        }.joined(separator: " · ")
    }

    static func read(_ fields: KeyedDecodingContainer<Key>) -> [String]? {
        let key = Key("gpu_info")
        guard fields.contains(key) else { return nil }
        var devices = try? fields.decode([Self].self, forKey: key)
        if let text = fields.string("gpu_info") {
            let data = Data(text.utf8)
            devices = try? JSONDecoder().decode([Self].self, from: data)
            if devices == nil, text != "null" { return [text] }
        }
        return devices?.map(\.description).filter { !$0.isEmpty } ?? []
    }
}
