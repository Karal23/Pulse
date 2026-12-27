#if os(iOS)
import SwiftUI
import PulseCore

struct LineDestination: Hashable {
    let server: String
    let probe: Probe
    let interval: DateInterval?
    let reading: LineSurvey.Reading
}

struct LinesView: View {
    @Environment(\.pulseTheme) private var theme
    let cluster: Cluster
    let dashboard: Dashboard
    let survey: LineSurvey
    let active: Bool
    @Binding var path: NavigationPath
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var selection: Selection?
    @State private var showInfo = false
    @State private var search = ""
    @State private var order = [String: Int]()
    @State private var loadingLines = false
    @State private var failedLines = 0
    @Environment(\.scenePhase) private var scenePhase

    private struct Selection {
        let survey: LineSurvey
        let index: Int
    }

    private var snapshot: LineSurvey { selection?.survey ?? survey }
    private var selected: Int? { selection?.index }
    private var stacked: Bool { type >= .xxLarge }

    private var servers: [Server] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return cluster.members.filter { query.isEmpty || $0.matches(query) }
            .sorted { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
    }

    var body: some View {
        let rows = servers
        let visible = search.isEmpty ? snapshot : snapshot.filtered(to: Set(rows.map(\.id)))
        let groups = Dictionary(grouping: visible.lines) { $0.server.id }
        return List {
            if monitor.problem != nil { SyncNotice().listRowBackground(Color.clear) }
            if failedLines > 0 {
                Button("\(failedLines) 台线路读取失败，轻点重试", systemImage: "arrow.clockwise") {
                    Task { failedLines = await monitor.loadLines(force: true) }
                }
                .foregroundStyle(Color.amber)
                .listRowBackground(Color.clear)
            }
            if loadingLines && snapshot.lines.isEmpty {
                ProgressView("正在读取线路…").frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            } else if snapshot.lines.isEmpty {
                ContentUnavailableView("暂无线路读数", systemImage: "waveform.path.ecg",
                    description: Text(cluster.online.isEmpty ? "当前没有在线节点。" : "没有可用的延迟或丢包读数。"))
                    .listRowBackground(Color.clear)
            } else if rows.isEmpty {
                ContentUnavailableView.search(text: search).listRowBackground(Color.clear)
            } else {
                controls(visible)
                    .listRowBackground(Color.clear)
                    .listRowInsets(.horizontal, 22)
                    .listRowInsets(.vertical, 0)
                    .listRowSeparator(.hidden)
                ForEach(rows) { server in
                    ServerLines(server: server, online: server.isOnline(at: cluster.date),
                                lines: groups[server.id] ?? [], dashboard: dashboard,
                                dates: snapshot.dates, duration: snapshot.window.duration, selected: selected, path: $path)
                        .padding(.vertical, 6)
                        .metricGroup()
                        .listRowBackground(Color.clear)
                        .listRowInsets(.horizontal, 16)
                        .listRowInsets(.vertical, 6)
                        .listRowSeparator(.hidden)
                }
            }
        }
        .readingColors(theme.design.skin)
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background {
            if let skin = theme.design.skin { ThemePage(skin: skin).ignoresSafeArea() }
            else { Color.page.ignoresSafeArea() }
        }
        .navigationTitle("线路")
        .navigationSubtitle(monitor.scopeSubtitle(fallback: "\(rows.count) 台服务器"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "搜索服务器、地区或分组")
        .searchToolbarBehavior(.minimize)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ScopeMenu(groups: dashboard.groups) }
            ToolbarItem(placement: .topBarTrailing) {
                if selected != nil {
                    Button("回到最新", systemImage: "arrow.uturn.forward.circle.fill") { selection = nil }
                        .accessibilityIdentifier("lineLive")
                } else {
                    Button("采样说明", systemImage: "info.circle") { showInfo = true }
                        .tint(.primary).accessibilityIdentifier("lineOptions")
                }
            }
        }
        .alert("线路采样", isPresented: $showInfo) {
            Button("好") {}
        } message: {
            if cluster.members.allSatisfy({ $0.backend == .nezha }) {
                Text("每条曲线显示一条线路的分钟平均延迟。至少有 5 段读数，且延迟比本机这条线路的中位数升高至少 20 ms 和 25% 时显示上箭头。")
            } else {
                Text("上方每根柱子代表一个时段内发生丢包的线路数。轻点或横滑可以回看该时段。当前只统计在线服务器，历史保留离线前的记录，缺测不计。\n\n每台服务器单独绘制延迟曲线，下方色带表示丢包。至少有 5 段有效读数，且延迟比本机这条线路的中位数升高至少 20 ms 和 25% 时显示上箭头。")
            }
        }
        .refreshable {
            selection = nil
            await monitor.refresh()
            failedLines = await monitor.loadLines(force: true)
            if let latest = monitor.snapshot {
                capture(latest.cluster, latest.survey)
            }
        }
        .task(id: active && scenePhase == .active ? cluster.members.filter { $0.backend != .cf }.map(\.id) : []) {
            guard active, scenePhase == .active, cluster.members.contains(where: { $0.backend != .cf }) else {
                loadingLines = false
                failedLines = 0
                return
            }
            while !Task.isCancelled {
                loadingLines = true
                let errors = await monitor.loadLines()
                guard !Task.isCancelled else { return }
                failedLines = errors
                loadingLines = false
                do { try await Task.sleep(for: .seconds(65)) } catch { return }
            }
        }
        .onAppear {
            if order.isEmpty { capture(cluster, survey) }
        }
        .onChange(of: cluster.members.map(\.id)) {
            selection = nil
            capture(cluster, survey)
        }
        .onChange(of: cluster.group) { search = ""; selection = nil }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func capture(_ scope: Cluster, _ data: LineSurvey) {
        let groups = Dictionary(grouping: data.lines) { $0.server.id }
        var ranks = [String: Int]()
        for server in scope.members {
            let lines = groups[server.id] ?? []
            if lines.contains(where: { ($0.latest.loss ?? 0) > 0 }) { ranks[server.id] = 0 }
            else if lines.contains(where: \.elevated) { ranks[server.id] = 1 }
            else if !server.isOnline(at: scope.date) || lines.isEmpty { ranks[server.id] = 4 }
            else if lines.contains(where: { $0.affected > 0 }) { ranks[server.id] = 2 }
            else { ranks[server.id] = 3 }
        }
        order = ranks
    }

