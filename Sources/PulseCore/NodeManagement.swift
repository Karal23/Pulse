import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

package struct NodeSettings: Equatable, Sendable {
    package var name: String
    package var group: String
    package var note: String
    package var hidden: Bool
    package var limit: String
    package var method: TrafficMethod
    package var expiry: Date?
    package var resetDay: Int
    package var price: String
    package var currency: String
    package var renews: Bool
    package let base: Int
    private let expiryInstant: Date?

    package init(_ server: Server) {
        name = server.name
        group = server.group ?? ""
        note = server.publicNote ?? ""
        hidden = server.isHidden ?? false
        base = server.plan.trafficBase
        let unit = Double(base * base * base)
        let lite = server.plan.lite
        let quota = lite == nil ? server.plan.limit : lite?.baseLimit
        limit = quota.map { ($0 / unit).formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
            .grouping(.never).precision(.fractionLength(0...8))) } ?? ""
        method = lite?.baseMethod ?? server.plan.method
        expiryInstant = lite?.expires
        expiry = server.plan.configuredExpiry
        resetDay = server.plan.resetDay ?? (lite == nil ? 1 : 0)
        price = server.plan.price ?? ""
        currency = server.plan.currency ?? ""
        renews = server.plan.renews ?? false
    }

    private static func amount(_ text: String) throws -> Double {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.isEmpty { return 0 }
        guard let value = Double(input), value.isFinite, value >= 0 else {
            throw AdminError.input("请填写非负数，小数用点分隔。")
        }
        return value
    }

    static func validName(_ input: String, backend: PanelKind) throws -> String {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let maximum = backend == .monitor ? 64 : 100
        guard !text.isEmpty, text.unicodeScalars.count <= maximum else {
            throw AdminError.input("请填写 1 至 \(maximum) 个字的服务器名称。")
        }
        return text
    }

    // Both APIs accept partial edits. Send only fields the operator changed
    // and never echo a snapshot's private data or rounded display values.
    func patch(from original: NodeSettings, backend: PanelKind) throws -> [String: Any] {
        let hub = backend == .monitor
        var fields: [String: Any] = [:]
        if name != original.name { fields["name"] = try Self.validName(name, backend: backend) }
        if group != original.group {
            guard group.unicodeScalars.count <= (hub ? 13 : 100) else { throw AdminError.input("分组名称过长。") }
            fields["group"] = group.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if note != original.note {
            if hub && note.unicodeScalars.count > 100 { throw AdminError.input("公开备注最多 100 个字。") }
            fields["public_remark"] = note
        }
        if hidden != original.hidden { fields[hub ? "public" : "hidden"] = hub ? !hidden : hidden }
        if method != original.method {
            if hub && method == .min { throw AdminError.rejected }
            let rule = switch method {
            case .dl: "down"
            case .ul: "up"
            case .max: "max"
            case .min: "min"
            case .total: "sum"
            }
            fields[hub ? "traffic_mode" : "traffic_limit_type"] = rule
        }
        if limit != original.limit {
            let bytes = try Self.amount(limit) * Double(original.base * original.base * original.base)
            guard let exact = Int64(exactly: bytes.rounded()) else { throw AdminError.input("流量限额过大。") }
            fields["traffic_limit"] = exact
        }
        if (hub || backend == .lite) && resetDay != original.resetDay {
            guard ((hub ? 1 : 0)...31).contains(resetDay) else { throw AdminError.rejected }
            fields["traffic_reset_day"] = resetDay
        }
        if !hub && renews != original.renews { fields["auto_renewal"] = renews }
        if price != original.price { fields["price"] = try Self.amount(price) }
        if currency != original.currency {
            let unit = currency.trimmingCharacters(in: .whitespacesAndNewlines)
            if hub && (unit.utf8.count != 3 || !unit.allSatisfy({ $0.isASCII && $0.isLetter })) {
                throw AdminError.input("货币请填写三位代码，如 CNY 或 USD。")
            }
            fields["currency"] = hub ? unit.uppercased() : unit
        }
        if expiry != original.expiry {
            let key = hub ? "expires_at" : "expired_at"
            if let expiry {
                let calendar = ServicePlan.calendar
                if hub {
                    let parts = calendar.dateComponents([.year, .month, .day], from: expiry)
                    fields[key] = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
                } else if backend == .lite, let instant = original.expiryInstant {
                    let offset = instant.timeIntervalSince(calendar.startOfDay(for: instant))
                    fields[key] = calendar.startOfDay(for: expiry).addingTimeInterval(offset).ISO8601Format()
                } else {
                    fields[key] = calendar.startOfDay(for: expiry).ISO8601Format()
                }
            } else { fields[key] = NSNull() }
        }
        return fields
    }
}

package struct PanelSite: Equatable, Sendable {
    package var name: String
    package var isPublic: Bool
}

