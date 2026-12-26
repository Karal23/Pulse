import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

package struct Panel: Codable, Equatable, Sendable {
    package struct Account: Codable, Equatable, Sendable {
        package let username: String
        package let expires: Date
        let token: String
    }

    package let url: URL
    package let password: String
    package private(set) var account: Account?
    // Missing on profiles saved before 4.2. Keep the default out of the Keychain.
    package let userAgent: String?
    package static let defaultUserAgent = "Pulse/5.0"

    package init(address: String, password: String = "", userAgent: String = "") throws {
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
        self.password = secret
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
        String(url.absoluteString.dropFirst("https://".count))
    }

    package func updating(address: String, password: String, userAgent: String) throws -> Self {
        var next = try Self(address: address, password: password, userAgent: userAgent)
        if next.url == url { next.account = account }
        return next
    }

    func signedIn(as username: String, token: String) -> Self {
        var panel = self
        // CFSM sessions expire seven days after issue. The server can revoke one earlier.
        panel.account = Account(username: username, expires: Date.now.addingTimeInterval(604800), token: token)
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
        if let account, account.expires > .now {
            request.setValue("Bearer " + account.token, forHTTPHeaderField: "Authorization")
        }
        if !password.isEmpty {
            request.setValue(password, forHTTPHeaderField: "X-App-Password")
        }
        return request
    }
}

package enum PanelError: LocalizedError, Equatable {
    case address, https, invalidPassword, invalidUserAgent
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
        case .https: "请使用以 https:// 开头的安全地址。"
        case .invalidPassword: "App 口令中不能包含换行或控制字符。"
        case .invalidUserAgent: "请检查字符是否符合面板的 UA 规则，最多 100 个字符。"
        case .access: "请登录面板或核对只读 App 口令。"
        case .turnstile: "面板已开启人机验证，请核对 App 口令。"
        case .challenge: "Cloudflare 要求浏览器验证。若站点有指定的 User-Agent，请核对后重试。"
        case .forbidden: "站点拒绝了访问。请核对 App 口令和站点的访问规则。"
        case .redirect: "面板返回了重定向，请改用最终的 HTTPS 地址。"
        case .missing: "找不到接口，请检查面板地址。"
        case .invalidData: "没有收到有效的监控数据，请确认这是 CF-Server-Monitor 面板。"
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
