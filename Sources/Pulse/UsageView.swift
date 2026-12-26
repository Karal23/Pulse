#if os(iOS)
import SwiftUI
import PulseCore

struct UsageSnapshot {
    let usage: CloudUsage
    let date: Date

    var fresh: Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return Date.now.timeIntervalSince(date) < 300 && calendar.isDateInToday(date)
    }
}

struct UsageView: View {
    let client: AdminClient
    let panel: Panel
    @Binding var snapshot: UsageSnapshot?
    @Environment(Monitor.self) private var monitor
    @State private var issue: String?
    @State private var loading = false

    var body: some View {
        Group {
            if let snapshot {
                let today = snapshot.usage.today
                let yesterday = snapshot.usage.yesterday
                List {
                    if let issue { Text(issue).foregroundStyle(Color.alertRed) }
                    Section {
                        meter("Workers 请求", today.workersRequests, yesterday.workersRequests, 100_000)
                            .accessibilityIdentifier("workersMeter")
                        meter("D1 读取行数", today.rowsRead, yesterday.rowsRead, 5_000_000)
                        meter("D1 写入行数", today.rowsWritten, yesterday.rowsWritten, 100_000)
                        if let requests = today.durableObjectsRequests {
                            meter("Durable Objects 请求估算", requests, yesterday.durableObjectsRequests, 100_000)
                        }
                        if let duration = today.durableObjectsDuration {
                            meter("Durable Objects 时长", duration, yesterday.durableObjectsDuration, 13_000, unit: " GB·s")
                        }
                    } header: {
                        Text("账号今日用量 · 免费方案参考")
                    } footer: {
                        Text("统计整个 Cloudflare 账号，按 UTC 自然日计算。更新于 \(snapshot.date.formatted(date: .omitted, time: .shortened))。")
                    }
                }
                .refreshable { await load() }
            } else if let issue {
                ContentUnavailableView {
                    Label("用量暂不可用", systemImage: "chart.xyaxis.line")
                } description: {
                    Text(issue)
                } actions: {
                    Button("重试") { Task { await load() } }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView("正在查询用量…")
            }
        }
        .navigationTitle("Cloudflare 用量")
        .navigationBarTitleDisplayMode(.inline)
        .task { if snapshot?.fresh != true { await load() } }
    }

    private func meter(_ title: String, _ value: Double, _ yesterday: Double?, _ limit: Double, unit: String = "") -> some View {
        let ratio = value / limit
        let total = limit.formatted(.number.precision(.fractionLength(0))) + unit
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
        return VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.subheadline.weight(.medium))
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(value.formatted(format) + unit).font(.title2.bold()).monospacedDigit()
                    Spacer()
                    Text("共 " + total).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading) {
                    Text(value.formatted(format) + unit).font(.title2.bold())
                    Text("共 " + total).foregroundStyle(.secondary)
                }
            }
            Meter(percent: ratio * 100)
            HStack {
                Text("已用 " + ratio.formatted(.percent.precision(.fractionLength(0...1))))
                Spacer()
                if let yesterday { Text("昨日 " + yesterday.formatted(format) + unit) }
            }
            .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        issue = nil
        defer { loading = false }
        do { snapshot = UsageSnapshot(usage: try await client.usage(), date: .now) }
        catch {
            if !Task.isCancelled { issue = monitor.adminMessage(error, from: panel) }
        }
    }
}
#endif
