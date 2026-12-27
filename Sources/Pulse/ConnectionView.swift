#if os(iOS)
import SwiftUI
import PulseCore

struct ConnectionView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.verticalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric private var editorHeight: CGFloat = 238
    @Environment(\.pulseTheme) private var theme
    @State private var showingTheme = false
    @AppStorage("appearance") private var appearance = AppAppearance.system
    @State private var address: String
    @State private var secret: String
    @State private var userAgent: String
    @State private var backend: PanelKind?
    @State private var nickname: String
    @State private var wantsLogin = false
    @State private var editingAgent = false
    @State private var login: SignInTarget?
    @State private var confirmLogout = false
    private struct SignInTarget: Identifiable {
        let id = UUID()
        let panel: Panel
    }
    @State private var submitting = false
    @State private var errorText: String?
    @State private var confirmRemoval = false
    @State private var appeared = false
    private enum Field { case address, password }
    @FocusState private var focused: Field?
    private let original: Panel?

    init(panel: Panel? = nil) {
        original = panel
        _address = State(initialValue: panel?.url.absoluteString ?? "")
        _secret = State(initialValue: panel?.password ?? "")
        _userAgent = State(initialValue: panel?.userAgent ?? "")
        _backend = State(initialValue: panel?.backend)
        _nickname = State(initialValue: panel?.nickname ?? "")
    }

    var body: some View {
        Group {
            if original == nil { welcome } else { editor }
        }
        .task(id: submitting) {
            if submitting { await connect() }
        }
        .sheet(isPresented: $showingTheme) {
            NavigationStack { ThemeLibraryView(modal: true) }
                .preferredColorScheme(scheme)
        }
        .sheet(item: $login) { target in
            LoginView(panel: target.panel, replacing: original?.url)
                .preferredColorScheme(scheme)
        }
        .sheet(isPresented: $editingAgent) {
            UserAgentEditor(value: $userAgent)
                .preferredColorScheme(scheme)
                .presentationDetents(type.isAccessibilitySize || sizeClass == .compact ? [.large] : [.height(max(238, editorHeight))])
        }
        .sensoryFeedback(.error, trigger: errorText) { _, new in new != nil }
        .onChange(of: address) { previous, _ in
            // Editing the destination must never carry a saved secret to another panel.
            if previous == original?.url.absoluteString {
                secret = ""
                userAgent = ""
            }
            errorText = nil
        }
        .onChange(of: secret) { _, _ in errorText = nil }
        .onChange(of: backend) {
            if !showsSecret { secret = "" }
            errorText = nil
        }
        .onChange(of: userAgent) { _, _ in errorText = nil }
    }

    private var buttonInk: Color { theme.design.skin != nil && scheme == .dark ? .black : .white }

    private var welcome: some View {
        GeometryReader { proxy in
            // Let the keyboard compress the margins, keeping the wave's drawing
            // surface at a constant size throughout interactive dismissal.
            let tight = sizeClass == .compact || proxy.size.height < 580
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: tight ? 6 : 18)
                    if sizeClass != .compact {
                        Group {
                            if let banner = theme.design.skin?.header {
                                ThemeIllustration(drawing: banner, live: focused == nil && !editingAgent)
                            } else {
                                SignalArt(revealed: reduceMotion || appeared, paused: focused != nil || editingAgent)
                            }
                        }
                            .frame(maxWidth: 540)
                            .frame(height: 142)
                            .padding(.bottom, tight ? 8 : 16)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    Text(monitor.panel == nil ? "Pulse" : "添加面板")
                        .font(theme.letter(.system(.largeTitle, design: .rounded, weight: .bold), size: 40, relativeTo: .largeTitle))
                        .marked(theme.design.skin)
                        .fontWidth(.expanded)
                        .accessibilityAddTraits(.isHeader)
                    Text("CF-Server-Monitor · Komari · 极简探针\nLite · Nezha Zero")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.9)
                        .padding(.top, 7)
                    VStack(spacing: 9) {
                        VStack(spacing: 0) {
                            backendPicker
                            Divider().padding(.leading, type.isAccessibilitySize ? 0 : 38)
                            addressField.padding(.vertical, 6)
                            if showsSecret {
                                Divider().padding(.leading, type.isAccessibilitySize ? 0 : 38)
                                secretField.padding(.vertical, 6)
                            }
                        }
                        .padding(.horizontal, 16)
                        .readingSurface()
                        .overlay {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(theme.accent.opacity(focused == nil ? 0 : 0.38), lineWidth: 1.25)
                                .allowsHitTesting(false)
                        }
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: focused)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                accessHint.fixedSize()
                                Spacer(minLength: 0)
                                agentButton.fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                accessHint
                                agentButton
                            }
                        }
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        if let errorText { errorMessage(errorText) }
                        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10))
                            : AnyLayout(HStackLayout(spacing: 12))
                        layout {
                            Button(action: submit) {
                                HStack(spacing: 10) {
                                    if submitting { ProgressView().tint(buttonInk).controlSize(.regular) }
                                    Text(submitting ? "正在连接…" : "连接面板")
                                }
                                .font(.headline)
                                .foregroundStyle(buttonInk)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .frame(maxWidth: .infinity, minHeight: 54)
                                .background((theme.design.skin == nil ? Color(red: 0.02, green: 0.34, blue: 0.82) : theme.accent).gradient, in: .capsule)
                                .overlay {
                                    Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 0.75)
                                }
                                .contentShape(.capsule)
                                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: submitting)
                            }
                            .buttonStyle(ReadingPress())
                            .opacity(hasAddress ? 1 : 0.45)
                            .disabled(!hasAddress)
                            .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: hasAddress)
                            .allowsHitTesting(!submitting)
                            .accessibilityIdentifier("connect")
                            Button(action: showLogin) {
                                Label("登录", systemImage: "person.crop.circle")
                                    .font(.headline)
                                    .fixedSize()
                                    .padding(.horizontal, 18)
                                    .frame(minHeight: 54)
                                    .glassEffect(.regular.interactive(), in: .capsule)
                            }
                            .buttonStyle(.plain)
                            .disabled(!canSubmit)
                            .accessibilityIdentifier("loginPanel")
                        }
                    }
                    .frame(maxWidth: 480)
                    .padding(.horizontal, 24)
                    .padding(.top, tight ? 12 : 40)
                    Spacer(minLength: tight ? 14 : 32)
                    if sizeClass != .compact { Spacer(minLength: 0) }
                }
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
        }
        .readingColors(theme.design.skin)
        .background {
            if let skin = theme.design.skin {
                ThemePage(skin: skin).ignoresSafeArea()
            } else {
                LinearGradient(colors: [.pulse.opacity(0.08), .clear, .clear],
                               startPoint: .top, endPoint: .bottom)
                    .background(Color.page)
                    .ignoresSafeArea()
            }
        }
        .overlay(alignment: .topLeading) {
            if monitor.panel != nil {
                Button("取消", systemImage: "xmark", role: .cancel) { dismiss() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .padding(.leading, 16)
                    .accessibilityIdentifier("cancelAdd")
            }
        }
        .overlay(alignment: .topTrailing) {
            Menu {
                appearancePicker
                Button("主题与布局", systemImage: "paintpalette") { showingTheme = true }
                    .accessibilityIdentifier("themeMenu")
            } label: {
                Image(systemName: appearance.symbol)
                    .font(.title3)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .contentShape(.rect)
            }
            .foregroundStyle(.primary)
            .accessibilityLabel("外观")
            .accessibilityValue(appearance.title)
            .accessibilityIdentifier("welcomeAppearance")
            .padding(.trailing, 16)
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.65)) { appeared = true }
        }
    }

    private var appearancePicker: some View {
        Picker("外观", selection: $appearance) {
            ForEach(AppAppearance.allCases, id: \.self) { option in
                Text(option.title).tag(option)
            }
        }
        .accessibilityIdentifier("appearance")
    }

    private var accessHint: some View {
        Text(showsSecret ? "CF 面板可填只读 App 口令" : "私有面板请登录").foregroundStyle(.secondary)
    }

    private var showsSecret: Bool { backend == nil || backend == .cf }

    private var backendPicker: some View {
        HStack(spacing: 14) {
            if !type.isAccessibilitySize {
                Image(systemName: "square.stack.3d.up").frame(width: 24)
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
            Text("面板类型").fixedSize(horizontal: !type.isAccessibilitySize, vertical: true)
            Spacer(minLength: 0)
            Menu {
                Picker("面板类型", selection: $backend) {
                    if original == nil { Text("自动识别").tag(nil as PanelKind?) }
                    ForEach(PanelKind.allCases, id: \.self) { choice in
                        Text(choice.title).tag(Optional(choice))
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(backend?.title ?? "自动识别")
                        .lineLimit(type.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.8)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("面板类型")
            .accessibilityValue(backend?.title ?? "自动识别")
            .accessibilityIdentifier("panelKind")
        }
        .frame(minHeight: 48)
        .disabled(submitting)
    }

    private var agentButton: some View {
        Button {
            focused = nil
            editingAgent = true
        } label: {
            if original == nil {
                Label("User-Agent", systemImage: userAgent.isEmpty ? "slider.horizontal.3" : "checkmark.circle.fill")
                    .fontWeight(.medium)
                    .foregroundStyle(theme.accent)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            } else {
                HStack(spacing: 14) {
                    if !type.isAccessibilitySize {
                        Image(systemName: "tag").frame(width: 24).foregroundStyle(.secondary)
                    }
                    LabeledContent("User-Agent", value: userAgent.isEmpty ? "默认" : "自定义")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("User-Agent")
        .accessibilityValue(userAgent.isEmpty ? "默认" : "自定义")
        .accessibilityIdentifier("agentOptions")
        .disabled(submitting)
    }

    private var edited: Bool {
        address != original?.url.absoluteString || secret != original?.password || userAgent != (original?.userAgent ?? "")
            || nickname != (original?.nickname ?? "") || backend != original?.backend
    }

    private var editor: some View {
        NavigationStack {
            Form {
                Section("外观") {
                    if type.isAccessibilitySize {
                        appearancePicker.pickerStyle(.inline).labelsHidden()
                    } else {
                        appearancePicker.pickerStyle(.segmented)
                    }
                    ThemeLink()
                }
                Section {
                    backendPicker
                    HStack(spacing: 14) {
                        if !type.isAccessibilitySize {
                            Image(systemName: "pencil").frame(width: 24).foregroundStyle(.secondary)
                        }
                        TextField("面板别名（可选）", text: $nickname)
                            .disabled(submitting)
                            .accessibilityIdentifier("nickname")
                    }
                    addressField
                    if showsSecret { secretField }
                    agentButton
                } header: {
                    Text("面板")
                } footer: {
                    Text("连接信息和登录令牌保存在本机钥匙串。")
                }
                if let errorText {
                    Section { errorMessage(errorText) }
                }
                Section {
                    if let original, backend == original.backend, let account = original.account,
                       (try? Panel(address: address).url) == original.url {
                        LabeledContent("已登录", value: account.username)
                            .privacySensitive()
                            .accessibilityIdentifier("currentAccount")
                        Button("退出登录", role: .destructive) { confirmLogout = true }
                            .accessibilityIdentifier("logout")
                            .confirmationDialog("退出当前账号？", isPresented: $confirmLogout, titleVisibility: .visible) {
                                Button("退出登录", role: .destructive) { monitor.signOut(from: original) }
                                    .accessibilityIdentifier("confirmLogout")
                            } message: {
                                Text(original.password.isEmpty ? "退出后将以访客身份访问这个面板。" : "退出后将用只读 App 口令访问这个面板。")
                            }
                    } else {
                        Button("登录面板", systemImage: "person.crop.circle", action: showLogin)
                            .disabled(!canSubmit)
                            .accessibilityIdentifier("loginPanel")
                    }
                }
                .disabled(submitting)
                Section {
                    Button("移除面板", role: .destructive) { confirmRemoval = true }
                        .disabled(submitting)
                        .confirmationDialog("从本机移除面板？", isPresented: $confirmRemoval, titleVisibility: .visible) {
                            Button("移除", role: .destructive) {
                                do {
                                    if let original { try monitor.forget(original) }
                                    dismiss()
                                } catch { errorText = PanelError.message(for: error) }
                            }
                        } message: {
                            Text("将删除本机保存的连接信息和置顶记录。面板上的数据会保留。")
                        }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(edited ? "取消" : "关闭", systemImage: "xmark", role: .cancel) { dismiss() }
                        .accessibilityIdentifier("closeSettings")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if submitting { ProgressView() }
                    else if edited {
                        Button("保存面板", systemImage: "checkmark", role: .confirm, action: submit)
                            .disabled(!canSubmit)
                            .accessibilityIdentifier("savePanel")
                    }
                }
            }
        }
    }

    private var addressField: some View {
        HStack(spacing: 14) {
            if !type.isAccessibilitySize {
                Image(systemName: "globe").foregroundStyle(focused == .address ? theme.accent : .secondary)
                    .frame(width: 24).accessibilityHidden(true)
            }
            TextField(type.isAccessibilitySize ? "面板地址" : "面板域名或 HTTPS 地址", text: $address)
                .focused($focused, equals: .address)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(submit)
                .accessibilityLabel("面板地址")
                .accessibilityIdentifier("address")
                .frame(minHeight: 44)
        }
        .disabled(submitting)
    }

    private var secretField: some View {
        HStack(spacing: 14) {
            if !type.isAccessibilitySize {
                Image(systemName: "key").foregroundStyle(focused == .password ? theme.accent : .secondary)
                    .frame(width: 24).accessibilityHidden(true)
            }
            SecureField("App 口令（可选）", text: $secret)
                .focused($focused, equals: .password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(submit)
                .accessibilityIdentifier("password")
                .frame(minHeight: 44)
        }
        .disabled(submitting)
    }

    private var hasAddress: Bool { !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canSubmit: Bool { hasAddress && !submitting }

    private func errorMessage(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.subheadline)
            .foregroundStyle(Color.alertRed)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("connectionIssue")
    }

    private func showLogin() {
        start(login: true)
    }

    private func submit() {
        start(login: false)
    }

    private func start(login: Bool) {
        guard canSubmit else { return }
        wantsLogin = login
        focused = nil
        errorText = nil
        submitting = true
    }

    private func connect() async {
        var identified: Panel?
        do {
            let candidate = try original?.updating(address: address, password: secret, userAgent: userAgent,
                                                   backend: backend, nickname: nickname)
                ?? Panel(address: address, password: secret, userAgent: userAgent, backend: backend ?? .cf)
            if monitor.library.entries.contains(where: { $0.id == candidate.url && $0.id != original?.url }) {
                throw PanelError.duplicate
            }
            var resolved = candidate
            var initial: Dashboard?
            if backend == nil { (resolved, initial) = try await monitor.client.identify(candidate, forLogin: wantsLogin) }
            try Task.checkCancellation()
            if wantsLogin {
                submitting = false
                login = SignInTarget(panel: resolved)
                return
            }
            identified = resolved
            try await monitor.connect(resolved, replacing: original?.url, initial: initial)
        } catch {
            submitting = false
            guard !Task.isCancelled else { return }
            if let identified, identified.backend != .cf, identified.account == nil, error as? PanelError == .access {
                backend = identified.backend
                login = SignInTarget(panel: identified)
                return
            }
            errorText = PanelError.message(for: error)
        }
    }
}

private struct UserAgentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var value: String
    @State private var draft: String
    @State private var issue: String?
    @FocusState private var focused: Bool

    init(value: Binding<String>) {
        _value = value
        _draft = State(initialValue: value.wrappedValue)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField(Panel.defaultUserAgent, text: $draft)
                            .focused($focused)
                            .keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .privacySensitive()
                            .submitLabel(.done)
                            .onSubmit(apply)
                            .accessibilityLabel("自定义 User-Agent")
                            .accessibilityIdentifier("userAgent")
                        if !draft.isEmpty {
                            Button { draft = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("恢复默认")
                            .accessibilityIdentifier("resetAgent")
                        }
                    }
                    .frame(minHeight: 44)
                } footer: {
                    if let issue {
                        Text(issue).foregroundStyle(Color.alertRed).accessibilityIdentifier("agentIssue")
                    } else {
                        Text("仅在站点要求时填写「安全设置」中的自定义 UA。留空使用默认值。")
                    }
                }
            }
            .navigationTitle("User-Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark", role: .cancel) { dismiss() }
                        .accessibilityIdentifier("cancelAgent")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", systemImage: "checkmark", role: .confirm, action: apply)
                        .accessibilityIdentifier("applyAgent")
                }
            }
            .onAppear { focused = true }
            .onChange(of: draft) { _, _ in issue = nil }
        }
    }

    private func apply() {
        do {
            value = try Panel.customUserAgent(draft) ?? ""
            dismiss()
        } catch {
            issue = PanelError.message(for: error)
        }
    }
}

private struct SignalArt: View {
    let revealed: Bool
    let paused: Bool
    @Environment(\.ambientMotion) private var animate

    var body: some View {
        let running = animate && !paused
        KeyframeAnimator(initialValue: 0.0, repeating: running) { progress in
            let phase = running ? progress * .pi * 2 : 0
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size)
                let ink = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [.clear, .cyan, .pulse, .indigo, .clear]),
                    startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
                for i in -10...10 {
                    let wave = PulseLine(offset: CGFloat(i), phase: phase)
                    context.opacity = i == 0 ? 1 : 0.42 - Double(abs(i)) * 0.026
                    context.stroke(wave.path(in: rect), with: ink,
                                   style: StrokeStyle(lineWidth: i == 0 ? 4.5 : 1.15, lineCap: .round))
                }
            }
        } keyframes: { _ in
            MoveKeyframe(0.0)
            LinearKeyframe(1.0, duration: 7)
        }
        .mask { Rectangle().scaleEffect(x: revealed ? 1 : 0, anchor: .leading) }
    }
}

