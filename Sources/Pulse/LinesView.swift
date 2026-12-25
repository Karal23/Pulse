#if os(iOS)
import SwiftUI
import PulseCore

struct LineDestination: Hashable {
    let server: String
    let probe: Probe
    let interval: DateInterval?
    let reading: LineSurvey.Reading
}

struct LinesView: View {
    let cluster: Cluster
    let dashboard: Dashboard
    let survey: LineSurvey
    let initialProbe: Probe?
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var byNode = false
    @State private var collapsed: Set<String> = []
    @State private var selection: Selection?
    @State private var lockedRows: Set<LineSurvey.Line.ID>?
    @State private var showInfo = false
    @State private var expanded: Set<String> = []
    @State private var order: [LineSurvey.Line.ID: Int] = [:]

    private struct Selection {
        let survey: LineSurvey
        let index: Int
    }

    private struct GroupRows: Identifiable {
        let id: String
        let name: String
        let lines: [LineSurvey.Line]
        let summary: LineSurvey.Summary
        let rank: Int

        init(id: String, name: String, lines: [LineSurvey.Line], order: [LineSurvey.Line.ID: Int]) {
            self.id = id
            self.name = name
            self.lines = lines.sorted { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
            self.summary = LineSurvey.Summary(lines)
            self.rank = self.lines.first.flatMap { order[$0.id] } ?? .max
        }
    }

    private var snapshot: LineSurvey { selection?.survey ?? survey }
    private var selected: Int? { selection?.index }
    private var scope: String {
        let impact = snapshot.lossImpact(at: selected)
        if impact.hosts > 0 {
            let period = selected == nil ? "当前" : "该段"
            return period + " \(impact.hosts) 台丢包 · \(impact.probes) 组线路"
        }
        if selected == nil { return cluster.note }
        return cluster.offline.isEmpty ? "历史采样" : "历史采样 · 含已离线节点的记录"
    }

    private var flat: Bool { type >= .xxLarge || height == .compact }
    private var animation: Animation? { reduced ? nil : .snappy(duration: 0.28, extraBounce: 0) }

