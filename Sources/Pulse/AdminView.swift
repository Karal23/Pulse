#if os(iOS)
import SwiftUI
import PulseCore

struct AdminView: View {
    let client: AdminClient
    let panel: Panel
    let active: Bool
    @Environment(Monitor.self) private var monitor
    @ScaledMetric(relativeTo: .title3) private var statusWidth: CGFloat = 24
    @State private var servers: [AdminServer]?
    @State private var issue: String?
    @State private var loading = false
    @State private var usage: UsageSnapshot?
    @State private var search = ""
    @State private var editor: Editor?
    @State private var deleting: AdminServer?
    @State private var confirmLogout = false

    private enum Editor: Identifiable {
        case add, edit(AdminServer), order
        var id: String {
            switch self {
            case .add: "add"
            case .edit(let value): value.id
            case .order: "order"
            }
        }
    }

    private var matches: [AdminServer] {
        (servers ?? []).filter { server in
            let config = server.configuration
            return search.isEmpty || [config.name, config.group, config.tags, server.effectiveRegion]
                .contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if search.isEmpty {
                    Section {
                        NavigationLink {
                            SiteSettingsView(client: client, panel: panel, servers: servers ?? [])
                        } label: {
                            Label("站点设置", systemImage: "gearshape")
                        }
                        .accessibilityIdentifier("siteSettings")
                        NavigationLink {
                            UsageView(client: client, panel: panel, snapshot: $usage)
                        } label: {
                            Label("Cloudflare 用量", systemImage: "chart.xyaxis.line")
                        }
                        .accessibilityIdentifier("cloudUsage")
                    }
                }
                if let issue {
                    Section {
                        Text(issue).foregroundStyle(Color.alertRed)
                        Button("重新载入") { Task { await load(refresh: true) } }
                    }
                }
                Section {
                    if let servers {
                        if servers.isEmpty {
                            Button("添加服务器", systemImage: "plus.circle") { editor = .add }
                        } else if matches.isEmpty {
                            ContentUnavailableView.search(text: search)
                        } else {
                            ForEach(matches) { server in
                                serverRow(server)
                            }
                        }
                    } else if loading {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                } header: {
                    HStack {
                        Text("服务器 \(matches.count)")
                        Spacer()
                        if search.isEmpty, let servers, servers.count > 1 {
                            Button("排序", systemImage: "arrow.up.arrow.down") { editor = .order }
                                .font(.subheadline.weight(.medium))
                                .accessibilityIdentifier("adminOrder")
                        }
                    }
                }
            }
            .navigationTitle("管理")
            .navigationSubtitle(panel.title)
            .toolbarTitleDisplayMode(.inlineLarge)
            .searchable(text: $search, prompt: "搜索服务器、地区或分组")
            .refreshable { await load(refresh: true) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if let name = panel.account?.username {
                            Section(name) {
                                Button("退出登录", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                                    confirmLogout = true
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "person.crop.circle.fill")
                    }
                    .accessibilityLabel("当前账号")
                    .accessibilityIdentifier("adminAccount")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("添加服务器", systemImage: "plus") { editor = .add }
                        .accessibilityIdentifier("adminAdd")
                }
            }
            .disabled(loading)
            .task(id: active) {
                if active && servers == nil { await load(refresh: false) }
            }
            .sheet(item: $editor) { page in
                switch page {
                case .add:
                    ServerEditor(server: nil, groups: groups) { draft in
                        _ = try await client.add(draft)
                    } completed: { await changed() }
                case .edit(let server):
                    ServerEditor(server: server, groups: groups) { draft in
                        try await client.save(draft, replacing: server)
                    } completed: { await changed() }
                case .order:
                    ServerOrder(servers: servers ?? []) { ids in
                        try await client.reorder(ids)
                    } completed: { await changed() }
                }
            }
            .alert("删除服务器？", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }
            ), presenting: deleting) { server in
                Button("删除", role: .destructive) { Task { await remove(server) } }
                Button("取消", role: .cancel) {}
            } message: { server in
                Text("将从 \(panel.title) 删除「\(server.configuration.name)」。关联的历史记录可能一并删除，此操作无法撤销。")
            }
            .confirmationDialog("退出当前账号？", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) { monitor.signOut(from: panel) }
            }
        }
    }

    private var groups: [String] { Set((servers ?? []).map(\.configuration.group)).sorted() }

    private func serverRow(_ server: AdminServer) -> some View {
        let config = server.configuration
        return Button {
            editor = .edit(server)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: server.online ? "server.rack" : "minus.circle")
                    .font(.title3)
                    .foregroundStyle(server.online ? Color.ocean : .secondary)
                    .frame(width: statusWidth)
                    .accessibilityLabel(server.online ? "在线" : "离线")
                VStack(alignment: .leading, spacing: 4) {
                    Text(config.name).font(.body.weight(.medium))
                    let info = [config.group, server.effectiveRegion].filter { !$0.isEmpty }
                    if !info.isEmpty {
                        Text(info.joined(separator: " · ")).foregroundStyle(.secondary).font(.subheadline)
                    }
                }
                Spacer(minLength: 0)
                if config.hidden {
                    Image(systemName: "eye.slash").foregroundStyle(.secondary)
                        .accessibilityLabel("已隐藏")
                }
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 3)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("adminServer-" + server.id)
        .swipeActions(allowsFullSwipe: false) {
            Button("删除", systemImage: "trash", role: .destructive) { deleting = server }
        }
        .contextMenu {
            Button("编辑", systemImage: "pencil") { editor = .edit(server) }
            Button("删除", systemImage: "trash", role: .destructive) { deleting = server }
        }
    }

    private func load(refresh: Bool) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            servers = try await client.servers(refresh: refresh)
            issue = nil
        } catch {
            guard !Task.isCancelled else { return }
            issue = monitor.adminMessage(error, from: panel)
        }
    }

    private func changed() async {
        search = ""
        await load(refresh: false)
        await monitor.refresh()
    }

    private func remove(_ server: AdminServer) async {
        loading = true
        defer { loading = false }
        do {
            try await client.remove(id: server.id)
            servers?.removeAll { $0.id == server.id }
            issue = nil
            await monitor.refresh()
        } catch {
            issue = monitor.adminMessage(error, from: panel)
        }
    }
}
#endif
