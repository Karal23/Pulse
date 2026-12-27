import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The legacy and V1 routes coexist on Nezha Zero. V1 is an optional
// compatibility API, independent of whether a panel requires authentication.
enum Nezha {
    private struct Envelope<Value: Decodable>: Decodable {
        let value: Value?

        init(from decoder: Decoder) throws {
            let f = try decoder.container(keyedBy: Key.self)
            if let code = try? f.decode(Int.self, forKey: Key("code")) {
                if code == 401 || code == 403 { throw PanelError.access }
                guard code == 0 else { throw PanelError.invalidData }
                value = try f.decodeIfPresent(Value.self, forKey: Key("result"))
            } else {
                guard f.flag("success") == true else { throw PanelError.invalidData }
                value = try f.decodeIfPresent(Value.self, forKey: Key("data"))
            }
        }
    }

    static func matches(_ data: Data) -> Bool {
        struct Required: Decodable { let code: Int; let message: String }
        guard let response = try? JSONDecoder().decode(Required.self, from: data) else { return false }
        return response.code == 403 && response.message == "访问此接口需要认证"
    }

    private struct Group: Decodable {
        struct Label: Decodable { let name: String? }
        let group: Label
        let servers: [UInt64]?
    }

    struct Rule {
        let max: Double
        let used: Double
        let cycle: TrafficCycle
    }

    private struct Service: Decodable {
        struct Cycle: Decodable {
            let max: Double
            let transfer: [String: Double]?
            let period: TrafficCycle

            init(from decoder: Decoder) throws {
                let f = try decoder.container(keyedBy: Key.self)
                max = f.number("max") ?? 0
                transfer = try f.decodeIfPresent([String: Double].self, forKey: Key("transfer"))
                period = TrafficCycle(mode: .rule, start: f.isoDate("from"), end: f.isoDate("to"), calibrated: false)
            }
        }
        let cycle_transfer_stats: [String: Cycle]?

        func rules(at date: Date) -> [String: Rule] {
            var result = [String: Rule]()
            // One machine can appear in several overlapping alerts. Count it
            // once, using the active rule with the smallest remaining margin.
            for (_, cycle) in (cycle_transfer_stats ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard cycle.max > 0, cycle.period.start.map({ $0 <= date }) ?? true,
                      cycle.period.end.map({ date < $0 }) ?? true else { continue }
                for (id, used) in cycle.transfer ?? [:] where used >= 0 {
                    if let old = result[id], old.max - old.used <= cycle.max - used { continue }
                    result[id] = Rule(max: cycle.max, used: used, cycle: cycle.period)
                }
            }
            return result
        }
    }

    static func dashboard(_ panel: Panel, client: PanelClient) async throws -> Dashboard {
        if let account = panel.account, account.expires <= .now { throw PanelError.access }
        let groups: Envelope<[Group]>?
        do { groups = try await client.fetch(panel.request("v1/server-group")) }
        catch PanelError.missing { groups = nil }

        let v1 = groups != nil
        var tags = [String: String]()
        for group in groups?.value ?? [] {
            for id in group.servers ?? [] { tags[String(id)] = group.group.name?.nonEmpty }
        }
        let nodes: [NezhaNode]
        let date: Date
        if let account = panel.account, !account.isViewer {
            // The legacy public stream cannot authenticate API tokens. A
            // guest snapshot must never overwrite a signed-in inventory.
            let endpoint = v1 ? "v1/server" : "v1/server/details"
            let response: Envelope<[NezhaNode]> = try await client.fetch(panel.request(endpoint))
            nodes = (response.value ?? []).sorted {
                $0.position == $1.position ? $0.id < $1.id : $0.position > $1.position
            }
            date = .now
        } else {
            let data = try await client.firstFrame(panel.nezhaStream(v1: v1))
            let frame = try decodeFrame(data)
            nodes = frame.servers ?? []
            date = frame.date
        }
        var rules = [String: Rule]()
        if v1 && !nodes.isEmpty {
            do {
                let service: Envelope<Service> = try await client.fetch(panel.request("v1/service"))
                rules = service.value?.rules(at: date) ?? [:]
            } catch let error as PanelError where !error.deniesAccess {
                // An unavailable optional service must not hide live machines.
            }
        }
        let servers = nodes.map { node in
            var server = node.server(at: date)
            server.configureNezha(group: tags[server.id], rule: rules[server.id])
            return server
        }
        return try Dashboard(servers: servers, nezhaV1: v1)
    }