    var body: some View {
        let groups = sections(snapshot)
        return VStack(spacing: 0) {
            if monitor.problem != nil { SyncNotice().padding(.horizontal, 16) }
            if snapshot.lines.isEmpty {
                ContentUnavailableView("暂无线路读数", systemImage: "waveform.path.ecg",
                    description: Text(cluster.online.isEmpty ? "当前没有在线节点。" : "在线节点尚未上报延迟或丢包。"))
            } else {
                if !flat { controls(snapshot) }
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: flat ? [] : [.sectionHeaders]) {
                        if flat { controls(snapshot) }
                        ForEach(groups) { group in
                            let rows = displayed(group)
                            let remaining = group.lines.count - rows.count
                            Section {
                                ForEach(rows) { line in
                                    detail(line, survey: snapshot)
                                }
                                if !rows.isEmpty && remaining > 0 {
                                    Button {
                                        toggle(group, open: false)
                                    } label: {
                                        Text(remainingLabel(group, remaining))
                                            .font(.subheadline)
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                            .contentShape(.rect)
                                    }
                                    .accessibilityIdentifier("more-" + group.id)
                                    .background(Color(uiColor: .secondarySystemBackground))
                                }
                            } header: {
                                groupLabel(group, shown: rows.count)
                            }
                        }
                    }
                    .padding(.bottom, 30)
                }
                .id(byNode)
                .refreshable {
                    selection = nil
                    await monitor.refresh()
                    if let data = monitor.dashboard {
                        let scope = Cluster(data, at: monitor.lastContact ?? .now, group: monitor.group)
                        capture(LineSurvey(cluster: scope, window: data.window))
                    }
                }
            }
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle("线路")
        .navigationSubtitle(scope)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ScopeMenu(groups: dashboard.groups) }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("自动显示异常", systemImage: "exclamationmark.magnifyingglass") {
                        expanded = []
                        collapsed = []
                    }
                    Button("全部展开", systemImage: "arrow.up.and.down") {
                        collapsed = []
                        expanded = Set(groups.map(\.id))
                    }
                    Button("全部收起", systemImage: "arrow.down.and.line.horizontal.and.arrow.up") {
                        expanded = []
                        collapsed = Set(groups.map(\.id))
                    }
                    Button("采样说明", systemImage: "info.circle") { showInfo = true }
                } label: {
                    Label("线路选项", systemImage: "ellipsis")
                }
                .tint(.primary)
                .accessibilityIdentifier("lineOptions")
            }
        }
        .alert("线路采样", isPresented: $showInfo) {
            Button("好") {}
        } message: {
            Text("当前只计在线节点。历史含离线前的记录，缺测不计。上图显示丢包条数，分组色条显示发生丢包的比例，展开后为单条丢包率。绿线正常，灰线缺测，橙色丢包，红色带白线表示全丢包。\n\n每组线路按面板的探针编号统计，目标可能不同。每条线路以至少 3 段有效延迟取中位数。样本达到 5 段，且本次高出至少 20 ms 和 25% 时提示升高。")
        }
        .onChange(of: survey.lines.map(\.id), initial: true) {
            if selection == nil { capture(survey) }
        }
        .onChange(of: cluster.members.map(\.id)) {
            if let selection {
                let ids = Set(cluster.members.map(\.id))
                if selection.survey.lines.contains(where: { !ids.contains($0.server.id) }) {
                    self.selection = nil
                    capture(survey)
                }
            }
        }
        .onChange(of: byNode) {
            expanded = []
            collapsed = []
        }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func capture(_ values: LineSurvey) {
        let lines = values.lines.sorted { left, right in
            if let initialProbe, (left.probe == initialProbe) != (right.probe == initialProbe) {
                return left.probe == initialProbe
            }
            let a = left.latest.loss ?? -1, b = right.latest.loss ?? -1
            if max(a, 0) != max(b, 0) { return a > b }
            if left.elevated != right.elevated { return left.elevated }
            if left.elevated && right.elevated { return (left.increase ?? 0) > (right.increase ?? 0) }
            if left.consecutive != right.consecutive { return left.consecutive > right.consecutive }
            if left.affected != right.affected { return left.affected > right.affected }
            return (left.increase ?? 0) > (right.increase ?? 0)
        }
        order = Dictionary(uniqueKeysWithValues: lines.enumerated().map { ($1.id, $0) })
    }

    private func sections(_ survey: LineSurvey) -> [GroupRows] {
        var groups: [GroupRows] = []
        if byNode {
            let grouped = Dictionary(grouping: survey.lines, by: \.server.id)
            var seen = Set<String>()
            for line in survey.lines where seen.insert(line.server.id).inserted {
                groups.append(GroupRows(id: "node-" + line.server.id, name: line.server.name,
                                        lines: grouped[line.server.id] ?? [], order: order))
            }
        } else {
            let grouped = Dictionary(grouping: survey.lines, by: \.probe)
            for probe in Probe.allCases {
                if let lines = grouped[probe] {
                    groups.append(GroupRows(id: probe.rawValue, name: dashboard.name(for: probe),
                                            lines: lines, order: order))
                }
            }
        }
        return groups.sorted { $0.rank < $1.rank }
    }

    private func displayed(_ group: GroupRows) -> [LineSurvey.Line] {
        if collapsed.contains(group.id) { return [] }
        if expanded.contains(group.id) { return group.lines }
        if let lockedRows { return group.lines.filter { lockedRows.contains($0.id) } }
        return group.lines.filter { $0.needsInspection(at: selected) }
    }

    private func scrub(_ active: Bool) {
        // Changing the time must not move another server under the finger.
        // Update every displayed value, then regroup once the gesture ends.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            lockedRows = active ? Set(snapshot.lines.filter { $0.needsInspection(at: selected) }.map(\.id)) : nil
        }
    }

    private func remainingLabel(_ group: GroupRows, _ remaining: Int) -> String {
        let label = "查看其余 \(remaining)" + (byNode ? " 条线路" : " 台节点")
        let pastOnly = group.lines.filter { !$0.active }.count
        if selected == nil && pastOnly > 0 {
            return label + "（\(pastOnly)" + (byNode ? " 条" : " 台") + "仅历史）"
        }
        return label
    }

    private func toggle(_ group: GroupRows, open: Bool) {
        withAnimation(animation) {
            if open {
                collapsed.insert(group.id)
                expanded.remove(group.id)
            } else {
                expanded.insert(group.id)
                collapsed.remove(group.id)
            }
        }
    }

    private func coverage(_ group: GroupRows) -> LineSurvey.Coverage {
        selected.map { group.summary.history[$0] } ?? group.summary.current
    }

    @ViewBuilder private func detail(_ line: LineSurvey.Line, survey: LineSurvey) -> some View {
        let reading = selected.map { line.history[$0] } ?? line.latest
        let interval = selected.map { DateInterval(start: reading.timestamp ?? survey.dates[$0], duration: survey.window.duration) }
        let title = byNode ? dashboard.name(for: line.probe) : line.server.name
        let index = selected
        NavigationLink(value: LineDestination(server: line.server.id, probe: line.probe, interval: interval, reading: reading)) {
            LineRow(line: line, title: title,
                    selection: index, hasHistory: survey.hasLossHistory)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("line-" + line.server.id + "-" + line.probe.rawValue)
        Divider().padding(.leading, 20)
    }

    private func lastLoss(in group: GroupRows) -> String? {
        let current = group.summary.current
        guard selected == nil, let past = group.summary.history.last, past.affected > 0,
              past.affected != current.affected || past.fullLoss != current.fullLoss,
              let start = snapshot.dates.last else { return nil }
        let end = start.addingTimeInterval(snapshot.window.duration)
        let range = start.formatted(date: .omitted, time: .shortened) + "–" + end.formatted(date: .omitted, time: .shortened)
        let unit = byNode ? " 条" : " 台"
        let name = past.affected == past.fullLoss ? "全丢包" : "丢包"
        return range + " · \(past.affected)" + unit + name
    }

    private func groupLabel(_ group: GroupRows, shown: Int) -> some View {
        let open = shown == group.lines.count
        let data = coverage(group)
        let unit = byNode ? "条" : "台"
        let count = data.observed == 0 ? "缺测" : "\(data.affected)/\(data.observed) " + unit
        let previous = lastLoss(in: group)
        let rise = group.lines.first { $0.elevated }
        let delay: String? = {
            guard selected == nil, let rise, let increase = rise.increase else { return nil }
            let name = byNode ? dashboard.name(for: rise.probe) : rise.server.name
            return name + " 较中位高 " + Format.decimal(increase) + "\u{00a0}ms"
        }()
        let tint: Color = data.fullLoss > 0 ? .alertRed : data.affected > 0 ? .amber : .secondary
        let stacked = type >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 8))
        let voice = (data.observed > 0 ? "丢包 " : "") + count +
            (data.fullLoss == 0 ? "" : "，其中 \(data.fullLoss)" + unit + "全丢包") +
            (previous.map { "，" + $0 } ?? "") + (delay.map { "，" + $0 } ?? "")
        return Button {
            toggle(group, open: open)
        } label: {
            VStack(spacing: 6) {
                layout {
                    Text(group.name).font(.body.weight(.semibold)).lineLimit(stacked ? nil : 2)
                    if !stacked { Spacer(minLength: 0) }
                    HStack(spacing: 6) {
                        if data.fullLoss > 0 { Image(systemName: "xmark.octagon.fill") }
                        Text((selected == nil ? "当前 " : "该段 ") + count).monospacedDigit()
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .font(.subheadline.weight(.medium)).foregroundStyle(tint)
                    .fixedSize(horizontal: !stacked, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if snapshot.hasLossHistory {
                    SampleBand(history: group.summary.history, selection: selected).frame(height: 16)
                }
                if let previous {
                    Text(previous).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if shown == 0, let delay {
                    Text(delay)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.pulse)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(group.name)
        .accessibilityValue(voice + (open ? "，已展开" : shown == 0 ? "，已收起" : "，已显示异常"))
        .accessibilityIdentifier("group-" + group.id)
        .background(Color(uiColor: .systemBackground))
        .overlay(alignment: .bottom) { Divider().padding(.horizontal, 20) }
    }

    private func controls(_ survey: LineSurvey) -> some View {
        let data = selected.map { survey.history[$0] } ?? survey.current
        let stacked = type >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(spacing: 2) {
            layout {
                layout {
                    Text(selected == nil ? "当前丢包" : "采样丢包")
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(data.observed == 0 ? "—" : "\(data.affected)/\(data.observed)")
                            .font(.system(.title2, design: .rounded, weight: .bold))
                            .foregroundStyle(data.affected > 0 ? Color.amber : .primary)
                            .monospacedDigit()
                        Text("条")
                    }
                }
                .font(.headline)
                .lineLimit(stacked ? nil : 1).minimumScaleFactor(0.76)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("lossCoverage")
                if !stacked { Spacer(minLength: 0) }
                let selector = Picker("排列", selection: $byNode) {
                    Text("按线路").tag(false)
                    Text("按节点").tag(true)
                }
                .accessibilityIdentifier("lineGrouping")
                if stacked {
                    selector.pickerStyle(.menu).frame(minHeight: 44)
                } else {
                    selector.pickerStyle(.segmented).frame(maxWidth: 162)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if survey.hasLossHistory {
                LossTimeline(survey: survey, index: selected, onEditingChanged: scrub) { index in
                    guard selected != index else { return }
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { selection = Selection(survey: survey, index: index) }
                }
                layout {
                    if let selected {
                        let date = survey.dates[selected]
                        Text(date.formatted(date: .omitted, time: .shortened) + " – " +
                             date.addingTimeInterval(survey.window.duration).formatted(date: .omitted, time: .shortened))
                            .monospacedDigit().accessibilityIdentifier("lineTime")
                        if data.fullLoss > 0 {
                            Text("\(data.fullLoss) 条全丢包").foregroundStyle(Color.alertRed)
                        }
                        if !stacked { Spacer(minLength: 0) }
                        Button("回到最新", systemImage: "arrow.uturn.forward.circle.fill") { selection = nil }
                            .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                            .foregroundStyle(Color.pulse)
                            .accessibilityIdentifier("lineLive")
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("近 \(survey.window.hours) 小时")
                            if let last = survey.history.last, last.observed > 0,
                               last.affected != survey.current.affected {
                                Text("末段 \(last.affected) 条丢包").monospacedDigit()
                                    .accessibilityIdentifier("lastLossCount")
                            }
                        }
                        if !stacked {
                            Spacer()
                            StatusKey()
                        }
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            } else {
                Text("面板未提供丢包历史")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            }
            Divider()
        }
        .padding(.horizontal, 20).padding(.top, 6)
    }
}

private struct LineRow: View {
    let line: LineSurvey.Line
    let title: String
    let selection: Int?
    let hasHistory: Bool
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let reading = selection.map { line.history[$0] } ?? line.latest
        let lost = (reading.loss ?? 0) >= 100
        let ping = lost ? "全丢包" : Format.metric(.ping(line.probe), reading.ping)
            .replacingOccurrences(of: " ", with: "\u{00a0}")
        let loss = Format.percent(reading.loss, digits: 1)
        let color: Color = lost ? .alertRed : (reading.loss ?? 0) > 0 ? .amber : .primary
        let stacked = type >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 5) {
            layout {
                HStack {
                    Text(title).font(.subheadline.weight(.medium)).lineLimit(stacked ? nil : 2)
                    if stacked { Spacer(minLength: 0); DisclosureArrow() }
                }
                if !stacked { Spacer(minLength: 0) }
                if !line.active && selection == nil {
                    Text("仅历史").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text((stacked ? "延迟 " : "") + ping)
                        .foregroundStyle(lost ? Color.alertRed : .primary)
                        .frame(minWidth: stacked ? nil : 68, alignment: .trailing).fixedSize(horizontal: !stacked, vertical: true)
                    Text((stacked ? "丢包 " : "") + loss)
                        .foregroundStyle(color)
                        .frame(minWidth: stacked ? nil : 52, alignment: .trailing).fixedSize(horizontal: !stacked, vertical: true)
                }
                if !stacked { DisclosureArrow() }
            }
            .font(.system(.subheadline, design: .rounded, weight: .semibold))
            .monospacedDigit()
            .padding(.leading, stacked ? 0 : 12)
            if hasHistory {
                SampleBand(values: line.history, selection: selection).frame(height: 16)
            }
            let facts = facts(reading)
            if !facts.isEmpty {
                Text(facts)
                    .font(.caption).foregroundStyle(line.isElevated(reading) ? Color.pulse : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, stacked ? 0 : 12)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func facts(_ reading: LineSurvey.Reading) -> String {
        var parts = [String]()
        if let median = line.median {
            var text = "中位 " + Format.decimal(median) + "\u{00a0}ms"
            if let ping = reading.ping, abs(ping - median) >= 1 {
                text += "（" + (ping > median ? "+" : "−") + Format.decimal(abs(ping - median)) + "\u{00a0}ms）"
            }
            parts.append(text)
        }
        if line.affected > 0 {
            parts.append("\(line.affected)/\(line.lossCount) 段丢包")
            if line.consecutive > 1 { parts.append("最近连丢 \(line.consecutive) 段") }
        }
        return parts.joined(separator: type >= .xxLarge ? "\n" : " · ")
    }
}
#endif
