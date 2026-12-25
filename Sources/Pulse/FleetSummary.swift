#if os(iOS)
import SwiftUI
import PulseCore

struct FleetSummary: View {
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
    @ScaledMetric(relativeTo: .body) private var rateWidth = 158.0

    private var total: Int { online + offline }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    headline.fixedSize()
                    Spacer(minLength: 0)
                    context.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    headline
                    context
                }
            }
            bandwidth
        }
    }

    @ViewBuilder private var headline: some View {
        if stale || offline + attention == 0 {
            HStack(spacing: 8) {
                Image(systemName: stale ? "clock" : "checkmark.circle.fill")
                    .accessibilityHidden(true)
                Text(stale ? "上次同步" : "\(online) 台全部在线")
            }
            .font(.title2.bold())
            .foregroundStyle(stale ? Color.secondary : Color.ocean)
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("fleetStatus")
        } else {
            let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                              : AnyLayout(HStackLayout(spacing: 18))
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
            HStack(spacing: 6) {
                Image(systemName: icon).font(.headline)
                Text(title).font(.title3.bold())
                if selected { Image(systemName: "xmark.circle.fill").font(.subheadline) }
            }
            .foregroundStyle(color)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(selected ? "显示全部服务器" : "筛选服务器")
    }

    private var context: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 12))
                                                  : AnyLayout(VStackLayout(alignment: .trailing, spacing: 2))
        return layout {
            if stale || offline + attention > 0 {
                Text("\(online)/\(total) 在线")
                    .font(.subheadline.weight(.medium))
                    .accessibilityLabel("共 \(total) 台，\(online) 台在线")
            }
            Text(contact.formatted(date: .omitted, time: .standard))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityLabel("更新于 \(contact.formatted(date: .omitted, time: .standard))")
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.76)
    }

    private var bandwidth: some View {
        let upload = traffic.trend(.upload)
        let download = traffic.trend(.download)
        let scale = 0.0...max(1, upload.peak?.value ?? 0, download.peak?.value ?? 0)
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 8) {
                throughput(.upload)
                throughput(.download)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: stacked ? nil : rateWidth, alignment: .leading)
            VStack(spacing: 0) {
                MiniTrend(trend: upload, color: Metric.upload.tint, timeRange: traffic.domain, scale: scale)
                Divider()
                MiniTrend(trend: download, color: Metric.download.tint, timeRange: traffic.domain, scale: scale,
                          flipped: true)
            }
            .frame(height: 62)
            .accessibilityHidden(true)
        }
    }

    private func throughput(_ metric: Metric) -> some View {
        let speed = Format.speed(traffic.rate(metric))
        let label = metric == .download ? "下载" : "上传"
        return HStack(spacing: 6) {
            Image(systemName: metric == .download ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                .foregroundStyle(metric.tint)
            if !typeSize.isAccessibilitySize { Text(label).foregroundStyle(.secondary) }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(speed.value).font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
                Text(speed.unit).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .lineLimit(1)
        .minimumScaleFactor(0.76)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("合计" + label)
        .accessibilityValue(speed.value + " " + speed.unit)
    }
}
#endif
