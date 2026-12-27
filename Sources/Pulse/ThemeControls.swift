#if os(iOS)
import SwiftUI
import PulseCore

struct ThemeControls: View {
    @Binding var design: PulseTheme.Design
    let page: ThemeEditor.Page
    @Environment(\.dynamicTypeSize) private var type

    private var layout: AnyLayout {
        type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
    }

    var body: some View {
        VStack(spacing: 12) {
            switch page {
            case .home:
                layout {
                    Text("排列")
                    Picker("排列", selection: $design.layout) {
                        Text("单列").tag(PulseTheme.Design.Layout.list)
                        Text("双列").tag(PulseTheme.Design.Layout.grid)
                    }
                }
                layout {
                    Text("读数")
                    Picker("读数", selection: $design.gauge) {
                        Text("比例条").tag(PulseTheme.Design.Gauge.meter)
                        Text("圆环").tag(PulseTheme.Design.Gauge.ring)
                        Text("数字").tag(PulseTheme.Design.Gauge.value)
                    }
                }
                Divider()
                Menu {
                    Section("依次选择 1 至 3 项") {
                        ForEach(PulseTheme.Design.Column.allCases, id: \.self) { key in
                            let selected = design.metrics.contains(key)
                            Button {
                                if selected { design.metrics.removeAll { $0 == key } }
                                else { design.metrics.append(key) }
                            } label: {
                                if selected { Label(key.fullTitle, systemImage: "checkmark") }
                                else { Text(key.fullTitle) }
                            }
                            .disabled(selected ? design.metrics.count == 1 : design.metrics.count >= 3)
                        }
                    }
                } label: {
                    choice("主指标", design.metrics.map(\.title).joined(separator: " · "))
                }
                .accessibilityIdentifier("themeMetrics")
                .menuActionDismissBehavior(.disabled)
                Menu {
                    ForEach(PulseTheme.Design.Row.allCases, id: \.self) { key in
                        let selected = design.rows.contains(key)
                        Button {
                            if selected { design.rows.removeAll { $0 == key } }
                            else { design.rows.append(key) }
                        } label: {
                            if selected { Label(key.title, systemImage: "checkmark") }
                            else { Text(key.title) }
                        }
                    }
                } label: {
                    let rows = design.rows.map { $0 == .speed ? "网速" : $0 == .plan ? "套餐" : "线路" }
                    choice("附加行", rows.isEmpty ? "隐藏" : rows.joined(separator: " · "))
                }
                .accessibilityIdentifier("themeRows")
                .menuActionDismissBehavior(.disabled)
            case .comparison:
                layout {
                    Text("资源")
                    Picker("资源", selection: $design.comparison) {
                        Text("热力").tag(PulseTheme.Design.Comparison.heat)
                        Text("横条").tag(PulseTheme.Design.Comparison.bars)
                        Text("数字").tag(PulseTheme.Design.Comparison.numbers)
                    }
                }
            case .detail:
                layout {
                    Text("趋势")
                    Picker("趋势", selection: $design.history) {
                        Text("折线").tag(PulseTheme.Design.History.line)
                        Text("面积").tag(PulseTheme.Design.History.area)
                        Text("阶梯").tag(PulseTheme.Design.History.step)
                    }
                }
            }
        }
        .pickerStyle(.segmented)
        .padding(14)
        .background(Color.surface, in: .rect(cornerRadius: 20))
    }

    private func choice(_ name: String, _ summary: String) -> some View {
        HStack {
            Text(name).foregroundStyle(.primary)
            Spacer()
            Text(summary).font(.subheadline)
            Image(systemName: "chevron.up.chevron.down").font(.footnote)
        }
        .frame(minHeight: 35)
        .contentShape(.rect)
    }
}

struct MaterialControls: View {
    @Binding var design: PulseTheme.Design
    var body: some View {
        HStack {
            Text("卡片")
            Picker("卡片", selection: $design.surface) {
                Text("纯色").tag(PulseTheme.Design.Surface.plain)
                Text("微染").tag(PulseTheme.Design.Surface.tinted)
                Text("描边").tag(PulseTheme.Design.Surface.outline)
            }.pickerStyle(.segmented)
        }
        if let skin = Binding($design.skin) {
            HStack {
                Text("标题")
                Picker("标题", selection: skin.font) {
                    Text("系统").tag(ThemeSkin.Typeface.system)
                    Text("圆体").tag(ThemeSkin.Typeface.rounded)
                    Text("衬线").tag(ThemeSkin.Typeface.serif)
                    Text("手写").tag(ThemeSkin.Typeface.handwritten)
                }.pickerStyle(.segmented)
            }
            if skin.wrappedValue.banner != nil || skin.wrappedValue.offline != nil || skin.wrappedValue.badge != nil {
                Toggle("插画与装饰", isOn: skin.illustrations).accessibilityIdentifier("themeIllustrations")
            }
            HStack {
                Text("边线")
                Slider(value: skin.border, in: 0...3, step: 0.1)
                    .accessibilityLabel("边线")
                Text(skin.wrappedValue.border.formatted(.number.precision(.fractionLength(1)))).monospacedDigit()
            }
        } else {
            HStack {
                Text("背景")
                Picker("背景", selection: $design.backdrop) {
                    Text("柔光").tag(PulseTheme.Design.Backdrop.glow)
                    Text("纯色").tag(PulseTheme.Design.Backdrop.flat)
                    Text("极光").tag(PulseTheme.Design.Backdrop.aurora)
                }.pickerStyle(.segmented)
            }
        }
    }
}
#endif
