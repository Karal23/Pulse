#if os(iOS)
import SwiftUI
import PulseCore

struct Overview: View {
    let panel: Panel
    @Environment(Monitor.self) private var monitor
    @State private var editing = false
    @State private var tab: SectionID = .cluster
    @State private var nodeFilter: NodeFilter = .all
    @State private var nodeSearch = ""
    @State private var nodePath: [String] = []
    @State private var lineID = UUID()
    @State private var initialProbe: Probe?

    private enum SectionID { case cluster, nodes, lines }

    var body: some View {
        Group {
            if let dashboard = monitor.dashboard, !dashboard.servers.isEmpty {
                workspace(dashboard)
            } else {
                unavailable
            }
        }
        .sheet(isPresented: $editing) {
            ConnectionView(panel: panel)
        }
        .onChange(of: monitor.dashboard == nil) {
            if monitor.dashboard == nil { showCluster() }
        }
        .onChange(of: monitor.group) {
            initialProbe = nil
            nodePath = []
            nodeFilter = .all
            nodeSearch = ""
        }
    }

    private func showCluster() {
        nodeFilter = .all
        nodeSearch = ""
        nodePath = []
        tab = .cluster
    }

    private func workspace(_ data: Dashboard) -> some View {
        let cluster = Cluster(data, at: monitor.lastContact ?? .now, group: monitor.group)
        let survey = LineSurvey(cluster: cluster, window: data.window)
        return TabView(selection: $tab) {
            Tab("集群", systemImage: "chart.bar.xaxis", value: SectionID.cluster) {
                NavigationStack {
                    FleetSummary(cluster: cluster, dashboard: data, survey: survey) { filter in
                        nodePath = []
                        nodeSearch = ""
                        nodeFilter = filter
                        tab = .nodes
                    } showLines: { probe in
                        initialProbe = probe
                        lineID = UUID()
                        tab = .lines
                    }
                    .navigationTitle("集群")
                    .navigationSubtitle(panel.title)
                    .toolbarTitleDisplayMode(.inlineLarge)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { ScopeMenu(groups: data.groups) }
                        ToolbarItem(placement: .topBarTrailing) { settings }
                    }
                    .navigationDestination(for: Metric.self) { metric in
                        if metric.isSpeed {
                            TransferDetail(cluster: cluster)
                        } else {
                            ResourceDetail(usage: cluster.resource(metric), cluster: cluster, dashboard: data)
                        }
                    }
                    .navigationDestination(for: String.self) { id in
                        ServerDetail(id: id, panel: panel)
                    }
                }
            }
            Tab("节点", systemImage: "server.rack", value: SectionID.nodes) {
                NavigationStack(path: $nodePath) {
                    NodeDirectory(cluster: cluster, dashboard: data, survey: survey, filter: $nodeFilter,
                                  search: $nodeSearch, path: $nodePath)
                        .navigationDestination(for: String.self) { id in
                            ServerDetail(id: id, panel: panel)
                        }
                }
            }
            Tab("线路", systemImage: "waveform.path.ecg", value: SectionID.lines) {
                NavigationStack {
                    LinesView(cluster: cluster, dashboard: data, survey: survey, initialProbe: initialProbe)
                        .navigationDestination(for: LineDestination.self) { line in
                            ServerDetail(id: line.server, panel: panel, focus: line)
                        }
                }
                .id(lineID)
            }
        }
        .id(monitor.group)
    }

    private var settings: some View {
        Button("面板设置", systemImage: "gearshape") { editing = true }
            .tint(.primary)
            .accessibilityIdentifier("settings")
    }

    private var unavailable: some View {
        NavigationStack {
            Group {
                if monitor.dashboard != nil {
                    ContentUnavailableView {
                        Label("还没有服务器", systemImage: "server.rack")
                    } description: {
                        Text(monitor.problem?.localizedDescription ?? "如果服务器已隐藏，请在面板设置中填写 App 口令。")
                    } actions: {
                        Button("刷新") { Task { await monitor.refresh() } }.disabled(monitor.refreshing)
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
            .toolbar { ToolbarItem(placement: .topBarTrailing) { settings } }
        }
    }
}

struct ScopeMenu: View {
    let groups: [String]
    @Environment(Monitor.self) private var monitor

    private func name(_ group: String) -> String { group.isEmpty ? "未分组" : group }

    var body: some View {
        if groups.count > 1 {
            Menu {
                Picker("分组", selection: Binding(get: { monitor.group }, set: monitor.selectGroup)) {
                    Text("全部分组").tag(nil as String?)
                    ForEach(groups, id: \.self) { group in Text(name(group)).tag(Optional(group)) }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(monitor.group.map(name) ?? "全部分组").lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: 112)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: true, vertical: false)
            }
            .tint(monitor.group == nil ? .primary : .pulse)
            .accessibilityIdentifier("scope")
        }
    }
}

struct SyncNotice: View {
    @Environment(Monitor.self) private var monitor

    var body: some View {
        if let problem = monitor.problem {
            Button {
                Task { await monitor.refresh() }
            } label: {
                HStack {
                    Label("数据未更新。" + problem.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.primary)
                        .font(.subheadline)
                    Spacer()
                    Text("重试").fixedSize()
                }
                .frame(minHeight: 44)
            }
            .disabled(monitor.refreshing)
        }
    }
}
#endif
