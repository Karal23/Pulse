#if os(iOS)
import SwiftUI
import PulseCore

struct NodeManagementView: View {
    let panel: Panel
    let manager: NodeManager
    let servers: [Server]
    @Environment(Monitor.self) private var monitor
    @State private var query = ""
    @State private var editor: Editor?
    @State private var removing: Server?
    @State private var issue: String?
    @State private var deleting = false

    private enum Editor: Identifiable {
        case add, settings, edit(Server), probes(Server)
        var id: String {
            switch self {
            case .add: "add"
            case .settings: "site"
            case .edit(let server): "edit-" + server.id
            case .probes(let server): "probes-" + server.id
            }
        }
    }

    var body: some View {
        let matches = servers.filter { query.isEmpty || $0.matches(query) }
        NavigationStack {
            List {
                if query.isEmpty {
                    Section {
                        Button("站点与访问权限", systemImage: "globe") { editor = .settings }
                            .accessibilityIdentifier("providerSite")
                    }
                }
                Section("服务器 \(matches.count)") {
                    if servers.isEmpty {
                        Button("添加服务器", systemImage: "plus.circle") { editor = .add }
                    } else if matches.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                    ForEach(matches) { server in
                        HStack(spacing: 14) {
                            Button { editor = .edit(server) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(server.name).font(.body.weight(.medium))
                                        if !server.subtitle.isEmpty {
                                            Text(server.subtitle).font(.footnote).foregroundStyle(.secondary)
                                        }
                                    }
                                    if server.isHidden == true {
                                        Image(systemName: "eye.slash").font(.footnote).foregroundStyle(.secondary)
                                            .accessibilityLabel("已隐藏")
                                    }
                                    Spacer()
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("manage-" + server.id)
                            Menu {
                                Button("编辑", systemImage: "pencil") { editor = .edit(server) }
                                Button("分配线路", systemImage: "waveform.path.ecg") { editor = .probes(server) }
                                Button("删除服务器", systemImage: "trash", role: .destructive) { removing = server }
                            } label: {
                                Label("服务器操作", systemImage: "ellipsis.circle")
                                    .labelStyle(.iconOnly).frame(minWidth: 36, minHeight: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("manageOptions-" + server.id)
                        }
                    }
                }
            }
            .disabled(deleting)
            .searchable(text: $query, prompt: "搜索服务器、地区或分组")
            .navigationTitle("管理")
            .navigationSubtitle(panel.title)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("添加服务器", systemImage: "plus") { editor = .add }
                        .accessibilityIdentifier("addNode")
                }
            }
            .refreshable { await monitor.refresh() }
            .sheet(item: $editor) { page in
                switch page {
                case .add: AddNode(panel: panel, manager: manager)
                case .settings: SiteEditor(panel: panel, manager: manager)
                case .edit(let server):
                    if panel.backend == .lite {
                        NodeConfiguration(panel: panel, manager: manager, server: server)
                    } else {
                        NodeEditor(panel: panel, manager: manager, server: server)
                    }
                case .probes(let server): AssignmentEditor(panel: panel, manager: manager, server: server)
                }
            }
            .alert("删除服务器？", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), presenting: removing) { server in
                Button("删除", role: .destructive) { Task { await remove(server) } }
                Button("取消", role: .cancel) {}
            } message: { server in
                Text("将从 \(panel.title) 删除「\(server.name)」及其关联记录，无法撤销。")
            }
            .alert("未能删除", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(issue ?? "") }
        }
    }

    private func remove(_ server: Server) async {
        guard panel == monitor.panel, !deleting else { return }
        deleting = true
        defer { deleting = false }
        do {
            try await manager.remove(server)
            await monitor.refresh()
        } catch { issue = monitor.adminMessage(error, from: panel) }
    }
}

private struct AddNode: View {
    let panel: Panel
    let manager: NodeManager
    @Environment(Monitor.self) private var monitor
    @State private var name = ""