    private func range(_ index: Int) -> String {
        let start = snapshot.dates[index]
        let end = start.addingTimeInterval(snapshot.window.duration)
        let style: Date.FormatStyle.DateStyle = snapshot.window.hours > 24 ? .numeric : .omitted
        return start.formatted(date: style, time: .shortened) + " – " + end.formatted(date: .omitted, time: .shortened)
    }

    @ViewBuilder private func controls(_ visible: LineSurvey) -> some View {
        if !visible.lines.isEmpty && visible.lines.allSatisfy({ $0.server.backend == .nezha }) {
            let elevated = visible.lines.count(where: \.elevated)
            HStack {
                Text("\(visible.lines.count) 条线路").font(.title3.bold()).marked(theme.design.skin)
                if elevated > 0 {
                    Text("\(elevated) 条延迟升高").foregroundStyle(Color.amber)
                }
                Spacer()
                Text("近 \(snapshot.window.hours) 小时").foregroundStyle(.secondary)
            }
            .font(.subheadline).monospacedDigit().frame(minHeight: 42)
            .accessibilityElement(children: .combine).accessibilityIdentifier("latencyCoverage")
        } else {
            lossControls(visible)
        }
    }

    private func lossControls(_ visible: LineSurvey) -> some View {
        let coverage = selected.flatMap { visible.history.indices.contains($0) ? visible.history[$0] : nil } ?? visible.current
        let count = visible.lossImpact(at: selected).hosts
        let title = coverage.observed == 0 ? "暂无丢包读数" : count > 0 ? "\(count) 台有丢包" : "未发现丢包"
        let label = selected == nil ? "当前 " : "该时段 "
        let totals = "\(coverage.affected)/\(coverage.observed) 条线路"
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 4) {
            layout {
                HStack(spacing: 8) {
                    if selected == nil {
                        SyncBeacon(stale: monitor.problem != nil || coverage.observed == 0, offline: false,
                                   warning: count > 0, live: path.isEmpty && !showInfo)
                    } else {
                        Image(systemName: "clock.fill").foregroundStyle(Color.pulse)
                            .frame(width: 22, height: 22)
                    }
                    Text(title).font(theme.letter(.title3.weight(.bold), size: 22, relativeTo: .title3)).marked(theme.design.skin)
                        .foregroundStyle(count > 0 ? Color.amber : Color.primary)
                        .contentTransition(reduced ? .identity : .numericText())
                }
                .animation(reduced ? nil : .smooth(duration: 0.22), value: title)
                .animation(reduced ? nil : .easeOut(duration: 0.18), value: selected == nil)
                if !stacked { Spacer(minLength: 0) }
                if coverage.observed > 0 {
                    Text(totals).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 36)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label + title + (coverage.observed > 0 ? "，丢包 " + totals : ""))
            .accessibilityIdentifier("lossCoverage")
            if visible.hasLossHistory {
                LossTimeline(survey: visible, index: selected) { index in
                    guard selected != index else { return }
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { selection = Selection(survey: snapshot, index: index) }
                }
                layout {
                    if let selected {
                        Text(range(selected)).monospacedDigit().accessibilityIdentifier("lineTime")
                        if !stacked { Spacer(minLength: 0) }
                        if coverage.fullLoss > 0 {
                            Text("\(coverage.fullLoss) 条全丢包").foregroundStyle(Color.alertRed)
                        } else {
                            Text("历史采样")
                        }
                    } else {
                        if let last = visible.history.last, last.observed > 0,
                           last.affected != coverage.affected {
                            Text("末段 \(last.affected) 条丢包").monospacedDigit().accessibilityIdentifier("lastLossCount")
                        } else {
                            Text("近 \(snapshot.window.hours) 小时")
                        }
                        if !stacked { Spacer(minLength: 0) }
                        StatusKey()
                    }
                }
                .font(.footnote).foregroundStyle(.secondary)
                .frame(minHeight: 44, alignment: .leading)
            } else {
                Text("面板未提供丢包历史").font(.footnote).foregroundStyle(.secondary).padding(.bottom, 10)
            }
        }
        .padding(.top, 6)
        .lineLimit(stacked ? nil : 1).minimumScaleFactor(0.8)
    }
}
private struct ServerLines: View {
    @Environment(\.pulseTheme) private var theme
    let server: Server
    let online: Bool
    let lines: [LineSurvey.Line]
    let dashboard: Dashboard
    let dates: [Date]
    let duration: TimeInterval
    let selected: Int?
    @Binding var path: NavigationPath
    @Environment(\.dynamicTypeSize) private var type
    private var stacked: Bool { type >= .xxLarge }

