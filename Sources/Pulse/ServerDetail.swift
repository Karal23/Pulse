#if os(iOS)
import SwiftUI
import PulseCore

struct ServerDetail: View {
    let id: String
    let panel: Panel
    @Environment(Monitor.self) private var monitor
    @Environment(\.scenePhase) private var phase
    @State private var period = Period.hour
    @State private var samples: [Sample] = []
    @State private var historyError: String?
    @State private var historyTime: Date?
    @State private var requestID = UUID()

    var body: some View {
        if let dashboard = monitor.dashboard, let server = dashboard.server(id: id) {
            let pinned = monitor.pins.contains(id)
            let window = HistoryWindow(history: samples, server: server, period: period, fetched: historyTime ?? .now)
            ComparisonList(dashboard: dashboard, server: server, window: window, period: $period,
                           privateAccess: !panel.password.isEmpty, loaded: historyTime != nil,
                           issue: historyError, retry: { requestID = UUID() })
                .refreshable {
                    requestID = UUID()
                    await monitor.refresh()
                }
                .navigationTitle(server.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.fill" : "pin") {
                            monitor.togglePin(id)
                        }
                        .accessibilityIdentifier("pin")
                        .sensoryFeedback(.selection, trigger: pinned)
                    }
                }
                .onChange(of: period) {
                    samples = []
                    historyTime = nil
                    requestID = UUID()
                }
                .task(id: phase == .active ? requestID : nil) {
                    guard phase == .active else { return }
                    while !Task.isCancelled {
                        await loadHistory()
                        do { try await Task.sleep(for: .seconds(60)) } catch { return }
                    }
                }
        } else {
            ContentUnavailableView("服务器不可用", systemImage: "server.rack",
                                   description: Text("此服务器已移除或不再可见。"))
        }
    }

    private func loadHistory() async {
        historyError = nil
        do {
            let data = try await monitor.client.history(panel, id: id, period: period)
            try Task.checkCancellation()
            samples = data
            historyTime = .now
        } catch {
            guard !Task.isCancelled else { return }
            historyError = PanelError.message(for: error)
        }
    }
}

private struct ComparisonList: View {
    let dashboard: Dashboard
    let server: Server
    let window: HistoryWindow
    @Binding var period: Period
    let privateAccess: Bool
    let loaded: Bool
    let issue: String?
    let retry: () -> Void
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var cursor: Sample?
    @State private var headerVisible = true
    @State private var metric: Metric = .cpu
    @State private var zoomed = false

