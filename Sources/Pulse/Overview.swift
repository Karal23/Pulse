#if os(iOS)
import SwiftUI
import PulseCore

struct Overview: View {
    let panel: Panel
    @Environment(Monitor.self) private var monitor
    @State private var priorities: [String: Int]?
    @State private var editing = false
    @State private var search = ""
    @State private var filter: Filter = .all
    @State private var path: [String] = []

    private enum Filter: Hashable {
        case all, offline, attention, pinned, group(String)

        var title: String {
            switch self {
            case .all: "服务器"
            case .offline: "离线"
            case .attention: "需关注"
            case .pinned: "置顶"
            case .group(let name): name
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let dashboard = monitor.dashboard {
                    if dashboard.servers.isEmpty {
                        ContentUnavailableView {
                            Label("还没有服务器", systemImage: "server.rack")
                        } description: {
                            Text(monitor.problem?.localizedDescription ?? "如果服务器已隐藏，请在面板设置中填写 App 口令。")
                        } actions: {
                            Button("刷新") { Task { await monitor.refresh() } }
                                .disabled(monitor.refreshing)
                        }
                    } else {
                        serverList(dashboard)
                            .searchable(text: $search, prompt: "搜索名称、地区或分组")
                            .searchToolbarBehavior(.minimize)
                    }
                } else if let problem = monitor.problem {
                    ContentUnavailableView {
                        Label("无法读取面板", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(problem.localizedDescription)
                    } actions: {
                        Button("面板设置") { editing = true }.buttonStyle(.borderedProminent)
                        Button("重试") { Task { await monitor.refresh() } }.disabled(monitor.refreshing)
                    }
                } else {
                    ProgressView("正在读取面板…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Pulse")
            .navigationSubtitle(panel.title)
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                if path.isEmpty {
                    if let data = monitor.dashboard, !data.servers.isEmpty {
                        DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
                        ToolbarItem(placement: .topBarTrailing) { filterMenu(data) }
                        ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("面板设置", systemImage: "gearshape") { editing = true }
                            .tint(.primary)
                            .accessibilityIdentifier("settings")
                    }
                }
            }
            .navigationDestination(for: String.self) { id in
                ServerDetail(id: id, panel: panel)
            }
            .sheet(isPresented: $editing) {
                ConnectionView(panel: panel)
            }
            .onChange(of: monitor.dashboard == nil) { _, lost in
                if lost { path = [] }
            }
        }
    }

    private func serverList(_ data: Dashboard) -> some View {
        let reference = monitor.lastContact ?? .now
        let online = data.servers.filter { $0.isOnline(at: reference) }
        let offline = data.servers.count - online.count
        let attention = online.filter { $0.metrics.needsAttention }.count
        let visible = matches(data.servers, at: reference)
        return List {
            if let issue = monitor.problem {
                Section {
                    Button {
                        Task { await monitor.refresh() }
                    } label: {
                        HStack {
                            Label(issue.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.primary)
                                .font(.subheadline)
                            Spacer()
                            Text("重试")
                        }
                    }
                    .disabled(monitor.refreshing)
                }
            }
            if search.isEmpty {
                Section {
                    FleetSummary(online: online.count, offline: offline, attention: attention,
                                 traffic: monitor.traffic, contact: reference, stale: monitor.problem != nil,
                                 offlineSelected: filter == .offline, attentionSelected: filter == .attention,
                                 toggleOffline: { filter = filter == .offline ? .all : .offline },
                                 toggleAttention: { filter = filter == .attention ? .all : .attention })
                        .padding(.bottom, 6)
                        .listRowInsets(.vertical, 0)
                        .listRowInsets(.horizontal, 6)
                        .listRowBackground(Color.clear)
                }
            }
            let canClearFromSummary = search.isEmpty && monitor.problem == nil &&
                ((filter == .offline && offline > 0) || (filter == .attention && attention > 0))
            if filter != .all && !canClearFromSummary {
                Section {
                    HStack {
                        Text(filter.title).font(.headline).lineLimit(1)
                        Spacer()
                        Button { filter = .all } label: {
                            Label("显示全部", systemImage: "xmark.circle.fill")
                                .frame(minHeight: 44)
                                .contentShape(.rect)
                        }
                            .font(.subheadline)
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.pulse)
                    }
                    .listRowInsets(.vertical, 0)
                    .listRowInsets(.horizontal, 6)
                    .listRowBackground(Color.clear)
                }
            }
            if visible.isEmpty {
                Section {
                    if !search.isEmpty {
                        ContentUnavailableView.search(text: search)
                    } else {
                        ContentUnavailableView {
                            Label(filter == .offline ? "没有离线服务器" : "没有符合条件的服务器",
                                  systemImage: "line.3.horizontal.decrease.circle")
                        }
                    }
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(visible) { server in
                        let pinned = monitor.pins.contains(server.id)
                        serverLink(server, dashboard: data, online: server.isOnline(at: reference), pinned: pinned)
                            .navigationLinkIndicatorVisibility(.hidden)
                            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                            .listRowInsets(.horizontal, 16)
                            .listRowInsets(.vertical, 0)
                            .accessibilityIdentifier("server-" + server.id)
                            .swipeActions(edge: .leading) { pinButton(server, pinned: pinned) }
                            .accessibilityAction(named: pinned ? "取消置顶" : "置顶") { monitor.togglePin(server.id) }
                    }
                }
            }
        }
        .listSectionSpacing(14)
        .contentMargins(.top, 6, for: .scrollContent)
        .onChange(of: data.servers.map(\.id), initial: true) {
            priorities = data.priorities(at: reference)
        }
        .refreshable {
            await monitor.refresh()
            priorities = monitor.dashboard?.priorities(at: monitor.lastContact ?? .now)
        }
    }

