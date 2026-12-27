#if os(iOS)
import SwiftUI
import PulseCore

struct ServerDetail: View {
    let id: String
    let focus: LineDestination?
    let rises: [Probe: LineSurvey.Line]
    @Environment(Monitor.self) private var monitor
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var period = Period.hour
    @State private var history: HistorySeries?
    @State private var historyError: PanelError?
    @State private var requestID = UUID()
    @State private var forceRequest = false

    init(id: String, rises: [LineSurvey.Line], focus: LineDestination? = nil) {
        self.id = id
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
            // Change the samples, time scale and label together when the request finishes.
            let displayed = history?.period ?? period
            let window = HistoryWindow(history: history?.samples ?? [], server: server, period: displayed,
                                       fetched: history?.fetched ?? .now, probeSummary: history?.probeSummary)
            MachineSnapshot(dashboard: dashboard, server: server, live: window, focus: focus, rises: rises,
                           period: displayed, requestedPeriod: $period,
                           privateAccess: allowsWeek(server), loaded: history != nil,
                           issue: historyError?.localizedDescription, retry: reload)
                .refreshable {
                    reload()
                    await monitor.refresh()
                }
                .navigationTitle(server.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.fill" : "pin") {
                            monitor.togglePin(id)
                        }
                        .contentTransition(reduced ? .identity : .symbolEffect(.replace))
                        .accessibilityIdentifier("pin")
                        .sensoryFeedback(.selection, trigger: pinned)
                    }
                }
                .onChange(of: period) {
                    forceRequest = false
                    requestID = UUID()
                }
                .task(id: phase == .active ? requestID : nil) {
                    guard phase == .active else { return }
                    while !Task.isCancelled {
                        await loadHistory()
                        if historyError?.deniesAccess == true { return }
                        let delay = historyError == nil ? history?.expires.timeIntervalSinceNow ?? 60 : 60
                        do { try await Task.sleep(for: .seconds(max(1, delay))) } catch { return }
                    }
                }
        } else {
            ContentUnavailableView("服务器不可用", systemImage: "server.rack",
                                   description: Text("此服务器已移除或不再可见。"))
        }
    }

    private func reload() {
        forceRequest = true
        requestID = UUID()
    }

    private func allowsWeek(_ server: Server) -> Bool {
        switch server.backend {
        case .nezha: false
        case .monitor: (server.historyDays ?? 0) >= 7
        case .komari, .lite: true
        case .cf:
            if let site = monitor.context(for: server)?.panel { site.account != nil || !site.password.isEmpty }
            else { false }
        }
    }

    private func loadHistory() async {
        guard let server = monitor.dashboard?.server(id: id), let target = monitor.context(for: server) else { return }
        let requested = period
        let force = forceRequest
        forceRequest = false
        historyError = nil
        do {
            let series = try await target.store.load(id: target.id, period: requested, force: force,
                                                     capacities: server.metrics)
            guard !Task.isCancelled, requested == period else { return }
            history = series
            monitor.recordLines(series, for: server)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, requested == period else { return }
            let failure = error as? PanelError ?? .network
            if target.panel.account != nil, failure == .access {
                monitor.signOut(from: target.panel, expired: true)
                return
            }
            if history?.period != requested || failure.deniesAccess {
                history = nil
            }
            historyError = failure
        }
    }
}

private struct MachineSnapshot: View {
    @Environment(\.pulseTheme) private var theme
    let dashboard: Dashboard
    let server: Server
    let live: HistoryWindow
    let focus: LineDestination?
    let rises: [Probe: LineSurvey.Line]
    let period: Period
    @Binding var requestedPeriod: Period
    let privateAccess: Bool
    let loaded: Bool
    let issue: String?
    let retry: () -> Void
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var statusIconWidth: CGFloat = 18

    private enum Block { case lines, plan }

    // Hold the data and the scale together so a refresh cannot move the
    // selection while the user scrolls to a metric farther down the list.
    private struct Selection {
        let window: HistoryWindow
        let sample: Sample
    }
    @State private var selection: Selection?
    @State private var expanded = Set<Metric>()
    @State private var activeProbe: Probe?
    @State private var showingPlan = false
    @State private var probeOrder: [Probe] = []
    @State private var focused = false
    @State private var missingSample = false
    @State private var arrivalDate: Date?
    @State private var revealed = false