    private struct Frame: Decodable {
        let now: Double
        let servers: [NezhaNode]?
        var date: Date { Date(timeIntervalSince1970: now / 1000) }
    }

    private static func decodeFrame(_ data: Data) throws -> Frame {
        guard let frame = try? JSONDecoder().decode(Frame.self, from: data), frame.now > 0 else {
            throw PanelError.invalidData
        }
        return frame
    }

    static func live(_ data: Data, v1: Bool) throws -> Dashboard {
        let frame = try decodeFrame(data)
        let servers = (frame.servers ?? []).map { node in
            var server = node.server(at: frame.date)
            server.configureNezha(group: nil, rule: nil)
            return server
        }
        return try Dashboard(servers: servers, nezhaV1: v1)
    }

    static func isSignedIn(_ panel: Panel, client: PanelClient) async throws -> Bool {
        do {
            if panel.account?.isViewer == true {
                let _: Envelope<[Group]> = try await client.fetch(panel.request("v1/server-group"))
            } else {
                struct Entry: Decodable { let id: UInt64 }
                let _: Envelope<[Entry]> = try await client.fetch(panel.request("v1/server/list"))
            }
            return true
        } catch PanelError.access { return false }
        catch PanelError.missing where panel.account?.isViewer == true {
            // With V1 disabled the viewer gate still runs before its 404.
            return true
        }
    }

    private struct Line: Decodable {
        let server_id: UInt64
        let monitor_id: Int
        let monitor_name: String?
        let created_at: [Int64]
        let avg_delay: [Double]
    }

    static func history(_ panel: Panel, id: String, period: Period, client: PanelClient) async throws -> HistorySeries {
        guard let server = UInt64(id), server > 0, String(server) == id, period != .week else {
            throw PanelError.historyUnavailable
        }
        // This route covers the same 24h on both versions. Timestamps are
        // already truncated to minutes, so average repeats instead of drawing
        // overlapping points. Nezha supplies no per-machine loss series.
        let response: Envelope<[Line]> = try await client.fetch(panel.request("v1/monitor/" + id))
        let now = Date.now
        let start = now.addingTimeInterval(-period.seconds)
        var readings = ProbeHistory.Buckets()
        for line in response.value ?? [] where line.server_id == server && line.monitor_id > 0 {
            guard line.created_at.count == line.avg_delay.count else { throw PanelError.invalidData }
            let probe = Probe.task(line.monitor_id, name: line.monitor_name)
            var sums: [Int64: (total: Double, count: Int)] = [:]
            for (time, delay) in zip(line.created_at, line.avg_delay) where delay > 0 {
                sums[time, default: (0, 0)].total += delay
                sums[time, default: (0, 0)].count += 1
            }
            for (time, sum) in sums {
                let date = Date(timeIntervalSince1970: Double(time) / 1000)
                guard date >= start && date <= now.addingTimeInterval(60) else { continue }
                readings[date, default: [:]][probe] = .init(ping: sum.total / Double(sum.count), loss: nil)
            }
        }
        let lines = ProbeHistory(buckets: readings, totalLoss: [:])
        var summary = Measurements()
        summary.replaceProbes(lines.latest)
        return HistorySeries(period: period, samples: lines.merging([:]), fetched: now,
                             lines: period == .hour ? lines : nil, probeSummary: summary)
    }
}