    @ViewBuilder
    private func serverLink(_ server: Server, dashboard: Dashboard, online: Bool, pinned: Bool) -> some View {
        let link = NavigationLink(value: server.id) {
            ServerRow(server: server, online: online, pinned: pinned, dashboard: dashboard)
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

    private func matches(_ servers: [Server], at now: Date) -> [Server] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = servers.filter { server in
            if !query.isEmpty {
                let terms = [server.name, server.region, server.group, server.location].compactMap { $0 }
                guard terms.contains(where: { $0.localizedStandardContains(query) }) else { return false }
            }
            switch filter {
            case .all: return true
            case .offline: return !server.isOnline(at: now)
            case .attention: return server.isOnline(at: now) && server.metrics.needsAttention
            case .pinned: return monitor.pins.contains(server.id)
            case .group(let group): return server.group == group
            }
        }
        let order = priorities ?? monitor.dashboard?.priorities(at: now) ?? [:]
        let pins = monitor.pins
        func rank(_ server: Server) -> Int { order[server.id] ?? (pins.contains(server.id) ? 2 : 3) }
        return results.sorted { rank($0) < rank($1) }
    }

    private func pinButton(_ server: Server, pinned: Bool) -> some View {
        Button(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.slash" : "pin.fill") {
            monitor.togglePin(server.id)
        }
        .tint(.pulse)
    }

    private func filterMenu(_ dashboard: Dashboard) -> some View {
        let groups = Set(dashboard.servers.compactMap(\.group)).sorted()
        return Menu {
            Picker("筛选", selection: $filter) {
                Text("全部服务器").tag(Filter.all)
                Label("仅离线", systemImage: "exclamationmark.circle").tag(Filter.offline)
                Label("需关注", systemImage: "exclamationmark.triangle").tag(Filter.attention)
                Label("仅置顶", systemImage: "pin").tag(Filter.pinned)
                if groups.count > 1 {
                    Section("分组") {
                        ForEach(groups, id: \.self) { group in
                            Text(group).tag(Filter.group(group))
                        }
                    }
                }
            }
        } label: {
            Label("筛选", systemImage: filter == .all ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
        }
        .tint(filter == .all ? .primary : .pulse)
        .accessibilityIdentifier("filter")
    }
}
#endif
