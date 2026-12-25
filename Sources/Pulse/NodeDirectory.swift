#if os(iOS)
import SwiftUI
import PulseCore

enum NodeFilter: String, CaseIterable {
    case all = "全部", offline = "离线", attention = "需关注", pinned = "置顶"
}

struct NodeDirectory: View {
    let cluster: Cluster
    let dashboard: Dashboard
    let survey: LineSurvey
    @Binding var filter: NodeFilter
    @Binding var search: String
    @Binding var path: [String]
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage("fullReadings") private var fullReadings = false
    @State private var priorities: [String: Int] = [:]
    @State private var sortMetric: Metric?
    @State private var ranks: [String: Int] = [:]

    private var compact: Bool { type < .xxLarge && !fullReadings }
    private var visible: [Server] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let pins = monitor.pins
        let candidates: [Server] = switch filter {
        case .all: cluster.members
        case .offline: cluster.offline
        case .attention: cluster.attention
        case .pinned: cluster.members.filter { pins.contains($0.id) }
        }
        let matches = candidates.filter { server in
            guard !query.isEmpty else { return true }
            return [server.name, server.region, server.group, server.location].compactMap { $0 }
                .contains { $0.localizedStandardContains(query) }
        }
        func rank(_ server: Server) -> Int {
            if sortMetric != nil { return ranks[server.id] ?? .max }
            return priorities[server.id] ?? (pins.contains(server.id) ? 2 : 3)
        }
        return matches.sorted { rank($0) < rank($1) }
    }

    var body: some View {
        let results = visible
        let rises = Dictionary(survey.elevated.map { ($0.server.id, $0) }, uniquingKeysWith: { first, _ in first })
        return VStack(spacing: 0) {
            if monitor.problem != nil { SyncNotice().padding(.horizontal, 16) }
            if search.isEmpty {
                filters.padding(.horizontal, 16).padding(.vertical, 5)
            }
            if compact {
                MatrixHeading(metric: sortMetric, select: select)
                    .padding(.horizontal, 16)
                Divider()
            }
            List {
                if results.isEmpty {
                    if !search.isEmpty {
                        ContentUnavailableView.search(text: search)
                    } else {
                        ContentUnavailableView(emptyTitle, systemImage: filter == .pinned ? "pin" : "checkmark.circle")
                    }
                }
                ForEach(results) { server in
                    let pinned = monitor.pins.contains(server.id)
                    let online = server.isOnline(at: cluster.date)
                    serverLink(server, online: online, pinned: pinned, rise: rises[server.id])
                        .navigationLinkIndicatorVisibility(.hidden)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                        .listRowInsets(.horizontal, 16)
                        .listRowInsets(.vertical, 0)
                        .accessibilityIdentifier("server-" + server.id)
                        .swipeActions(edge: .leading) { pinButton(server, pinned: pinned) }
                        .accessibilityAction(named: pinned ? "取消置顶" : "置顶") { monitor.togglePin(server.id) }
                }
            }
            .listStyle(.plain)
            .refreshable {
                await monitor.refresh()
                captureOrder()
            }
        }
        .navigationTitle("节点")
        .navigationSubtitle("\(results.count) 台")
        .toolbarTitleDisplayMode(.inlineLarge)
        .searchable(text: $search, prompt: "搜索名称、地区或分组")
        .searchToolbarBehavior(.minimize)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ScopeMenu(groups: dashboard.groups) }
            DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
            if type < .xxLarge {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("节点布局", selection: $fullReadings) {
                            Label("紧凑对比", systemImage: "tablecells").tag(false)
                            Label("完整读数", systemImage: "list.bullet.rectangle").tag(true)
                        }
                    } label: {
                        Label("显示选项", systemImage: "ellipsis")
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("density")
                }
            }
        }
        .onChange(of: cluster.members.map(\.id), initial: true) { captureOrder() }
        .onChange(of: filter) { select(nil) }
        .onChange(of: fullReadings) { select(nil) }
        .sensoryFeedback(.selection, trigger: sortMetric)
    }

    private var emptyTitle: String {
        switch filter {
        case .offline: "没有离线节点"
        case .attention: "暂无需要关注的节点"
        case .pinned: "还没有置顶节点"
        case .all: "没有符合条件的节点"
        }
    }

    @ViewBuilder private var filters: some View {
        let picker = Picker("筛选", selection: $filter) {
            ForEach(NodeFilter.allCases, id: \.self) { value in
                Text(value.rawValue).tag(value)
            }
        }
        .accessibilityIdentifier("nodeFilter")
        if type >= .xxLarge {
            HStack {
                picker.pickerStyle(.menu)
                Spacer()
            }
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private func select(_ metric: Metric?) {
        sortMetric = sortMetric == metric ? nil : metric
        captureOrder()
    }

    // Preserve order across live updates. Recompute ranks only on explicit
    // refresh or a sort action, so a touch can't land on a different node.
    private func captureOrder() {
        let latest = monitor.dashboard ?? dashboard
        let reference = monitor.lastContact ?? cluster.date
        priorities = latest.priorities(at: reference)
        if let sortMetric {
            let rows = latest.servers.filter { $0.isOnline(at: reference) }.sorted {
                ($0.metrics.value(sortMetric) ?? -1) > ($1.metrics.value(sortMetric) ?? -1)
            }
            ranks = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.id, $0) })
        }
    }

    @ViewBuilder
    private func serverLink(_ server: Server, online: Bool, pinned: Bool, rise: LineSurvey.Line?) -> some View {
        let link = NavigationLink(value: server.id) {
            ServerRow(server: server, online: online, pinned: pinned, dashboard: dashboard, compact: compact, rise: rise)
        }
        if online && server.hasLatencyHistory {
            link.contextMenu {
                Button("查看详情", systemImage: "chart.xyaxis.line") { path.append(server.id) }
                pinButton(server, pinned: pinned)
            } preview: {
                LatencyPreview(server: server, dashboard: dashboard)
            }
        } else {
            link.contextMenu { pinButton(server, pinned: pinned) }
        }
    }

    private func pinButton(_ server: Server, pinned: Bool) -> some View {
        Button(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.slash" : "pin.fill") {
            monitor.togglePin(server.id)
        }
        .tint(.pulse)
    }
}

