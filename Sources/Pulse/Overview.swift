#if os(iOS)
import SwiftUI
import PulseCore

enum HomeRoute: Hashable {
    case server(String)
    case statistics
    case comparison(NodeFilter)
    case lines(Probe?)
}

struct Overview: View {
    let panel: Panel
    @Environment(Monitor.self) private var monitor
    @Environment(\.colorScheme) private var scheme
    @State private var editing = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var path = NavigationPath()
    @Namespace private var cards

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
                .preferredColorScheme(scheme)
        }
        .onChange(of: monitor.dashboard == nil) {
            if monitor.dashboard == nil { path = NavigationPath() }
        }
    }

    private func workspace(_ data: Dashboard) -> some View {
        let cluster = Cluster(data, at: monitor.lastContact ?? .now, group: monitor.group)
        let survey = LineSurvey(cluster: cluster, window: data.window)
        let rises = survey.elevated
        return NavigationStack(path: $path) {
            HomeView(cluster: cluster, dashboard: data, survey: survey, cards: cards, path: $path)
                .navigationTitle("Pulse")
                .navigationSubtitle(panel.title)
                .toolbarTitleDisplayMode(.inlineLarge)
                .toolbar { if path.isEmpty { ToolbarItem(placement: .topBarTrailing) { settings } } }
                .navigationDestination(for: HomeRoute.self) { route in
                    switch route {
                    case .server(let id):
                        if reduced {
                            ServerDetail(id: id, panel: panel, rises: rises)
                        } else {
                            ServerDetail(id: id, panel: panel, rises: rises)
                                .navigationTransition(.zoom(sourceID: id, in: cards))
                        }
                    case .statistics:
                        FleetSummary(cluster: cluster, dashboard: data, survey: survey) { filter in
                            path.append(HomeRoute.comparison(filter))
                        } showLines: { probe in
                            path.append(HomeRoute.lines(probe))
                        }
                        .navigationTitle("统计")
                        .navigationSubtitle(cluster.group == nil ? panel.title : cluster.scopeTitle)
                        .navigationBarTitleDisplayMode(.inline)
                    case .comparison(let filter):
                        NodeDirectory(cluster: cluster, dashboard: data, survey: survey,
                                      filter: filter, path: $path)
                    case .lines(let probe):
                        LinesView(cluster: cluster, dashboard: data, survey: survey, initialProbe: probe)
                    }
                }
                .navigationDestination(for: String.self) { id in
                    ServerDetail(id: id, panel: panel, rises: rises)
                }
                .navigationDestination(for: LineDestination.self) { line in
                    ServerDetail(id: line.server, panel: panel, rises: rises, focus: line)
                }
                .navigationDestination(for: Metric.self) { metric in
                    if metric.isSpeed {
                        TransferDetail(cluster: cluster)
                    } else {
                        ResourceDetail(usage: cluster.resource(metric), cluster: cluster, dashboard: data)
                    }
                }
        }
    }

    private var settings: some View {
        Button("设置", systemImage: "gearshape") { editing = true }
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
    var fullWidth = false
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
                    Text(monitor.group.map(name) ?? "全部分组").lineLimit(fullWidth ? nil : 1)
                        .frame(maxWidth: fullWidth ? nil : 112)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: !fullWidth, vertical: true)
                .frame(minHeight: 44)
                .contentShape(.rect)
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
