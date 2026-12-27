import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

package enum PanelKind: String, Codable, CaseIterable, Sendable {
    case cf, komari, monitor, lite, nezha

    package var usesKomariRPC: Bool { self == .komari || self == .lite }

    package var title: String {
        switch self {
        case .cf: "CF-Server-Monitor"
        case .komari: "Komari"
        case .lite: "Lite"
        case .monitor: "极简探针"
        case .nezha: "Nezha Zero"
        }
    }
}

package struct Panel: Codable, Equatable, Sendable {
    package struct Account: Codable, Equatable, Sendable {
        package let username: String
        package let expires: Date
        let token: String
        var apiKey: Bool?
        var viewCookie: String?
        package var usesAPIKey: Bool { apiKey == true }
        package var isViewer: Bool { viewCookie != nil }
    }

    package let url: URL
    package let password: String
    package private(set) var account: Account?
    // Missing on profiles saved before 4.2. Keep the default out of the Keychain.
    package let userAgent: String?
    package static let defaultUserAgent = "Pulse/6.0"
    // A missing kind is a CF profile saved before support for other panels.
    private let kind: PanelKind?
    package var backend: PanelKind { kind ?? .cf }
    package let nickname: String?

    package init(address: String, password: String = "", userAgent: String = "",
                 backend: PanelKind = .cf, nickname: String = "") throws {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = input.contains("://") ? input : "https://" + input
        guard var parts = URLComponents(string: text),
              let host = parts.host, !host.isEmpty, !host.contains("%"),
              !input.contains(where: \.isWhitespace), !input.contains("\\"),
              parts.user == nil, parts.password == nil, parts.query == nil,
              [nil, "", "/"].contains(parts.fragment),
              (1...65535).contains(parts.port ?? 443) else {
            throw PanelError.address
        }
        guard parts.scheme?.lowercased() == "https" else { throw PanelError.https }
        parts.scheme = "https"
        parts.host = host.lowercased()
        parts.fragment = nil
        while parts.percentEncodedPath.hasSuffix("/") {
            parts.percentEncodedPath.removeLast()
        }
        guard let url = parts.url else { throw PanelError.address }
        let secret = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard secret.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw PanelError.invalidPassword
        }
        self.url = url
        self.password = backend == .cf ? secret : ""
        self.kind = backend == .cf ? nil : backend
        let name = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        self.nickname = name.isEmpty ? nil : name
        self.userAgent = try Self.customUserAgent(userAgent)
    }

    package static func customUserAgent(_ value: String) throws -> String? {
        let agent = value.trimmingCharacters(in: .whitespacesAndNewlines)
        // Match CF-Server-Monitor's validateUserAgent, including spaces within a value.
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 _.-/,:;()+=@#*?~")
        guard agent.utf8.count <= 100, agent.unicodeScalars.allSatisfy(allowed.contains) else {
            throw PanelError.invalidUserAgent
        }
        return agent.isEmpty ? nil : agent
    }

    package var title: String {
        nickname ?? addressLabel
    }

    package var addressLabel: String { String(url.absoluteString.dropFirst("https://".count)) }

    package func message(for problem: PanelError) -> String {
        if backend == .nezha && problem == .access {
            return "请使用面板的查看密码或 API Token 登录。"
        }
        return problem.localizedDescription
    }

    var origin: String? {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.path = ""
        return components?.string
    }

    package func updating(address: String, password: String, userAgent: String,
                          backend: PanelKind? = nil, nickname: String? = nil) throws -> Self {
        var next = try Self(address: address, password: password, userAgent: userAgent,
                            backend: backend ?? self.backend, nickname: nickname ?? self.nickname ?? "")
        if next.url == url && next.backend == self.backend { next.account = account }
        return next
    }

    func signedIn(as username: String, token: String, apiKey: Bool = false, expires: Date? = nil,
                  viewCookie: String? = nil) -> Self {
        var panel = self
        let days: Double = switch backend { case .cf: 7; case .komari, .lite: 30; case .monitor: 14; case .nezha: 3 }
        let expiry = expires ?? (apiKey ? .distantFuture : Date.now.addingTimeInterval(days * 86_400))
        panel.account = Account(username: username, expires: expiry, token: token, apiKey: apiKey ? true : nil,
                                viewCookie: viewCookie)
        return panel
    }

    package func signedOut() -> Self {
        var panel = self
        panel.account = nil
        return panel
    }

    func request(_ endpoint: String, query: [URLQueryItem] = [], webSocket: Bool = false) -> URLRequest {
        makeRequest(path: "/api/" + endpoint, query: query, webSocket: webSocket)
    }

    func nezhaStream(v1: Bool) -> URLRequest {
        makeRequest(path: v1 ? "/api/v1/ws/server" : "/ws", query: [], webSocket: true)
    }

    func viewPasswordRequest() -> URLRequest {
        makeRequest(path: "/view-password", query: [], webSocket: false)
    }

    func adminRequest() -> URLRequest {
        var request = makeRequest(path: "/admin/api", query: [], webSocket: false)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private func makeRequest(path: String, query: [URLQueryItem], webSocket: Bool) -> URLRequest {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        parts.percentEncodedPath += path
        if webSocket { parts.scheme = "wss" }
        if !query.isEmpty {
            parts.queryItems = query
            // The Worker reads URLSearchParams, where an unescaped plus means a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: parts.url!, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent ?? Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        if (webSocket && backend.usesKomariRPC) || backend == .lite {
            // Lite also validates the origin of authenticated HTTP requests.
            request.setValue(origin, forHTTPHeaderField: "Origin")
        }
        if let account, account.expires > .now {
            if backend == .nezha, let name = account.viewCookie {
                request.setValue(name + "=" + account.token, forHTTPHeaderField: "Cookie")
            } else if backend == .cf || backend == .nezha || account.usesAPIKey {
                request.setValue("Bearer " + account.token, forHTTPHeaderField: "Authorization")
            } else {
                let cookie = backend.usesKomariRPC ? "session_token" : "monitor_session"
                request.setValue(cookie + "=" + account.token, forHTTPHeaderField: "Cookie")
            }
        }
        if backend == .cf && !password.isEmpty {
            request.setValue(password, forHTTPHeaderField: "X-App-Password")
        }
        return request
    }
}

