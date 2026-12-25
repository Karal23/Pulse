#if os(iOS)
import SwiftUI
import PulseCore

struct HomeView: View {
    let cluster: Cluster
    let dashboard: Dashboard
    let survey: LineSurvey
    let cards: Namespace.ID
    @Binding var path: NavigationPath
    let compare: (ComparisonSection, NodeFilter) -> Void
    let showLines: () -> Void
    @Environment(Monitor.self) private var monitor
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    @State private var search = ""
    @State private var searching = false
    @State private var priorities: [String: Int]?

    private var results: [Server] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let pins = monitor.pins
        func rank(_ server: Server) -> Int {
            if pins.contains(server.id) { return -1 }
            return priorities?[server.id] ?? 2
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
                HomeDigest(cluster: cluster, rises: Array(rises.values), path: $path,
                           compare: compare, showLines: showLines)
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
        .onAppear { if priorities == nil { captureOrder() } }
        .onChange(of: cluster.members.map(\.id)) { captureOrder() }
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
            HStack(spacing: 12) {
                Text(search.isEmpty ? "服务器" : "找到 \(results.count) 台")
                    .font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    .layoutPriority(1)
                if search.isEmpty && cluster.outsideIssues > 0 {
                    outsideIssues.transition(.opacity)
                }
            }
            .frame(minHeight: 44)
            .animation(reduced ? nil : .easeInOut(duration: 0.25), value: cluster.outsideIssues > 0)
            if !large { Spacer(minLength: 0) }
            if dashboard.groups.count > 1 {
                ScopeMenu(groups: dashboard.groups, fullWidth: large).buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private var outsideIssues: some View {
        Button { monitor.selectGroup(nil) } label: {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                ViewThatFits(in: .horizontal) {
                    Text("组外 \(cluster.outsideIssues) 台").fixedSize()
                    Text("\(cluster.outsideIssues)").lineLimit(1)
                }
            }
            .font(.footnote.weight(.semibold)).monospacedDigit()
            .foregroundStyle(Color.amber)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("组外还有 \(cluster.outsideIssues) 台异常")
        .accessibilityHint("查看全部分组")
        .accessibilityIdentifier("outsideIssues")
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
    let compare: (ComparisonSection, NodeFilter) -> Void
    let showLines: () -> Void
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var type
    private var stacked: Bool { type >= .xxLarge }
    private var onlineText: String {
        if cluster.offline.isEmpty { return "\(cluster.online.count) 台全部在线" }
        return "\(cluster.online.count)/\(cluster.members.count) 台在线"
    }

    @Environment(\.accessibilityReduceMotion) private var reduced
    private var layout: AnyLayout {
        stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 9))
    }

    var body: some View {
        let plans = PlanSummary(cluster)
        VStack(alignment: .leading, spacing: 0) {
            status
            if !cluster.online.isEmpty || cluster.monthlyTraffic.bytes != nil {
                totals.padding(.top, 7)
            }
            if plans.limited > 0 || plans.dated > 0 {
                Button { compare(.plans, .all) } label: {
                    HomePlans(plans: plans, date: cluster.date)
                }
                .padding(.top, 13)
                .accessibilityHint("按到期日期查看各台流量和到期日")
                .accessibilityIdentifier("homePlans")
            }
        }
        .padding(.top, 5)
    }

    private var status: some View {
        layout {
            Button { compare(.resources, .all) } label: {
                HStack(spacing: 8) {
                    SyncBeacon(stale: monitor.problem != nil, offline: !cluster.offline.isEmpty,
                               warning: !cluster.attention.isEmpty || !rises.isEmpty)
                    Text(onlineText)
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .lineLimit(type.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.78)
                        .monospacedDigit()
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel(onlineText)
            .accessibilityValue("上次同步 " + cluster.date.formatted(date: .omitted, time: .standard))
            .accessibilityHint("对比全部服务器")
            .accessibilityIdentifier("allNodes")
            if !stacked { Spacer(minLength: 0) }
            layout {
                if !cluster.offline.isEmpty { filter("离线", count: cluster.offline.count, key: .offline) }
                if !cluster.attention.isEmpty {
                    let count = cluster.attention.count + rises.count { !$0.server.metrics.needsAttention }
                    filter("需关注", count: count, key: .attention)
                }
                else if let first = rises.first {
                    Button {
                        if rises.count == 1 { path.append(first.server.id) } else { showLines() }
                    } label: {
                        Text("\(rises.count) 台延迟升高").foregroundStyle(Color.amber)
                            .frame(minHeight: 44).contentShape(.rect)
                    }
                    .accessibilityIdentifier("risingLatency")
                }
            }
            .font(.subheadline.weight(.medium))
            .lineLimit(stacked ? nil : 1).minimumScaleFactor(0.75)
            .frame(minHeight: 44, alignment: .leading)
            .animation(reduced ? nil : .easeInOut(duration: 0.28), value: cluster.attention.isEmpty)
        }
    }

    private func filter(_ title: String, count: Int, key: NodeFilter) -> some View {
        let offline = key == .offline
        let text = "\(count) 台" + title
        return Button { compare(.resources, key) } label: {
            Text(text)
                .foregroundStyle(offline ? Color.alertRed : Color.amber)
                .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
        }
        .accessibilityLabel(text)
        .accessibilityIdentifier(offline ? "offlineFilter" : "attentionFilter")
    }

    private var totals: some View {
        let download = cluster.transfer(.download)
        let upload = cluster.transfer(.upload)
        let month = cluster.monthlyTraffic
        let leader = cluster.mainTransfer
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return VStack(alignment: .leading, spacing: 4) {
            Button { compare(.network, .all) } label: {
                layout {
                    rate(download)
                    rate(upload)
                    let amount = month.bytes.map { Format.byteParts($0) }
                    if cluster.members.contains(where: { $0.plan.showsTraffic }) {
                        figure(month.complete || amount == nil ? "本月流量" : "月流量·部分",
                               value: amount?.value ?? "—", unit: amount?.unit ?? "")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .accessibilityHint("查看各台的网速和流量统计")
            .accessibilityIdentifier("homeTraffic")
            if let leader, !cluster.members.contains(where: { $0.plan.limit != nil || $0.plan.expiry != nil }) {
                Button { path.append(leader.server.id) } label: {
                    let text = leader.metric == .upload ? "的上传占比" : "的下载占比"
                    let percent = Format.share(leader.percent)
                    VStack(alignment: .leading, spacing: 4) {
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
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .accessibilityLabel(leader.server.name + (leader.metric == .upload ? "占总上传的" : "占总下载的") +
                                    Format.share(leader.percent))
                .accessibilityHint("查看这台服务器")
                .accessibilityIdentifier("flowInsight")
            } else if cluster.online.count > 1 && !cluster.members.contains(where: { $0.plan.limit != nil || $0.plan.expiry != nil }) {
                let active = cluster.online.filter {
                    ($0.metrics.value(.download) ?? 0) > 0 || ($0.metrics.value(.upload) ?? 0) > 0
                }
                Button { compare(.network, .all) } label: {
                    HStack(spacing: 5) {
                        Text(active.isEmpty ? "查看流量详情" : "\(active.count) 台正在传输数据")
                        DisclosureArrow()
                        Spacer()
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44).contentShape(.rect)
                }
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
            let amount = Text(value).font(.system(.title2, design: .rounded, weight: .bold))
            let suffix = Text(unit.isEmpty ? "" : " " + unit).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
            Text("\(amount)\(suffix)")
                .monospacedDigit().lineLimit(1)
                .contentTransition(reduced ? .identity : .numericText())
                .animation(reduced ? nil : .easeOut(duration: 0.2), value: value)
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
