#if os(iOS)
import SwiftUI
import PulseCore

struct LoginView: View {
    let panel: Panel
    var replacing: URL?
    @Environment(Monitor.self) private var monitor
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var password = ""
    @State private var code = ""
    private enum Method { case account, token, viewer }
    @State private var method: Method?
    private var selected: Method { method ?? (panel.backend == .nezha ? .token : .account) }
    private var apiKey: Bool { selected == .token }
    private var viewer: Bool { selected == .viewer }
    @State private var submitting = false
    @State private var issue: String?
    private enum Field { case name, password, code }
    @FocusState private var focus: Field?

    private var needsAccount: Bool { panel.backend != .monitor && selected == .account }

    private var passwordTitle: String {
        if viewer { return "查看密码" }
        if apiKey { return panel.backend == .nezha ? "API Token" : "API Key" }
        return panel.backend == .monitor ? "应急密码" : "管理员密码"
    }

    private var ready: Bool {
        (!needsAccount || !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) && !password.isEmpty && !submitting
    }

    private var hint: String {
        switch panel.backend {
        case .cf: "登录后可查看隐藏服务器、7 天历史并管理面板。"
        case .lite: apiKey ? "使用系统 API Key 读取监控数据。管理节点请用账号登录。" : "如已开启两步验证，请输入动态验证码。"
        case .komari: apiKey ? "使用系统 API Key 读取监控数据。管理节点请用账号登录。" : "如已开启两步验证，可输入验证码或恢复码。"
        case .monitor: "使用极简探针的应急密码登录。密码只用于换取本机会话。"
        case .nezha:
            switch selected {
            case .token: "使用面板签发的 API Token 只读访问。"
            case .viewer: "使用面板前台的查看密码。验证通过后只保留会话。"
            case .account: "需开启 V1 兼容接口并允许密码登录。已启用两步验证时请用 API Token。"
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if panel.backend.usesKomariRPC || panel.backend == .nezha {
                    Picker("登录方式", selection: Binding(get: { selected }, set: { method = $0 })) {
                        if panel.backend == .nezha {
                            Text("API Token").tag(Method.token)
                            Text("查看密码").tag(Method.viewer)
                        }
                        Text("账号密码").tag(Method.account)
                        if panel.backend.usesKomariRPC { Text("API Key").tag(Method.token) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .disabled(submitting)
                    .onChange(of: selected) {
                        password = ""
                        code = ""
                        issue = nil
                        focus = needsAccount ? .name : .password
                    }
                }
                Section {
                    if needsAccount {
                        TextField("管理员账号", text: $name)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .name)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                        .accessibilityIdentifier("loginName")
                    }
                    SecureField(passwordTitle, text: $password)
                        .textContentType(apiKey ? nil : .password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(login)
                        .accessibilityIdentifier("loginPassword")
                    if panel.backend.usesKomariRPC && !apiKey {
                        TextField("两步验证码（可选）", text: $code)
                            .textContentType(.oneTimeCode)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .code)
                            .submitLabel(.go)
                            .onSubmit(login)
                            .accessibilityIdentifier("loginCode")
                    }
                } header: {
                    Label(panel.backend.title + " · " + panel.addressLabel, systemImage: "lock.fill")
                        .textCase(nil)
                        .font(.subheadline.weight(.medium))
                } footer: {
                    if let issue {
                        Text(issue).foregroundStyle(Color.alertRed)
                            .accessibilityIdentifier("loginError")
                    } else {
                        Text(hint)
                    }
                }
                .disabled(submitting)
                Section {
                    Button(action: login) {
                        HStack {
                            if submitting { ProgressView().controlSize(.regular).tint(.white) }
                            Text(submitting ? "正在登录…" : "登录")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.02, green: 0.34, blue: 0.82))
                    .controlSize(.large)
                    .disabled(!ready && !submitting)
                    .allowsHitTesting(!submitting)
                    .accessibilityIdentifier("signIn")
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("登录面板")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark", role: .cancel) { dismiss() }
                        .accessibilityIdentifier("cancelLogin")
                }
            }
            .onAppear { focus = needsAccount ? .name : .password }
            .onChange(of: name) { issue = nil }
            .onChange(of: password) { issue = nil }
            .onChange(of: code) { issue = nil }
            .task(id: submitting) {
                guard submitting else { return }
                do {
                    let connected = try await monitor.client.login(panel, username: name, password: password,
                                                                   code: code, apiKey: apiKey, viewer: viewer)
                    try Task.checkCancellation()
                    try await monitor.connect(connected, replacing: replacing)
                    password = ""
                    code = ""
                } catch {
                    guard !Task.isCancelled else { return }
                    issue = AdminError.message(error)
                    submitting = false
                }
            }
        }
    }

    private func login() {
        guard ready else { return }
        issue = nil
        focus = nil
        submitting = true
    }
}
#endif
