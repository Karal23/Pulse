#if os(iOS)
import SwiftUI
import PulseCore

struct ServerDetail: View {
    let id: String
    let panel: Panel
    let focus: LineDestination?
    @Environment(Monitor.self) private var monitor
    @Environment(\.scenePhase) private var phase
    @State private var period = Period.hour
    @State private var samples: [Sample] = []
    @State private var historyError: String?
    @State private var historyTime: Date?
    @State private var requestID = UUID()

    init(id: String, panel: Panel, focus: LineDestination? = nil) {
        self.id = id
        self.panel = panel
        self.focus = focus
        if let start = focus?.interval?.start {
            let age = Date.now.timeIntervalSince(start)
            _period = State(initialValue: age < 3500 ? .hour : age < 21000 ? .sixHours : .day)
        }
    }

    var body: some View {
        if let dashboard = monitor.dashboard, let server = dashboard.server(id: id) {
            let pinned = monitor.pins.contains(id)
            let window = HistoryWindow(history: samples, server: server, period: period, fetched: historyTime ?? .now)
            ComparisonList(dashboard: dashboard, server: server, live: window, focus: focus, period: $period,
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
    let live: HistoryWindow
    let focus: LineDestination?
    @Binding var period: Period
    let privateAccess: Bool
    let loaded: Bool
    let issue: String?
    let retry: () -> Void
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Hold the data and the scale together so a refresh cannot move the
    // selection while the user scrolls to a metric farther down the list.
    private struct Selection {
        let window: HistoryWindow
        let sample: Sample
    }
    @State private var selection: Selection?
    @State private var expanded = Set<Metric>()
    @State private var opening: Metric?
    @State private var probeOrder: [Probe] = []
    @State private var focused = false
    @State private var missingSample = false
    @State private var arrivalDate: Date?

    private var window: HistoryWindow { selection?.window ?? live }
    private var cursor: Sample? { selection?.sample }
    private var active: Measurements { cursor?.metrics ?? window.latest }
    private var online: Bool { server.isOnline(at: monitor.lastContact ?? .now) }
    private var warning: Bool { online && server.metrics.needsAttention }
    private var ready: Bool { loaded && !window.samples.isEmpty }
    private var stacked: Bool { typeSize >= .xxLarge }
    private var wide: Bool { heightClass == .compact && !stacked }
    private var transition: Animation? { reduceMotion ? nil : .snappy(duration: 0.3, extraBounce: 0) }

    var body: some View {
        VStack(spacing: 0) {
            controls
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                        if issue != nil || monitor.problem != nil || (loaded && !ready) {
                            notices.padding(.horizontal, 6).padding(.vertical, 10)
                        }
                        VStack(spacing: 0) {
                            row(.cpu, detail: server.cores.map { Format.decimal($0, digits: 0) + " 核" })
                            Divider()
                            row(.memory, detail: capacity(.ram_used, .ram_total))
                            Divider()
                            row(.disk, detail: capacity(.disk_used, .disk_total))
                            Divider()
                            row(.upload)
                            Divider()
                            row(.download)
                        }
                        .metricGroup()
                        ForEach(probeOrder, id: \.self) { probe in
                            Section {
                                VStack(spacing: 0) {
                                    if let focus, focus.probe == probe, let interval = focus.interval,
                                       missingSample || (arrivalDate != nil && arrivalDate == cursor?.date) {
                                        originalSample(focus, interval: interval)
                                        Divider()
                                    }
                                    row(.ping(probe), title: "延迟")
                                    Divider()
                                    row(.loss(probe), title: "丢包率")
                                }
                                .metricGroup()
                            } header: {
                                sectionTitle(dashboard.name(for: probe))
                            }
                            .id(probe)
                        }
                        Section {
                            serverInfo
                        } header: {
                            sectionTitle("服务器信息")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 24)
                }
                .onChange(of: expanded) { old, new in
                    if let opened = new.subtracting(old).first {
                        withAnimation(transition) { proxy.scrollTo(opened) }
                    }
                }
                .onChange(of: loaded, initial: true) {
                    guard loaded, !focused, let focus else { return }
                    focused = true
                    if let interval = focus.interval {
                        if let sample = live.lastSample(for: focus.probe, in: interval) {
                            selection = Selection(window: live, sample: sample)
                            arrivalDate = sample.date
                        } else {
                            missingSample = true
                        }
                    }
                    proxy.scrollTo(focus.probe, anchor: .top)
                }
            }
        }
        .background(Color.page)
        .navigationSubtitle(server.subtitle)
        .onChange(of: window.probes, initial: true) {
            // Use the list order on entry. A new reading must not move a
            // line out from under a gesture on its plot.
            let current = server.probesByLoss.filter(window.probes.contains)
            var order = current + window.probes.filter { !current.contains($0) }
            if let focus, !order.contains(focus.probe) { order.append(focus.probe) }
            probeOrder = order
        }
        .onChange(of: period) { selection = nil; missingSample = false; focused = true; arrivalDate = nil }
        .onChange(of: selection != nil) { if selection != nil { missingSample = false } }
        .sensoryFeedback(.selection, trigger: selection != nil)
    }

    private func originalSample(_ focus: LineDestination, interval: DateInterval) -> some View {
        let range = interval.start.formatted(date: .omitted, time: .shortened) + " – " +
                    interval.end.formatted(date: .omitted, time: .shortened)
        let ping = (focus.reading.loss ?? 0) >= 100 ? "全丢包" : Format.metric(.ping(focus.probe), focus.reading.ping)
        let loss = Format.percent(focus.reading.loss, digits: 1)
        return VStack(alignment: .leading, spacing: 6) {
            Text("概览采样 · " + range).foregroundStyle(.secondary)
            Text("延迟 " + ping + " · 丢包 " + loss)
                .font(.subheadline.weight(.medium))
            if let cursor {
                Text("单机历史 · " + cursor.date.formatted(date: .omitted, time: .standard))
                    .foregroundStyle(.secondary).padding(.top, 4)
            } else if missingSample {
                Text("该时段没有单机历史，以下为最新读数。").foregroundStyle(.secondary)
            }
        }
        .font(.footnote).monospacedDigit()
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("originalSample")
    }

    private func sectionTitle(_ name: String) -> some View {
        Text(name)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, wide ? 5 : 14)
            .padding(.bottom, wide ? 4 : 8)
            .background(Color.page)
            .accessibilityAddTraits(.isHeader)
    }