    var body: some View {
        AdminEditor(title: "添加服务器", changed: !name.isEmpty, save: {
            try await manager.add(name: name)
        }, completed: { await monitor.refresh() }) {
            Form {
                Section {
                    InputRow(name: "名称", value: $name, hint: "必填", id: "newNodeName")
                } footer: {
                    Text("新服务器默认对面板访客可见。创建后可调整可见性和套餐，在面板后台完成探针安装。")
                }
            }
        }
    }
}

private struct NodeConfiguration: View {
    let panel: Panel
    let manager: NodeManager
    let server: Server
    @Environment(Monitor.self) private var monitor
    @Environment(\.dismiss) private var dismiss
    @State private var configuration: Server?
    @State private var issue: String?

    var body: some View {
        Group {
            if let configuration {
                NodeEditor(panel: panel, manager: manager, server: configuration)
            } else if let issue {
                ContentUnavailableView {
                    Label("无法读取配置", systemImage: "exclamationmark.circle")
                } description: {
                    Text(issue)
                } actions: {
                    Button("关闭") { dismiss() }
                }
            } else {
                ProgressView("正在读取配置…").task {
                    do { configuration = try await manager.configuration(for: server) }
                    catch { issue = monitor.adminMessage(error, from: panel) }
                }
            }
        }
    }
}

private struct NodeEditor: View {
    let panel: Panel
    let manager: NodeManager
    let server: Server
    @Environment(Monitor.self) private var monitor
    @State private var draft: NodeSettings
    @State private var exposing = false

    init(panel: Panel, manager: NodeManager, server: Server) {
        self.panel = panel
        self.manager = manager
        self.server = server
        _draft = State(initialValue: NodeSettings(server))
    }

    var body: some View {
        AdminEditor(title: "编辑服务器", changed: NodeSettings(server) != draft, save: {
            try await manager.save(draft, replacing: server)
        }, completed: { await monitor.refresh() }) {
            Form {
                Section {
                    InputRow(name: "名称", value: $draft.name, hint: "必填", id: "editNodeName")
                    InputRow(name: "分组", value: $draft.group, id: "editNodeGroup")
                    InputRow(name: "公开备注", value: $draft.note)
                    Toggle("访客可见", isOn: Binding(get: { !draft.hidden }, set: { value in
                        if value && server.isHidden == true { exposing = true }
                        else { draft.hidden = !value }
                    })).accessibilityIdentifier("nodeVisible")
                }
                Section("套餐") {
                    InputRow(name: "流量限额（GB）", value: $draft.limit, hint: "不限", keyboard: .decimalPad, id: "editNodeLimit")
                    Picker("计量方式", selection: $draft.method) {
                        Text("上传与下载之和").tag(TrafficMethod.total)
                        Text("仅下载").tag(TrafficMethod.dl)
                        Text("仅上传").tag(TrafficMethod.ul)
                        Text("取较大值").tag(TrafficMethod.max)
                        if panel.backend.usesKomariRPC { Text("取较小值").tag(TrafficMethod.min) }
                    }
                    if panel.backend == .monitor {
                        Stepper("每月 \(draft.resetDay) 日重置", value: $draft.resetDay, in: 1...31)
                    } else if panel.backend == .lite {
                        Stepper(draft.resetDay == 0 ? "不重置" : "每月 \(draft.resetDay) 日重置",
                                value: $draft.resetDay, in: 0...31)
                    }
                    Toggle("设置到期日", isOn: Binding(get: { draft.expiry != nil }, set: {
                        draft.expiry = $0 ? server.plan.configuredExpiry ?? ServicePlan.calendar.startOfDay(for: .now) : nil
                    }))
                    if draft.expiry != nil {
                        DatePicker("到期日", selection: Binding(
                            get: { draft.expiry ?? .now }, set: { draft.expiry = ServicePlan.calendar.startOfDay(for: $0) }
                        ), displayedComponents: .date)
                        .environment(\.timeZone, ServicePlan.calendar.timeZone)
                    }
                    InputRow(name: "价格", value: $draft.price, keyboard: .decimalPad)
                    InputRow(name: "货币", value: $draft.currency, hint: panel.backend == .monitor ? "CNY" : "¥")
                    if panel.backend.usesKomariRPC { Toggle("自动续期", isOn: $draft.renews) }
                }
            }
            .confirmationDialog("允许访客查看这台服务器？", isPresented: $exposing, titleVisibility: .visible) {
                Button("允许访客查看") { draft.hidden = false }
            }
        }
    }
}

