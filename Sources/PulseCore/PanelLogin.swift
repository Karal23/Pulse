import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension PanelClient {
    package func login(_ panel: Panel, username: String, password: String, code: String = "",
                       apiKey: Bool = false, viewer: Bool = false) async throws -> Panel {
        guard !password.isEmpty else { throw AdminError.credentials }
        let signedOut = panel.signedOut()
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint: String
        let cookieName: String
        var body = ["password": password]
        switch panel.backend {
        case .nezha:
            if viewer { return try await viewNezha(signedOut, password: password) }
            if apiKey {
                let key = password.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
                    throw AdminError.input("请检查 API Token。")
                }
                let candidate = signedOut.signedIn(as: "API Token", token: key, apiKey: true)
                guard try await isSignedIn(candidate) else { throw AdminError.input("API Token 无效或已撤销。") }
                return candidate
            }
            guard !name.isEmpty else { throw AdminError.credentials }
            return try await signInNezha(signedOut, name: name, password: password)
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

    private func viewNezha(_ panel: Panel, password: String) async throws -> Panel {
        var request = panel.viewPasswordRequest()
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["Password": password])
        // Successful verification issues a short-lived cookie and a redirect.
        // NoRedirect still rejects navigation, including cross-origin targets.
        let (_, http) = try await response(for: request, acceptFound: true)
        if http.statusCode == 200 { throw AdminError.input("查看密码有误。") }
        guard http.statusCode == 302 else { throw PanelError.status(http.statusCode) }
        guard let header = http.value(forHTTPHeaderField: "Set-Cookie"),
              let cookie = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: panel.url)
                .first(where: { $0.name.hasSuffix("-vp") }),
              !cookie.value.isEmpty, cookie.value.utf8.allSatisfy({ (33...126).contains($0) && $0 != 59 }),
              cookie.name.utf8.allSatisfy({ (33...126).contains($0) && $0 != 59 && $0 != 61 })
        else { throw AdminError.invalidResponse }
        let expiry = min(cookie.expiresDate ?? .distantFuture, Date.now.addingTimeInterval(86_400))
        guard expiry > .now else { throw AdminError.expired }
        return panel.signedIn(as: "查看密码", token: cookie.value, expires: expiry, viewCookie: cookie.name)
    }

    private func signInNezha(_ panel: Panel, name: String, password: String) async throws -> Panel {
        var request = panel.request("v1/login")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["username": name, "password": password])
        let (data, http) = try await response(for: request)
        switch http.statusCode {
        case 400, 401: throw AdminError.credentials
        case 403: throw AdminError.input("面板暂不允许密码登录，请使用 API Token。")
        case 404: throw AdminError.input("面板未开启 V1 兼容接口，请使用 API Token。")
        case 200: break
        default: throw PanelError.status(http.statusCode)
        }
        struct Result: Decodable {
            struct Login: Decodable { let token, expire: String }
            let success: Bool?
            let data: Login?
            let code: Int?
        }
        let result = try? JSONDecoder().decode(Result.self, from: data)
        if result?.code == 403 { throw AdminError.input("面板已设置查看密码，请用查看密码或 API Token。") }
        guard result?.success == true, let login = result?.data,
              !login.token.isEmpty, login.token.utf8.allSatisfy({ (33...126).contains($0) }),
              let expiry = try? Date(login.expire, strategy: .iso8601), expiry > .now else { throw AdminError.invalidResponse }
        return panel.signedIn(as: name, token: login.token, expires: expiry)
    }

    package func logout(_ panel: Panel) async throws {
        guard let account = panel.account, !account.usesAPIKey else { return }
        switch panel.backend {
        case .nezha: return // No logout endpoint for compatibility sessions.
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
