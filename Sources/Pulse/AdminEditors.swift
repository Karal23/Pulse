#if os(iOS)
import SwiftUI
import PulseCore

struct AdminEditor<Fields: View>: View {
    let title: String
    let changed: Bool
    let save: () async throws -> Void
    let completed: () async -> Void
    @ViewBuilder let fields: () -> Fields
    @Environment(Monitor.self) private var monitor
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var discard = false
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            fields()
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .disabled(saving)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消", systemImage: "xmark", role: .cancel) {
                            if changed { discard = true } else { dismiss() }
                        }
                        .disabled(saving)
                        .accessibilityIdentifier("adminCancel")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if saving { ProgressView() }
                        else {
                            Button("保存", systemImage: "checkmark", role: .confirm) {
                                guard !saving, let panel = monitor.panel else { return }
                                saving = true
                                Task {
                                    defer { saving = false }
                                    do {
                                        try await save()
                                        guard monitor.panel == panel else { return }
                                        dismiss()
                                        await completed()
                                    } catch {
                                        issue = monitor.adminMessage(error, from: panel)
                                    }
                                }
                            }
                            .disabled(!changed)
                            .accessibilityIdentifier("adminSave")
                        }
                    }
                }
        }
        .interactiveDismissDisabled(saving || changed)
        .confirmationDialog("放弃未保存的更改？", isPresented: $discard, titleVisibility: .visible) {
            Button("放弃更改", role: .destructive) { dismiss() }
        }
        .alert("未能保存", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(issue ?? "") }
    }
}

struct ServerOrder: View {
    let original: [String]
    @State private var items: [AdminServer]
    let save: ([String]) async throws -> Void
    let completed: () async -> Void

    init(servers: [AdminServer], save: @escaping ([String]) async throws -> Void,
         completed: @escaping () async -> Void) {
        original = servers.map(\.id)
        _items = State(initialValue: servers)
        self.save = save
        self.completed = completed
    }

    var body: some View {
        AdminEditor(title: "服务器排序", changed: items.map(\.id) != original,
                    save: { try await save(items.map(\.id)) }, completed: completed) {
            List {
                ForEach(items) { server in
                    Text(server.configuration.name)
                }
                .onMove { items.move(fromOffsets: $0, toOffset: $1) }
            }
            .environment(\.editMode, .constant(.active))
        }
    }
}

extension Binding where Value == [Probe: String] {
    func entry(_ probe: Probe) -> Binding<String> {
        Binding<String>(get: { wrappedValue[probe] ?? "" }, set: { wrappedValue[probe] = $0 })
    }
}

struct InputRow: View {
    let name: String
    @Binding var value: String
    var hint = "选填"
    var keyboard: UIKeyboardType = .default
    var id: String?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        layout {
            Text(name)
                .layoutPriority(1)
                .accessibilityHidden(true)
            TextField(hint, text: $value)
                .multilineTextAlignment(type.isAccessibilitySize ? .leading : .trailing)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel(name)
                .accessibilityIdentifier(id ?? name)
        }
        .frame(minHeight: 40)
    }
}

struct ServerEditor: View {
    let server: AdminServer?
    let groups: [String]
    @State private var draft: ServerConfiguration
    let save: (ServerConfiguration) async throws -> Void
    let completed: () async -> Void

    init(server: AdminServer?, groups: [String], save: @escaping (ServerConfiguration) async throws -> Void,
         completed: @escaping () async -> Void) {
        self.server = server
        self.groups = groups
        _draft = State(initialValue: server?.configuration ?? ServerConfiguration())
        self.save = save
        self.completed = completed
    }

    private var changed: Bool {
        if let server { return server.canEdit && server.configuration != draft }
        return !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        AdminEditor(title: server == nil ? "添加服务器" : "编辑服务器", changed: changed,
                    save: { try await save(draft) }, completed: completed) {
            Form {
                Section {
                    InputRow(name: "名称", value: $draft.name, hint: "必填", id: "nodeName")
                    HStack {
                        InputRow(name: "分组", value: $draft.group, hint: "Default", id: "nodeGroup")
                        if !groups.isEmpty {
                            Menu("选择分组", systemImage: "chevron.up.chevron.down") {
                                ForEach(groups, id: \.self) { group in
                                    Button(group) { draft.group = group }
                                }
                            }
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 32)
                        }
                    }
                    InputRow(name: "地区代码", value: $draft.region, hint: "自动", keyboard: .asciiCapable)
                    InputRow(name: "网卡", value: $draft.interfaces, hint: "自动", keyboard: .asciiCapable)
                } footer: {
                    if server == nil {
                        Text("创建后可继续设置套餐、流量和探测线路。")
                    } else if server?.canEdit == false {
                        Text(AdminError.incomplete.localizedDescription).foregroundStyle(Color.alertRed)
                    }
                }
                if let server {
                    Section {
                        NavigationLink {
                            PlanEditor(draft: $draft)
                        } label: { Label("套餐与流量", systemImage: "calendar") }
                        .accessibilityIdentifier("editPlan")
                        NavigationLink {
                            ReportingEditor(draft: $draft)
                        } label: { Label("上报与探测", systemImage: "waveform.path.ecg") }
                        .accessibilityIdentifier("editReporting")
                        Toggle("隐藏服务器", isOn: $draft.hidden).accessibilityIdentifier("nodeHidden")
                        Toggle("关闭离线提醒", isOn: $draft.silenceOffline)
                        Toggle("自动更新探针", isOn: $draft.autoUpdate)
                    }
                    Section("标签与备注") {
                        TextField("标签，用英文逗号分隔", text: $draft.tags)
                        TextField("备注", text: $draft.note, axis: .vertical)
                            .lineLimit(2...6)
                            .accessibilityIdentifier("nodeNote")
                    }
                    Section {
                        LabeledContent("服务器 ID") {
                            Text(server.id).font(.footnote.monospaced()).textSelection(.enabled)
                        }
                        if !server.agentVersion.isEmpty { LabeledContent("探针版本", value: server.agentVersion) }
                    }
                }
            }
            .disabled(server?.canEdit == false)
        }
    }
}