private struct MatrixHeading: View {
    let metric: Metric?
    let select: (Metric?) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button { select(nil) } label: {
                HStack(spacing: 3) {
                    Text("名称")
                    if metric != nil { Image(systemName: "arrow.uturn.backward") }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .accessibilityLabel("恢复默认排序")
            .accessibilityIdentifier("sort-default")
            column("CPU", .cpu)
            column("内存", .memory)
            column("磁盘", .disk)
            Menu {
                Button("按下载排序", systemImage: "arrow.down") { select(.download) }
                Button("按上传排序", systemImage: "arrow.up") { select(.upload) }
                Button("恢复默认排序", systemImage: "arrow.uturn.backward") { select(nil) }
            } label: {
                HStack(spacing: 4) {
                    Text(metric == .download ? "下载" : metric == .upload ? "上传" : "网速")
                    Image(systemName: metric?.isSpeed == true ? "arrow.down" : "chevron.down")
                        .font(.caption2.bold())
                }
                .frame(width: 96, height: 44, alignment: .trailing)
                .contentShape(.rect)
            }
            .foregroundStyle(metric?.isSpeed == true ? Color.pulse : .secondary)
            .accessibilityIdentifier("sort-rate")
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .buttonStyle(.plain)
    }

    private func column(_ title: String, _ column: Metric) -> some View {
        Button { select(column) } label: {
            HStack(spacing: 1) {
                Text(title)
                if metric == column { Image(systemName: "arrow.down").font(.caption2.bold()) }
            }
            .foregroundStyle(metric == column ? Color.pulse : .secondary)
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: 48, height: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel("按" + title + "排序")
        .accessibilityAddTraits(metric == column ? .isSelected : [])
        .accessibilityIdentifier("sort-" + title)
    }
}
#endif
