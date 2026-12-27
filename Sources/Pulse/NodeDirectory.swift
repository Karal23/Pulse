#if os(iOS)
import SwiftUI
import PulseCore

enum NodeFilter: String, CaseIterable {
    case all = "全部", offline = "离线", attention = "需关注", pinned = "置顶"
}

struct NodeDirectory: View {
    let cluster: Cluster
    let dashboard: Dashboard
    let survey: LineSurvey
    @Binding var request: ComparisonRequest?
    @Binding var path: NavigationPath
    @Environment(Monitor.self) private var monitor
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.pulseTheme) private var theme
    @AppStorage("fullReadings") private var defaultReadings = false
    @AppStorage("combinedReadings") private var combinedReadings = false
    private var fullReadings: Bool {
        monitor.combined ? combinedReadings : monitor.library.active?.fullReadings ?? defaultReadings
    }
    @State private var filter = NodeFilter.all
    @State private var search = ""
    @State private var expanded: Set<ComparisonSection> = []
    @State private var sortKey: ComparisonColumn?
    @State private var ranks: [String: Int] = [:]
    @State private var priorities: [String: Int] = [:]
    @Namespace private var activeColumn

    private var stacked: Bool { type >= .xxLarge }
    private var animation: Animation? { reduced ? nil : .snappy(duration: 0.3) }

    private var visible: [Server] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let pins = monitor.pins
        let rising = Set(survey.elevated.map(\.server.id))
        let candidates: [Server] = switch filter {
        case .all: cluster.members
        case .offline: cluster.offline
        case .attention: cluster.online.filter { $0.metrics.needsAttention || rising.contains($0.id) }
        case .pinned: cluster.members.filter { pins.contains($0.id) }
        }
        func rank(_ server: Server) -> Int {
            if sortKey != nil { return ranks[server.id] ?? .max }
            return priorities[server.id] ?? (pins.contains(server.id) ? 2 : 3)
        }
        return candidates.filter { query.isEmpty || $0.matches(query) }.sorted { rank($0) < rank($1) }
    }

    private var sections: [ComparisonSection] {
        let primary: [String: ComparisonSection] = ["resources": .resources, "network": .network, "plans": .plans]
        let ordered = theme.comparison.compactMap { primary[$0] } + ComparisonSection.allCases.filter { !$0.primary }
        return ordered.filter { section in
            switch section {
            case .resources, .network: return true
            case .plans: return !cluster.planColumns.isEmpty
            default:
                return section.columns.contains { column in
                    cluster.members.contains { column.value($0, at: cluster.date) != nil }
                }
            }
        }
    }

    var body: some View {
        let rows = visible
        let scope = rows.count == cluster.members.count ? cluster :
            Cluster(dashboard, at: cluster.date, group: cluster.group, ids: Set(rows.map(\.id)))
        let rises = Dictionary(survey.elevated.map { ($0.server.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sections = sections
        return ScrollViewReader { proxy in
            List {
                if monitor.problem != nil { SyncNotice() }
                Section {
                    filters
                        .listRowBackground(Color.clear)
                        .listRowInsets(.all, 0)
                }
                .id("filters")
                if rows.isEmpty {
                    if search.isEmpty {
                        ContentUnavailableView(emptyTitle, systemImage: filter == .pinned ? "pin" : "checkmark.circle")
                    } else { ContentUnavailableView.search(text: search) }
                } else {
                    ForEach(sections.filter(\.primary), id: \.self) { section in
                        Section {
                            // Keep the title inside the jump target. List scrolls to
                            // the first row, leaving section headers above the bar.
                            VStack(alignment: .leading, spacing: 12) {
                                if section == .resources {
                                    ComparisonHeader(section: section, symbol: "cpu", detail: nil)
                                    ResourceTotals(cluster: scope, dashboard: dashboard, path: $path)
                                } else if section == .plans {
                                    PlanTotals(cluster: scope)
                                } else if section == .network {
                                    NetworkTotals(cluster: scope, wholeScope: rows.count == cluster.members.count, path: $path)
                                }
                            }
                            .padding(.top, 4)
                            .listRowBackground(tableSurface(.top))
                            .listRowSeparator(.hidden, edges: .bottom)
                            .id(section)
                            headings(section)
                                .listRowBackground(tableSurface())
                                .listRowInsets(.vertical, 0)
                            if section == .resources {
                                ForEach(rows.enumerated(), id: \.offset) { index, server in
                                    ServerLink(server: server, online: server.isOnline(at: cluster.date), day: cluster.billingDay,
                                               dashboard: dashboard, style: stacked || fullReadings ? .complete : .compact,
                                               rise: rises[server.id], path: $path)
                                        .listRowBackground(tableSurface(index == rows.count - 1 ? .bottom : nil))
                                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                                        .listRowInsets(.vertical, 0)
                                }
                            } else {
                                comparison(section, rows: rows)
                            }
                        }
                    }
                    more(sections.filter { !$0.primary }, rows: rows, cluster: scope)
                }
            }
            .readingColors(theme.design.skin)
            .listStyle(.insetGrouped)
            .scrollContentBackground(theme.design.skin == nil ? .automatic : .hidden)
            .background {
                if let skin = theme.design.skin { ThemePage(skin: skin).ignoresSafeArea() }
            }
            .listSectionSpacing(theme.compact ? 9 : 15)
            .contentMargins(.top, 10, for: .scrollContent)
            .refreshable { await monitor.refresh(); captureOrder(sortKey) }
            .toolbar { toolbar(proxy, sections: sections) }
            .onChange(of: request, initial: true) {
                guard let request else { return }
                filter = request.filter
                search = ""
                captureOrder(request.section == .plans ? cluster.planOrder : nil)
                self.request = nil
                scroll(proxy, to: request.section, in: sections)
            }
            .onChange(of: cluster.group) {
                filter = .all
                search = ""
                captureOrder(nil)
                proxy.scrollTo("filters", anchor: .top)
            }
        }
        .navigationTitle("对比")
        .navigationSubtitle(monitor.scopeSubtitle(fallback: "\(rows.count) 台服务器"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "搜索名称、地区或分组")
        .searchToolbarBehavior(.minimize)
        .onAppear { if priorities.isEmpty && sortKey == nil { captureOrder(nil) } }
        .onChange(of: cluster.members.map(\.id)) { captureOrder(sortKey) }
        .onChange(of: cluster.planColumns) {
            if let sortKey, ComparisonSection.plans.columns.contains(sortKey), !cluster.planColumns.contains(sortKey) {
                captureOrder(cluster.planOrder)
            }
        }
        .sensoryFeedback(.selection, trigger: sortKey)
    }

    @ViewBuilder private func more(_ options: [ComparisonSection], rows: [Server], cluster: Cluster) -> some View {
        let regions = cluster.regions
        let showRegions = regions.contains { !$0.code.isEmpty }
        if !options.isEmpty || showRegions {
            Section("更多指标") {
                if showRegions {
                    DisclosureGroup("地区分布") {
                        ForEach(regions, id: \.code) { region in
                            let name = Locale(identifier: "zh-Hans-CN").localizedString(forRegionCode: region.code) ?? region.code
                            let label = region.code.isEmpty ? "未标注地区" : name
                            VStack(alignment: .leading, spacing: 7) {
                                LabeledContent(label, value: "\(region.online)/\(region.count) 台在线")
                                    .font(.subheadline.weight(.medium)).monospacedDigit()
                                GeometryReader { frame in
                                    Capsule().fill(theme.accent.opacity(0.65))
                                        .frame(width: frame.size.width * CGFloat(region.count) / CGFloat(rows.count))
                                }
                                .frame(height: 5)
                                .background(.quaternary, in: .capsule)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("region-" + region.code)
                        }
                    }
                    .accessibilityIdentifier("regions")
                }
                ForEach(options, id: \.self) { key in
                    Button {
                        withAnimation(animation) {
                            if expanded.contains(key) { expanded.remove(key) }
                            else { expanded.insert(key) }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if expanded.contains(key) && (key == .monthly || key == .transfer) {
                                let down = sum(rows, key.columns[0])
                                let up = sum(rows, key.columns[1])
                                let totals = HStack(spacing: 12) {
                                    Text("↓ " + down).foregroundStyle(Color.pulse)
                                    Text("↑ " + up).foregroundStyle(Color.indigo)
                                }
                                .font(.footnote.monospacedDigit())
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("合计下载 " + down + "，上传 " + up)
                                ComparisonLine(leading: Text(title(key)), trailing: totals)
                            } else {
                                Text(title(key))
                            }
                            Spacer(minLength: 0)
                            Image(systemName: expanded.contains(key) ? "minus.circle" : "plus.circle")
                                .foregroundStyle(expanded.contains(key) ? theme.accent : Color.secondary)
                                .contentTransition(reduced ? .identity : .symbolEffect(.replace))
                        }
                        .foregroundStyle(.primary)
                        .contentShape(.rect)
                    }
                    .buttonStyle(ReadingPress(tint: theme.accent))
                    .accessibilityValue(expanded.contains(key) ? "已展开" : "已收起")
                    .accessibilityIdentifier("toggle-" + key.rawValue).id(key)
                    if expanded.contains(key) {
                        headings(key).listRowInsets(.vertical, 0)
                        comparison(key, rows: rows)
                    }
                }
            }
        }
    }

    private func title(_ section: ComparisonSection) -> String {
        if section == .plans { return cluster.planHeading }
        if section == .monthly { return cluster.trafficPeriod + "收发" }
        return section.rawValue
    }

    private func scroll(_ proxy: ScrollViewProxy, to section: ComparisonSection, in sections: [ComparisonSection]) {
        // Keep the filters in view only for the first section in the current layout.
        if section == sections.first { proxy.scrollTo("filters", anchor: .top) }
        else { proxy.scrollTo(section, anchor: .top) }
    }

    @ToolbarContentBuilder private func toolbar(_ proxy: ScrollViewProxy, sections: [ComparisonSection]) -> some ToolbarContent {
        if path.isEmpty {
            ToolbarItem(placement: .topBarTrailing) { ScopeMenu(groups: dashboard.groups) }
            DefaultToolbarItem(kind: .search, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Section("跳到") {
                        ForEach(sections, id: \.self) { section in
                            Button(title(section)) {
                                expanded.insert(section)
                                withAnimation(animation) { scroll(proxy, to: section, in: sections) }
                            }
                                .accessibilityIdentifier("jump-" + section.rawValue)
                        }
                    }
                    if !stacked {
                        Toggle("完整读数", isOn: Binding(get: { fullReadings }, set: { value in
                            if monitor.combined { combinedReadings = value }
                            else { monitor.setFullReadings(value) }
                        }))
                    }
                } label: { Label("选择指标", systemImage: "list.bullet") }
                .tint(.primary)
                .accessibilityIdentifier("compareSections")
            }
        }
    }

    private var emptyTitle: String {
        switch filter {
        case .offline: "没有离线服务器"
        case .attention: "暂无需关注的服务器"
        case .pinned: "还没有置顶服务器"
        case .all: "没有符合条件的服务器"
        }
    }

    @ViewBuilder private var filters: some View {
        let picker = Picker("筛选", selection: $filter.animation(animation)) {
            ForEach(NodeFilter.allCases, id: \.self) { value in
                Text(value.rawValue).tag(value)
            }
        }
        .accessibilityIdentifier("nodeFilter")
        if stacked { picker.pickerStyle(.menu) }
        else { picker.pickerStyle(.segmented) }
    }

    private func columns(_ section: ComparisonSection) -> [ComparisonColumn] {
        guard section == .plans else { return section.columns }
        let columns = cluster.planColumns
        return columns.count == 3 && !stacked ? [.expiry, .used, .balance] : columns
    }

    @ViewBuilder private func headings(_ section: ComparisonSection) -> some View {
        let columns = columns(section)
        if stacked {
            Menu {
                Button("恢复默认排序") { captureOrder(nil) }
                ForEach(columns, id: \.self) { key in
                    Button("按" + key.heading + "排序") { captureOrder(key == sortKey ? nil : key) }
                }
            } label: {
                Label(columns.first(where: { $0 == sortKey }).map { "按" + $0.heading + "排序" } ?? "排序",
                      systemImage: "arrow.up.arrow.down")
                    .font(.subheadline).frame(minHeight: 44)
            }
        } else {
            columnButtons(section, columns: columns)
        }
    }

    private func columnButtons(_ section: ComparisonSection, columns: [ComparisonColumn]) -> some View {
        let paired = section == .plans && columns.count == 3
        return HStack(spacing: section.columnSpacing) {
            Button { captureOrder(nil) } label: {
                HStack(spacing: 3) {
                    Text("名称")
                    if sortKey != nil { Image(systemName: "arrow.uturn.backward") }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .accessibilityLabel("恢复默认排序")
            .accessibilityIdentifier(section == .resources ? "sort-default" : "reset-" + section.rawValue)
            ForEach(columns, id: \.self) { column in
                Button {
                    captureOrder(column == sortKey ? nil : column)
                } label: {
                    HStack(spacing: 2) {
                        Text(paired && column == .expiry ? "到期" : column.heading)
                        if column == sortKey {
                            Image(systemName: column.ascending ? "arrow.up" : "arrow.down")
                                .font(.caption2.bold())
                                .transition(.scale(scale: 0.65).combined(with: .opacity))
                        }
                    }
                    .foregroundStyle(column == sortKey ? theme.accent : .secondary)
                    .lineLimit(1).minimumScaleFactor(0.82)
                    .padding(.vertical, 5)
                    .padding(.horizontal, column == sortKey ? 6 : 0)
                    .background {
                        if column == sortKey {
                            Capsule().fill(theme.accent.opacity(0.10))
                                .matchedGeometryEffect(id: section, in: activeColumn)
                        }
                    }
                    .frame(width: width(column, in: section),
                           alignment: section == .resources || section == .network ? .center : .trailing)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .accessibilityLabel("按" + column.heading + "排序")
                .accessibilityAddTraits(column == sortKey ? .isSelected : [])
                .accessibilityIdentifier("sort-" + (section == .resources ? "" : section.prefix + "-") + column.heading)
            }
        }
        .buttonStyle(ReadingPress())
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.secondary)
        .animation(animation, value: sortKey)
    }

    private func width(_ column: ComparisonColumn, in section: ComparisonSection) -> CGFloat {
        if section == .resources { return 56 }
        if section == .network { return 92 }
        if section == .plans {
            if column == .expiry { return cluster.planColumns.contains(.used) ? 60 : 128 }
            return 82
        }
        return section.columns.count == 2 ? 102 : 69
    }

    private func sum(_ rows: [Server], _ key: ComparisonColumn) -> String {
        let values = rows.compactMap { key.value($0, at: cluster.date) }
        if values.isEmpty { return "—" }
        return Format.bytes(values.reduce(0, +), base: cluster.trafficBase) + (values.count < rows.count ? "（部分）" : "")
    }

    private func tableSurface(_ edge: VerticalEdge? = nil) -> TableSurface? {
        theme.design.surface == .plain && theme.design.skin == nil ? nil : TableSurface(edge: edge)
    }

    private func comparison(_ section: ComparisonSection, rows: [Server]) -> some View {
        let columns = columns(section)
        let totals = section == .network ? columns.map { column in
            rows.compactMap { column.value($0, at: cluster.date) }.reduce(0, +)
        } : []
        let maxima = section.primary ? [] : columns.map { column in
            rows.compactMap { column.value($0, at: cluster.date) }.max()
        }
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(spacing: section.columnSpacing))
        return ForEach(rows.enumerated(), id: \.offset) { index, server in
            NavigationLink(value: server.id) {
                Group {
                    if section == .plans && !stacked && server.plan.showsTraffic {
                        PlanComparisonRow(server: server, date: cluster.date, width: width(.used, in: .plans))
                    } else {
                        layout {
                            ScopedServerName(server: server).font(.subheadline.weight(.semibold)).lineLimit(stacked ? nil : 2)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            ForEach(columns.indices, id: \.self) { i in
                                ComparisonCell(server: server, date: cluster.date, key: columns[i],
                                               total: section == .network ? totals[i] : nil,
                                               maximum: section.primary ? nil : maxima[i], stacked: stacked)
                                    .frame(width: stacked ? nil : width(columns[i], in: section), alignment: .trailing)
                            }
                        }
                    }
                }
                .frame(minHeight: 44)
                .padding(.vertical, stacked ? 9 : 4)
                .contentShape(.rect)
                .accessibilityElement(children: .combine)
                .comparisonReading(server.id, reduced: reduced)
            }
            .navigationLinkIndicatorVisibility(.hidden)
            .listRowBackground(section.primary ? tableSurface(index == rows.count - 1 ? .bottom : nil) : nil)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .listRowInsets(.vertical, 0)
            .accessibilityIdentifier(section.prefix + "-" + server.id)
        }
    }

    private func captureOrder(_ key: ComparisonColumn?) {
        let data = monitor.dashboard ?? dashboard
        let date = monitor.lastContact ?? cluster.date
        priorities = data.priorities(at: date)
        sortKey = key
        guard let key else { ranks = [:]; return }
        // Freeze row positions across reports, and share one order across tables.
        let today = key == .expiry ? ServicePlan.calendar.startOfDay(for: date).timeIntervalSinceReferenceDate : 0
        let values = data.servers.map { (id: $0.id, value: key.value($0, at: date)) }
        let sorted = values.sorted { a, b in
            guard let left = a.value else { return false }
            guard let right = b.value else { return true }
            if key == .expiry {
                if (left < today) != (right < today) { return left >= today }
                if left < today { return left > right }
            }
            return key.ascending ? left < right : left > right
        }
        ranks = Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1.id, $0) })
    }
}

/// Keep native list rows and separators. Draw the ends only on the first and
/// last rows so each table has one continuous outline at any scroll position.
private struct TableSurface: View {
    let edge: VerticalEdge?
    @Environment(\.pulseTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let skin = theme.design.skin {
            // The system clips an inset list to its own continuous corners.
            let outline = RoundedRectangle(cornerRadius: 26, style: .continuous)
            let color = theme.design.surface == .outline ? theme.accent : skin.text.opacity(0.8)
            outline.fill(skin.surface)
                .overlay { outline.strokeBorder(color, lineWidth: skin.border) }
                .padding(.top, edge == .top ? 0 : -36)
                .padding(.bottom, edge == .bottom ? 0 : -36)
                .clipped()
        } else { regular }
    }

    private var regular: some View {
        let dark = scheme == .dark
        return Color.surface.overlay {
            switch theme.design.surface {
            case .tinted:
                LinearGradient(colors: [theme.accent.opacity(dark ? 0.15 : 0.075), .clear],
                               startPoint: .leading, endPoint: .trailing)
            case .outline:
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(theme.accent.opacity(dark ? 0.52 : 0.32), lineWidth: 1)
                    .padding(.top, edge == .top ? 0 : -36)
                    .padding(.bottom, edge == .bottom ? 0 : -36)
                    .clipped()
            case .plain: EmptyView()
            }
        }
    }
}
#endif