private struct SiteEditor: View {
    let panel: Panel
    let manager: NodeManager
    @Environment(Monitor.self) private var monitor
    @State private var original: PanelSite?
    @State private var draft: PanelSite?
    @State private var issue: String?
    @State private var exposing = false
    @State private var code = ""

    var body: some View {
        AdminEditor(title: "站点与访问权限", changed: draft != original, save: {
            guard let draft, let original else { return }
            try await manager.save(draft, replacing: original, code: code)
        }, completed: { await monitor.refresh() }) {
            Form {
                if let value = Binding($draft) {
                    Section {
                        InputRow(name: "站点名称", value: value.name, hint: "必填", id: "siteName")
                        Toggle("允许访客访问", isOn: Binding(get: { value.wrappedValue.isPublic }, set: { enabled in
                            if enabled && original?.isPublic == false { exposing = true }
                            else { value.wrappedValue.isPublic = enabled }
                        })).accessibilityIdentifier("publicAccess")
                    } footer: {
                        Text("影响所有客户端。关闭后，只有登录用户才能读取面板。")
                    }
                    if panel.backend.usesKomariRPC {
                        InputRow(name: "两步验证码", value: $code, hint: "启用时填写", keyboard: .numberPad)
                    }
                } else if let issue {
                    Text(issue).foregroundStyle(Color.alertRed)
                } else { ProgressView() }
            }
            .task {
                do { original = try await manager.site(); draft = original }
                catch { issue = monitor.adminMessage(error, from: panel) }
            }
            .confirmationDialog("向访客开放此面板？", isPresented: $exposing, titleVisibility: .visible) {
                Button("允许访客访问") { draft?.isPublic = true }
            } message: { Text("未隐藏的服务器及其监控数据将公开。") }
        }
    }
}

private struct AssignmentEditor: View {
    let panel: Panel
    let manager: NodeManager
    let server: Server
    @Environment(Monitor.self) private var monitor
    @State private var assignments: [ProbeAssignment]?
    @State private var initial = Set<Int>()
    @State private var selection = Set<Int>()
    @State private var issue: String?

    var body: some View {
        AdminEditor(title: "分配线路", changed: initial != selection, save: {
            if let assignments { try await manager.assign(selection, to: server, previous: assignments) }
        }, completed: {
            monitor.clearLines(for: server)
            await monitor.refresh()
        }) {
            Form {
                Section(server.name) {
                    if let assignments {
                        if assignments.isEmpty { Text("面板还没有探测任务").foregroundStyle(.secondary) }
                        ForEach(assignments) { task in
                            Toggle(isOn: Binding(get: { selection.contains(task.id) }, set: { on in
                                if on { selection.insert(task.id) } else { selection.remove(task.id) }
                            })) {
                                Text(task.name)
                                Text("\(task.kind) · 每 \(task.interval) 秒")
                            }
                        }
                    } else if let issue { Text(issue).foregroundStyle(Color.alertRed) }
                    else { ProgressView() }
                }
            }
            .task {
                do {
                    let tasks = try await manager.assignments()
                    initial = Set(tasks.filter { $0.members.contains(server.id) }.map(\.id))
                    selection = initial
                    assignments = tasks
                } catch { issue = monitor.adminMessage(error, from: panel) }
            }
        }
    }
}
#endif
