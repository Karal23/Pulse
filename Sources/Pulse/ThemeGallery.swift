#if os(iOS)
import SwiftUI
import PulseCore

struct RepositoryField: View {
    let receive: (PulseTheme) throws -> Void
    @Binding var busy: Bool
    @State private var address = ""
    @State private var files = [ThemeRepository.Choice]()
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let layout = type.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                HStack(spacing: 8) {
                    Image(systemName: "link").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("GitHub 仓库地址", text: $address)
                        .textContentType(.URL).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("GitHub 仓库地址").accessibilityIdentifier("themeRepository")
                        .focused($focused).submitLabel(.go).onSubmit { load() }
                        .onChange(of: address) { error = nil }
                        .disabled(busy)
                }
                HStack(spacing: 8) {
                    if let task {
                        ProgressView()
                        Button("取消") { task.cancel() }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("themeCancel")
                    } else {
                        Button("导入") { load() }
                            .buttonStyle(.borderedProminent)
                            .disabled(busy || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("themeFetch")
                    }
                }
            }
            .padding(.leading, 15).padding(.trailing, 8).padding(.vertical, 8)
            .background(Color.surface, in: .rect(cornerRadius: 21))
            if let error {
                Text(error).font(.footnote).foregroundStyle(Color.alertRed)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8).accessibilityIdentifier("themeRepositoryError")
            }
        }
        .confirmationDialog("选择主题", isPresented: Binding(get: { !files.isEmpty }, set: { if !$0 { files = [] } }),
                            titleVisibility: .visible) {
            ForEach(files, id: \.path) { choice in
                Button(choice.title) { load(choice.path) }
            }
        }
        .onDisappear { task?.cancel() }
    }

    private func load(_ choice: String? = nil) {
        guard !busy, !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        focused = false
        error = nil
        busy = true
        task = Task {
            defer { busy = false; task = nil }
            do {
                let result = try await ThemeRepository.download(address, choice: choice)
                try Task.checkCancellation()
                switch result {
                case .choices(let choices): files = choices
                case .theme(let selected):
                    try receive(selected)
                    address = ""
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

struct ThemeDisplay: View {
    let page: ThemeEditor.Page
    @Environment(\.pulseTheme) private var theme
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Group {
            switch page {
            case .home:
                VStack(spacing: 10) {
                    if let banner = theme.design.skin?.header, type < .xxLarge {
                        HStack(spacing: 8) {
                            Circle().fill(Color.ocean).frame(width: 10, height: 10)
                            Text("6 台全部在线")
                                .font(theme.letter(.headline, size: 21, relativeTo: .headline))
                                .marked(theme.design.skin, color: 1)
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            ThemeIllustration(drawing: banner, live: true)
                                .frame(width: 106, height: 54)
                        }
                        .padding(.horizontal, 10)
                    }
                    ViewThatFits(in: .horizontal) {
                        if theme.design.layout == .grid && type < .xLarge {
                            HStack(spacing: 10) {
                                sampleCard(grid: true)
                                sampleCard(grid: true, second: true)
                            }.frame(minWidth: 328)
                        }
                        sampleCard(grid: false)
                    }
                }
            case .comparison:
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Text("名称").frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(["CPU", "内存", "磁盘"], id: \.self) { Text($0).frame(width: 53) }
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                    summary("华东", [71, 65, 38])
                    Divider()
                    summary("沪港", [16, 42, 51])
                }
                .padding().readingSurface()
            case .detail:
                VStack(spacing: 10) {
                    HStack {
                        ForEach(0..<3, id: \.self) { i in
                            HStack(spacing: 4) {
                                TraceKey(index: i)
                                Text(["CPU", "内存", "磁盘"][i])
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    SharedPlot(series: Self.samples, domain: Self.start...Self.end, maximum: 100,
                               cursor: nil, latest: Self.end)
                        .frame(height: 100)
                }
                .padding().readingSurface()
            }
        }
        .padding(8)
        .readingColors(theme.design.skin)
        .background { ReadingBackdrop() }
        .clipShape(.rect(cornerRadius: CGFloat(theme.radius + 8)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(page.rawValue + "预览，示例数据")
        .accessibilityIdentifier("themePreview")
    }

    private static let start = Date(timeIntervalSince1970: 0)
    private static let end = start.addingTimeInterval(11 * 60)
    private static let samples: [SharedPlot.Series] = [
        [20, 18, 35, 22, 21, 47, 32, 30, 36, 57, 75, 71],
        [45, 48, 52, 66, 68, 62, 75, 69, 63, 60, 61, 65],
        [25, 26, 25, 30, 30, 33, 35, 34, 33, 37, 38, 38]
    ].enumerated().map { index, series in
        SharedPlot.Series(index: index, values: Trend(readings: series.enumerated().map {
            (start.addingTimeInterval(Double($0.offset * 60)), Double($0.element))
        }))
    }

    private func sampleCard(grid: Bool, second: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Circle().fill(Color.ocean).frame(width: 9, height: 9)
                Text(second ? "沪港中转" : "华东 · 生产").font(theme.letter(.headline, size: 18, relativeTo: .headline))
            }
            CardInstruments(server: nil, date: Self.start, grid: grid, secondSample: second)
        }
        .padding(.vertical, 12).padding(.horizontal, grid ? 10 : 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .readingSurface(radius: 23, sticker: second ? 1 : 0)
    }

    private func summary(_ title: String, _ values: [Double]) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(values.indices, id: \.self) { i in
                ComparisonReading(value: values[i]).frame(width: 53)
            }
        }
    }
}
#endif
