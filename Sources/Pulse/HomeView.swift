#if os(iOS)
import SwiftUI
import PulseCore

struct HomeView: View {
    @Environment(\.pulseTheme) private var theme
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
    @State private var fitsColumns = true

    private var results: [Server] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let pins = monitor.pins
        func rank(_ server: Server) -> Int {
            if pins.contains(server.id) { return -1 }
            return priorities?[server.id] ?? 2
        }
        let matches = query.isEmpty ? cluster.members : cluster.members.filter { $0.matches(query) }
        return matches.sorted { rank($0) < rank($1) }
    }

    var body: some View {
        let servers = results
        let grid = theme.design.layout == .grid && type < .xLarge && fitsColumns
        // Keep a single ForEach when List first loads a saved two-column theme.
        let leading = grid ? stride(from: 0, to: servers.count, by: 2).map { servers[$0] } : servers
        let rises = Dictionary(survey.elevated.map { ($0.server.id, $0) }, uniquingKeysWith: { first, _ in first })
        return List {
            if monitor.problem != nil {
                SyncNotice().listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            if search.isEmpty {
                HomeDigest(cluster: cluster, rises: Array(rises.values), path: $path,
                           compare: compare, showLines: showLines)
                    .buttonStyle(ReadingPress())
                    .listRowInsets(.horizontal, 23)
                    .listRowInsets(.vertical, 0)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            shortcuts(count: servers.count)
                .listRowInsets(.horizontal, 22)
                .listRowInsets(.vertical, 0)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            if servers.isEmpty {
                ContentUnavailableView.search(text: search)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(leading.enumerated(), id: \.element.id) { row, server in
                let index = grid ? row * 2 : row
                let neighbor = grid && servers.indices.contains(index + 1) ? servers[index + 1] : nil
                serverRow(server, neighbor: neighbor, grid: grid, index: index, rises: rises)
                    .listRowInsets(.horizontal, 16)
                    .listRowInsets(.vertical, theme.design.skin?.badge != nil ? 8 : (theme.compact ? 3 : 5))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 360 } action: { fitsColumns = $0 }
        .readingColors(theme.design.skin)
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background { ReadingBackdrop().ignoresSafeArea() }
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

    @ViewBuilder
    private func serverRow(_ first: Server, neighbor: Server?, grid: Bool, index: Int,
                           rises: [String: LineSurvey.Line]) -> some View {
        if grid {
            HStack(alignment: .top, spacing: 10) {
                card(first, grid: true, sticker: index, rise: rises[first.id])
                    .frame(maxWidth: .infinity)
                if let neighbor {
                    card(neighbor, grid: true, sticker: index + 1, rise: rises[neighbor.id])
                        .frame(maxWidth: .infinity)
                } else {
                    Color.clear.frame(maxWidth: .infinity)
                }
            }
        } else {
            card(first, grid: false, sticker: index, rise: rises[first.id])
        }
    }

    private func card(_ server: Server, grid: Bool, sticker: Int, rise: LineSurvey.Line?) -> some View {
        ServerLink(server: server, online: server.isOnline(at: cluster.date), day: cluster.billingDay, dashboard: dashboard,
                   style: .home(cards, grid: grid, sticker: theme.design.skin == nil ? 0 : sticker),
                   rise: rise, path: $path)
    }

    private func shortcuts(count: Int) -> some View {
        let large = type.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                           : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(spacing: 12) {
                Text(search.isEmpty ? "服务器" : "找到 \(count) 台")
                    .font(theme.letter(.title3.bold(), size: 24, relativeTo: .title3))
                    .marked(theme.design.skin)
                    .accessibilityAddTraits(.isHeader)
                    .layoutPriority(1)
                if search.isEmpty && cluster.outsideIssues > 0 {
                    outsideIssues.transition(.opacity)
                }
            }
            .frame(minHeight: 44)
            .animation(reduced ? nil : .easeInOut(duration: 0.25), value: cluster.outsideIssues > 0)
            if !large { Spacer(minLength: 0) }
            if dashboard.groups.count > 1 {
                ScopeMenu(groups: dashboard.groups, fullWidth: large, inList: true)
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
    @Environment(\.pulseTheme) private var theme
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
            ForEach(theme.home, id: \.self) { block in
                switch block {
                case "status": status
                case "totals":
                    if !cluster.online.isEmpty || cluster.networkTraffic.bytes != nil {
                        totals.padding(.top, 7)
                    }
                case "plans":
                    if plans.limited > 0 || plans.dated > 0 {
                        Button { compare(.plans, .all) } label: {
                            HomePlans(plans: plans, date: cluster.date, trafficBase: cluster.trafficBase)
                        }
                        .padding(.top, theme.compact ? 6 : 13)
                        .accessibilityHint(plans.dated > 0 ? "按到期顺序查看各台服务器" : "按剩余流量查看各台服务器")
                        .accessibilityIdentifier("homePlans")
                    }
                default: EmptyView()
                }
            }
        }
        .padding(.top, 5)
    }

    @ViewBuilder private var status: some View {
        if let banner = theme.design.skin?.header, type < .xxLarge {
            HStack(spacing: 3) {
                VStack(alignment: .leading, spacing: 0) {
                    statusLink
                    if !cluster.offline.isEmpty || !cluster.attention.isEmpty || !rises.isEmpty {
                        filters
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                ThemeIllustration(drawing: banner, live: path.isEmpty).frame(maxWidth: 158, maxHeight: 94)
            }
        } else {
            layout {
                statusLink
                if !stacked { Spacer(minLength: 0) }
                filters
            }
        }
    }

    private var statusLink: some View {
        Button { compare(.resources, .all) } label: {
            HStack(spacing: 8) {
                SyncBeacon(stale: monitor.problem != nil, offline: !cluster.offline.isEmpty,
                           warning: !cluster.attention.isEmpty || !rises.isEmpty,
                           live: path.isEmpty && !cluster.online.isEmpty)
                Text(onlineText)
                    .font(theme.letter(.system(.title2, design: .rounded, weight: .bold), size: 29, relativeTo: .title2))
                    .marked(theme.design.skin, color: 1)
                    .lineLimit(type.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.78)
                    .monospacedDigit()
            }
            .frame(minHeight: 44).contentShape(.rect)
        }
        .accessibilityLabel(onlineText)
        .accessibilityValue("上次同步 " + cluster.date.formatted(date: .omitted, time: .standard))
        .accessibilityHint("对比全部服务器")
        .accessibilityIdentifier("allNodes")
    }

    private var filters: some View {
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
        let total = cluster.networkTraffic
        let hasPlans = cluster.members.contains { $0.plan.limit != nil || $0.plan.expiry != nil }
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return VStack(alignment: .leading, spacing: 4) {
            Button { compare(.network, .all) } label: {
                layout {
                    rate(download)
                    rate(upload)
                    let amount = total.bytes.map { Format.byteParts($0, base: Double(cluster.trafficBase)) }
                    if amount != nil || cluster.members.contains(where: { $0.plan.showsTraffic }) {
                        let title = total.cumulative ? "累计收发" : cluster.trafficPeriod + "流量"
                        figure(total.complete || amount == nil ? title : total.cumulative ? "累计·部分" : "流量·部分",
                               value: amount?.value ?? "—", unit: amount?.unit ?? "")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .accessibilityHint("查看各台的网速和流量统计")
            .accessibilityIdentifier("homeTraffic")
            if !hasPlans, let leader = cluster.mainTransfer {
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
            } else if !hasPlans && cluster.online.count > 1 {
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
            .font(theme.letter(.subheadline.weight(.medium), size: 17, relativeTo: .subheadline))
            .foregroundStyle(theme.design.skin?.text ?? Color.secondary)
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
#endif
