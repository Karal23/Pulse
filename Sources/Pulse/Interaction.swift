#if os(iOS)
import SwiftUI
import PulseCore

extension EnvironmentValues {
    @Entry var ambientMotion = false
}

// The ring is independent of the data refresh cadence. It never changes
// the center or the size of a status symbol.
struct SignalRing: View {
    let color: Color
    @Environment(\.ambientMotion) private var animate

    var body: some View {
        if animate {
            Circle()
                .stroke(color, lineWidth: 1.25)
                .keyframeAnimator(initialValue: 0.0, repeating: true) { ring, phase in
                    ring.scaleEffect(0.48 + 0.78 * phase)
                        .opacity(0.58 * sin(.pi * phase) * (1 - phase * 0.5))
                } keyframes: { _ in
                    MoveKeyframe(0.0)
                    CubicKeyframe(1.0, duration: 2.7, startVelocity: 0.42, endVelocity: 0.12)
                    LinearKeyframe(1.0, duration: 0.6)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

struct SyncBeacon: View {
    let stale: Bool
    let offline: Bool
    let warning: Bool
    let live: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let tint: Color = stale ? .secondary : offline ? .alertRed : warning ? .amber : .ocean
        ZStack {
            Circle().fill(tint.opacity(0.13))
            if live && !stale { SignalRing(color: tint) }
            Circle().fill(tint.gradient).padding(5)
        }
        .frame(width: 22, height: 22)
        .animation(reduced ? nil : .smooth(duration: 0.24), value: tint)
        .accessibilityHidden(true)
    }
}

struct ReadingPress: ButtonStyle {
    var tint: Color?
    var selected = false
    var verticalOutset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        configuration.label
            .background {
                if let tint {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(tint.opacity(down ? 0.15 : selected ? 0.09 : 0))
                        .padding(.horizontal, -5)
                        .padding(.vertical, -verticalOutset)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(down && !reduced ? 0.981 : 1)
            .opacity(down ? 0.86 : 1)
            .animation(reduced ? nil : down ? .easeOut(duration: 0.1) : .snappy(duration: 0.27, extraBounce: 0.05),
                       value: down)
    }
}

private struct ReadingSurface: View {
    var radius: CGFloat
    var sticker: Int?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.pulseTheme) private var theme

    var body: some View {
        if let skin = theme.design.skin {
            ThemeSurface(skin: skin, radius: radius + CGFloat(theme.radius - 22), sticker: sticker)
        } else { standard }
    }

    private var standard: some View {
        let dark = scheme == .dark
        let rim = contrast == .increased ? 0.22 : 0.07
        let shape = RoundedRectangle(cornerRadius: radius + CGFloat(theme.radius - 22), style: .continuous)
        return shape.fill(Color.surface)
            .overlay {
                switch theme.design.surface {
                case .tinted:
                    shape.fill(LinearGradient(colors: [theme.accent.opacity(dark ? 0.15 : 0.075), .clear],
                                               startPoint: .topLeading, endPoint: .bottomTrailing))
                case .outline:
                    shape.strokeBorder(theme.accent.opacity(dark ? 0.52 : 0.32), lineWidth: 1)
                case .plain: EmptyView()
                }
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [
                    .white.opacity(dark ? rim + 0.06 : 0.8),
                    .primary.opacity(rim * 0.4),
                    .primary.opacity(rim * 0.75)
                ], startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
            }
            .allowsHitTesting(false)
    }
}

extension View {
    // A change of server replaces the whole reading, including any animated digits.
    // Keep the enclosing list cell stationary so a sort preserves the scroll offset.
    func comparisonReading(_ id: String, reduced: Bool) -> some View {
        ZStack(alignment: .leading) {
            self.id(id)
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
        }
        .animation(reduced ? nil : .easeOut(duration: 0.18), value: id)
    }

    func readingSurface(radius: CGFloat = 24, sticker: Int? = nil) -> some View {
        background { ReadingSurface(radius: radius, sticker: sticker) }
    }

    func metricGroup() -> some View {
        padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .readingSurface()
    }
}
#endif