    var body: some View {
        let values = lines.flatMap { $0.history.compactMap(\.ping) }
        let low = max(0, (values.min() ?? 0) - 5)
        let scale = low...max(low + 10, (values.max() ?? 0) + 5)
        VStack(alignment: .leading, spacing: 0) {
            Button { path.append(server.id) } label: {
                HStack(spacing: 5) {
                    ScopedServerName(server: server).font(theme.letter(.headline, size: 19, relativeTo: .headline)).foregroundStyle(Color.primary).lineLimit(stacked ? nil : 2).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if !online {
                        Text("离线").foregroundStyle(Color.alertRed)
                    } else if lines.isEmpty {
                        Text("暂无读数")
                    } else if !stacked {
                        Text("延迟").frame(width: 69, alignment: .trailing)
                        if server.backend != .nezha { Text("丢包率").frame(width: 51, alignment: .trailing) }
                    }
                }
                .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                .frame(minHeight: 44).contentShape(.rect)
            }
            .foregroundStyle(.primary)
            .accessibilityLabel(server.name + (online ? "" : "，离线"))
            .accessibilityIdentifier("lineServer-" + server.id)
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                Divider()
                let reading = selected.map { line.history[$0] } ?? line.latest
                let interval = selected.map { DateInterval(start: reading.timestamp ?? dates[$0], duration: duration) }
                Button {
                    path.append(LineDestination(server: server.id, probe: line.probe, interval: interval, reading: reading))
                } label: {
                    row(line, index: index, reading: reading, scale: scale)
                }
                .accessibilityIdentifier("line-" + server.id + "-" + line.probe.rawValue)
            }
        }
        .buttonStyle(ReadingPress(tint: .pulse))
    }

    private func row(_ line: LineSurvey.Line, index: Int, reading: LineSurvey.Reading,
                     scale: ClosedRange<Double>) -> some View {
        let lost = (reading.loss ?? 0) >= 100
        let rise = line.isElevated(reading)
        let name = server.name(for: line.probe, on: dashboard)
        let ping = lost ? "全丢包" : Format.metric(.ping(line.probe), reading.ping)
        let loss = Format.percent(reading.loss, digits: 1)
        let historical = !line.active && selected == nil
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 5))
        let latencyOnly = server.backend == .nezha
        let details = historical ? "仅历史" : "延迟 " + ping + (latencyOnly ? "" : "，丢包率 " + loss)
        return layout {
            Text(name).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                .lineLimit(stacked ? nil : 2).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let first = dates.first, let last = dates.last {
                let trend = Trend(readings: zip(dates, line.history).map { ($0.0, $0.1.ping) })
                VStack(spacing: 0) {
                    if !trend.points.isEmpty {
                        MiniTrend(trend: trend, color: TraceKey.color(index), timeRange: first...last,
                                  scale: scale, cursor: selected.map { dates[$0] }, markLatest: false)
                            .frame(height: stacked ? 40 : 26)
                    }
                    if line.lossCount > 0 {
                        SampleBand(values: line.history, selection: selected).frame(height: 12)
                    }
                }
                .frame(width: stacked ? nil : latencyOnly ? 118 : 62)
            }
            if historical {
                Text("仅历史").font(.footnote).foregroundStyle(.secondary)
                    .frame(width: stacked ? nil : 125, alignment: .trailing)
            } else {
                HStack(spacing: 2) {
                    if stacked { Text("延迟 ") }
                    if rise { Image(systemName: "arrow.up.right").font(.caption.bold()) }
                    Text(ping)
                }
                .foregroundStyle(lost ? Color.alertRed : rise ? Color.amber : Color.primary)
                .frame(width: stacked ? nil : 69, alignment: .trailing)
                if !latencyOnly {
                    Text((stacked ? "丢包率 " : "") + loss)
                        .foregroundStyle(lost ? Color.alertRed : (reading.loss ?? 0) > 0 ? Color.amber : Color.secondary)
                        .frame(width: stacked ? nil : 51, alignment: .trailing)
                }
            }
        }
        .font(.system(.subheadline, design: .rounded, weight: .semibold))
        .monospacedDigit().lineLimit(stacked ? nil : 1).minimumScaleFactor(0.78)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(server.name + "，" + name + "，" + details + (rise ? "，延迟升高" : ""))
        .accessibilityValue(facts(line))
        .accessibilityHint("查看这台服务器的线路图")
    }

    private func facts(_ line: LineSurvey.Line) -> String {
        var facts = [String]()
        if let median = line.median { facts.append("中位延迟 " + Format.decimal(median) + " ms") }
        if line.affected > 0 { facts.append("\(line.affected)/\(line.lossCount) 段丢包") }
        if line.consecutive > 1 { facts.append("最近连丢 \(line.consecutive) 段") }
        return facts.joined(separator: "，")
    }
}
#endif
