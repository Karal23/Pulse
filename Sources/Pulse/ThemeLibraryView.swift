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
        NavigationLink { ThemeLibraryView() } label: {
            LabeledContent("主题与布局", value: theme.name)
        }
        .accessibilityIdentifier("themeEditor")
    }
}

struct ThemeLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pulseTheme) private var active
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage(PulseTheme.preference) private var stored = Data()
    @AppStorage("pulse.theme.recent") private var archive = Data()
    @State private var library = ThemeLibrary()
    @State private var ready = false
    @State private var selection = PulseTheme.standard
    @State private var inspecting = false
    @State private var previous: PulseTheme?
    @State private var deletion: PulseTheme?
    @State private var busy = false
    @State private var documents = [URL]()
    @State private var importing = false
    @State private var exporting = false
    @State private var exportItem = PulseTheme.standard
    @State private var saved: URL?
    @State private var problem: String?
    let modal: Bool
    let incoming: PulseTheme?

    init(modal: Bool = false, incoming: PulseTheme? = nil) {
        self.modal = modal
        self.incoming = incoming
    }

    private var arrangement: AnyLayout {
        type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                 : AnyLayout(HStackLayout(spacing: 4))
    }

    var body: some View {
        List {
            Section {
                RepositoryField(receive: receive, busy: $busy)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } header: {
                arrangement {
                    Text("我的主题")
                    if !type.isAccessibilitySize { Spacer() }
                    imports.disabled(busy)
                }
                .textCase(nil)
            }
            .listSectionSpacing(10)
            if !library.items.isEmpty {
                Section {
                    ForEach(library.items, id: \.name) { item in row(item, custom: true) }
                }
                .listSectionSpacing(10)
            }
            Section("内置主题") {
                ForEach(PulseTheme.presets, id: \.name) { item in row(item, custom: false) }
            }
            .disabled(busy)
            if let saved {
                ShareLink(item: saved) { Label(saved.lastPathComponent, systemImage: "square.and.arrow.up") }
                    .accessibilityIdentifier("themeShare")
            }
        }
        .disabled(!ready)
        .listSectionSpacing(18)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("主题与布局")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if modal {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark", role: .cancel) { dismiss() }
                        .accessibilityIdentifier("themeClose")
                }
            }
            if let previous {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("撤销应用", systemImage: "arrow.uturn.backward") {
                        do {
                            stored = try previous.document()
                            self.previous = nil
                        } catch { problem = error.localizedDescription }
                    }
                    .accessibilityIdentifier("themeUndo")
                    .disabled(busy)
                }
            }
        }
        .navigationDestination(isPresented: $inspecting) {
            ThemeEditor(selection) { draft, apply in
                var selected = selection
                if draft != selection {
                    let editable = selection != active && library.items.contains(selection)
                    selected = try store(draft, replacing: editable ? selection : nil)
                }
                if apply { try activate(selected) }
            }
        }
        .task {
            guard !ready else { return }
            let data = archive
            library = await Task.detached { ThemeLibrary(archive: data) }.value
            await reloadFiles()
            ready = true
            if let incoming {
                do { preview(try store(incoming)) }
                catch { problem = error.localizedDescription }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pulseTheme, .json]) { result in
            switch result {
            case .success(let url): load(url)
            case .failure(let error): problem = error.localizedDescription
            }
        }
        .fileExporter(isPresented: $exporting, document: ThemeDocument(exportItem),
                      contentType: .pulseTheme, defaultFilename: "Pulse-" + exportItem.name) { result in
            if case .failure(let error) = result { problem = error.localizedDescription }
        }
        .alert("主题文件", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(problem ?? "") }
        .alert("删除「\(deletion?.name ?? "")」？", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), presenting: deletion) { item in
            Button("取消", role: .cancel) {}
            Button(item == active ? "删除并恢复 Pulse" : "删除", role: .destructive) { remove(item) }
                .accessibilityIdentifier("themeConfirmDelete")
        } message: { item in
            Text(item == active ? "正在使用这个主题，删除后将切换到 Pulse。" : "只从我的主题中移除，已导出的文件会保留。")
        }
    }

    private func row(_ item: PulseTheme, custom: Bool) -> some View {
        let current = item == active
        let identifier = (custom ? "custom-" : "") + item.name
        return arrangement {
            Button { preview(item) } label: {
                HStack(spacing: 12) {
                    ThemeThumbnail(item: item)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).font(.body.weight(.semibold)).lineLimit(type.isAccessibilitySize ? nil : 2)
                        Text(item.layoutSummary).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.name)
            .accessibilityValue(current ? "使用中" : item.layoutSummary)
            .accessibilityHint("预览与调整")
            .accessibilityAddTraits(current ? .isSelected : [])
            .accessibilityIdentifier("theme-" + identifier)
            HStack(spacing: 4) {
                if current {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                        Text("使用中")
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(active.accent)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("themeActive-" + identifier)
                } else {
                    Button("应用") {
                        do { try activate(item) }
                        catch { problem = error.localizedDescription }
                    }
                    .buttonStyle(.bordered).font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
                    .accessibilityLabel("应用" + item.name)
                    .accessibilityIdentifier("themeUse-" + identifier)
                }
                if type.isAccessibilitySize { Spacer() }
                Menu {
                    Button("预览与调整", systemImage: "slider.horizontal.3") { preview(item) }
                    Menu("导出主题", systemImage: "square.and.arrow.up") {
                        Button("存入 Pulse 文件夹", systemImage: "folder.badge.plus") { save(item) }
                            .accessibilityIdentifier("themeSaveHere")
                        Button("选择位置…", systemImage: "folder") {
                            exportItem = item
                            exporting = true
                        }
                        .accessibilityIdentifier("themeSaveAs")
                    }
                    .accessibilityIdentifier("themeExport")
                    if custom {
                        Button("删除主题", systemImage: "trash", role: .destructive) { deletion = item }
                            .accessibilityIdentifier("themeDelete")
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.body.bold())
                        .foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(item.name + "，更多操作")
                .accessibilityIdentifier("themeMore-" + identifier)
            }
            .padding(.bottom, type.isAccessibilitySize ? 10 : 0)
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 76 }
        .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 4))
        .disabled(busy)
    }

    private func preview(_ item: PulseTheme) {
        selection = item
        inspecting = true
    }

    private func activate(_ item: PulseTheme) throws {
        guard item != active else { return }
        let document = try item.document()
        previous = active
        stored = document
    }

    private func update(_ next: ThemeLibrary) throws {
        archive = try next.archive()
        withAnimation(reduced ? nil : .snappy(duration: 0.28)) { library = next }
    }

    private func store(_ theme: PulseTheme, replacing original: PulseTheme? = nil) throws -> PulseTheme {
        var next = library
        let item = try next.save(theme, replacing: original)
        try update(next)
        if let original, original == previous, !library.items.contains(original) { previous = nil }
        return item
    }

    private func receive(_ item: PulseTheme) throws {
        _ = try store(item)
    }

    private func remove(_ item: PulseTheme) {
        do {
            var next = library
            next.remove(item)
            try update(next)
            if item == active {
                stored = try PulseTheme.standard.document()
                previous = nil
            } else if item == previous { previous = nil }
        } catch { problem = error.localizedDescription }
    }

    private func load(_ url: URL) {
        busy = true
        Task {
            defer { busy = false }
            do { try receive(await ThemeDocument.read(url)) }
            catch { problem = error.localizedDescription }
        }
    }

    @ViewBuilder private var imports: some View {
        if documents.isEmpty {
            Button("本地文件", systemImage: "folder") { importing = true }
                .accessibilityIdentifier("themeImport")
        } else {
            Menu("本地文件", systemImage: "folder") {
                Button("浏览文件…", systemImage: "folder") { importing = true }
                    .accessibilityIdentifier("themeBrowse")
                Section("我的 iPhone · Pulse") {
                    ForEach(documents, id: \.self) { url in
                        Button(url.deletingPathExtension().lastPathComponent) { load(url) }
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

    private func save(_ item: PulseTheme) {
        Task {
            do {
                saved = try await Task.detached { try item.save(in: .documentsDirectory) }.value
                await reloadFiles()
            } catch { problem = error.localizedDescription }
        }
    }
}

private extension PulseTheme {
    var layoutSummary: String {
        let layout = design.layout == .grid ? "双列" : "单列"
        let gauge = switch design.gauge {
        case .meter: "比例条"
        case .ring: "圆环"
        case .value: "数字"
        }
        return layout + " · " + gauge
    }
}

private struct ThemeThumbnail: View {
    let item: PulseTheme

    var body: some View {
        ZStack {
            if let skin = item.design.skin, let image = skin.header {
                skin.background
                ThemeIllustration(drawing: image).padding(3).environment(\.pulseTheme, item)
            } else {
                Rectangle().fill(item.accent.opacity(0.13).gradient)
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(item.accent).frame(width: 21, height: 3)
                    HStack(spacing: 3) {
                        sample
                        if item.design.layout == .grid { sample }
                    }
                }
                .padding(7)
            }
        }
        .frame(width: 64, height: 50)
        .clipShape(.rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.13), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }

    private var sample: some View {
        ZStack {
            RoundedRectangle(cornerRadius: CGFloat(item.radius) * 0.25).fill(Color.surface)
            HStack(spacing: 3) {
                switch item.design.gauge {
                case .ring:
                    Circle().trim(from: 0, to: 0.73).stroke(item.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90)).frame(width: 12, height: 12)
                case .value:
                    Text("72").font(.system(size: 10, weight: .bold)).foregroundStyle(item.accent)
                case .meter:
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(item.accent).frame(height: 3)
                        Capsule().fill(item.accent.opacity(0.55)).frame(height: 3).padding(.trailing, 6)
                    }.padding(.horizontal, 5)
                }
            }
        }
    }
}
#endif