package struct NodeManager: Sendable {
    let panel: Panel
    let client: PanelClient
    var hub: Bool { panel.backend == .monitor }

    package init?(client: PanelClient, panel: Panel) {
        guard panel.backend.usesKomariRPC || panel.backend == .monitor,
              let account = panel.account, !account.usesAPIKey else { return nil }
        self.client = client
        self.panel = panel
    }

    private func path(_ id: String) throws -> String {
        if hub {
            guard let n = Int(id), n > 0, String(n) == id else { throw AdminError.invalidResponse }
            return "nodes/" + id
        }
        guard !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
            || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { throw AdminError.invalidResponse }
        return "admin/client/" + id
    }

    // Sensitive operations are never retried automatically. A 2FA challenge
    // is surfaced to the user, and the one-time code only lives in this request.
    @discardableResult
    func send(_ endpoint: String, method: String, body: Data?, code: String = "") async throws -> Data {
        var request = panel.request(endpoint)
        guard request.value(forHTTPHeaderField: "Cookie") != nil else { throw AdminError.expired }
        request.httpMethod = method
        if hub {
            request.setValue(panel.origin, forHTTPHeaderField: "Origin")
        } else if !code.isEmpty {
            guard code.allSatisfy({ $0.isASCII && ($0.isNumber || $0.isLetter || $0 == "-") }) else {
                throw AdminError.input("请检查两步验证码。")
            }
            request.setValue(code, forHTTPHeaderField: "X-2FA-Code")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        try Task.checkCancellation()
        let (data, http) = try await client.response(for: request)
        struct Reply: Decodable { let ok: Bool?; let status: String?; let message: String?; let id: Int? }
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        if reply?.message?.localizedCaseInsensitiveContains("2fa") == true {
            throw AdminError.input("操作需要有效的两步验证码。")
        }
        switch http.statusCode {
        case 200, 201:
            if hub {
                guard reply?.ok == true || (endpoint == "nodes" && reply?.id != nil) else { throw AdminError.invalidResponse }
            } else if reply?.status != "success" { throw AdminError.invalidResponse }
            return data
        case 401: throw AdminError.expired
        case 403: throw AdminError.input("面板拒绝了本次操作，请检查账号权限和站点设置。")
        case 404: throw AdminError.conflict
        case 429, 500...599: throw PanelError.status(http.statusCode)
        default: throw AdminError.rejected
        }
    }

    package func add(name: String, code: String = "") async throws {
        let value = try NodeSettings.validName(name, backend: panel.backend)
        try await send(hub ? "nodes" : "admin/client/add", method: "POST",
                       body: JSONEncoder().encode(["name": value]), code: code)
    }

    // Lite rewrites traffic_limit and traffic_limit_type in common:getNodes.
    // Read the configured quota only when an account opens this node's editor.
    package func configuration(for server: Server) async throws -> Server {
        guard server.backend == panel.backend, server.source == nil else { throw AdminError.conflict }
        guard panel.backend == .lite else { return server }
        let record: LiteConfiguration = try await client.fetch(panel.request(path(server.id)))
        guard record.server.id == server.id else { throw AdminError.conflict }
        return record.server
    }

    package func save(_ settings: NodeSettings, replacing server: Server, code: String = "") async throws {
        guard server.backend == panel.backend, server.source == nil else { throw AdminError.conflict }
        if panel.backend == .lite && server.plan.lite?.configured != true { throw AdminError.incomplete }
        let fields = try settings.patch(from: NodeSettings(server), backend: panel.backend)
        if fields.isEmpty { return }
        try await send(path(server.id) + (hub ? "" : "/edit"), method: hub ? "PUT" : "POST",
                       body: JSONSerialization.data(withJSONObject: fields), code: code)
    }

    package func remove(_ server: Server, code: String = "") async throws {
        guard server.backend == panel.backend, server.source == nil else { throw AdminError.conflict }
        try await send(path(server.id) + (hub ? "" : "/remove"), method: hub ? "DELETE" : "POST",
                       body: hub ? nil : Data("{}".utf8), code: code)
    }

    package func site() async throws -> PanelSite {
        if hub {
            struct Info: Decodable { let site_name: String; let public_page: Bool; let authed: Bool }
            let info: Info = try await client.fetch(panel.request("me"))
            guard info.authed else { throw AdminError.expired }
            return PanelSite(name: info.site_name, isPublic: info.public_page)
        }
        struct PublicInfo: Decodable {
            struct Info: Decodable { let sitename: String; let private_site: Bool }
            let data: Info
        }
        let info: PublicInfo = try await client.fetch(panel.request("public"))
        return PanelSite(name: info.data.sitename, isPublic: !info.data.private_site)
    }

    package func save(_ site: PanelSite, replacing previous: PanelSite, code: String = "") async throws {
        guard site != previous else { return }
        var fields: [String: Any] = [:]
        if site.name != previous.name {
            let name = site.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 100 else { throw AdminError.input("请填写站点名称，最多 100 个字。") }
            fields[hub ? "site_name" : "sitename"] = name
        }
        if site.isPublic != previous.isPublic {
            if hub { fields["public_page"] = site.isPublic ? "on" : "off" }
            else { fields["private_site"] = !site.isPublic }
        }
        try await send(hub ? "settings" : "admin/settings/", method: hub ? "PUT" : "POST",
                       body: JSONSerialization.data(withJSONObject: fields), code: code)
    }
}
