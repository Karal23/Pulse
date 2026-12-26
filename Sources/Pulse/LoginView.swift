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
    @State private var apiKey = false
    @State private var submitting = false
    @State private var issue: String?
    private enum Field { case name, password, code }
    @FocusState private var focus: Field?

    private var needsAccount: Bool { panel.backend != .monitor && !apiKey }

    private var ready: Bool {
        (!needsAccount || !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) && !password.isEmpty && !submitting
    }

    private var hint: String {
        switch panel.backend {
        case .cf: "登录后可查看隐藏服务器、7 天历史并管理面板。"
        case .lite: apiKey ? "使用系统 API Key 读取监控数据。管理节点请用账号登录。" : "如已开启两步验证，请输入动态验证码。"
        case .komari: apiKey ? "使用系统 API Key 读取监控数据。管理节点请用账号登录。" : "如已开启两步验证，可输入验证码或恢复码。"
        case .monitor: "使用极简探针的应急密码登录。密码只用于换取本机会话。"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if panel.backend.usesKomariRPC {
                    Picker("登录方式", selection: $apiKey) {
                        Text("账号密码").tag(false)
                        Text("API Key").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .disabled(submitting)
                    .onChange(of: apiKey) {
                        password = ""
                        code = ""
                        issue = nil
                        focus = apiKey ? .password : .name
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
                    SecureField(apiKey ? "API Key" : (panel.backend == .monitor ? "应急密码" : "管理员密码"), text: $password)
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
                                                                   code: code, apiKey: apiKey)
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
