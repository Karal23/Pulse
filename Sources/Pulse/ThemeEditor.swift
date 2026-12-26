#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import PulseCore

extension EnvironmentValues {
    @Entry var pulseTheme = PulseTheme.standard
}

extension PulseTheme {
    static let preference = "pulse.theme"

    var accent: Color {
        if light == Self.standard.light && dark == Self.standard.dark { return .pulse }
        let day = UInt32(light.dropFirst(), radix: 16) ?? 0x055EE3
        let night = UInt32(dark.dropFirst(), radix: 16) ?? 0x4DB0FF
        return Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? night : day
            return UIColor(red: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

private extension UTType {
    static let pulseTheme = UTType(exportedAs: "cc.pulsemonitor.theme", conformingTo: .json)
}

struct ThemeDocument: FileDocument, Identifiable {
    let id = UUID()
    static let readableContentTypes: [UTType] = [.pulseTheme, .json]
    let theme: PulseTheme

    init(_ theme: PulseTheme) { self.theme = theme }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw PulseTheme.Issue.format }
        theme = try PulseTheme.read(data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(regularFileWithContents: theme.document())
    }

    static func read(_ url: URL) async throws -> PulseTheme {
        try await Task.detached(priority: .userInitiated) { try load(url) }.value
    }

    private static func load(_ url: URL) throws -> PulseTheme {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try PulseTheme.read(file: url)
    }
}

struct ThemeLink: View {
    @Environment(\.pulseTheme) private var theme

    var body: some View {
        NavigationLink { ThemeEditor(theme: theme) } label: {
            LabeledContent("主题与布局", value: theme.name)
        }
        .accessibilityIdentifier("themeEditor")
    }
}

struct ThemeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pulseTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(PulseTheme.preference) private var stored = Data()
    @AppStorage("pulse.theme.recent") private var recentData = Data()
    @State private var draft: PulseTheme
    @State private var previous: PulseTheme?
    @State private var busy = false
    @State private var editing = false
    @State private var page = Page.home
    @State private var importing = false
    @State private var exporting = false
    @State private var problem: String?
    @State private var documents = [URL]()
    @State private var saved: URL?
    let modal: Bool

    init(theme: PulseTheme, modal: Bool = false) {
        _draft = State(initialValue: theme)
        self.modal = modal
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

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                let applied = !editing && previous != nil && draft == theme
                HStack {
                    Image(systemName: applied ? "checkmark.circle.fill" : "circle.fill")
                        .foregroundStyle(draft.accent)
                        .contentTransition(reduced ? .identity : .symbolEffect(.replace))
                        .accessibilityHidden(true)
                    if editing {
                        TextField("主题名称", text: $draft.name)
                            .font(.title2.bold()).submitLabel(.done)
                            .accessibilityIdentifier("themeName")
                        Button("收起") { toggleOptions() }.accessibilityIdentifier("themeCollapse")
                    } else {
                        Text(draft.name).font(.title2.bold()).lineLimit(1)
                            .accessibilityLabel(applied ? "已应用「\(draft.name)」" : draft.name)
                            .accessibilityIdentifier(applied ? "themeApplied" : "themeTitle")
                        Spacer(minLength: 0)
                        if applied {
                            Button("撤销导入") { undoImport() }.accessibilityIdentifier("themeUndo")
                                .disabled(busy)
                        } else {
                            Text(theme == draft ? "使用中" : "预览").foregroundStyle(.secondary).font(.subheadline)
                        }
                    }
                }
                if editing {
                    Picker("页面", selection: $page) {
                        ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } else {
                    RepositoryField(apply: importTheme, busy: $busy)
                }
                ThemeDisplay(page: editing ? page : .home).environment(\.pulseTheme, draft)
                if editing {
                    options
                    files
                } else {
                    // Move menu labels and their controls together as the preview changes height.
                    VStack(spacing: 16) {
                        presets
                        files
                        Button(action: toggleOptions) {
                            HStack {
                                Text("自定义").font(.headline)
                                Spacer()
                                Image(systemName: "chevron.forward").font(.subheadline.bold()).foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 44).padding(.horizontal, 10).contentShape(.rect)
                        }
                        .accessibilityIdentifier("themeCustomize")
                    }
                    .geometryGroup()
                    .disabled(busy)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: 620)
            .animation(reduced ? nil : .snappy(duration: 0.25), value: draft)
        }
        .scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: .infinity)
        .background(Color.page)
        .task { await reloadFiles() }
        .onChange(of: draft) { saved = nil }
        .navigationTitle("主题与布局")
        .navigationBarTitleDisplayMode(.inline)
        .tint(draft.accent)
        .toolbar {
            if modal {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark", role: .cancel) { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(draft == theme ? "完成" : "应用") {
                    do {
                        if draft != theme { try activate(draft) }
                        dismiss()
                    } catch { problem = error.localizedDescription }
                }
                .disabled(busy)
                .accessibilityIdentifier("themeApply")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pulseTheme, .json]) { result in
            do {
                let url = try result.get()
                Task {
                    do { draft = try await ThemeDocument.read(url) }
                    catch { problem = error.localizedDescription }
                }
            } catch { problem = error.localizedDescription }
        }
        .fileExporter(isPresented: $exporting, document: ThemeDocument(draft), contentType: .pulseTheme,
                      defaultFilename: "Pulse-" + draft.name) { result in
            if case .failure(let error) = result { problem = error.localizedDescription }
        }
        .alert("主题文件", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

    private func toggleOptions() {
        withAnimation(reduced ? nil : .smooth(duration: 0.24)) { editing.toggle() }
    }

    @ViewBuilder private var files: some View {
        HStack {
            if !recent.isEmpty {
                Menu("我的主题") {
                    ForEach(recent, id: \.name) { item in
                        Button(item.name) { draft = item }
                    }
                }
                .frame(maxWidth: .infinity)
                Divider().frame(height: 22)
            }
            imports.frame(maxWidth: .infinity)
            Divider().frame(height: 22)
            Menu("导出主题") {
                Button("存入 Pulse 文件夹", systemImage: "folder.badge.plus") { save() }
                    .accessibilityIdentifier("themeSaveHere")
                Button("选择位置…", systemImage: "square.and.arrow.up") { exporting = true }
                    .accessibilityIdentifier("themeSaveAs")
            }.frame(maxWidth: .infinity)
                .accessibilityIdentifier("themeExport")
        }
        .font(.body.weight(.medium))
        .padding(.vertical, 13)
        .background(Color.surface, in: .capsule)
        if let saved {
            ShareLink(item: saved) { Label(saved.lastPathComponent, systemImage: "square.and.arrow.up") }
                .font(.subheadline).accessibilityIdentifier("themeShare")
        }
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
            Button("恢复默认") { draft = .standard }.accessibilityIdentifier("themeReset").padding(.vertical, 8)
        }
        .font(.body)
    }

