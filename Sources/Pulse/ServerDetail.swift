#if os(iOS)
import SwiftUI
import PulseCore

struct ServerDetail: View {
    let id: String
    let panel: Panel
    let focus: LineDestination?
    let rises: [Probe: LineSurvey.Line]
    @Environment(Monitor.self) private var monitor
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var period = Period.hour
    @State private var samples: [Sample] = []
    @State private var historyError: String?
    @State private var historyTime: Date?
    @State private var requestID = UUID()

    init(id: String, panel: Panel, rises: [LineSurvey.Line], focus: LineDestination? = nil) {
        self.id = id
        self.panel = panel
        self.rises = Dictionary(uniqueKeysWithValues: rises.filter { $0.server.id == id }.map { ($0.probe, $0) })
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
            MachineSnapshot(dashboard: dashboard, server: server, live: window, focus: focus, rises: rises, period: $period,
                           privateAccess: !panel.password.isEmpty, loaded: historyTime != nil,
                           issue: historyError, retry: { requestID = UUID() })
                .refreshable {
                    requestID = UUID()
                    await monitor.refresh()
                }
                .navigationTitle(server.name)
                .navigationBarTitleDisplayMode(typeSize.isAccessibilitySize ? .inline : .large)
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

private struct MachineSnapshot: View {
    let dashboard: Dashboard
    let server: Server
    let live: HistoryWindow
    let focus: LineDestination?
    let rises: [Probe: LineSurvey.Line]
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
    @State private var revealLine: Probe?
    @State private var probeOrder: [Probe] = []
    @State private var focused = false
    @State private var missingSample = false
    @State private var arrivalDate: Date?
    @State private var showingInfo = false
    @State private var revealed = false

    private var window: HistoryWindow { selection?.window ?? live }
    private var cursor: Sample? { selection?.sample }
    private var active: Measurements { cursor?.metrics ?? window.latest }
    private var online: Bool { server.isOnline(at: monitor.lastContact ?? .now) }
    private var attention: String? {
        guard online else { return nil }
        var notes = [String]()
        let readings = server.metrics
        let high = Metric.resources.filter { $0.needsAttention(readings.value($0)) }
        if !high.isEmpty {
            notes.append(high.map { $0.title(in: dashboard) }.joined(separator: "、") + "偏高")
        }
        let drops = readings.activeProbes.compactMap { readings.value(.loss($0)) }.filter { $0 > 0 }
        let full = drops.filter { $0 >= 100 }.count
        if full > 0 { notes.append("\(full) 条线路全丢包") }
        if drops.count > full { notes.append("\(drops.count - full) 条线路丢包") }
        if !rises.isEmpty { notes.append("\(rises.count) 条线路延迟升高") }
        return notes.isEmpty ? nil : notes.joined(separator: "，")
    }
    private var scaleWidth: CGFloat { stacked ? 72 : 54 }
    private var compactInset: CGFloat { expanded.contains(where: hasTrend) ? scaleWidth : 0 }
    private var ready: Bool { loaded && !window.samples.isEmpty }
    private var loading: Bool { !loaded && issue == nil }
    private var stacked: Bool { typeSize >= .xxLarge }
    private var wide: Bool { heightClass == .compact && !stacked }
    private var transition: Animation? { reduceMotion ? nil : .snappy(duration: 0.3, extraBounce: 0) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    if issue != nil || monitor.problem != nil || (loaded && !ready) {
                        notices.padding(.horizontal, 6)
                    }
                    resources
                    network
                    if !probeOrder.isEmpty { lines }
                    DisclosureGroup(isExpanded: $showingInfo) {
                        serverInfo
                    } label: {
                        Text("服务器信息").font(.headline)
                            .frame(minHeight: 48)
                    }
                    .padding(.vertical, 4)
                    .metricGroup()
                    .accessibilityIdentifier("serverInfo")
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 28)
                .frame(maxWidth: 790)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: expanded) { old, new in
                guard let opened = new.subtracting(old).first else { return }
                switch opened {
                case .ping, .loss: break
                default: withAnimation(transition) { proxy.scrollTo(opened) }
                }
            }
            .onChange(of: revealLine) {
                guard let probe = revealLine else { return }
                revealLine = nil
                withAnimation(transition) { proxy.scrollTo(probe, anchor: .top) }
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
        .safeAreaBar(edge: typeSize.isAccessibilitySize ? .bottom : .top, spacing: 0) {
            controls.padding(.horizontal, 22)
        }
        .background {
            LinearGradient(colors: [.pulse.opacity(0.085), .clear],
                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.42))
                .background(Color.page).ignoresSafeArea()
        }
        .navigationSubtitle(server.subtitle)
        .onChange(of: ready, initial: true) {
            guard ready, !revealed else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.42)) { revealed = true }
        }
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

    private var controls: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                                  : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            if let cursor {
                HStack(spacing: 6) {
                    Button {
                        select(nil)
                    } label: {
                        if typeSize.isAccessibilitySize {
                            Text("回到最新").font(.footnote.weight(.medium)).fixedSize().frame(minHeight: 44)
                        } else {
                            Label("回到最新", systemImage: "arrow.uturn.forward.circle.fill").frame(minHeight: 44)
                        }
                    }
                    .accessibilityLabel("回到最新")
                    .accessibilityIdentifier("resumeLive")
                    Text(sampleTime(cursor.date))
                        .monospacedDigit().lineLimit(typeSize.isAccessibilitySize && !Calendar.current.isDateInToday(cursor.date) ? 2 : 1)
                        .minimumScaleFactor(0.8)
                        .accessibilityLabel(Text(cursor.date, format: .dateTime.month().day().hour().minute().second()))
                        .accessibilityIdentifier("cursorTime")
                }
            } else {
                let note = attention
                HStack(spacing: 6) {
                    Image(systemName: !online ? "minus.circle.fill" : note == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(!online ? Color.alertRed : note == nil ? Color.ocean : Color.amber)
                        .accessibilityHidden(true)
                    Text(note ?? (online ? "在线" : "离线")).fixedSize(horizontal: false, vertical: true)
                    if loading {
                        ProgressView().controlSize(.small)
                    } else if let last = window.latestDate, !online || !typeSize.isAccessibilitySize {
                        ViewThatFits(in: .horizontal) {
                            Text("\(Text(last, style: .relative))前上报")
                                .foregroundStyle(.secondary).fixedSize(horizontal: !stacked, vertical: false)
                            if online { EmptyView() }
                        }
                    } else if window.latestDate == nil {
                        Text("从未上报").foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("reportStatus")
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            PeriodPicker(period: $period, privateAccess: privateAccess)
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
        }
        .font(.subheadline.weight(.medium))
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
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
        if Calendar.current.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .standard)
        }
        if typeSize.isAccessibilitySize {
            return date.formatted(.dateTime.month(.twoDigits).day(.twoDigits)) + "\n" +
                   date.formatted(date: .omitted, time: .standard)
        }
        return date.formatted(.dateTime.month().day().hour().minute().second())
    }

    private func capacity(_ used: Measurements.Field, _ total: Measurements.Field) -> String? {
        guard let value = active[used], let capacity = active[total], capacity > 0 else { return nil }
        return [value, capacity].map {
            let size = Format.byteParts($0 * 1048576)
            return size.value + "\u{00a0}" + size.unit
        }.joined(separator: " / ")
    }

    private func inspect(_ fraction: Double) {
        if let sample = window.sample(at: fraction), cursor?.date != sample.date {
            select(sample)
        }
    }

    private func select(_ sample: Sample?) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            selection = sample.map { Selection(window: window, sample: $0) }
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

    // MARK: Processor and storage

    private var resources: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                metricButton(.cpu, note: server.cores.map { Format.decimal($0, digits: 0) + " 核" }) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("CPU").font(.headline)
                            if !typeSize.isAccessibilitySize, let cores = server.cores {
                                Text(Format.decimal(cores, digits: 0) + " 核")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            number(.cpu, font: .title2)
                            disclosure(.cpu)
                        }
                        if typeSize.isAccessibilitySize, let cores = server.cores {
                            Text(Format.decimal(cores, digits: 0) + " 核")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                if isOpen(.cpu) {
                    chart(.cpu)
                } else if loading || hasTrend(.cpu) {
                    scrubArea {
                        trace(.cpu)
                    }
                    .frame(height: wide ? 52 : 70)
                    axis.padding(.trailing, compactInset).padding(.top, 2)
                }
            }
            .padding(.bottom, 10)
            .id(Metric.cpu)
            Divider()
            storage(.memory, used: .ram_used, total: .ram_total)
            Divider()
            storage(.disk, used: .disk_used, total: .disk_total)
        }
        .padding(.top, 6)
        .padding(.bottom, 4)
        .metricGroup()
    }

    private func storage(_ item: Metric, used: Measurements.Field, total: Measurements.Field) -> some View {
        let detail = capacity(used, total)
        let percent = active.value(item)
        let color = item.needsAttention(percent) ? Color.amber : Color.gauge
        let remaining: String? = {
            guard let used = active[used], let total = active[total], total > 0, total >= used else { return nil }
            return "可用 " + Format.bytes((total - used) * 1048576)
        }()
        return VStack(alignment: .leading, spacing: 4) {
            metricButton(item, note: [detail, remaining].compactMap { $0 }.joined(separator: "，")) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.title(in: dashboard)).font(.headline)
                        if !stacked, let detail {
                            Text(detail).foregroundStyle(.secondary).font(.subheadline)
                                .lineLimit(1).minimumScaleFactor(0.82)
                        }
                        Spacer(minLength: 4)
                        number(item)
                        disclosure(item)
                    }
                    if stacked, let detail {
                        Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let percent {
                        Meter(percent: percent, color: color)
                            .transaction { if cursor != nil { $0.disablesAnimations = true } }
                    } else {
                        Capsule().fill(.quaternary).frame(height: 6)
                    }
                }
            }
            if isOpen(item) {
                if let remaining { Text(remaining).font(.subheadline).foregroundStyle(.secondary) }
                chart(item)
            }
        }
        .padding(.vertical, 10)
        .id(item)
    }

    // MARK: One time scale for both directions

    private var network: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return VStack(alignment: .leading, spacing: 8) {
            layout {
                direction(.download)
                if !stacked { Divider() }
                direction(.upload)
            }
            .fixedSize(horizontal: false, vertical: true)
            if loading || hasTrend(.upload) || hasTrend(.download) {
                scrubArea {
                    VStack(spacing: 0) {
                        trace(.upload)
                        Divider()
                        trace(.download, flipped: true)
                    }
                }
                .frame(height: wide ? 58 : 78)
            }
            chart(.download, heading: "下载")
                .id(Metric.download)
            chart(.upload, heading: "上传")
                .id(Metric.upload)
        }
        .padding(.vertical, 15)
        .metricGroup()
    }

    private func direction(_ item: Metric) -> some View {
        let down = item == .download
        return metricButton(item) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: down ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                        .foregroundStyle(item.tint)
                    Text(down ? "下载" : "上传").font(.subheadline.weight(.medium))
                    Spacer(minLength: 2)
                    disclosure(item)
                }
                let rate = Format.speed(active.value(item))
                let unavailable = cursor != nil && active.value(item) == nil
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(unavailable ? "无记录" : rate.value)
                        .font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit()
                    Text(rate.unit).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.78)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Lines

    private var lines: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("线路").font(.headline).foregroundStyle(.primary)
                Spacer()
                if !stacked {
                    Text("延迟").frame(width: 92, alignment: .trailing)
                    Text("丢包").frame(width: 65, alignment: .trailing)
                    Spacer().frame(width: 24)
                }
            }
            .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
            .frame(minHeight: 40)
            .accessibilityAddTraits(.isHeader)
            ForEach(probeOrder, id: \.self) { probe in
                Divider()
                line(probe).id(probe)
            }
        }
        .padding(.vertical, 6)
        .metricGroup()
    }

    private func line(_ probe: Probe) -> some View {
        let ping = Metric.ping(probe)
        let loss = Metric.loss(probe)
        let name = dashboard.name(for: probe)
        let readings = [ping, loss].filter(hasTrend)
        let open = readings.contains(where: isOpen)
        let elevated = cursor == nil && rises[probe] != nil
        let note = [elevated ? "延迟升高" : nil, "延迟 " + reading(ping), "丢包 " + reading(loss)]
            .compactMap { $0 }.joined(separator: "，")
        return VStack(alignment: .leading, spacing: 0) {
            if let focus, focus.probe == probe, let interval = focus.interval,
               missingSample || (arrivalDate != nil && arrivalDate == cursor?.date) {
                originalSample(focus, interval: interval)
            }
            let row = lineSummary(probe, name: name, elevated: elevated, open: open,
                                  expandable: !readings.isEmpty)
            Group {
                if readings.isEmpty {
                    row.accessibilityElement(children: .ignore)
                } else {
                    Button {
                        // The expanded charts change the scrollable height.
                        // Reveal the row against the resulting content bounds.
                        withAnimation(transition, completionCriteria: .removed) {
                            if open { expanded.subtract(readings) }
                            else { expanded.formUnion(readings) }
                        } completion: {
                            if !open && !expanded.isDisjoint(with: readings) { revealLine = probe }
                        }
                    } label: { row }
                    .buttonStyle(.plain)
                    .accessibilityHint(open ? "收起这条线路" : "同时展开延迟和丢包趋势")
                }
            }
            .accessibilityIdentifier("route-" + probe.rawValue)
            .accessibilityLabel(name)
            .accessibilityValue(note + (open ? "，已展开" : ""))
            if open {
                if let median = rises[probe]?.median {
                    Text("近 \(dashboard.window.hours) 小时通常为 " + Format.metric(ping, median))
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("latencyBaseline-" + probe.rawValue)
                }
                ForEach(readings, id: \.self) { item in
                    VStack(spacing: 0) {
                        metricButton(item) {
                            HStack(spacing: 6) {
                                Text(item == ping ? "延迟" : "丢包率").font(.subheadline.weight(.medium))
                                Spacer()
                                if cursor != nil { number(item, font: .subheadline) }
                                disclosure(item)
                            }
                        }
                        chart(item)
                    }
                    .id(item)
                }
            }
        }
    }

    private func lineSummary(_ probe: Probe, name: String, elevated: Bool, open: Bool,
                             expandable: Bool) -> some View {
        let ping = Metric.ping(probe)
        let loss = Metric.loss(probe)
        let delay = active.value(ping)
        // Hold a shared scale throughout the selected period, including when
        // the cursor lands on a different report with a different slowest line.
        let latestPeak = probeOrder.compactMap { window.latest.value(.ping($0)) }.max() ?? 0
        let maxDelay = TrendScale(metric: ping, peak: max(200, latestPeak, window.maximum(for: ping))).maximum
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 0))
        return HStack(spacing: 8) {
            layout {
                VStack(alignment: .leading, spacing: 7) {
                    Text(name).font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    if probeOrder.count > 1 {
                        if let delay {
                            Meter(percent: 100 * delay / maxDelay, color: elevated ? .amber : .gauge)
                                .transaction { if cursor != nil { $0.disablesAnimations = true } }
                        } else {
                            Color.clear.frame(height: 6)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                let values = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                                         : AnyLayout(HStackLayout(spacing: 0))
                values {
                    HStack(spacing: 2) {
                        if stacked { Text("延迟 ").foregroundStyle(.secondary) }
                        if elevated { Image(systemName: "arrow.up.right").font(.caption.bold()) }
                        Text(reading(ping))
                    }
                    .foregroundStyle(fullLoss(ping) ? Color.alertRed : elevated ? Color.amber : Color.primary)
                    .frame(width: stacked ? nil : 92, alignment: .trailing)
                    HStack(spacing: 2) {
                        if stacked { Text("丢包 ") }
                        Text(reading(loss))
                    }
                    .padding(.leading, stacked && !typeSize.isAccessibilitySize ? 12 : 0)
                    .foregroundStyle(fullLoss(loss) ? Color.alertRed : loss.needsAttention(active.value(loss)) ? Color.amber : Color.secondary)
                    .frame(width: stacked ? nil : 65, alignment: .trailing)
                }
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .monospacedDigit().lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.76)
            }
            Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold)).foregroundStyle(open ? Color.pulse : Color.secondary)
                .rotationEffect(.degrees(open ? 180 : 0)).opacity(expandable ? 1 : 0)
                .frame(width: 16)
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(.rect)
    }

    // MARK: Shared inspection and disclosure

    private func hasTrend(_ item: Metric) -> Bool {
        ready && window.trends[item]?.points.isEmpty == false
    }

    private func isOpen(_ item: Metric) -> Bool {
        expanded.contains(item) && hasTrend(item)
    }

    private func fullLoss(_ item: Metric) -> Bool {
        if case .ping(let probe) = item { return (active.value(.loss(probe)) ?? 0) >= 100 }
        if case .loss = item { return (active.value(item) ?? 0) >= 100 }
        return false
    }

    private func reading(_ item: Metric) -> String {
        if case .ping = item, fullLoss(item) { return "全丢包" }
        let value = active.value(item)
        if cursor != nil && value == nil { return "无记录" }
        return Format.metric(item, value)
    }

    private func number(_ item: Metric, font: Font.TextStyle = .body) -> some View {
        let high = item.needsAttention(active.value(item))
        return Text(reading(item))
            .font(.system(font, design: .rounded, weight: .semibold))
            .foregroundStyle(fullLoss(item) ? Color.alertRed : high ? Color.amber : Color.primary)
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.74)
    }

    @ViewBuilder private func disclosure(_ item: Metric) -> some View {
        if loading || hasTrend(item) {
            Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(isOpen(item) ? Color.pulse : Color.secondary)
                .rotationEffect(.degrees(isOpen(item) ? 180 : 0))
                .opacity(loading ? 0 : 1)
                .accessibilityHidden(true)
        }
    }

    private func metricButton<Content: View>(_ item: Metric, note: String? = nil,
                                             @ViewBuilder content: () -> Content) -> some View {
        let label = content()
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        let number = reading(item)
        let peak = window.trends[item]?.peak.flatMap { point -> String? in
            let value = Format.metric(item, point.value)
            return value == number ? nil : "峰值 " + value
        }
        let open = isOpen(item)
        let name = item.title(in: dashboard)
        let detail = [number, note, peak, open ? "已展开" : nil]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "，")
        return Group {
            if hasTrend(item) {
                Button { toggle(item) } label: { label }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityValue(detail)
                    .accessibilityHint(open ? "收起趋势图" : "展开趋势图，上下轻扫切换采样")
                    .accessibilityAdjustableAction { direction in
                        guard let last = window.samples.indices.last else { return }
                        let index = cursor.flatMap { point in window.samples.firstIndex { $0.date == point.date } } ?? last
                        switch direction {
                        case .increment where index == last:
                            select(nil)
                        case .increment, .decrement:
                            let next = direction == .increment ? index + 1 : max(0, index - 1)
                            select(window.samples[next])
                        @unknown default: break
                        }
                    }
            } else {
                label.accessibilityElement(children: .ignore)
                    .accessibilityLabel(name)
                    .accessibilityValue(detail)
            }
        }
        .accessibilityIdentifier("metric-" + name)
    }

    private func scrubArea<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let plot = content()
        return GeometryReader { proxy in
            plot
                .overlay(alignment: .trailing) {
                    // Reveal the existing canvas without rerasterizing its paths.
                    if !reduceMotion {
                        Color.surface
                            .scaleEffect(x: revealed ? 0 : 1, anchor: .trailing)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(.rect)
                .onTapGesture { point in inspect((point.x - 4) / max(1, proxy.size.width - 8)) }
                .gesture(ScrubGesture { x in inspect((x - 4) / max(1, proxy.size.width - 8)) })
        }
        .padding(.trailing, compactInset)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func trace(_ item: Metric, flipped: Bool = false) -> some View {
        if let trend = window.trends[item], !trend.points.isEmpty {
            MiniTrend(trend: trend, color: item.tint, timeRange: window.domain,
                      scale: 0...window.maximum(for: item), cursor: cursor?.date,
                      grid: true, markLatest: window.latest.value(item) != nil, flipped: flipped)
        } else {
            Color.clear
        }
    }

    @ViewBuilder private func chart(_ item: Metric, heading: String? = nil) -> some View {
        if isOpen(item), let trend = window.trends[item] {
            VStack(alignment: .leading, spacing: 0) {
                if let heading {
                    HStack {
                        Text(heading).font(.subheadline.weight(.semibold))
                        Spacer()
                        number(item, font: .subheadline)
                    }
                    .foregroundStyle(item.tint)
                    .padding(.top, 8)
                }
                HistoryCard(dashboard: dashboard, period: period, metric: item, trend: trend,
                            window: window, cursor: cursor?.date, opening: opening == item, scaleWidth: scaleWidth, inspect: inspect) { date in
                    if let sample = window.samples.first(where: { $0.date == date }) {
                        select(sample)
                    }
                }
            }
            .compositingGroup()
            .transition(.opacity)
        }
    }

    private var serverInfo: some View {
        VStack(alignment: .leading, spacing: 14) {
            LabeledContent("名称", value: server.name)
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
        .padding(.vertical, 14)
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
