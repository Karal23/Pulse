#if os(iOS)
import SwiftUI
import PulseCore

extension PulseTheme {
    func letter(_ standard: Font, size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        switch design.skin?.font {
        case .handwritten: .custom("PulseInk", size: size, relativeTo: style).weight(.semibold)
        case .rounded: .system(style, design: .rounded, weight: .semibold)
        case .serif: .system(style, design: .serif, weight: .semibold)
        default: standard
        }
    }
}

extension ThemeSkin {
    /// Color pairs use the actual view appearance, including an in-app override.
    private func dynamic(_ pair: [String]) -> Color {
        let values = pair.map { UInt32($0.dropFirst(), radix: 16)! }
        return Color(uiColor: UIColor { traits in
            let hex = values[traits.userInterfaceStyle == .dark ? 1 : 0]
            return UIColor(red: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
    var text: Color { dynamic(ink) }
    var subdued: Color { dynamic(secondary) }
    var background: Color { dynamic(page) }
    var surface: Color { dynamic(card) }
    func marker(_ index: Int) -> Color { dynamic(palette[index % palette.count]) }

    func colors(accent: Color, index: Int) -> [String: Color] {
        var values = ["ink": text, "secondary": subdued, "card": surface,
                      "page": background, "accent": accent, "tint": marker(index)]
        for i in palette.indices { values[String(i)] = marker(i) }
        return values
    }
}

/// Paths are authored in the unit square for controls, or in drawing units
/// for illustrations. A segment ends with its destination after 0–2 controls.
private func curvePath(_ segments: ThemeSkin.Curve, map: (Double, Double) -> CGPoint) -> Path {
    var path = Path()
    for (index, values) in segments.enumerated() {
        func pt(_ n: Int) -> CGPoint { map(values[n], values[n + 1]) }
        switch values.count {
        case 2 where index == 0: path.move(to: pt(0))
        case 2: path.addLine(to: pt(0))
        case 4: path.addQuadCurve(to: pt(2), control: pt(0))
        case 6: path.addCurve(to: pt(4), control1: pt(0), control2: pt(2))
        default: break
        }
    }
    return path
}

struct ThemeShape: Shape {
    var curve: ThemeSkin.Curve
    var radius: CGFloat?

    func path(in rect: CGRect) -> Path {
        // Nine-slice scaling preserves the four corners of a resizable frame.
        func axis(_ fraction: Double, length: CGFloat) -> CGFloat {
            guard let radius else { return length * fraction }
            let cap = min(radius, length * 0.4)
            if fraction <= 0.1 { return cap * fraction * 10 }
            if fraction >= 0.9 { return length - cap * (1 - fraction) * 10 }
            return cap + (length - cap * 2) * (fraction - 0.1) / 0.8
        }
        return curvePath(curve) { x, y in
            CGPoint(x: rect.minX + axis(x, length: rect.width), y: rect.minY + axis(y, length: rect.height))
        }
    }
}

private extension ThemeSkin.Drawing {
    func paint(_ context: inout GraphicsContext, colors: [String: Color], dark: Bool, floating: Bool = false) {
        for line in paths where (line.floats == true) == floating && (line.dark ?? dark) == dark {
            let path = curvePath(line.path) { CGPoint(x: $0, y: $1) }
            if let fill = line.fill, let color = colors[fill] {
                context.fill(path, with: .color(color.opacity(line.opacity ?? 1)))
            }
            if let stroke = line.stroke, let color = colors[stroke] {
                let brush = StrokeStyle(lineWidth: line.width ?? 1, lineCap: .round, lineJoin: .round)
                context.stroke(path, with: .color(color.opacity(line.fill == nil ? line.opacity ?? 1 : 1)), style: brush)
            }
        }
    }
}

struct ThemeIllustration: View {
    let drawing: ThemeSkin.Drawing
    var index = 0
    var live = false
    @Environment(\.pulseTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.ambientMotion) private var motion
    @State private var lifted = false

    private var animated: Bool { live && motion && (drawing.drift ?? 0) > 0 }

    var body: some View {
        let colors = theme.design.skin?.colors(accent: theme.accent, index: index) ?? [:]
        ZStack {
            layer(colors, floating: false)
            if drawing.paths.contains(where: { $0.floats == true }) {
                layer(colors, floating: true)
                    .offset(y: lifted ? -(drawing.drift ?? 0) : 0)
                    .animation(animated ? .easeInOut(duration: 3.8).repeatForever(autoreverses: true) : nil, value: lifted)
            }
        }
        .aspectRatio(drawing.width / drawing.height, contentMode: .fit)
        .rotationEffect(.degrees((drawing.tilt ?? 0) * (index.isMultiple(of: 2) ? -1 : 1)))
        .onChange(of: animated, initial: true) { lifted = animated }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func layer(_ colors: [String: Color], floating: Bool) -> some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / drawing.width, y: size.height / drawing.height)
            drawing.paint(&context, colors: colors, dark: scheme == .dark, floating: floating)
        }
    }
}

struct ThemePage: View {
    let skin: ThemeSkin
    @Environment(\.pulseTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @State private var stamp: Image?

    private struct Pattern: Equatable {
        let theme: PulseTheme
        let scheme: ColorScheme
        let scale: CGFloat
    }

    var body: some View {
        skin.background.overlay {
            if let stamp { Rectangle().fill(ImagePaint(image: stamp)) }
        }
        .onChange(of: Pattern(theme: theme, scheme: scheme, scale: scale), initial: true) {
            guard let tile = skin.tile else { stamp = nil; return }
            // Rasterize only the repeat unit. ImagePaint tiles it in one fill,
            // even as a navigation transition changes the viewport every frame.
            let paint = skin.colors(accent: theme.accent, index: 0)
            let renderer = ImageRenderer(content: Canvas { context, _ in
                tile.paint(&context, colors: paint, dark: scheme == .dark)
            }
            .frame(width: tile.width, height: tile.height)
            .environment(\.colorScheme, scheme))
            renderer.scale = scale
            stamp = renderer.uiImage.map { Image(uiImage: $0) }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct ThemeSurface: View {
    let skin: ThemeSkin
    let radius: CGFloat
    var sticker: Int?
    @Environment(\.pulseTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let dark = scheme == .dark
        let weight = skin.border + (contrast == .increased ? 0.6 : 0)
        let shape = skin.frame.map { AnyShape(ThemeShape(curve: $0, radius: radius)) }
            ?? AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        let line = theme.design.surface == .outline ? theme.accent : skin.text.opacity(dark ? 0.68 : 0.9)
        ZStack {
            if skin.shadow > 0 {
                shape.fill(skin.text.opacity(dark ? 0.13 : 0.18)).offset(x: skin.shadow * 0.66, y: skin.shadow)
            }
            shape.fill(skin.surface)
            if theme.design.surface == .tinted, let sticker {
                shape.fill(skin.marker(sticker).opacity(skin.tint * (dark ? 0.7 : 1)))
            }
            if weight > 0 {
                shape.stroke(line, style: StrokeStyle(lineWidth: weight, lineCap: .round, lineJoin: .round))
            }
        }
        .padding(1)
        .overlay(alignment: .topTrailing) {
            if let sticker, skin.illustrations, let badge = skin.badge {
                ThemeIllustration(drawing: badge, index: sticker)
                    .frame(width: badge.width, height: badge.height)
                    .offset(y: -badge.height / 3)
                    .padding(.trailing, 17)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension View {
    @ViewBuilder func readingColors(_ skin: ThemeSkin?) -> some View {
        if let skin { foregroundStyle(skin.text, skin.subdued) }
        else { self }
    }

    func marked(_ skin: ThemeSkin?, color: Int = 0) -> some View {
        background(alignment: .bottom) {
            if let skin, let mark = skin.mark {
                ThemeShape(curve: mark).fill(skin.marker(color).opacity(0.46))
                    .frame(height: 10).padding(.horizontal, -3).offset(y: -1)
                    .allowsHitTesting(false)
            }
        }
    }
}
#endif
