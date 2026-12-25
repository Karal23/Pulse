#if os(iOS)
import SwiftUI
import PulseCore

struct ConnectionView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage("appearance") private var appearance = AppAppearance.system
    @State private var address: String
    @State private var secret: String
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
    }

    var body: some View {
        Group {
            if original == nil { welcome } else { editor }
        }
        .task(id: submitting) {
            if submitting { await connect() }
        }
        .sensoryFeedback(.error, trigger: errorText) { _, new in new != nil }
        .onChange(of: address) { previous, _ in
            // Editing the destination must never carry a saved secret to another panel.
            if previous == original?.url.absoluteString { secret = "" }
            errorText = nil
        }
        .onChange(of: secret) { _, _ in errorText = nil }
    }

    private var welcome: some View {
        GeometryReader { proxy in
            // Let the keyboard compress the margins, keeping the wave's drawing
            // surface at a constant size throughout interactive dismissal.
            let tight = sizeClass == .compact || proxy.size.height < 580
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: tight ? 6 : 18)
                    if sizeClass != .compact {
                        SignalArt(revealed: reduceMotion || appeared, paused: focused != nil)
                            .frame(maxWidth: 540)
                            .frame(height: 142)
                            .padding(.bottom, tight ? 8 : 16)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    Text("Pulse")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .fontWidth(.expanded)
                        .accessibilityAddTraits(.isHeader)
                    Text("连接 CF-Server-Monitor 面板")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 7)
                    VStack(spacing: 14) {
                        VStack(spacing: 0) {
                            addressField.padding(.vertical, 6)
                            Divider().padding(.leading, type.isAccessibilitySize ? 0 : 38)
                            secretField.padding(.vertical, 6)
                        }
                        .padding(.horizontal, 16)
                        .readingSurface()
                        .overlay {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(Color.pulse.opacity(focused == nil ? 0 : 0.38), lineWidth: 1.25)
                                .allowsHitTesting(false)
                        }
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: focused)
                        Text("公开面板只需填写域名。私有面板请使用面板提供的只读 App 口令。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                        if let errorText { errorMessage(errorText) }
                        Button(action: submit) {
                            HStack(spacing: 10) {
                                if submitting { ProgressView().tint(.white).controlSize(.regular) }
                                Text(submitting ? "正在连接…" : "连接面板")
                            }
                            .font(.headline)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(Color(red: 0.02, green: 0.34, blue: 0.82).gradient, in: .capsule)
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
        .background {
            LinearGradient(colors: [.pulse.opacity(0.08), .clear, .clear],
                           startPoint: .top, endPoint: .bottom)
                .background(Color.page)
                .ignoresSafeArea()
        }
        .overlay(alignment: .topTrailing) {
            Menu {
                appearancePicker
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

    private var edited: Bool {
        address != original?.url.absoluteString || secret != original?.password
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
                }
                Section {
                    addressField
                    secretField
                } header: {
                    Text("面板")
                } footer: {
                    Text("公开面板可留空口令。仅使用只读 App 口令，地址和口令保存在本机钥匙串。")
                }
                if let errorText {
                    Section { errorMessage(errorText) }
                }
                Section {
                    Button("移除面板", role: .destructive) { confirmRemoval = true }
                        .disabled(submitting)
                        .confirmationDialog("从本机移除面板？", isPresented: $confirmRemoval, titleVisibility: .visible) {
                            Button("移除", role: .destructive) {
                                do {
                                    try monitor.forget()
                                    dismiss()
                                } catch { errorText = PanelError.message(for: error) }
                            }
                        } message: {
                            Text("将删除本机保存的地址、口令和置顶记录。面板上的数据会保留。")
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
                Image(systemName: "globe").foregroundStyle(focused == .address ? Color.pulse : .secondary)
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
                Image(systemName: "key").foregroundStyle(focused == .password ? Color.pulse : .secondary)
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

    private func submit() {
        guard canSubmit else { return }
        focused = nil
        errorText = nil
        submitting = true
    }

    private func connect() async {
        do {
            try await monitor.connect(Panel(address: address, password: secret))
            if original != nil { dismiss() }
        } catch {
            submitting = false
            guard !Task.isCancelled else { return }
            errorText = PanelError.message(for: error)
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
