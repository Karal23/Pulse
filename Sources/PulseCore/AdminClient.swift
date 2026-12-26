import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

package enum AdminError: LocalizedError, Equatable {
    case credentials, expired, verification, invalidResponse, incomplete, conflict, usageSetup, rejected
    case input(String)

    package var errorDescription: String? {
        switch self {
        case .credentials: "管理员账号或密码有误。"
        case .expired: "登录已过期，请重新登录。"
        case .verification: "面板要求登录验证。请在连接页填写面板允许的 App 口令后重试。"
        case .invalidResponse: "未收到有效的后台响应，请检查面板地址和版本。"
        case .incomplete: "面板没有返回完整的服务器配置，无法安全地保存更改。"
        case .conflict: "服务器配置已变更。请刷新列表后重新编辑。"
        case .usageSetup: "请先在面板后台配置 Cloudflare 账号和可读取用量的令牌。"
        case .rejected: "后台未接受本次操作，请检查设置。"
        case .input(let text): text
        }
    }

    package static func message(_ error: Error) -> String {
        (error as? AdminError)?.localizedDescription ?? PanelError.message(for: error)
    }

    static func rejection(_ code: String?) -> Self {
        switch code {
        case "verificationFailed", "Turnstile verification failed": .verification
        case "invalidCredentials", "missingCredentials": .credentials
        case "cloudflareTokenRequired", "cloudflareAccountIdRequired": .usageSetup
        case "invalidPingNodeFormat": .input("请检查探测地址和端口。")
        case "invalidNetworkInterface": .input("请检查网卡名称，多张网卡用英文逗号分隔。")
        case "invalidTrafficCorrection": .input("流量校正值应在 0 到 100 万 GB 之间。")
        case "invalidAppPassword": .input("App 口令需为 16 至 32 个可见的 ASCII 字符，不能含空格。")
        case "invalidUserAgent": .input(PanelError.invalidUserAgent.localizedDescription)
        case "passwordRequired": .input("面板要求先设置独立的管理员密码。")
        case "tgBotTokenRequired", "notificationWebhookUrlRequired": .input("开启提醒前，请先在面板配置通知渠道。")
        case "dbColumnsAdded": .input("后台刚升级了数据表，请刷新后重新检查。")
        default: .rejected
        }
    }
}

