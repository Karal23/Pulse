#if os(iOS)
import SwiftUI
import PulseCore

/// A private draft. The containing library is the only view that can install a theme.
struct ThemeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pulseTheme) private var active
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var draft: PulseTheme
    @State private var page = Page.home
    @State private var previewScheme: ColorScheme?
    @State private var problem: String?
    private let original: PulseTheme
    private let commit: (PulseTheme, Bool) throws -> Void

    init(_ original: PulseTheme, commit: @escaping (PulseTheme, Bool) throws -> Void) {
        self.original = original
        _draft = State(initialValue: original)
        self.commit = commit
    }

    enum Page: String, CaseIterable {
        case home = "总览", comparison = "对比", detail = "单机"
    }

    private var order: [String] {
        get {
            switch page {
            case .home: draft.home
            case .comparison: draft.comparison
            case .detail: draft.detail
            }
        }
        nonmutating set {
            switch page {
            case .home: draft.home = newValue
            case .comparison: draft.comparison = newValue
            case .detail: draft.detail = newValue
            }
        }
    }

    private func label(_ key: String) -> (title: String, symbol: String, preview: String) {
        switch key {
        case "status": ("在线状态", "circle.inset.filled", "6 台全部在线")
        case "plans", "plan": ("流量与到期", "calendar", "630 GB · 3 天后到期")
        case "resources": (page == .detail ? "资源与网速" : "资源", "cpu", "CPU 14% · 内存 36%")
        case "lines": ("线路", "waveform.path.ecg", "28 ms · 0% 丢包")
        case "machine": ("设备与系统", "server.rack", "8 核 · 16 GB")
        case "network": ("实时网速", "arrow.up.arrow.down", "↓ 628 KB/s · ↑ 6 MB/s")
        default: ("网速与用量", "arrow.up.arrow.down", "↓ 628 KB/s · ↑ 6 MB/s")
        }
    }

    private var makesCopy: Bool {
        original == active || PulseTheme.presets.contains(original) || draft.name != original.name
    }

    private func finish(apply: Bool) {
        do {
            try commit(draft, apply)
            dismiss()
        } catch { problem = error.localizedDescription }
    }

    var body: some View {
        GeometryReader { proxy in
            let pinned = proxy.size.height > 600 && typeSize < .xxLarge
            VStack(spacing: 0) {
                if pinned { preview }
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 14) {
                            if !pinned { preview }
                            options
                        }
                        .id("editorTop")
                        .padding(.bottom, 20)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: page) {
                        withAnimation(reduced ? nil : .smooth(duration: 0.23)) {
                            scroll.scrollTo("editorTop", anchor: .top)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(Color.page)
        .navigationTitle("预览与调整")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(draft == active ? "完成" : "应用") { finish(apply: true) }
                    .accessibilityIdentifier("themeApply")
            }
        }
        .alert("无法保存主题", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

    private var preview: some View {
        VStack(spacing: 10) {
            let dark = (previewScheme ?? scheme) == .dark
            let stacked = typeSize.isAccessibilitySize && draft != original
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                 : AnyLayout(HStackLayout(spacing: 10))
            layout {
                HStack(spacing: 10) {
                    Image(systemName: "pencil").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("主题名称", text: $draft.name)
                        .accessibilityIdentifier("themeName")
                        .font(.headline).submitLabel(.done)
                }
                HStack(spacing: 10) {
                    if draft != original {
                        Button(makesCopy ? "存为副本" : "保存") { finish(apply: false) }
                            .font(.subheadline.weight(.medium)).fixedSize()
                            .accessibilityIdentifier("themeSave")
                    }
                    if stacked { Spacer() }
                    Button {
                        previewScheme = dark ? .light : .dark
                    } label: {
                        Image(systemName: dark ? "sun.max" : "moon")
                            .frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .accessibilityLabel(dark ? "预览浅色" : "预览深色")
                    .accessibilityIdentifier("themePreviewAppearance")
                }
            }
            .padding(.leading, 5)
            Picker("页面", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            ThemeDisplay(page: page)
                .environment(\.pulseTheme, draft)
                .environment(\.colorScheme, previewScheme ?? scheme)
                .tint(draft.accent)
                .animation(reduced ? nil : .smooth(duration: 0.22), value: page)
                .animation(reduced ? nil : .smooth(duration: 0.22), value: previewScheme)
        }
        .padding(.vertical, 10)
    }

    private var options: some View {
        VStack(spacing: 14) {
            ThemeControls(design: $draft.design, page: page)
            cards
            VStack {
                MaterialControls(design: $draft.design)
                Divider()
                accents
                Divider()
                Toggle("紧凑排列", isOn: $draft.compact).accessibilityIdentifier("themeCompact")
                Divider()
                HStack(spacing: 14) {
                    Text("圆角")
                    Slider(value: Binding(get: { Double(draft.radius) }, set: { draft.radius = Int($0) }),
                           in: 12...30, step: 1)
                        .accessibilityLabel("圆角")
                    Text("\(draft.radius)").monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .padding()
            .background(Color.surface, in: .rect(cornerRadius: 21))
            Button("还原更改") { draft = original }
                .disabled(draft == original)
                .accessibilityIdentifier("themeReset")
                .padding(.vertical, 8)
        }
        .font(.body)
    }

    private var accents: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            Text("强调色")
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ForEach(PulseTheme.accents, id: \.name) { pair in
                    let color = accent(pair.light, pair.dark)
                    let selected = draft.light == pair.light && draft.dark == pair.dark
                    Button {
                        draft.light = pair.light
                        draft.dark = pair.dark
                    } label: {
                        Circle().fill(color).frame(width: 26, height: 26)
                            .overlay {
                                if selected {
                                    Image(systemName: "checkmark").font(.footnote.bold())
                                        .foregroundStyle(Color(uiColor: .systemBackground))
                                }
                            }
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(pair.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func accent(_ light: String, _ dark: String) -> Color {
        var theme = PulseTheme.standard
        theme.light = light
        theme.dark = dark
        return theme.accent
    }

    private var cards: some View {
        VStack(spacing: draft.compact ? 6 : 11) {
            ForEach(order, id: \.self) { key in
                let item = label(key)
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol).frame(width: 23).foregroundStyle(draft.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.body.weight(.semibold))
                            Text(item.preview).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        if page == .home && key != "status" {
                            Button { order.removeAll { $0 == key } } label: {
                                Image(systemName: "xmark").frame(width: 44, height: 44).foregroundStyle(.secondary)
                            }
                            .accessibilityLabel("隐藏" + item.title)
                        }
                        if key != order.first { moveButton(key, by: -1) }
                        if key != order.last { moveButton(key, by: 1) }
                    }
                }
                .padding(.leading, 15).padding(.trailing, 6)
                .padding(.vertical, draft.compact ? 4 : 10)
                .background(Color.surface, in: .rect(cornerRadius: CGFloat(draft.radius)))
            }
            if page == .home {
                ForEach(PulseTheme.standard.home.filter { !order.contains($0) }, id: \.self) { key in
                    Button(label(key).title, systemImage: "plus") { order.append(key) }.padding(8)
                }
            }
        }
    }

    private func moveButton(_ key: String, by step: Int) -> some View {
        Button {
            guard let index = order.firstIndex(of: key), order.indices.contains(index + step) else { return }
            order.swapAt(index, index + step)
        } label: {
            Image(systemName: step < 0 ? "chevron.up" : "chevron.down").frame(width: 44, height: 44)
        }
        .accessibilityLabel((step < 0 ? "上移" : "下移") + label(key).title)
    }
}
#endif