package enum PanelError: LocalizedError, Equatable {
    case address, https, invalidPassword, invalidUserAgent, duplicate
    case access, forbidden, turnstile, challenge
    case redirect, missing, invalidData, historyUnavailable
    case network, timedOut, tls, storage
    case status(Int)

    package var deniesAccess: Bool {
        switch self {
        case .access, .forbidden, .turnstile, .challenge: true
        default: false
        }
    }

    package var errorDescription: String? {
        switch self {
        case .address: "请填写面板首页地址，去掉账号和查询参数。"
        case .duplicate: "这个地址已保存。请在面板列表中选择它。"
        case .https: "请使用以 https:// 开头的安全地址。"
        case .invalidPassword: "App 口令中不能包含换行或控制字符。"
        case .invalidUserAgent: "请检查字符是否符合面板的 UA 规则，最多 100 个字符。"
        case .access: "请登录面板。使用只读 App 口令时请核对口令。"
        case .turnstile: "面板已开启人机验证，请核对 App 口令。"
        case .challenge: "Cloudflare 要求浏览器验证。若站点有指定的 User-Agent，请核对后重试。"
        case .forbidden: "站点拒绝了访问。请核对 App 口令和站点的访问规则。"
        case .redirect: "面板返回了重定向，请改用最终的 HTTPS 地址。"
        case .missing: "找不到接口，请检查面板地址。"
        case .invalidData: "没有收到有效的监控数据，请核对面板类型和地址。"
        case .historyUnavailable: "面板暂时无法提供这台服务器的历史数据。"
        case .network: "无法连接面板，请检查网络和面板地址。"
        case .timedOut: "连接超时，请稍后重试。"
        case .tls: "无法建立安全连接，请检查面板证书。"
        case .storage: "无法访问本机钥匙串，请解锁设备后重试。"
        case .status(429): "请求过于频繁，请稍后再试。"
        case .status(let code): "面板返回错误（HTTP \(code)），请稍后再试。"
        }
    }

    package static func message(for error: Error) -> String {
        (error as? PanelError ?? .network).localizedDescription
    }
}