    private var resumeButton: some View {
        Button {
            withAnimation(transition) { selection = nil }
        } label: {
            HStack(spacing: 6) {
                if typeSize.isAccessibilitySize {
                    Text("最新").fixedSize()
                } else {
                    Image(systemName: "arrow.uturn.forward.circle.fill")
                    Text("回到最新")
                }
            }
            .font(.subheadline.weight(.semibold))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel("回到最新")
        .accessibilityIdentifier("resumeLive")
    }

    private var controls: some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return layout {
            HStack(spacing: 4) {
                PeriodPicker(period: $period, privateAccess: privateAccess)
                    .frame(width: wide ? 292 : nil)
                if typeSize.isAccessibilitySize && cursor != nil { resumeButton }
            }
            .padding(.horizontal, 20)
            Group {
                if let cursor {
                    HStack(spacing: 8) {
                        if !typeSize.isAccessibilitySize {
                            resumeButton
                            Spacer(minLength: 0)
                        }
                        Text(sampleTime(cursor.date))
                            .fontWeight(.semibold)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .accessibilityLabel(Text(cursor.date, format: .dateTime.month().day().hour().minute().second()))
                            .accessibilityIdentifier("cursorTime")
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                } else {
                    let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                         : AnyLayout(HStackLayout(spacing: 16))
                    layout {
                        HStack(spacing: 6) {
                            Image(systemName: !online ? "minus.circle.fill" : warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(!online ? Color.alertRed : warning ? Color.amber : Color.ocean)
                                .accessibilityLabel(!online ? "离线" : warning ? "需关注" : "在线")
                            if !loaded && issue == nil {
                                ProgressView().controlSize(.small)
                            } else if let last = window.latestDate {
                                Text("\(Text(last, style: .relative))前上报")
                                    .foregroundStyle(.secondary)
                                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                                    .minimumScaleFactor(0.8)
                            } else {
                                Text("从未上报").foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: stacked || !ready ? nil : 140, alignment: .leading)
                        .frame(minHeight: 44)
                        if ready && !typeSize.isAccessibilitySize {
                            axis
                                .padding(.horizontal, 4)
                                .padding(.trailing, stacked ? 0 : 22)
                                .padding(.bottom, stacked ? 6 : 0)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 32)
        }
        .padding(.top, 5)
    }

    private var axis: some View {
        HStack(spacing: 0) {
            ForEach([0, 1, 2], id: \.self) { index in
                if index > 0 { Spacer(minLength: 1) }
                let date = window.domain.lowerBound.addingTimeInterval(Double(index) * period.seconds / 2)
                Text(date, format: period == .week ? .dateTime.month(.twoDigits).day(.twoDigits)
                                                   : .dateTime.hour().minute())
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .accessibilityHidden(true)
    }

    private var notices: some View {
        VStack(alignment: .leading) {
            if let problem = monitor.problem {
                Label(problem.localizedDescription, systemImage: "exclamationmark.triangle")
            }
            if let issue {
                HStack {
                    Text(issue).foregroundStyle(.secondary)
                    Spacer()
                    Button("重试", action: retry).buttonStyle(.bordered)
                }
            } else if loaded && window.samples.isEmpty {
                Text("该时段没有采样数据").foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
    }

    private func sampleTime(_ date: Date) -> String {
        if typeSize.isAccessibilitySize {
            return date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute().second())
        }
        return date.formatted(.dateTime.month().day().hour().minute().second())
    }

    private func capacity(_ used: Measurements.Field, _ total: Measurements.Field) -> String? {
        guard let value = active[used], let capacity = active[total], capacity > 0 else { return nil }
        return Format.bytes(value * 1048576) + " / " + Format.bytes(capacity * 1048576)
    }

    private func inspect(_ fraction: Double) {
        if let sample = window.sample(at: fraction), cursor?.date != sample.date {
            selection = Selection(window: window, sample: sample)
        }
    }

    private func toggle(_ item: Metric) {
        if expanded.contains(item) {
            withAnimation(transition) { _ = expanded.remove(item) }
            return
        }
        // Let the disclosure and the lightweight trace respond first. A
        // cold Swift Charts layout shouldn't block the opening animation.
        withAnimation(transition) {
            opening = item
            expanded.insert(item)
        } completion: {
            if opening == item {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { opening = nil }
            }
        }
    }

    private func row(_ item: Metric, title: String? = nil, detail: String? = nil) -> some View {
        let name = item.title(in: dashboard)
        let value = active.value(item)
        let lost = if case .ping(let probe) = item { (active.value(.loss(probe)) ?? 0) >= 100 } else { false }
        let number = lost ? "全丢包" : cursor != nil && value == nil ? "无记录" : Format.metric(item, value)
        let trend = window.trends[item]
        let valid = ready && trend?.points.isEmpty == false
        let open = valid && expanded.contains(item)
        let alarm = lost || item.needsAttention(value)
        let peak = trend?.peak.flatMap { point -> String? in
            let formatted = Format.metric(item, point.value)
            return formatted == number ? nil : "峰值 " + formatted
        }
        let caption: String? = {
            if case .loss = item, let high = trend?.peak?.value, high > 0, !open { return peak }
            return detail
        }()
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                             : AnyLayout(HStackLayout(spacing: 16))
        let loading = !loaded && issue == nil
        let label = layout {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Text(title ?? name).font(.subheadline)
                    Spacer(minLength: 0)
                    Text(number)
                        .font(.system(.body, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(alarm ? Color.amber : Color.primary)
                        .accessibilityIdentifier("reading-" + name)
                    if open && stacked { disclosure(open) }
                }
                .lineLimit(typeSize.isAccessibilitySize ? nil : (open ? 2 : 1))
                .minimumScaleFactor(0.78)
                if let caption {
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.84)
                }
            }
            .frame(width: stacked || (!ready && !loading) ? nil : 140, alignment: .leading)
            if ready && !(open && stacked) {
                HStack(spacing: 10) {
                    if valid, let trend {
                        GeometryReader { geometry in
                            MiniTrend(trend: trend, color: item.traceColor(for: trend), timeRange: window.domain,
                                      scale: 0...window.maximum(for: item), cursor: cursor?.date, grid: true,
                                      markLatest: window.latest.value(item) != nil)
                                .contentShape(.rect)
                                .gesture(ScrubGesture { x in
                                    inspect((x - 4) / max(geometry.size.width - 8, 1))
                                })
                        }
                        .frame(height: stacked ? 72 : 44)
                        .padding(.trailing, wide ? 38 : 0)
                        .opacity(open ? 0 : 1)
                        .allowsHitTesting(!open)
                        disclosure(open)
                    } else {
                        Spacer()
                        Text("无采样").foregroundStyle(.secondary).font(.footnote)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)

        return VStack(spacing: 0) {
            Group {
                if valid {
                    Button { toggle(item) } label: { label }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityValue([number, detail, peak, open ? "已展开" : nil].compactMap { $0 }.joined(separator: "，"))
                    .accessibilityHint(open ? "收起趋势图" : "展开趋势图，上下轻扫切换采样")
                    .accessibilityAdjustableAction { direction in
                        guard let last = window.samples.indices.last else { return }
                        let index = cursor.flatMap { point in window.samples.firstIndex { $0.date == point.date } } ?? last
                        switch direction {
                        case .increment where index == last:
                            selection = nil
                        case .increment, .decrement:
                            let next = direction == .increment ? index + 1 : max(0, index - 1)
                            selection = Selection(window: window, sample: window.samples[next])
                        @unknown default: break
                        }
                    }
                } else {
                    label
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(name)
                        .accessibilityValue([number, detail].compactMap { $0 }.joined(separator: "，"))
                }
            }
            .accessibilityIdentifier("metric-" + name)
            if open, let trend {
                HistoryCard(dashboard: dashboard, period: period, metric: item, trend: trend,
                            window: window, cursor: cursor?.date, opening: opening == item, inspect: inspect) { date in
                    if let sample = window.samples.first(where: { $0.date == date }) {
                        selection = Selection(window: window, sample: sample)
                    }
                }
                .compositingGroup()
                .transition(.opacity)
            }
        }
        .padding(.vertical, 10)
        .id(item)
    }

    private func disclosure(_ open: Bool) -> some View {
        Image(systemName: "chevron.down")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .rotationEffect(.degrees(open ? 180 : 0))
    }

    private var serverInfo: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !server.subtitle.isEmpty { LabeledContent("位置", value: server.subtitle) }
            if let os = server.os { LabeledContent("系统", value: os) }
            if let arch = server.arch { LabeledContent("架构", value: arch) }
            if let cpu = server.cpuModel { LabeledContent("处理器", value: cpu) }
            if let total = server.metrics[.net_tx_monthly] {
                LabeledContent("本月上传", value: Format.bytes(total))
            }
            if let total = server.metrics[.net_rx_monthly] {
                LabeledContent("本月下载", value: Format.bytes(total))
            }
            if let disk = server.metrics.diskIO {
                if let read = disk.read { LabeledContent("磁盘读取", value: Activity.io.formatted(read)) }
                if let write = disk.write { LabeledContent("磁盘写入", value: Activity.io.formatted(write)) }
                if let wait = disk.wait { LabeledContent("磁盘等待", value: Activity.wait.formatted(wait)) }
            }
            if let tcp = server.metrics[.tcp_conn] { LabeledContent("TCP 连接", value: Activity.tcp.formatted(tcp)) }
            if let udp = server.metrics[.udp_conn] { LabeledContent("UDP 连接", value: Activity.udp.formatted(udp)) }
            if let count = server.metrics[.processes] { LabeledContent("进程数", value: Format.decimal(count)) }
            if let boot = server.bootedAt, let last = server.lastUpdated, last >= boot {
                LabeledContent("运行时长", value: Format.uptime(since: boot, at: last))
            }
            if let last = server.lastUpdated {
                LabeledContent("上次上报", value: last.formatted(date: .numeric, time: .standard))
            }
        }
        .padding(.vertical, 16)
        .metricGroup()
    }
}

private extension View {
    func metricGroup() -> some View {
        padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.surface, in: .rect(cornerRadius: 24))
    }
}

// Only horizontal drags belong to the timelines. Vertical movement remains
// a normal scroll, even when the finger lands directly on a curve.
struct ScrubGesture: UIGestureRecognizerRepresentable {
    let onEditingChanged: ((Bool) -> Void)?
    let inspect: (CGFloat) -> Void

    init(onEditingChanged: ((Bool) -> Void)? = nil, inspect: @escaping (CGFloat) -> Void) {
        self.onEditingChanged = onEditingChanged
        self.inspect = inspect
    }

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
        case .began:
            onEditingChanged?(true)
            inspect(context.converter.localLocation.x)
        case .changed:
            inspect(context.converter.localLocation.x)
        case .ended, .cancelled, .failed:
            onEditingChanged?(false)
        default: break
        }
    }
}
#endif