    private var recent: [PulseTheme] {
        let files = (try? JSONDecoder().decode([Data].self, from: recentData)) ?? []
        return files.compactMap { try? PulseTheme.read($0) }
    }

    private func activate(_ selected: PulseTheme) throws {
        let document = try selected.document()
        if !PulseTheme.presets.contains(selected) {
            let next = [selected] + recent.filter { $0.name != selected.name }.prefix(7)
            recentData = try JSONEncoder().encode(next.map { try $0.document() })
        }
        stored = document
    }

    private func importTheme(_ selected: PulseTheme) throws {
        let original = theme
        try activate(selected)
        draft = selected
        previous = original
        editing = false
        page = .home
    }

    private func undoImport() {
        guard let previous else { return }
        do {
            try activate(previous)
            draft = previous
            self.previous = nil
        } catch { problem = error.localizedDescription }
    }

    @ViewBuilder private var imports: some View {
        if documents.isEmpty {
            Button("本地文件") { importing = true }.accessibilityIdentifier("themeImport")
        } else {
            Menu("本地文件") {
                Button("浏览文件…", systemImage: "folder") { importing = true }
                    .accessibilityIdentifier("themeBrowse")
                Section("我的 iPhone · Pulse") {
                    ForEach(documents, id: \.self) { url in
                        Button(url.deletingPathExtension().lastPathComponent) {
                            Task {
                                do { draft = try await ThemeDocument.read(url) }
                                catch { problem = error.localizedDescription }
                            }
                        }
                    }
                }
            }
            .accessibilityIdentifier("themeImport")
        }
    }

    private func reloadFiles() async {
        documents = await Task.detached {
            let files = try? FileManager.default.contentsOfDirectory(
                at: .documentsDirectory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            return (files ?? []).filter { $0.pathExtension.lowercased() == "pulsetheme" }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }.value
    }

    private func save() {
        let theme = draft
        Task {
            do {
                saved = try await Task.detached { try theme.save(in: .documentsDirectory) }.value
                await reloadFiles()
            } catch { problem = error.localizedDescription }
        }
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

    private var presets: some View {
        HStack(spacing: 8) {
            ForEach(PulseTheme.presets, id: \.name) { item in
                Button { draft = item } label: {
                    VStack(spacing: 8) {
                        Circle().fill(item.accent.gradient).frame(width: 32, height: 32)
                        Text(item.name).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(Color.surface, in: .rect(cornerRadius: 19))
                    .overlay {
                        RoundedRectangle(cornerRadius: 19)
                            .strokeBorder(item == draft ? draft.accent : .secondary.opacity(0.15),
                                          lineWidth: item == draft ? 2 : 0.5)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item == draft ? .isSelected : [])
                .accessibilityIdentifier("theme-" + item.name)
            }
        }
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