// The same panel identity is used for monitoring and management. Never install
// account headers on the shared URLSession, which can serve a different origin.
package struct AdminClient: Sendable {
    private let transport: PanelClient
    private let panel: Panel

    package init?(client: PanelClient, panel: Panel) {
        guard panel.backend == .cf, panel.account != nil else { return nil }
        self.transport = client
        self.panel = panel
    }

    private struct Response: Decodable {
        let success: Bool?
        let error: String?
        let token: String?
    }

    package static func login(client: PanelClient, panel: Panel, username: String, password: String) async throws -> Panel {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard panel.backend == .cf, !name.isEmpty, !password.isEmpty else { throw AdminError.credentials }
        var request = panel.signedOut().adminRequest()
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "action": "login", "username": name, "password": password
        ])
        let (data, response) = try await client.response(for: request)
        let result = try check(data, status: response.statusCode, login: true)
        guard let token = result.token, !token.isEmpty,
              token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw AdminError.invalidResponse }
        return panel.signedIn(as: name, token: token)
    }

    private static func check(_ data: Data, status: Int, login: Bool) throws -> Response {
        if status == 401 { throw login ? AdminError.credentials : AdminError.expired }
        if status == 404 { throw PanelError.missing }
        if status == 429 || status >= 500 { throw PanelError.status(status) }
        let reply = try? JSONDecoder().decode(Response.self, from: data)
        if status == 403, reply?.error == nil { throw PanelError.forbidden }
        if let code = reply?.error { throw AdminError.rejection(code) }
        guard status == 200, let reply, reply.success == true else { throw AdminError.invalidResponse }
        return reply
    }

    @discardableResult
    func send(_ action: String, fields: [String: Any] = [:]) async throws -> Data {
        try Task.checkCancellation()
        var request = panel.adminRequest()
        guard request.value(forHTTPHeaderField: "Authorization") != nil else { throw AdminError.expired }
        request.setValue(nil, forHTTPHeaderField: "X-App-Password")
        var body = fields
        body["action"] = action
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await transport.response(for: request)
        _ = try Self.check(data, status: response.statusCode, login: false)
        return data
    }

    package func logout() async throws {
        try await send("logout")
    }

    package func servers(refresh: Bool = false) async throws -> [AdminServer] {
        struct List: Decodable { let servers: [AdminServer] }
        let data = try await send("list", fields: ["refresh": refresh])
        guard let list = try? JSONDecoder().decode(List.self, from: data),
              Set(list.servers.map(\.id)).count == list.servers.count else { throw AdminError.invalidResponse }
        return list.servers
    }

    package func add(_ draft: ServerConfiguration) async throws -> String {
        struct Added: Decodable { let id: String }
        try draft.validateIdentity()
        let data = try await send("add", fields: draft.identity)
        guard let added = try? JSONDecoder().decode(Added.self, from: data), !added.id.isEmpty else {
            throw AdminError.invalidResponse
        }
        return added.id
    }

    package func save(_ draft: ServerConfiguration, replacing original: AdminServer) async throws {
        guard original.canEdit else { throw AdminError.incomplete }
        try draft.validate()
        guard draft != original.configuration else { return }
        // CFSM edit replaces all fields. Check for edits made in another client
        // before sending the complete configuration, including disabled probes.
        let list = try await servers(refresh: true)
        guard let current = list.first(where: { $0.id == original.id }), current.canEdit,
              current.configuration == original.configuration else { throw AdminError.conflict }
        try Task.checkCancellation()
        var fields = draft.payload
        fields["id"] = original.id
        try await send("edit", fields: fields)
    }

    package func remove(id: String) async throws {
        try await send("delete", fields: ["id": id])
    }

    package func reorder(_ ids: [String]) async throws {
        guard !ids.isEmpty, Set(ids).count == ids.count else { throw AdminError.conflict }
        try await send("save_order", fields: ["orders": ids])
    }

    package func usage() async throws -> CloudUsage {
        struct Meter: Decodable { let usage: CloudUsage }
        let data = try await send("d1_usage")
        guard let response = try? JSONDecoder().decode(Meter.self, from: data) else { throw AdminError.invalidResponse }
        return response.usage
    }
}

package struct CloudUsage: Decodable, Sendable {
    package struct Day: Decodable, Sendable {
        package let workersRequests: Double
        package let rowsRead: Double
        package let rowsWritten: Double
        package let durableObjectsRequests: Double?
        package let durableObjectsDuration: Double?
    }
    package let today: Day
    package let yesterday: Day

    // Reference lines for the same account-level usage view on both platforms.
    package struct Meter: Sendable, Identifiable {
        package let id: String
        package let title: String
        package let today: Double
        package let yesterday: Double?
        package let limit: Double
        package let unit: String
    }

    package var meters: [Meter] {
        var items = [Meter]()
        func append(_ id: String, _ title: String, _ current: Double?, _ previous: Double?,
                    _ limit: Double, _ unit: String = "") {
            guard let current else { return }
            items.append(Meter(id: id, title: title, today: current, yesterday: previous, limit: limit, unit: unit))
        }
        append("workersMeter", "Workers 请求", today.workersRequests, yesterday.workersRequests, 100_000)
        append("readsMeter", "D1 读取行数", today.rowsRead, yesterday.rowsRead, 5_000_000)
        append("writesMeter", "D1 写入行数", today.rowsWritten, yesterday.rowsWritten, 100_000)
        append("doRequestsMeter", "Durable Objects 请求估算", today.durableObjectsRequests, yesterday.durableObjectsRequests, 100_000)
        append("doDurationMeter", "Durable Objects 时长", today.durableObjectsDuration, yesterday.durableObjectsDuration, 13_000, " GB·s")
        return items
    }
}