    private var window: HistoryWindow { selection?.window ?? live }
    private var cursor: Sample? { selection?.sample }
    private var latencyOnly: Bool { server.backend == .nezha }
    private var active: Measurements { latencyOnly ? server.metrics : cursor?.metrics ?? window.latest }
    private var lastReport: Date? { latencyOnly ? server.lastUpdated : window.latestDate }
    private var online: Bool { server.isOnline(at: monitor.lastContact ?? .now) }
    private var attention: String? {
        online ? server.metrics.attentionSummary(elevatedRoutes: rises.count) : nil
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
                VStack(spacing: theme.compact ? 8 : 12) {
                    if issue != nil || monitor.problem != nil || (loaded && !ready) {
                        notices.padding(.horizontal, 6)
                    }
                    ForEach(theme.detail, id: \.self) { block in
                        switch block {
                        case "resources":
                            VStack(spacing: 0) {
                                resources
                                network {
                                    withAnimation(transition) {
                                        showingPlan = true
                                        proxy.scrollTo(Block.plan, anchor: .top)
                                    }
                                }
                            }
                            .metricGroup()
                        case "lines":
                            if !probeOrder.isEmpty { lines.id(Block.lines) }
                        case "plan":
                            MachinePlan(server: server, date: monitor.lastContact ?? .now, expanded: $showingPlan)
                                .id(Block.plan)
                        case "machine":
                            additional
                            MachineInformation(server: server, sample: latencyOnly ? nil : cursor?.metrics).equatable()
                        default: EmptyView()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 28)
                .frame(maxWidth: 790)
                .frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectStyle(.hard, for: .top)
            .onChange(of: expanded) { old, new in
                guard let opened = new.subtracting(old).first else { return }
                withAnimation(transition) { proxy.scrollTo(opened) }
            }
            .onChange(of: activeProbe) { before, after in
                if before == nil, after != nil, focus == nil {
                    withAnimation(transition) { proxy.scrollTo(Block.lines) }
                }
            }
            .onChange(of: loaded, initial: true) {
                guard loaded else { selection = nil; return }
                guard !focused, let focus else { return }
                focused = true
                if let interval = focus.interval {
                    if let sample = live.lastSample(for: focus.probe, in: interval) {
                        selection = Selection(window: live, sample: sample)
                        arrivalDate = sample.date
                    } else {
                        missingSample = true
                    }
                }
                activeProbe = focus.probe
                proxy.scrollTo(Block.lines, anchor: .top)
            }
        }
        .readingColors(theme.design.skin)
        .safeAreaBar(edge: .top, spacing: 0) {
            controls.padding(.horizontal, 22)
        }
        .background {
            if let skin = theme.design.skin {
                ThemePage(skin: skin).ignoresSafeArea()
            } else {
                LinearGradient(colors: [theme.accent.opacity(0.085), .clear],
                               startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.42))
                    .background(Color.page).ignoresSafeArea()
            }
        }
        .navigationSubtitle(server.subtitle)
        .onChange(of: ready, initial: true) {
            guard ready, !revealed else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.42)) { revealed = true }
        }
        .onChange(of: window.probes, initial: true) {
            // Use the list order on entry. A new reading must not move a
            // line out from under a gesture on its plot.
            var order = window.probes
            if let focus, !order.contains(focus.probe) { order.append(focus.probe) }
            if let activeProbe, !order.contains(activeProbe) { self.activeProbe = nil }
            probeOrder = order
        }
        .onChange(of: requestedPeriod) { selection = nil; missingSample = false; focused = true; arrivalDate = nil }
        .onChange(of: period) { selection = nil }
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
            Text("延迟 " + ping + (latencyOnly ? "" : " · 丢包 " + loss))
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
                let symbol = !online ? "minus.circle.fill" : note == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                HStack(spacing: 6) {
                    // Replace the symbol in place. The label and report age
                    // must change together without sliding across each other.
                    Image(systemName: symbol)
                        .frame(width: statusIconWidth)
                        .foregroundStyle(!online ? Color.alertRed : note == nil ? Color.ocean : Color.amber)
                        .contentTransition(.identity)
                        .symbolEffect(.pulse.wholeSymbol, options: .speed(1.8), value: reduceMotion ? nil : symbol)
                        .background {
                            if online && note == nil && monitor.problem == nil {
                                SignalRing(color: .ocean).frame(width: 22, height: 22)
                            }
                        }
                        .accessibilityHidden(true)
                    let status = note ?? (online ? "在线" : "离线")
                    let count = status.split(separator: "，").count
                    ViewThatFits(in: .horizontal) {
                        Text(status).fixedSize()
                        Text(count > 1 ? "\(count) 项需关注" : status)
                            .lineLimit(1).minimumScaleFactor(0.74)
                    }
                    .accessibilityLabel(status)
                    .layoutPriority(1)
                    if loading {
                        ProgressView().controlSize(.small)
                    } else if let last = lastReport, !typeSize.isAccessibilitySize && note == nil {
                        ViewThatFits(in: .horizontal) {
                            Text("\(Text(last, style: .relative))前上报")
                                .foregroundStyle(.secondary).fixedSize(horizontal: !stacked, vertical: false)
                            if online { EmptyView() }
                        }
                    } else if lastReport == nil {
                        Text("从未上报").foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("reportStatus")
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            PeriodPicker(period: $requestedPeriod, displayed: period, privateAccess: privateAccess)
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
        }
        .font(.subheadline.weight(.medium))
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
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
                Text(latencyOnly ? "该时段没有线路采样" : "该时段没有采样数据").foregroundStyle(.secondary)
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
        withAnimation(transition) {
            if !expanded.insert(item).inserted { expanded.remove(item) }
        }
    }

    // MARK: Processor and storage

    private var resources: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        return VStack(spacing: 6) {
            layout {
                ForEach(Metric.resources.indices, id: \.self) { index in
                    let item = Metric.resources[index]
                    resource(item, index: index)
                }
            }
            if (loading && !latencyOnly) || Metric.resources.contains(where: hasTrend) {
                let traces = Metric.resources.enumerated().map { index, item in
                    SharedPlot.Series(index: index, values: window.trends[item])
                }
                scrubArea {
                    SharedPlot(series: traces, domain: window.domain, maximum: 100,
                               cursor: cursor?.date, latest: window.latestDate)
                }
                .frame(height: wide ? 46 : 55)
                if probeOrder.isEmpty { axis.padding(.trailing, compactInset) }
            }
            ForEach(Metric.resources, id: \.self) { item in
                chart(item)
            }
        }
        .padding(.top, 12)
    }

    private func freeSpace(_ key: Metric) -> String? {
        guard key != .cpu,
              let used = active[key == .memory ? .ram_used : .disk_used],
              let total = active[key == .memory ? .ram_total : .disk_total], total > 0, used <= total else { return nil }
        return "可用 " + Format.bytes((total - used) * 1048576)
    }

    private func resource(_ item: Metric, index: Int) -> some View {
        let detail: String? = switch item {
        case .cpu: server.cores.map { Format.decimal($0, digits: 0) + " 核" }
        case .memory: capacity(.ram_used, .ram_total)
        default: capacity(.disk_used, .disk_total)
        }
        let note = [detail, freeSpace(item)].compactMap { $0 }.joined(separator: "，")
        return metricButton(item, note: note) { value in
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    TraceKey(index: index)
                    Text(item.title(in: dashboard)).font(theme.letter(.subheadline.weight(.semibold), size: 17, relativeTo: .subheadline))
                    Spacer(minLength: 1)
                    disclosure(item)
                }
                if theme.design.gauge == .ring && !stacked {
                    ReadingRing(value: active.value(item), digits: 1).frame(maxWidth: .infinity)
                        .transaction { if cursor != nil { $0.disablesAnimations = true } }
                } else {
                    number(item, value: value, font: .title3)
                    if theme.design.gauge != .value {
                        Meter(percent: active.value(item) ?? 0, height: 5)
                            .transaction { if cursor != nil { $0.disablesAnimations = true } }
                    }
                }
                Text(detail ?? "—").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(stacked ? nil : 1).minimumScaleFactor(0.72)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: One time scale for both directions

    private func network(jump: @escaping () -> Void) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                             : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 0) {
            layout {
                direction(.download)
                direction(.upload)
            }
            if (loading && !latencyOnly) || hasTrend(.upload) || hasTrend(.download) {
                scrubArea {
                    VStack(spacing: 0) {
                        trace(.upload)
                        Divider()
                        trace(.download, flipped: true)
                    }
                }
                .frame(height: wide ? 42 : 46)
                .padding(.bottom, 5)
            }
            chart(.download)
            chart(.upload)
            if server.plan.limit != nil || server.plan.expiry != nil {
                Divider()
                Button(action: jump) {
                    layout {
                        if server.plan.showsTraffic {
                            Text(server.balanceLabel).foregroundStyle(server.balanceTint)
                        }
                        if !stacked { Spacer(minLength: 0) }
                        if server.plan.showsExpiry {
                            Text(server.plan.countdown(at: monitor.lastContact ?? .now))
                                .foregroundStyle(server.plan.expiryTint(at: monitor.lastContact ?? .now))
                        }
                        DisclosureArrow()
                    }
                    .font(.subheadline.weight(.medium)).monospacedDigit()
                    .lineLimit(stacked ? nil : 1).minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(ReadingPress(tint: .pulse))
                .accessibilityIdentifier("planShortcut")
            }
        }
        .padding(.bottom, 3)
    }

    private func direction(_ item: Metric) -> some View {
        let down = item == .download
        return metricButton(item) { value in
            HStack(spacing: 5) {
                Image(systemName: down ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                    .foregroundStyle(item.tint)
                LiveNumber(value)
                    .font(.system(.headline, design: .rounded, weight: .semibold))
                    .lineLimit(stacked ? nil : 1).minimumScaleFactor(0.78)
                Spacer(minLength: 0)
                disclosure(item)
            }
        }
    }

    // MARK: Lines

    private var lossHeading: String {
        server.backend == .monitor && cursor == nil ? "区间丢包率" : "丢包率"
    }

    private var lines: some View {
        let traces = probeOrder.enumerated().map { index, probe in
            SharedPlot.Series(index: index, values: window.trends[.ping(probe)], loss: window.trends[.loss(probe)])
        }
        let range = window.latencyRange
        return VStack(alignment: .leading, spacing: 0) {
            if let focus, let interval = focus.interval,
               missingSample || (arrivalDate != nil && arrivalDate == cursor?.date) {
                originalSample(focus, interval: interval)
                Divider()
            }
            HStack(spacing: 4) {
                Text("线路").font(theme.letter(.headline, size: 20, relativeTo: .headline))
                    .marked(theme.design.skin, color: 3).foregroundStyle(.primary)
                if !stacked, let range {
                    Text(Format.decimal(range.lowerBound) + "–" + Format.decimal(range.upperBound) + " ms")
                        .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
                }
                Spacer()
                if !stacked {
                    Text("延迟").frame(width: 92, alignment: .trailing)
                    if !latencyOnly {
                        Text(lossHeading).lineLimit(1).minimumScaleFactor(0.8)
                            .frame(width: 66, alignment: .trailing)
                    }
                }
            }
            .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
            .frame(minHeight: 34)
            .accessibilityAddTraits(.isHeader)

            ForEach(probeOrder.indices, id: \.self) { index in
                let probe = probeOrder[index]
                Divider()
                route(probe, index: index)
            }

            if loading || probeOrder.contains(where: { hasTrend(.ping($0)) || hasTrend(.loss($0)) }) {
                scrubArea {
                    SharedPlot(series: traces, domain: window.domain, maximum: range?.upperBound ?? 1,
                               minimum: range?.lowerBound ?? 0,
                               cursor: cursor?.date, latest: window.latestDate,
                               focused: activeProbe.flatMap { probeOrder.firstIndex(of: $0) }, showsLoss: !latencyOnly)
                }
                .frame(height: (wide ? 70 : 82) + CGFloat(probeOrder.count) * 10)
                .padding(.top, 4)
                axis.padding(.trailing, compactInset)
            }
            if let probe = activeProbe {
                routeStats(probe)
                    .id(probe)
                    .transition(DetailReveal())
            }
        }
        .padding(.top, 5)
        .padding(.bottom, 12)
        .metricGroup()
    }

    private func route(_ probe: Probe, index: Int) -> some View {
        let ping = Metric.ping(probe)
        let loss = Metric.loss(probe)
        let name = server.name(for: probe, on: dashboard)
        let open = activeProbe == probe
        let elevated = cursor == nil && rises[probe] != nil
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                             : AnyLayout(HStackLayout(spacing: 4))
        let delayText = reading(ping)
        let lossText = reading(loss)
        let note = [elevated ? "延迟升高" : nil, "延迟 " + delayText, latencyOnly ? nil : lossHeading + " " + lossText]
            .compactMap { $0 }.joined(separator: "，")
        let label = layout {
            HStack(spacing: 7) {
                TraceKey(index: index)
                Text(name).font(.subheadline.weight(open ? .bold : .medium))
                    .foregroundStyle(open ? TraceKey.color(index) : Color.primary)
                    .lineLimit(stacked || open ? nil : 1).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 3) {
                if stacked { Text("延迟").foregroundStyle(.secondary) }
                if elevated { Image(systemName: "arrow.up.right").font(.caption.bold()) }
                Text(delayText)
            }
            .foregroundStyle(fullLoss(ping) ? Color.alertRed : elevated ? Color.amber : Color.primary)
            .frame(width: stacked ? nil : 92, alignment: .trailing)
            if !latencyOnly {
                HStack(spacing: 3) {
                    if stacked { Text(lossHeading) }
                    Text(lossText)
                }
                .foregroundStyle(fullLoss(loss) ? Color.alertRed : loss.needsAttention(active.value(loss)) ? Color.amber : Color.secondary)
                .frame(width: stacked ? nil : 66, alignment: .trailing)
            }
        }
        .font(.system(.subheadline, design: .rounded, weight: .semibold))
        .monospacedDigit().lineLimit(stacked ? nil : 1).minimumScaleFactor(0.8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
        return Group {
            if hasTrend(ping) || hasTrend(loss) {
                Button {
                    withAnimation(transition) { activeProbe = open ? nil : probe }
                } label: { label }
                .buttonStyle(ReadingPress(tint: TraceKey.color(index), selected: open))
                .accessibilityHint(open ? "显示全部线路" : "突出这条线路并查看统计")
                .accessibilityAddTraits(open ? .isSelected : [])
                .accessibilityAdjustableAction(adjustSelection)
            } else {
                label.accessibilityElement(children: .ignore)
            }
        }
        .accessibilityIdentifier("route-" + probe.rawValue)
        .accessibilityLabel(name)
        .accessibilityValue(note)
    }

    private func routeStats(_ probe: Probe) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let median = rises[probe]?.median {
                Text("近 \(dashboard.window.hours) 小时通常为 " + Format.metric(.ping(probe), median))
                    .foregroundStyle(.secondary).accessibilityIdentifier("latencyBaseline-" + probe.rawValue)
            }
            if let trend = window.trends[.ping(probe)], let stats = trend.latencyDistribution {
                let median = Format.metric(.ping(probe), stats.median)
                let p95 = Format.metric(.ping(probe), stats.p95)
                Text("中位 \(median)    P95 \(p95)    \(trend.points.count) 次采样")
                    .foregroundStyle(.secondary).accessibilityIdentifier("latencyDistribution")
            }
            ForEach([Metric.ping(probe), .loss(probe)], id: \.self) { item in
                if let trend = window.trends[item], let peak = trend.peak {
                    let name = item == .ping(probe) ? "延迟" : "丢包"
                    let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                         : AnyLayout(HStackLayout(spacing: 5))
                    layout {
                        Text("平均" + name + " " + Format.metric(item, trend.mean)).foregroundStyle(.secondary)
                        if !stacked { Spacer(minLength: 0) }
                        if trend.points.contains(where: { $0.value != peak.value }) {
                            Button {
                                select(window.samples.first { $0.date == peak.date })
                            } label: {
                                Label("峰值 " + Format.metric(item, peak.value), systemImage: "scope")
                                    .frame(minHeight: 44).contentShape(.rect)
                            }
                            .accessibilityLabel(name + "峰值 " + Format.metric(item, peak.value))
                            .accessibilityIdentifier("peak-" + item.title(in: dashboard, for: server))
                        } else {
                            Text("\(trend.points.count) 次采样").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .font(.footnote.monospacedDigit()).padding(.top, 10)
    }

    private func adjustSelection(_ direction: AccessibilityAdjustmentDirection) {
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

    // MARK: Activity

    private var additional: some View {
        Group {
            activity("负载与进程", symbol: "cpu", id: "workload",
                     rows: [[.load1, .load5, .load15], [.processes, .tcp, .udp], [.swap]])
            activity("磁盘读写", symbol: "internaldrive", id: "diskActivity",
                     rows: [[.readBytes, .writeBytes], [.reads, .writes], [.wait, .utilization]])
        }
    }

    @ViewBuilder private func activity(_ title: String, symbol: String, id: String,
                                        rows: [[AdditionalReading]]) -> some View {
        let available = rows.map { row in row.filter { item in
            server.metrics.reading(item) != nil || hasTrend(.extra(item))
        } }.filter { !$0.isEmpty }
        if !available.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                MachineHeader(title, symbol: symbol, id: id)
                ForEach(available, id: \.self) { row in
                    Divider()
                    let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                         : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
                    layout {
                        ForEach(row, id: \.self) { item in
                            let metric = Metric.extra(item)
                            metricButton(metric) { value in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 4) {
                                        Text(item.title).font(.footnote).foregroundStyle(.secondary)
                                        Spacer(minLength: 0)
                                        disclosure(metric)
                                    }
                                    HStack(spacing: 8) {
                                        number(metric, value: value, font: .headline)
                                        if item == .swap, let detail = capacity(.swap_used, .swap_total) {
                                            Text(detail).font(.footnote).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    ForEach(row, id: \.self) { item in
                        chart(.extra(item))
                    }
                }
            }
            .padding(.vertical, 15)
            .metricGroup()
        }
    }

    // MARK: Shared inspection and disclosure

    private func hasTrend(_ item: Metric) -> Bool {
        guard ready else { return false }
        if case .extra(let reading) = item { return window.additional.contains(reading) }
        return window.trends[item]?.points.isEmpty == false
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
        var value = active.value(item)
        if latencyOnly, case .ping = item { value = (cursor?.metrics ?? window.latest).value(item) }
        if case .extra = item, cursor == nil, value == nil { value = server.metrics.value(item) }
        if cursor != nil && value == nil { return "无记录" }
        return Format.metric(item, value)
    }

    private func number(_ item: Metric, value: String, font: Font.TextStyle) -> some View {
        let high = item.needsAttention(active.value(item))
        return LiveNumber(value)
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
                                             @ViewBuilder content: (String) -> Content) -> some View {
        let number = reading(item)
        let label = content(number)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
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
                    .buttonStyle(ReadingPress(tint: item.tint, selected: open, verticalOutset: 4))
                    .accessibilityLabel(name)
                    .accessibilityValue(detail)
                    .accessibilityHint(open ? "收起趋势图" : "展开趋势图，上下轻扫切换采样")
                    .accessibilityAdjustableAction(adjustSelection)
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
            ZStack {
                plot.id(period).transition(.opacity)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: period)
            .overlay {
                if !revealed && (loading || !reduceMotion) {
                    PlotGuide().transition(.opacity)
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

    @ViewBuilder private func chart(_ item: Metric) -> some View {
        if isOpen(item) {
            let trend = window.trends[item] ?? Trend(samples: window.samples, metric: item)
            VStack(alignment: .leading, spacing: 0) {
                if Metric.resources.contains(item) {
                    Divider().padding(.top, 6)
                    if let text = freeSpace(item) {
                        Text(text).font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                    }
                }
                HStack {
                    Text(item.title(in: dashboard)).font(theme.letter(.subheadline.weight(.semibold), size: 17, relativeTo: .subheadline))
                    Spacer()
                    number(item, value: reading(item), font: .subheadline)
                }
                .foregroundStyle(item.tint)
                .padding(.top, 8)
                HistoryCard(dashboard: dashboard, period: period, metric: item, trend: trend,
                            window: window, cursor: cursor?.date, scaleWidth: scaleWidth, inspect: inspect) { date in
                    if let sample = window.samples.first(where: { $0.date == date }) {
                        select(sample)
                    }
                }
            }
            .id(item)
            .transition(DetailReveal())
        }
    }
}

// Clip to the space the stack is revealing so labels never cross into the next row.
private struct DetailReveal: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        let visible: CGFloat = phase.isIdentity ? 1 : 0
        content
            .clipShape(Rectangle().scale(x: 1, y: visible, anchor: .top))
            .opacity(visible)
    }
}

// Reserve the real plot's footprint and grid during the first request.
// A loading state must never look like a measurement.
private struct PlotGuide: View {
    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4)
            var grid = Path()
            for i in 0...4 {
                let x = rect.minX + rect.width * CGFloat(i) / 4
                grid.move(to: CGPoint(x: x, y: rect.minY))
                grid.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
            for i in 0...2 {
                let y = rect.minY + rect.height * CGFloat(i) / 2
                grid.move(to: CGPoint(x: rect.minX, y: y))
                grid.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
            context.stroke(grid, with: .color(.secondary.opacity(0.24)), style: StrokeStyle(lineWidth: 0.7, dash: [2, 3]))
        }
        .background(Color.surface)
        .allowsHitTesting(false)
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