private struct PlanEditor: View {
    @Binding var draft: ServerConfiguration

    private var date: Binding<Date> {
        Binding {
            let parts = draft.expiry.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return .now }
            return ServicePlan.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) ?? .now
        } set: { value in
            let parts = ServicePlan.calendar.dateComponents([.year, .month, .day], from: value)
            draft.expiry = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }
    }

    var body: some View {
        Form {
            Section("套餐") {
                InputRow(name: "价格", value: $draft.price, keyboard: .decimalPad)
                InputRow(name: "货币符号", value: $draft.currency, hint: "¥")
                Picker("计费周期", selection: $draft.cycle) {
                    Text("每月").tag("month")
                    Text("每季").tag("quarter")
                    Text("每半年").tag("half_year")
                    Text("每年").tag("year")
                    Text("两年").tag("two_years")
                    Text("三年").tag("three_years")
                    Text("四年").tag("four_years")
                    Text("五年").tag("five_years")
                }
                Toggle("设置到期日", isOn: Binding(get: { !draft.expiry.isEmpty }, set: { enabled in
                    if enabled { date.wrappedValue = .now } else { draft.expiry = "" }
                }))
                if !draft.expiry.isEmpty {
                    DatePicker("到期日", selection: date, displayedComponents: .date)
                        .environment(\.timeZone, ServicePlan.calendar.timeZone)
                        .environment(\.calendar, ServicePlan.calendar)
                }
                Toggle("自动续期", isOn: $draft.renews)
            }
            Section("流量") {
                InputRow(name: "月限额（GB）", value: $draft.limit, hint: "不限", keyboard: .decimalPad, id: "editLimit")
                Picker("计量方式", selection: $draft.method) {
                    Text("双向合计").tag("total")
                    Text("仅下载").tag("dl")
                    Text("仅上传").tag("ul")
                    Text("双向较大值").tag("max")
                }
                Picker("每月重置", selection: $draft.resetDay) {
                    Text("不重置").tag(0)
                    ForEach(1...31, id: \.self) { day in Text("\(day) 日").tag(day) }
                }
                InputRow(name: "提醒阈值（%）", value: $draft.alertPercent, hint: "跟随站点", keyboard: .numberPad)
            }
            Section("流量校正（GB）") {
                InputRow(name: "下载", value: $draft.receiveCorrection, keyboard: .decimalPad)
                InputRow(name: "上传", value: $draft.transmitCorrection, keyboard: .decimalPad)
            }
        }
        .navigationTitle("套餐与流量")
    }
}

private struct ReportingEditor: View {
    @Binding var draft: ServerConfiguration
    var body: some View {
        Form {
            Section("采集与上报") {
                Picker("采集间隔", selection: $draft.collectInterval) {
                    Text("跟随上报").tag(0)
                    ForEach([1, 2, 5, 10], id: \.self) { Text("\($0) 秒") }
                }
                Picker("连接方式", selection: $draft.connection) {
                    Text("自动").tag("auto")
                    Text("仅 HTTP").tag("http")
                }
                Picker("HTTP 上报", selection: $draft.reportInterval) {
                    ForEach([30, 60, 120, 180], id: \.self) { Text("\($0) 秒") }
                }
                if draft.connection == "auto" {
                    Picker("WSS 上报", selection: $draft.socketInterval) {
                        ForEach(1...5, id: \.self) { Text("\($0) 秒") }
                    }
                }
                Picker("探测方式", selection: $draft.pingMode) {
                    Text("TCP").tag("tcp")
                    Text("ICMP").tag("icmp")
                }
            }
            Section {
                ForEach(Probe.allCases, id: \.self) { probe in
                    InputRow(name: probe.defaultName, value: $draft.targets.entry(probe),
                             hint: "跟随站点", keyboard: .asciiCapable)
                }
            } header: {
                Text("探测地址")
            } footer: {
                Text("留空使用站点配置，填 0 停用这条线路。")
            }
        }
        .navigationTitle("上报与探测")
    }
}
#endif
