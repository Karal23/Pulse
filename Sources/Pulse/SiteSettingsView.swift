#if os(iOS)
import SwiftUI
import PulseCore

private enum SitePage: String, Identifiable, CaseIterable {
    case visibility = "访问与展示"
    case collection = "采集与上报"
    case probes = "探测线路"
    case alerts = "通知与提醒"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .visibility: "eye"
        case .collection: "antenna.radiowaves.left.and.right"
        case .probes: "point.3.connected.trianglepath.dotted"
        case .alerts: "bell"
        }
    }
}

struct SiteSettingsView: View {
    let client: AdminClient
    let panel: Panel
    let servers: [AdminServer]
    @Environment(Monitor.self) private var monitor
    @State private var settings: SiteSettings?
    @State private var issue: String?
    @State private var page: SitePage?

    var body: some View {
        Group {
            if let settings {
                List {
                    Section {
                        ForEach(SitePage.allCases) { value in
                            Button {
                                page = value
                            } label: {
                                HStack {
                                    Label(value.rawValue, systemImage: value.icon)
                                        .labelStyle(.titleAndIcon)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("site-" + value.rawValue)
                        }
                    } header: { Text(settings.title.isEmpty ? panel.title : settings.title).textCase(nil) }
                    Section("安全") {
                        LabeledContent("访问范围", value: settings.visible ? "公开" : "私有")
                        LabeledContent("App 口令", value: settings.appPasswordEnabled ? "已配置" : "未配置")
                        LabeledContent("人机验证", value: settings.verification ? "全站" : settings.loginVerification ? "仅登录" : "关闭")
                    }
                    if let issue { Text(issue).foregroundStyle(Color.alertRed) }
                }
                .refreshable { await load() }
                .sheet(item: $page) { current in
                    SiteEditor(page: current, initial: settings, servers: servers) { draft in
                        try await client.save(draft, replacing: settings)
                        self.settings = draft
                    }
                }
            } else if let issue {
                ContentUnavailableView {
                    Label("无法读取设置", systemImage: "gearshape")
                } description: { Text(issue) } actions: {
                    Button("重试") { Task { await load() } }
                }
            } else {
                ProgressView("正在读取设置…")
            }
        }
        .navigationTitle("站点设置")
        .navigationBarTitleDisplayMode(.inline)
        .task { if settings == nil { await load() } }
    }

    private func load() async {
        do {
            settings = try await client.settings()
            issue = nil
        } catch {
            if !Task.isCancelled { issue = monitor.adminMessage(error, from: panel) }
        }
    }
}

private struct SiteEditor: View {
    let page: SitePage
    let initial: SiteSettings
    let servers: [AdminServer]
    let save: (SiteSettings) async throws -> Void
    @State private var draft: SiteSettings
    @State private var confirmPublic = false
    @Environment(Monitor.self) private var monitor

    init(page: SitePage, initial: SiteSettings, servers: [AdminServer], save: @escaping (SiteSettings) async throws -> Void) {
        self.page = page
        self.initial = initial
        self.servers = servers
        self.save = save
        _draft = State(initialValue: initial)
    }

    var body: some View {
        AdminEditor(title: page.rawValue, changed: draft != initial, save: { try await save(draft) }) {
            if page == .visibility || page == .probes { await monitor.refresh() }
        } fields: {
            Form {
                switch page {
                case .visibility: visibility
                case .collection: collection
                case .probes: probes
                case .alerts: alerts
                }
            }
        }
    }

    private var visibility: some View {
        Group {
            Section {
                Toggle("公开访问", isOn: Binding(get: { draft.visible }, set: { value in
                    if value && !initial.visible { confirmPublic = true } else { draft.visible = value }
                }))
                .confirmationDialog("允许访客查看面板？", isPresented: $confirmPublic, titleVisibility: .visible) {
                    Button("允许公开访问") { draft.visible = true }
                } message: {
                    Text("保存后，未登录的访客也能查看未隐藏的服务器。")
                }
            }
            Section("面板显示") {
                Toggle("价格", isOn: $draft.showPrice)
                Toggle("到期时间", isOn: $draft.showExpiry).accessibilityIdentifier("siteExpiry")
                Toggle("流量", isOn: $draft.showTraffic)
                Toggle("线路详情", isOn: $draft.showProbes)
            }
        }
    }

    private var collection: some View {
        Group {
            Section {
                Toggle("自动发现服务器", isOn: $draft.discovery)
                Picker("长期历史采样点", selection: $draft.historyPoints) {
                    ForEach([60, 120, 180, 240], id: \.self) { Text("\($0)") }
                }
                InputRow(name: "网页连接超时（分钟）", value: $draft.timeout, hint: "0", keyboard: .numberPad)
            }
            Section {
                Toggle("WSS 上报", isOn: $draft.sockets)
                if draft.sockets {
                    NavigationLink {
                        List {
                            Button(draft.hours.count == 24 ? "全部取消" : "选择全天") {
                                draft.hours = draft.hours.count == 24 ? [] : Set(0...23)
                            }
                            ForEach(0..<24, id: \.self) { hour in
                                let utc = (hour + 16) % 24
                                Toggle(String(format: "%02d:00 – %02d:00", hour, hour + 1),
                                       isOn: Binding(get: { draft.hours.contains(utc) }, set: { enabled in
                                    if enabled { draft.hours.insert(utc) } else { draft.hours.remove(utc) }
                                }))
                            }
                        }
                        .navigationTitle("上报时段（北京时间）")
                    } label: {
                        LabeledContent("上报时段", value: draft.hours.count == 24 ? "全天" : "\(draft.hours.count) 小时")
                    }
                }
            } footer: {
                Text("这里修改的是面板探针的上报方式。")
            }
        }
    }

    private var probes: some View {
        ForEach(Probe.allCases, id: \.self) { probe in
            Section(probe.defaultName) {
                InputRow(name: "名称", value: $draft.probeNames.entry(probe), hint: probe.defaultName)
                InputRow(name: "地址", value: $draft.probeTargets.entry(probe), hint: "域名或 IP", keyboard: .asciiCapable)
            }
        }
    }

    private var alerts: some View {
        Group {
            Section {
                LabeledContent("通知渠道", value: draft.notificationChannel)
                Picker("离线提醒", selection: $draft.offlineMinutes) {
                    Text("关闭").tag(0)
                    ForEach(2...30, id: \.self) { Text("\($0) 分钟后") }
                }
                Picker("流量提醒", selection: $draft.trafficAlert) {
                    Text("关闭").tag(0)
                    ForEach(1...100, id: \.self) { Text("\($0)%") }
                }
            }
            Section("到期提醒") {
                InputRow(name: "提前天数", value: $draft.expiryReminder, hint: "0", keyboard: .numberPad)
                Picker("提醒时间", selection: $draft.reminderHour) {
                    ForEach(0..<24, id: \.self) { hour in Text(String(format: "%02d:00", hour)) }
                }
                Picker("时区", selection: $draft.timezone) {
                    ForEach(Array(Set(["Asia/Shanghai", "UTC", initial.timezone])).sorted(), id: \.self) { Text($0) }
                }
            }
            Section("资源提醒") {
                ForEach(draft.rules) { rule in
                    NavigationLink(rule.name) {
                        RuleEditor(initial: rule, servers: servers) { next in
                            if let i = draft.rules.firstIndex(where: { $0.id == next.id }) { draft.rules[i] = next }
                        }
                    }
                }
                .onDelete { offsets in draft.rules.remove(atOffsets: offsets) }
                if draft.rules.count < 20 {
                    NavigationLink {
                        RuleEditor(initial: ResourceRule(), servers: servers) { draft.rules.append($0) }
                    } label: { Label("添加规则", systemImage: "plus.circle") }
                }
            }
        }
    }
}

private struct RuleEditor: View {
    let servers: [AdminServer]
    let apply: (ResourceRule) -> Void
    @State private var rule: ResourceRule
    @Environment(\.dismiss) private var dismiss

    init(initial: ResourceRule, servers: [AdminServer], apply: @escaping (ResourceRule) -> Void) {
        _rule = State(initialValue: initial)
        self.servers = servers
        self.apply = apply
    }

    var body: some View {
        Form {
            Section {
                TextField("规则名称", text: $rule.name)
                Picker("指标", selection: $rule.metric) {
                    Text("CPU").tag("cpu")
                    Text("内存").tag("ram")
                    Text("磁盘").tag("disk")
                    Text("下载").tag("netIn")
                    Text("上传").tag("netOut")
                    Text("TCP 连接").tag("tcpConn")
                    Text("UDP 连接").tag("udpConn")
                }
                InputRow(name: "阈值（\(rule.unit)）", value: $rule.threshold, keyboard: .decimalPad)
                Picker("观察时长", selection: $rule.intervalMinutes) {
                    ForEach(5...10, id: \.self) { Text("\($0) 分钟").tag(String($0)) }
                }
                Picker("触发方式", selection: $rule.mode) {
                    Text("平均超过").tag("average")
                    Text("持续超过").tag("continuous")
                }
            }
            Section {
                ForEach(servers) { server in
                    Toggle(server.configuration.name, isOn: Binding(get: { rule.servers.contains(server.id) }, set: { on in
                        if on { rule.servers.append(server.id) } else { rule.servers.removeAll { $0 == server.id } }
                    }))
                }
            } header: { Text("限定服务器") } footer: { Text("留空时适用于全部服务器。") }
        }
        .navigationTitle("资源提醒")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成", systemImage: "checkmark", role: .confirm) {
                    apply(rule)
                    dismiss()
                }
                .disabled((try? rule.validate()) == nil)
            }
        }
    }
}
#endif
