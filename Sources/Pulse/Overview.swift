#if os(iOS)
import SwiftUI
import PulseCore

struct Overview: View {
    let panel: Panel
    @Environment(Monitor.self) private var monitor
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
                ForEach(visible) { server in
                    let pinned = monitor.pins.contains(server.id)
                    Section {
                        NavigationLink(value: server.id) {
                            ServerRow(server: server, online: server.isOnline(at: reference),
                                      pinned: pinned, dashboard: data)
                        }
                        .navigationLinkIndicatorVisibility(.hidden)
                        .listRowInsets(.horizontal, 16)
                        .listRowInsets(.vertical, 0)
                        .accessibilityIdentifier("server-" + server.id)
                        .swipeActions(edge: .leading) { pinButton(server, pinned: pinned) }
                        .contextMenu { pinButton(server, pinned: pinned) }
                    }
                }
            }
        }
        .listSectionSpacing(12)
        .contentMargins(.top, 10, for: .scrollContent)
        .refreshable { await monitor.refresh() }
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
        return results.filter { monitor.pins.contains($0.id) } + results.filter { !monitor.pins.contains($0.id) }
    }

    private func pinButton(_ server: Server, pinned: Bool) -> some View {
        Button(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.slash" : "pin.fill") {
            monitor.togglePin(server.id)
        }
        .tint(.orange)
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

private struct FleetSummary: View {
    let online: Int
    let offline: Int
    let attention: Int
    let traffic: Traffic
    let contact: Date
    let stale: Bool
    let offlineSelected: Bool
    let attentionSelected: Bool
    let toggleOffline: () -> Void
    let toggleAttention: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var total: Int { online + offline }

    var body: some View {
        let stacked = typeSize >= .xxLarge
        VStack(spacing: 8) {
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 20))
            layout {
                availability
                let rates = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12))
                                                         : AnyLayout(HStackLayout(spacing: 14))
                rates {
                    throughput(.download)
                    throughput(.upload)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { status; Spacer(minLength: 0); timestamp }
                VStack(alignment: .leading, spacing: 4) {
                    status
                    timestamp
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 1)
        }
        .padding(.top, 6)
    }

    private var availability: some View {
        ZStack {
            let ratio = Double(online) / Double(total)
            let gap = min(0.012, ratio * 0.28, (1 - ratio) * 0.28)
            Circle()
                .trim(from: gap, to: ratio - gap)
                .stroke(AngularGradient(colors: [.cyan, .pulse, .indigo, .cyan], center: .center),
                        style: StrokeStyle(lineWidth: 7, lineCap: .butt))
                .rotationEffect(.degrees(-90))
            Circle()
                .trim(from: ratio + gap, to: 1 - gap)
                .stroke(Color.red, lineWidth: 7)
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    LiveNumber(String(online)).font(.system(.title2, design: .rounded, weight: .bold))
                    Text("/\(total)").font(.system(.footnote, design: .rounded, weight: .semibold)).foregroundStyle(.secondary)
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .padding(.horizontal, 6)
                Text("在线").font(.caption).foregroundStyle(.secondary)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .frame(width: typeSize >= .xxLarge ? 100 : 68, height: typeSize >= .xxLarge ? 100 : 68)
        .padding(4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("共 \(total) 台，\(online) 台在线")
    }

    private func throughput(_ metric: Metric) -> some View {
        let speed = Format.speed(traffic.rate(metric))
        let trend = traffic.trend(metric)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: metric == .download ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                    .foregroundStyle(metric.tint)
                Text(metric == .download ? "下载" : "上传").foregroundStyle(.secondary)
            }
            .font(.subheadline.weight(.medium))
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(speed.value).font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                Text(speed.unit).font(.footnote).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            MiniTrend(trend: trend, color: metric.tint)
                .frame(height: 20)
                .opacity(trend.points.count >= 2 ? 1 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric == .download ? "合计下载" : "合计上传")
        .accessibilityValue(speed.value + " " + speed.unit)
    }

    @ViewBuilder private var status: some View {
        if stale || offline + attention == 0 {
            Label(stale ? "上次同步" : "全部在线", systemImage: stale ? "clock" : "checkmark.circle.fill")
                .foregroundStyle(stale ? Color.secondary : Color.ocean)
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 40)
        } else {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                                       : AnyLayout(HStackLayout(spacing: 16))
            layout {
                if offline > 0 {
                    filterButton("\(offline) 台离线", icon: "minus.circle.fill", color: .alertRed,
                                 selected: offlineSelected, action: toggleOffline)
                        .accessibilityIdentifier("offlineFilter")
                }
                if attention > 0 {
                    filterButton("\(attention) 台需关注", icon: "exclamationmark.triangle.fill", color: .amber,
                                 selected: attentionSelected, action: toggleAttention)
                        .accessibilityIdentifier("attentionFilter")
                }
            }
        }
    }

    private func filterButton(_ title: String, icon: String, color: Color,
                              selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: selected ? "xmark.circle.fill" : icon)
                Text(title)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(selected ? Color.pulse : color)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(selected ? "显示全部服务器" : "筛选服务器")
    }

    private var timestamp: some View {
        Text("更新于 \(contact.formatted(date: .omitted, time: .standard))")
            .font(.footnote)
            .monospacedDigit()
            .foregroundStyle(.primary.opacity(0.65))
    }
}
#endif
