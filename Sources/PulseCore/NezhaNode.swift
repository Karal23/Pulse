import Foundation

package struct TemperatureSensor: Decodable, Equatable, Sendable {
    package let name: String
    package let temperature: Double

    private enum CodingKeys: String, CodingKey {
        case name = "Name", temperature = "Temperature"
    }
}

// V0 streams use Go field names. V0 details have lower-case outer keys
// but the same Host/State payload. The V1 fields omit numeric zeroes.
struct NezhaNode: Decodable {
    let id: UInt64
    let position: Int
    private let name: String
    private let tag: String?
    private let hidden: Bool?
    private let lastActive: Date?
    private let country: String?
    private let platform: String?
    private let arch: String?
    private let cpu: String?
    private let virtualization: String?
    private let version: String?
    private let uptime: Double?
    private let devices: [GPUDevice]?
    private let sensors: [TemperatureSensor]?
    private let metrics: Measurements
    private let note: Note?
    private let description: String?

    init(from decoder: Decoder) throws {
        let f = try decoder.container(keyedBy: Key.self)
        let legacy = f.contains(Key("ID"))
        let v1 = !legacy && !f.contains(Key("status"))
        id = try f.decode(UInt64.self, forKey: Key(legacy ? "ID" : "id"))
        guard id > 0 else { throw PanelError.invalidData }
        name = f.string(legacy ? "Name" : "name") ?? String(id)
        position = (try? f.decode(Int.self, forKey: Key(legacy ? "DisplayIndex" : "display_index"))) ?? 0
        tag = f.string(legacy ? "Tag" : "tag")
        hidden = f.flag(legacy ? "HideForGuest" : "hide_for_guest")
        lastActive = legacy ? f.isoDate("LastActive") : f.isoDate("last_active") ?? f.date("last_active")
        let h = try f.nestedContainer(keyedBy: Key.self, forKey: Key(legacy ? "Host" : "host"))
        let s = try f.nestedContainer(keyedBy: Key.self, forKey: Key(legacy ? "State" : v1 ? "state" : "status"))
        let geo = try? f.nestedContainer(keyedBy: Key.self, forKey: Key("geoip"))
        let raw = f.string("public_note")?.trimmingCharacters(in: .whitespacesAndNewlines)
        note = raw.flatMap { try? JSONDecoder().decode(Note.self, from: Data($0.utf8)) }
        description = raw.flatMap { $0.hasPrefix("{") || $0.hasPrefix("[") ? nil : $0.nonEmpty }
        country = note?.countryCode?.nonEmpty ?? f.string("country_code") ?? geo?.string("country_code") ?? h.string("CountryCode")
        let os = h.string(v1 ? "platform" : "Platform")
        let release = h.string(v1 ? "platform_version" : "PlatformVersion")
        platform = [os, release].compactMap { $0 }.joined(separator: " ").nonEmpty
        arch = h.string(v1 ? "arch" : "Arch")
        virtualization = h.string(v1 ? "virtualization" : "Virtualization")
        version = h.string(v1 ? "version" : "Version")
        let cpus = (try? h.decode([String].self, forKey: Key(v1 ? "cpu" : "CPU"))) ?? []
        let chips = cpus.map(Self.processor)
        let counts = chips.compactMap(\.count)
        let cores = counts.count == cpus.count && !counts.isEmpty ? counts.reduce(0, +) : nil
        cpu = chips.map(\.name).joined(separator: " · ").nonEmpty
        let gpu = (try? h.decode([String].self, forKey: Key(v1 ? "gpu" : "GPU"))) ?? []
        let usage = (try? s.decode([Double].self, forKey: Key("gpu"))) ?? s.number("GPU").map { [$0] } ?? []
        devices = gpu.isEmpty ? nil : gpu.enumerated().map { index, model in
            GPUDevice(name: model, utilization: usage.indices.contains(index) ? usage[index] : nil)
        }
        let temperatures = try? s.decode([TemperatureSensor].self, forKey: Key(v1 ? "temperatures" : "Temperatures"))
        sensors = temperatures?.filter { !$0.name.isEmpty && $0.temperature != 0 }
        let boot = h.date(v1 ? "boot_time" : "BootTime")
        let updated = lastActive
        uptime = s.number(v1 ? "uptime" : "Uptime").flatMap { $0 > 0 ? $0 : nil } ??
            boot.flatMap { start in updated?.timeIntervalSince(start) }
        let active = lastActive != nil
        func value(_ key: String, _ modern: String) -> Double? {
            guard active else { return nil }
            return v1 ? s.number(modern) ?? 0 : s.number(key)
        }
        let loads = [value("Load1", "load_1"), value("Load5", "load_5"), value("Load15", "load_15")].compactMap { $0 }
        metrics = Measurements(bytes: [
            .cpu: value("CPU", "cpu"), .cpu_cores: cores,
            .ram_total: h.number(v1 ? "mem_total" : "MemTotal"), .ram_used: value("MemUsed", "mem_used"),
            .disk_total: h.number(v1 ? "disk_total" : "DiskTotal"), .disk_used: value("DiskUsed", "disk_used"),
            .swap_total: h.number(v1 ? "swap_total" : "SwapTotal"), .swap_used: value("SwapUsed", "swap_used"),
            .net_in_speed: value("NetInSpeed", "net_in_speed"), .net_out_speed: value("NetOutSpeed", "net_out_speed"),
            .net_rx: value("NetInTransfer", "net_in_transfer"), .net_tx: value("NetOutTransfer", "net_out_transfer"),
            .tcp_conn: value("TcpConnCount", "tcp_conn_count"), .udp_conn: value("UdpConnCount", "udp_conn_count"),
            .processes: value("ProcessCount", "process_count")
        ], load: loads.count == 3 ? loads : nil)
    }