    private var online: Bool { server.isOnline(at: monitor.lastContact ?? .now) }
    private var active: Measurements { cursor?.metrics ?? server.metrics }
    private var ready: Bool { issue == nil && loaded && !window.samples.isEmpty }

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    header
                    PeriodPicker(period: $period, privateAccess: privateAccess)
                    if let problem = monitor.problem {
                        Label(problem.localizedDescription, systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                    }
                    if let issue {
                        HStack {
                            Text(issue).foregroundStyle(.secondary)
                            Spacer()
                            Button("重试", action: retry).buttonStyle(.bordered)
                        }.font(.subheadline)
                    } else if loaded && window.samples.isEmpty {
                        Text("该时段没有采样数据").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .listRowInsets(.horizontal, 4)
                .listRowInsets(.vertical, 4)
                .listRowBackground(Color.clear)
            }
            Section {
                row(.cpu, detail: server.cores.map { Format.decimal($0, digits: 0) + " 核" })
                row(.memory, detail: capacity(.ram_used, .ram_total))
                row(.disk, detail: capacity(.disk_used, .disk_total))
                row(.download, detail: monthly(.net_rx_monthly))
                row(.upload, detail: monthly(.net_tx_monthly))
            }
            ForEach(window.probes, id: \.self) { probe in
                Section {
                    row(.ping(probe), title: "延迟")
                    row(.loss(probe), title: "丢包率")
                } header: {
                    Text(dashboard.name(for: probe)).textCase(nil)
                }
            }
            Section("服务器信息") {
                if !server.subtitle.isEmpty { LabeledContent("位置", value: server.subtitle) }
                if let os = server.os { LabeledContent("系统", value: os) }
                if let arch = server.arch { LabeledContent("架构", value: arch) }
                if let cpu = server.cpuModel { LabeledContent("处理器", value: cpu) }
                if let tcp = server.metrics[.tcp_conn], let udp = server.metrics[.udp_conn] {
                    LabeledContent("连接数", value: "TCP \(Format.decimal(tcp)) · UDP \(Format.decimal(udp))")
                }
                if let count = server.metrics[.processes] { LabeledContent("进程数", value: Format.decimal(count)) }
                if let boot = server.bootedAt, let last = server.lastUpdated, last >= boot {
                    LabeledContent("运行时长", value: Format.uptime(since: boot, at: last))
                }
                if let last = server.lastUpdated {
                    LabeledContent("上次上报", value: last.formatted(date: .numeric, time: .standard))
                }
            }
        }
        .listSectionSpacing(16)
        .contentMargins(.top, 8, for: .scrollContent)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top < 24
        } action: { _, atTop in
            headerVisible = atTop
        }
        .navigationSubtitle(headerVisible ? "" : cursor.map { sampleTime($0.date) } ?? "")
        .onChange(of: period) { cursor = nil }
        .sheet(isPresented: $zoomed) { expanded }
    }

    private func sampleTime(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().hour().minute().second())
    }

    private var header: some View {
        HStack {
            Label(online ? "在线" : "离线", systemImage: online ? "checkmark.circle.fill" : "minus.circle.fill")
                .foregroundStyle(online ? Color.ocean : Color.alertRed)
            Spacer()
            if let cursor {
                Text(sampleTime(cursor.date)).monospacedDigit().accessibilityIdentifier("cursorTime")
            } else {
                if !loaded && issue == nil { ProgressView().controlSize(.small) }
                if let last = server.lastUpdated {
                    Text("\(Text(last, style: .relative))前上报").foregroundStyle(.secondary)
                } else {
                    Text("从未上报").foregroundStyle(.secondary)
                }
            }
        }
        .font(.subheadline)
    }

    private func capacity(_ used: Measurements.Field, _ total: Measurements.Field) -> String? {
        guard let value = active[used], let capacity = active[total], capacity > 0 else { return nil }
        return Format.bytes(value * 1048576) + " / " + Format.bytes(capacity * 1048576)
    }

    private func monthly(_ field: Measurements.Field) -> String? {
        if let bytes = active[field] { return "本月 " + Format.bytes(bytes) }
        return server.metrics[field] == nil ? nil : "本月 —"
    }

    private func row(_ item: Metric, title: String? = nil, detail: String? = nil) -> some View {
        let name = item.title(in: dashboard)
        let number = active.value(item)
        let value = Format.metric(item, number)
        let alert = item.needsAttention(number)
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                             : AnyLayout(HStackLayout(spacing: 16))
        let trend = window.trends[item]
        return Button {
            metric = item
            zoomed = true
        } label: {
            layout {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 4) {
                        Text(title ?? name).font(.subheadline)
                        Spacer(minLength: 0)
                        Text(value)
                            .font(.system(.body, design: .rounded, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(alert ? Color.amber : Color.primary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    if let detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.84)
                    }
                }
                .frame(width: stacked ? nil : 140, alignment: .leading)
                HStack(spacing: 10) {
                    if ready, let trend, !trend.points.isEmpty {
                        GeometryReader { geometry in
                            MiniTrend(trend: trend, color: alert ? .amber : item.tint, timeRange: window.domain,
                                      scale: 0...window.maximum(for: item), cursor: cursor?.date, grid: true)
                                .contentShape(.rect)
                                .gesture(ScrubGesture { x in
                                    cursor = x.flatMap { window.sample(at: ($0 - 4) / max(geometry.size.width - 8, 1)) }
                                })
                        }
                        .frame(height: stacked ? 76 : 48)
                    } else {
                        Spacer()
                        if ready { Text("无采样").foregroundStyle(.secondary).font(.footnote) }
                    }
                    Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowInsets(.horizontal, 16)
        .listRowInsets(.vertical, 11)
        .accessibilityLabel(name)
        .accessibilityValue([value, detail, ready ? trend?.peak.map { "峰值 " + Format.metric(item, $0.value) } : nil]
            .compactMap { $0 }.joined(separator: "，"))
        .accessibilityHint("放大趋势图")
        .accessibilityIdentifier("metric-" + name)
    }

    private var expanded: some View {
        NavigationStack {
            ScrollView {
                HistoryCard(dashboard: dashboard, server: server, period: $period, metric: $metric,
                            window: window, loaded: loaded, issue: issue, privateAccess: privateAccess, retry: retry)
                    .padding(.horizontal, 22)
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle(server.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { zoomed = false }
                        .accessibilityIdentifier("closeChart")
                }
            }
        }
        .presentationDetents(typeSize >= .xxLarge ? [.large] : [.height(480), .large])
        .presentationDragIndicator(.visible)
    }
}

// Only horizontal drags belong to the timelines. Vertical movement remains
// a normal List scroll, even when the finger lands directly on a curve.
private struct ScrubGesture: UIGestureRecognizerRepresentable {
    var inspect: (CGFloat?) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let movement = pan.velocity(in: pan.view)
            return abs(movement.x) > abs(movement.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: inspect(context.converter.localLocation.x)
        default: inspect(nil)
        }
    }
}
#endif
