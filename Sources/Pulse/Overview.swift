#if os(iOS)
import SwiftUI
import PulseCore

// Choose the transition when entering. Changing Reduce Motion in the middle
// of a session must not replace the destination and discard its history.
enum HomeRoute: Hashable { case server(String, zoom: Bool) }

private enum WorkspaceTab: Hashable { case home, compare, lines, admin }

// Animate only the arriving content. The native bar, its scroll behavior
// and each tab's navigation path remain in the system's hands.
private struct TabEntry: ViewModifier {
    let selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var settled = false

    func body(content: Content) -> some View {
        let entering = selected && !settled && !reduced
        content
            .opacity(entering ? 0.72 : 1)
            .onChange(of: selected, initial: true) {
                withAnimation(selected && !reduced ? .smooth(duration: 0.26) : nil) {
                    settled = selected
                }
            }
    }
}

enum ComparisonSection: String, CaseIterable {
    case resources = "资源"
    case plans = "流量与到期"
    case network = "实时网速"
    case connections = "连接与进程"
    case load = "系统负载"
    case disk = "磁盘吞吐"
    case operations = "读写与等待"
    case system = "处理器与交换空间"
    case monthly = "本月收发"
    case transfer = "累计收发"

    var primary: Bool { self == .resources || self == .plans || self == .network }
}

struct ComparisonRequest: Equatable {
    let section: ComparisonSection
    var filter = NodeFilter.all
}

struct Overview: View {
    let panel: Panel
    @Environment(Monitor.self) private var monitor
    @Environment(\.colorScheme) private var scheme
    @State private var editing = false
    @State private var adding = false
    @State private var login = false
    @Environment(\.ambientMotion) private var motion
    @State private var tab = WorkspaceTab.home
    @State private var path = NavigationPath()
    @State private var comparisonPath = NavigationPath()
    @State private var linesPath = NavigationPath()
    @State private var request: ComparisonRequest?
    @Namespace private var cards

    var body: some View {
        Group {
            if let snapshot = monitor.snapshot, !snapshot.dashboard.servers.isEmpty || panel.account != nil {
                workspace(snapshot)
            } else {
                unavailable
            }
        }
        .sheet(isPresented: $editing) {
            Group {
                if monitor.combined { PanelCollection() }
                else { ConnectionView(panel: panel) }
            }
            .preferredColorScheme(scheme)
        }
        .sheet(isPresented: $adding) {
            ConnectionView().preferredColorScheme(scheme)
        }
        .sheet(isPresented: $login) {
            LoginView(panel: panel, replacing: panel.url)
                .preferredColorScheme(scheme)
        }
        .onChange(of: monitor.dashboard == nil) {
            if monitor.dashboard == nil {
                path = NavigationPath()
                comparisonPath = NavigationPath()
                linesPath = NavigationPath()
                tab = .home
                request = nil
            }
        }
    }

