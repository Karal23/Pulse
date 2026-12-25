#if os(iOS)
import SwiftUI
import PulseCore

struct HomeView: View {
    let cluster: Cluster
    let dashboard: Dashboard
    let survey: LineSurvey
    let cards: Namespace.ID
    @Binding var path: NavigationPath
    @Environment(Monitor.self) private var monitor
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    @State private var search = ""
    @State private var searching = false
    @State private var priorities: [String: Int] = [:]

    private var results: [Server] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let pins = monitor.pins
        func rank(_ server: Server) -> Int {
            if pins.contains(server.id) { return -1 }
            return priorities[server.id] ?? 2
        }
        return cluster.members.filter { query.isEmpty || $0.matches(query) }
            .sorted { rank($0) < rank($1) }
    }

    var body: some View {
        let servers = results
        let rises = Dictionary(survey.elevated.map { ($0.server.id, $0) }, uniquingKeysWith: { first, _ in first })
        return List {
            if monitor.problem != nil {
                SyncNotice().listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            if search.isEmpty {
                HomeDigest(cluster: cluster, rises: Array(rises.values), path: $path)
                    .buttonStyle(.plain)
                    .listRowInsets(.horizontal, 23)
                    .listRowInsets(.vertical, 0)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            shortcuts
                .listRowInsets(.horizontal, 22)
                .listRowInsets(.vertical, 0)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            if servers.isEmpty {
                ContentUnavailableView.search(text: search)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(servers) { server in
                ServerLink(server: server, online: server.isOnline(at: cluster.date), dashboard: dashboard,
                           style: .home(cards), rise: rises[server.id], path: $path)
                    .listRowInsets(.horizontal, 16)
                    .listRowInsets(.vertical, 5)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background {
            LinearGradient(colors: [Color.pulse.opacity(0.12), Color.pulse.opacity(0.035), .clear],
                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.48))
                .background(alignment: .topLeading) {
                    RadialGradient(colors: [.ocean.opacity(0.16), .clear], center: .topLeading,
                                   startRadius: 0, endRadius: 350)
                }
                .background(Color.page)
                .ignoresSafeArea()
        }
        .background {
            if searching {
                Color.clear.searchable(text: $search, isPresented: $searching, prompt: "搜索服务器、地区或分组")
            }
        }
        .toolbar {
            if path.isEmpty && !searching {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("搜索", systemImage: "magnifyingglass") { searching = true }
                        .tint(.primary)
                        .accessibilityIdentifier("searchServers")
                }
            }
        }
        .onChange(of: cluster.members.map(\.id), initial: true) { captureOrder() }
        .onChange(of: cluster.group) { search = "" }
        .animation(reduced ? nil : .snappy(duration: 0.32), value: monitor.pins)
        .refreshable {
            await monitor.refresh()
            captureOrder()
        }
    }

    private var shortcuts: some View {
        let large = type.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                           : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text(search.isEmpty ? "服务器" : "找到 \(results.count) 台")
                .font(.title3.bold()).accessibilityAddTraits(.isHeader)
            if !large { Spacer(minLength: 0) }
            if dashboard.groups.count > 1 {
                ScopeMenu(groups: dashboard.groups, fullWidth: large).buttonStyle(.plain)
            } else if !large {
                Text(cluster.date, format: .dateTime.hour().minute().second())
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityLabel("上次同步 " + cluster.date.formatted(date: .omitted, time: .standard))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private func captureOrder() {
        let data = monitor.dashboard ?? dashboard
        priorities = data.priorities(at: monitor.lastContact ?? cluster.date)
    }
}

private struct HomeDigest: View {
    let cluster: Cluster
    let rises: [LineSurvey.Line]
    @Binding var path: NavigationPath
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var type
    private var stacked: Bool { type >= .xxLarge }
    private var onlineText: String {
        if cluster.offline.isEmpty { return "\(cluster.online.count) 台全部在线" }
        return "\(cluster.online.count)/\(cluster.members.count) 台在线"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            status
            if !cluster.offline.isEmpty || !cluster.attention.isEmpty || !rises.isEmpty {
                let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                     : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    if !cluster.offline.isEmpty {
                        filter("离线", count: cluster.offline.count, key: .offline)
                    }
                    if !cluster.attention.isEmpty {
                        filter("需关注", count: cluster.attention.count, key: .attention)
                    }
                    if let first = rises.first {
                        Button {
                            if rises.count == 1 { path.append(first.server.id) }
                            else { path.append(HomeRoute.lines(nil)) }
                        } label: {
                            warning("\(rises.count) 台延迟升高", symbol: "arrow.up.right.circle.fill")
                        }
                        .accessibilityLabel("\(rises.count) 台延迟升高")
                        .accessibilityIdentifier("risingLatency")
                    }
                }
            }
            if cluster.outsideIssues > 0 {
                Button("组外还有 \(cluster.outsideIssues) 台异常，查看全部") { monitor.selectGroup(nil) }
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.pulse)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("outsideIssues")
            }
            if !cluster.online.isEmpty || cluster.monthlyTraffic.bytes != nil {
                totals.padding(.top, cluster.offline.isEmpty && cluster.attention.isEmpty && rises.isEmpty ? 16 : 4)
            }
        }
        .padding(.top, 8)
    }

    private var status: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                              : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button { path.append(HomeRoute.comparison(.all)) } label: {
                HStack(spacing: 10) {
                    SyncBeacon(stale: monitor.problem != nil, offline: !cluster.offline.isEmpty,
                               warning: !cluster.attention.isEmpty || !rises.isEmpty)
                    Text(onlineText)
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .lineLimit(type.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.8)
                        .monospacedDigit()
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel(onlineText)
            .accessibilityValue("上次同步 " + cluster.date.formatted(date: .omitted, time: .standard))
            .accessibilityHint("对比全部服务器")
            .accessibilityIdentifier("allNodes")
            if !type.isAccessibilitySize { Spacer(minLength: 0) }
            Menu {
                Button("资源与用量", systemImage: "chart.bar.xaxis") { path.append(HomeRoute.statistics) }
                    .accessibilityIdentifier("resources")
                Button("服务器对比", systemImage: "tablecells") { path.append(HomeRoute.comparison(.all)) }
                    .accessibilityIdentifier("compareServers")
                Button("线路分析", systemImage: "waveform.path.ecg") { path.append(HomeRoute.lines(nil)) }
                    .accessibilityIdentifier("showLines")
                Button("流量详情", systemImage: "arrow.up.arrow.down") { path.append(Metric.download) }
                    .accessibilityIdentifier("showTransfers")
            } label: {
                HStack(spacing: 4) {
                    Text("统计")
                    Image(systemName: "chevron.down").font(.caption.bold())
                }
                .foregroundStyle(Color.pulse)
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .accessibilityIdentifier("statistics")
        }
    }

    private func filter(_ title: String, count: Int, key: NodeFilter) -> some View {
        let offline = key == .offline
        let text = "\(count) 台" + title
        return Button { path.append(HomeRoute.comparison(key)) } label: {
            warning(text, symbol: offline ? "minus.circle.fill" : "exclamationmark.triangle.fill", offline: offline)
        }
        .accessibilityLabel(text)
        .accessibilityIdentifier(offline ? "offlineFilter" : "attentionFilter")
    }

    private func warning(_ text: String, symbol: String, offline: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(text)
            Image(systemName: "chevron.forward").font(.caption2.bold())
        }
        .lineLimit(stacked ? nil : 1).minimumScaleFactor(0.8)
        .foregroundStyle(offline ? Color.alertRed : Color.amber)
        .font(.subheadline.weight(.semibold))
        .frame(minHeight: 44).contentShape(.rect)
    }

    private var totals: some View {
        let download = cluster.transfer(.download)
        let upload = cluster.transfer(.upload)
        let month = cluster.monthlyTraffic
        let leader = cluster.mainTransfer
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return VStack(alignment: .leading, spacing: 4) {
            Button { path.append(Metric.download) } label: {
                layout {
                    rate(download)
                    rate(upload)
                    let amount = month.bytes.map { Format.byteParts($0) }
                    figure(month.complete || amount == nil ? "本月流量" : "月流量·部分",
                           value: amount?.value ?? "—", unit: amount?.unit ?? "")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .accessibilityHint("查看各台的网速和流量统计")
            .accessibilityIdentifier("homeTraffic")
            if let leader {
                Button { path.append(leader.server.id) } label: {
                    let text = leader.metric == .upload ? "的上传占比" : "的下载占比"
                    let percent = Format.share(leader.percent)
                    VStack(alignment: .leading, spacing: 9) {
                        if type.isAccessibilitySize {
                            Text(leader.server.name).font(.subheadline.weight(.semibold))
                        }
                        HStack(spacing: 4) {
                            if type.isAccessibilitySize {
                                Text(leader.metric == .upload ? "上传占比" : "下载占比").foregroundStyle(.secondary)
                            } else {
                                Text(leader.server.name).lineLimit(1).truncationMode(.middle)
                                Text(text).foregroundStyle(.secondary).fixedSize()
                            }
                            Spacer(minLength: 0)
                            Text(percent).foregroundStyle(leader.metric.tint)
                                .monospacedDigit().fontWeight(.semibold).fixedSize()
                            DisclosureArrow()
                        }
                        .font(.subheadline.weight(.medium))
                        Meter(percent: leader.percent, color: leader.metric.tint)
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .padding(.vertical, 7)
                .accessibilityLabel(leader.server.name + (leader.metric == .upload ? "占总上传的" : "占总下载的") +
                                    Format.share(leader.percent))
                .accessibilityHint("查看这台服务器")
                .accessibilityIdentifier("flowInsight")
            } else if cluster.online.count > 1 {
                let active = cluster.online.filter {
                    ($0.metrics.value(.download) ?? 0) > 0 || ($0.metrics.value(.upload) ?? 0) > 0
                }
                Button { path.append(Metric.download) } label: {
                    HStack(spacing: 5) {
                        Text(active.isEmpty ? "查看流量详情" : "\(active.count) 台正在传输数据")
                        DisclosureArrow()
                        Spacer()
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .padding(.vertical, 7)
            }
        }
    }

    private func rate(_ flow: Transfer) -> some View {
        let rate = Format.speed(flow.total)
        let label = flow.metric == .download ? "下载" : "上传"
        let partial = flow.nodes.count < cluster.online.count && flow.total != nil
        return figure(label + (partial ? "·部分" : ""), value: rate.value, unit: rate.unit, metric: flow.metric)
    }

    private func figure(_ title: String, value: String, unit: String, metric: Metric? = nil) -> some View {
        let sideBySide = stacked && !type.isAccessibilitySize
        let layout = sideBySide ? AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                                : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        return layout {
            HStack(spacing: 4) {
                if let metric {
                    Image(systemName: metric == .download ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                        .foregroundStyle(metric.tint)
                }
                Text(title)
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            if sideBySide { Spacer() }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                LiveNumber(value).font(.system(.title2, design: .rounded, weight: .bold))
                if !unit.isEmpty {
                    Text(unit).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
        }
        .lineLimit(type.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.78)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// Draw attention to a change of status without blinking on every report.
private struct SyncBeacon: View {
    let stale: Bool
    let offline: Bool
    let warning: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let tint: Color = stale ? .secondary : offline ? .alertRed : warning ? .amber : .ocean
        ZStack {
            Circle().fill(tint.opacity(0.15))
            if !reduced {
                Circle().stroke(tint, lineWidth: 1.4)
                    .keyframeAnimator(initialValue: 1.0, trigger: tint) { content, t in
                        content.scaleEffect(0.5 + 1.1 * t).opacity(0.8 * (1 - t))
                    } keyframes: { _ in
                        MoveKeyframe(0.0)
                        CubicKeyframe(1.0, duration: 0.82)
                    }
            }
            Circle().fill(tint.gradient).padding(5)
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}
#endif