    private static func processor(_ text: String) -> (name: String, count: Double?) {
        // Only interpret the agent's explicit core suffix. Clock rates and
        // arbitrary digits inside a processor model aren't core counts.
        let parts = text.split(separator: " ")
        guard parts.count >= 3, ["core", "cores"].contains(parts.last?.lowercased()) else { return (text, nil) }
        let suffix = ["virtual", "physical"].contains(parts[parts.count - 2].lowercased()) ? 3 : 2
        guard parts.count > suffix, let count = Int(parts[parts.count - suffix]), count > 0 else { return (text, nil) }
        return (parts.dropLast(suffix).joined(separator: " "), Double(count))
    }

    func server(at date: Date) -> Server {
        // Match the server-side offline watchdog. "online" in the stream
        // envelope counts viewers, not machines.
        let online = lastActive.map { date.timeIntervalSince($0) < 600 } ?? false
        return Server(backend: .nezha, id: String(id), name: name, group: tag, region: country, os: platform,
                      arch: arch, cpu: cpu, version: version, kernel: nil, tags: nil,
                      virtualization: virtualization, publicNote: description, hidden: hidden,
                      plan: note?.billingDataMod?.plan(at: date) ?? ServicePlan(expiry: nil, price: nil, currency: nil,
                            cycle: nil, limit: nil, method: .total),
                      metrics: metrics, online: online, lastUpdated: lastActive, uptime: uptime, historyDays: 1,
                      devices: devices, sensors: sensors)
    }

    private struct Note: Decodable {
        let countryCode: String?
        let billingDataMod: Billing?
    }

    private struct Billing: Decodable {
        let expiry: Date?
        let cycle: String?
        let price: Double?
        let currency: String?
        let renews: Bool?

        init(from decoder: Decoder) throws {
            let f = try decoder.container(keyedBy: Key.self)
            expiry = f.isoDate("endDate") ?? f.string("endDate").flatMap { ServicePlan.parse(String($0.prefix(10))) }
            cycle = f.string("cycle")?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            renews = f.string("autoRenewal").map { $0 == "1" || $0.lowercased() == "true" } ?? f.flag("autoRenewal")
            let text = f.string("amount")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let unit = text.prefix { $0.isLetter || $0.unicodeScalars.first?.properties.generalCategory == .currencySymbol }
            currency = String(unit).nonEmpty
            price = f.number("amount") ?? Double(text.dropFirst(unit.count).trimmingCharacters(in: .whitespaces))
        }

        func plan(at date: Date) -> ServicePlan {
            let term: (months: Int, label: String?) = switch cycle {
            case "月", "mo", "month", "monthly", "m": (1, "month")
            case "季", "季度", "quarterly", "q": (3, "quarter")
            case "半", "半年", "half", "semi-annually", "h": (6, "half_year")
            case "年", "yr", "year", "annually", "y": (12, "year")
            case "两年", "2 years", "2-year", "biennially": (24, "two_years")
            case "三年", "3 years", "3-year", "triennially": (36, "three_years")
            case "五年", "5 years", "5-year": (60, "five_years")
            default: (0, cycle)
            }
            var end = ["永续", "永久", "lifetime"].contains(cycle) ? nil : expiry
            let calendar = ServicePlan.calendar
            if renews == true, term.months > 0 {
                // Match Nezha's successive Go AddDate calls, including the
                // 2400-cycle bound. Jan 31 + one month rolls into March.
                let today = calendar.startOfDay(for: date)
                for _ in 0..<2400 {
                    guard let current = end, current < today else { break }
                    var parts = calendar.dateComponents([.year, .month, .day], from: current)
                    guard let month = parts.month else { break }
                    parts.month = month + term.months
                    end = calendar.date(from: parts)
                }
            }
            return ServicePlan(expiry: end, price: price, currency: currency, cycle: term.label,
                               renews: renews, limit: nil, method: .total)
        }
    }
}
