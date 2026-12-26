#if os(iOS)
import SwiftUI
import PulseCore

struct LoginView: View {
    let panel: Panel
    @Environment(Monitor.self) private var monitor
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var password = ""
    @State private var submitting = false
    @State private var issue: String?
    private enum Field { case name, password }
    @FocusState private var focus: Field?

    private var ready: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty && !submitting
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("管理员账号", text: $name)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .name)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                        .accessibilityIdentifier("loginName")
                    SecureField("管理员密码", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(login)
                        .accessibilityIdentifier("loginPassword")
                } header: {
                    Label(panel.title, systemImage: "lock.fill")
                        .textCase(nil)
                        .font(.subheadline.weight(.medium))
                } footer: {
                    if let issue {
                        Text(issue).foregroundStyle(Color.alertRed)
                            .accessibilityIdentifier("loginError")
                    } else {
                        Text("登录后可查看隐藏服务器、7 天历史并管理面板。")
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
            .onAppear { focus = .name }
            .onChange(of: name) { issue = nil }
            .onChange(of: password) { issue = nil }
            .task(id: submitting) {
                guard submitting else { return }
                do {
                    let connected = try await AdminClient.login(client: monitor.client, panel: panel,
                                                                username: name, password: password)
                    try Task.checkCancellation()
                    try await monitor.connect(connected)
                    password = ""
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
