import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension PanelClient {
    package func login(_ panel: Panel, username: String, password: String, code: String = "",
                       apiKey: Bool = false) async throws -> Panel {
        guard !password.isEmpty else { throw AdminError.credentials }
        let signedOut = panel.signedOut()
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint: String
        let cookieName: String
        var body = ["password": password]
        switch panel.backend {
        case .cf:
            return try await AdminClient.login(client: self, panel: signedOut, username: name, password: password)
        case .komari, .lite:
            if apiKey {
                let key = password.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
                    throw AdminError.input("请检查 API Key。")
                }
                let candidate = signedOut.signedIn(as: "API Key", token: key, apiKey: true)
                guard try await isSignedIn(candidate) else { throw AdminError.input("API Key 无效或已过期。") }
                return candidate
            }
            guard !name.isEmpty else { throw AdminError.credentials }
            endpoint = "login"
            cookieName = "session_token"
            body["username"] = name
            if !code.isEmpty { body["2fa_code"] = code.trimmingCharacters(in: .whitespacesAndNewlines) }
        case .monitor:
            endpoint = "auth/login"
            cookieName = "monitor_session"
        }

        var request = signedOut.request(endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, http) = try await response(for: request)
        if http.statusCode == 401 {
            struct Issue: Decodable { let requires_2fa: Bool?; let message: String? }
            let issue = try? JSONDecoder().decode(Issue.self, from: data)
            if panel.backend == .lite, issue?.message?.localizedCaseInsensitiveContains("2fa") == true {
                throw AdminError.input("请输入两步验证码。")
            }
            if issue?.requires_2fa == true {
                throw AdminError.input("请输入两步验证码或恢复码。")
            }
            if panel.backend == .monitor { throw AdminError.input("应急密码有误。") }
            if !code.isEmpty { throw AdminError.input("请核对账号、密码与两步验证码。") }
            throw AdminError.credentials
        }
        if http.statusCode == 403 { throw AdminError.input("面板未开放密码登录。") }
        guard http.statusCode == 200 else { throw PanelError.status(http.statusCode) }
        guard let header = http.value(forHTTPHeaderField: "Set-Cookie"),
              let cookie = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: panel.url)
                .first(where: { $0.name == cookieName }),
              !cookie.value.isEmpty, cookie.value.utf8.allSatisfy({ (33...126).contains($0) && $0 != 59 }),
              cookie.expiresDate.map({ $0 > .now }) ?? true else { throw AdminError.invalidResponse }
        return signedOut.signedIn(as: panel.backend == .monitor ? "管理员" : name,
                                  token: cookie.value, expires: cookie.expiresDate)
    }

    package func logout(_ panel: Panel) async throws {
        guard let account = panel.account, !account.usesAPIKey else { return }
        switch panel.backend {
        case .cf: try await AdminClient(client: self, panel: panel)?.logout()
        case .komari, .lite:
            // Komari clears the cookie and redirects to its home page. Never follow it.
            do { _ = try await response(for: panel.request("logout")) }
            catch PanelError.redirect { return }
        case .monitor:
            var request = panel.request("auth/logout")
            request.httpMethod = "POST"
            _ = try await response(for: request)
        }
    }
}