private struct PulseLine: Shape {
    var offset: CGFloat
    var phase: Double

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let angle = phase - offset * 0.18
        let shift = 0.019 * sin(angle)
        let amplitude = 1 + 0.105 * sin(angle - 1.1)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let drift = shift * sin(.pi * x)
            return CGPoint(x: w * (x + drift), y: h * (0.5 + (y - 0.5) * amplitude))
        }
        let d = offset * (0.009 + 0.0018 * sin(phase)), m = 0.5 + d * 0.8
        return Path { p in
            p.move(to: point(0, m))
            p.addCurve(to: point(0.24, m), control1: point(0.08, m - d), control2: point(0.2, m))
            p.addCurve(to: point(0.422 + d, 0.10 + abs(d) * 2.4),
                       control1: point(0.35 + d, m), control2: point(0.34 + d, 0.10 + abs(d) * 2.4))
            p.addCurve(to: point(0.578 + d, 0.90 - abs(d) * 2.4),
                       control1: point(0.51 + d, 0.10 + abs(d) * 2.4), control2: point(0.49 + d, 0.90 - abs(d) * 2.4))
            p.addCurve(to: point(0.76, m), control1: point(0.66 + d, 0.90 - abs(d) * 2.4), control2: point(0.65 + d, m))
            p.addCurve(to: point(1, m), control1: point(0.8, m), control2: point(0.92, m - d))
        }
    }
}
#endif