    private func workspace(_ snapshot: DashboardSnapshot) -> some View {
        let data = snapshot.dashboard
        let cluster = snapshot.cluster
        let survey = snapshot.survey
        return TabView(selection: $tab) {
            Tab("总览", systemImage: "rectangle.grid.1x2.fill", value: WorkspaceTab.home) {
                if data.servers.isEmpty {
                    unavailable
                } else {
                    NavigationStack(path: $path) {
                        HomeView(cluster: cluster, dashboard: data, survey: survey, cards: cards, path: $path) { section, filter in
                            comparisonPath = NavigationPath()
                            request = ComparisonRequest(section: section, filter: filter)
                            tab = .compare
                        } showLines: {
                            linesPath = NavigationPath()
                            tab = .lines
                        }
                        .modifier(TabEntry(selected: tab == .home))
                        .navigationTitle("Pulse")
                        .navigationSubtitle(monitor.scopeSubtitle(fallback: monitor.title + " · " + cluster.date.formatted(date: .omitted, time: .standard)))
                        .toolbarTitleDisplayMode(.inlineLarge)
                        .toolbar { if path.isEmpty { panelToolbar } }
                        .navigationDestination(for: HomeRoute.self) { route in
                            switch route {
                            case .server(let id, let zoom):
                                let detail = ServerDetail(id: id, rises: survey.elevated)
                                if zoom { detail.navigationTransition(.zoom(sourceID: id, in: cards)) }
                                else { detail }
                            }
                        }
                        .navigationDestination(for: String.self) { id in
                            ServerDetail(id: id, rises: survey.elevated)
                        }
                    }
                    .environment(\.ambientMotion, motion && !editing && !adding && tab == .home)
                }
            }
            Tab("对比", systemImage: "chart.bar.fill", value: WorkspaceTab.compare) {
                NavigationStack(path: $comparisonPath) {
                    NodeDirectory(cluster: cluster, dashboard: data, survey: survey, request: $request, path: $comparisonPath)
                        .modifier(TabEntry(selected: tab == .compare))
                        .navigationDestination(for: String.self) { id in
                            ServerDetail(id: id, rises: survey.elevated)
                        }
                        .navigationDestination(for: ResourceDestination.self) { target in
                            let scope = Cluster(data, at: cluster.date, group: cluster.group, ids: target.members)
                            ResourceDetail(usage: scope.resource(target.metric), cluster: scope, dashboard: data)
                        }
                }
                .environment(\.ambientMotion, motion && tab == .compare)
            }
            Tab("线路", systemImage: "waveform.path.ecg", value: WorkspaceTab.lines) {
                NavigationStack(path: $linesPath) {
                    LinesView(cluster: cluster, dashboard: data, survey: survey, active: tab == .lines, path: $linesPath)
                        .modifier(TabEntry(selected: tab == .lines))
                        .navigationDestination(for: LineDestination.self) { line in
                            ServerDetail(id: line.server, rises: survey.elevated, focus: line)
                        }
                        .navigationDestination(for: String.self) { id in
                            ServerDetail(id: id, rises: survey.elevated)
                        }
                }
                .environment(\.ambientMotion, motion && tab == .lines)
            }
            if let client = monitor.admin {
                Tab("管理", systemImage: "slider.horizontal.3", value: WorkspaceTab.admin) {
                    AdminView(client: client, panel: panel, active: tab == .admin)
                }
            } else if !monitor.combined, let manager = NodeManager(client: monitor.client, panel: panel) {
                Tab("管理", systemImage: "slider.horizontal.3", value: WorkspaceTab.admin) {
                    NodeManagementView(panel: panel, manager: manager, servers: data.servers)
                }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
    }

    @ToolbarContentBuilder
    private var panelToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                if monitor.library.entries.count > 1 {
                    Button { monitor.select(nil) } label: {
                        Label("全部面板", systemImage: monitor.combined ? "checkmark" : "square.stack.3d.up")
                    }.accessibilityIdentifier("showAllPanels")
                }
                Section {
                    ForEach(monitor.library.entries) { entry in
                        Button { monitor.select(entry.id) } label: {
                            if !monitor.combined && entry.id == panel.url {
                                Label(entry.panel.title, systemImage: "checkmark")
                            } else if monitor.failures[entry.id] != nil {
                                Label(entry.panel.title, systemImage: "exclamationmark.triangle")
                            } else {
                                Text(entry.panel.title)
                            }
                            Text(entry.panel.nickname == nil ? entry.panel.backend.title : entry.panel.addressLabel)
                        }
                    }
                }
                if monitor.combined && !monitor.failures.isEmpty {
                    Button("重试失败的面板", systemImage: "arrow.clockwise") {
                        Task { await monitor.refresh(failedOnly: true) }
                    }
                    .accessibilityIdentifier("retryPanels")
                }
                Button("添加面板", systemImage: "plus") { adding = true }
                    .accessibilityIdentifier("addPanel")
            } label: {
                if monitor.combined && !monitor.failures.isEmpty {
                    Label("切换面板", systemImage: "exclamationmark.triangle.fill")
                } else {
                    Label("切换面板", systemImage: monitor.combined ? "square.stack.3d.up.fill" : "square.stack.3d.up")
                }
            }
            .tint(monitor.combined && !monitor.failures.isEmpty ? Color.amber : .primary)
            .accessibilityIdentifier("panelSwitcher")
            Button("设置", systemImage: "gearshape") { editing = true }
            .tint(.primary)
            .accessibilityIdentifier("settings")
        }
    }

    private var unavailable: some View {
        NavigationStack {
            Group {
                if monitor.dashboard != nil {
                    ContentUnavailableView {
                        Label("还没有服务器", systemImage: "server.rack")
                    } description: {
                        Text(monitor.problem?.localizedDescription ?? (monitor.combined
                            ? "请在面板设置中检查各面板的访问权限。" : panel.account == nil
                            ? "如有隐藏的服务器，请登录面板。" : panel.backend == .nezha
                            ? "当前没有可见的服务器，请检查 Nezha Zero 面板。" : panel.account?.usesAPIKey == true
                            ? "需要管理服务器时，请改用账号密码登录。" : "在「管理」中添加第一台服务器。"))
                    } actions: {
                        Button("刷新") { Task { await monitor.refresh() } }.disabled(monitor.refreshing)
                    }
                } else if let problem = monitor.problem {
                    ContentUnavailableView {
                        if problem.deniesAccess {
                            Label("面板访问受限", systemImage: "lock.shield")
                        } else {
                            Label("无法读取面板", systemImage: "wifi.exclamationmark")
                        }
                    } description: {
                        Text(panel.message(for: problem))
                    } actions: {
                        let canLogin = !monitor.combined && problem == .access && panel.account == nil
                        Button(canLogin ? "登录面板" : "面板设置") {
                            if canLogin { login = true } else { editing = true }
                        }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        Button("重试") { Task { await monitor.refresh() } }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .disabled(monitor.refreshing)
                    }
                } else {
                    ProgressView("正在读取面板…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Pulse")
            .navigationSubtitle(monitor.title)
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar { panelToolbar }
        }
    }
}

private struct PanelCollection: View {
    @Environment(Monitor.self) private var monitor
    @Environment(\.dismiss) private var dismiss
    @State private var editing: SavedPanel?
    @State private var adding = false

    var body: some View {
        NavigationStack {
            List {
                Section { ThemeLink() }
                ForEach(monitor.library.entries) { entry in
                    Button { editing = entry } label: {
                        HStack(spacing: 12) {
                            Image(systemName: entry.panel.account == nil ? "server.rack" : "lock.fill")
                                .foregroundStyle(Color.pulse).frame(width: 24)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.panel.title).foregroundStyle(.primary)
                                Text(entry.panel.backend.title).font(.footnote).foregroundStyle(.secondary)
                                if let problem = monitor.failures[entry.id] {
                                    Text(entry.panel.message(for: problem)).font(.footnote).foregroundStyle(Color.amber)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("editPanel-" + entry.panel.addressLabel)
                }
                Button("添加面板", systemImage: "plus") { adding = true }
            }
            .navigationTitle("面板设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark", role: .cancel) { dismiss() }
                }
            }
            .sheet(item: $editing) { ConnectionView(panel: $0.panel) }
            .sheet(isPresented: $adding) { ConnectionView() }
        }
    }
}

struct ScopeMenu: View {
    let groups: [String]
    var fullWidth = false
    var inList = false
    @Environment(Monitor.self) private var monitor

    private func name(_ group: String) -> String { group.isEmpty ? "未分组" : group }
    private var all: String { monitor.combined ? "全部来源" : "全部分组" }

    var body: some View {
        if groups.count > 1 {
            Menu {
                Picker(monitor.combined ? "来源" : "分组", selection: Binding(get: { monitor.group }, set: monitor.selectGroup)) {
                    Text(all).tag(nil as String?)
                    ForEach(groups, id: \.self) { group in Text(name(group)).tag(Optional(group)) }
                }
            } label: {
                let label = HStack(spacing: 6) {
                    Text(monitor.group.map(name) ?? all)
                        .lineLimit(fullWidth ? nil : 1)
                        .frame(maxWidth: fullWidth ? nil : 112)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: !fullWidth, vertical: true)
                if inList {
                    label.padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .glassEffect(.regular.interactive(), in: .capsule)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                } else {
                    label.frame(minHeight: 44).contentShape(.rect)
                }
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
