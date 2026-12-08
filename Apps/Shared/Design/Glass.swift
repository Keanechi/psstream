import SwiftUI

/// Liquid Glass for the control layer (UX_SPEC §5.4).
///
/// Glass is only for things that float above content: toolbars, the Play button,
/// sheets, the stream menu, the stats chip and toasts. Content (console cards,
/// lists) stays on solid surfaces.
extension View {
    /// - Parameters:
    ///   - overVideo: darkens the glass so text stays readable over bright, moving video.
    ///   - tint: a colour to fill the glass with (the prominent Play button uses the accent).
    ///   - interactive: lets the glass react to touch (scale and shimmer). Only for controls.
    func glassPanel<S: Shape>(
        in shape: S,
        overVideo: Bool = false,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(GlassPanel(shape: shape, overVideo: overVideo, tint: tint, interactive: interactive))
    }
}

private struct GlassPanel<S: Shape>: ViewModifier {
    let shape: S
    let overVideo: Bool
    let tint: Color?
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(tint ?? Palette.surfaceRaised.opacity(0.97), in: shape)
        } else {
            content.glassEffect(glass, in: shape)
        }
    }

    private var glass: Glass {
        var glass = Glass.regular
        if let tint {
            glass = glass.tint(tint)
        } else if overVideo {
            glass = glass.tint(.black.opacity(0.35))
        }
        return glass.interactive(interactive)
    }
}

/// The colour of the moving background glow, picked in Settings > Appearance.
/// Separate from `Palette.accent` so people can make it their own. Default dusk, a muted purple.
enum GlowColor: String, CaseIterable, Identifiable, Sendable {
    case dusk, purple, ocean, jade, ember, off

    static let storageKey = "appearance.glowColor"
    /// A muted violet: purple, but quiet enough to feel calm behind glass.
    static let standard = GlowColor.dusk

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dusk: "Dusk"
        case .purple: "Purple"
        case .ocean: "Ocean"
        case .jade: "Jade"
        case .ember: "Ember"
        case .off: "Off"
        }
    }

    /// Nil means no glow.
    var color: Color? {
        switch self {
        case .dusk: Color(light: 0x8C7CC8, dark: 0x5E4E9C)
        case .purple: Color(light: 0x7A4DFF, dark: 0x8F5BFF)
        case .ocean: Color(light: 0x6F8DBA, dark: 0x3F5E8C)
        case .jade: Color(light: 0x5E9A94, dark: 0x2F6B66)
        case .ember: Color(light: 0xC08A68, dark: 0x8A5A3C)
        case .off: nil
        }
    }
}

/// Soft accent light behind the hero that slowly drifts around (UX_SPEC §6).
/// Decoration only: hidden from VoiceOver, and it holds still with Reduce Motion.
struct AmbientGlow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(GlowColor.storageKey) private var glowColor: GlowColor = .standard

    var body: some View {
        if let color = glowColor.color {
            drifting(color)
        }
    }

    private func drifting(_ color: Color) -> some View {
        // 30 fps is plenty for a slow drift and keeps the home screen cheap.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(Self.blobs.indices, id: \.self) { i in
                    Self.blobs[i].view(color, at: t)
                }
            }
            .blur(radius: 30)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Each blob wanders on a sum of three sines per axis with periods that share no common
    /// multiple, so the path never visibly repeats. Amplitudes add up to 0.45 around 0.5, so
    /// centres roam 0.05...0.95 of the screen. Size and brightness breathe ±15% on their own periods.
    private struct Blob {
        let opacity: Double
        let radius: Double
        let x: (Double, Double, Double)
        let y: (Double, Double, Double)
        let breathe: (radius: Double, opacity: Double)
        let phase: Double

        func view(_ color: Color, at t: TimeInterval) -> some View {
            RadialGradient(
                colors: [color.opacity(opacity * Self.pulse(t, breathe.opacity, phase)), .clear],
                center: UnitPoint(x: Self.wander(t, x, phase), y: Self.wander(t, y, phase * 1.618)),
                startRadius: 0,
                endRadius: radius * Self.pulse(t, breathe.radius, phase * 0.7)
            )
        }

        private static func wander(_ t: TimeInterval, _ p: (Double, Double, Double), _ phase: Double) -> Double {
            let w = 2 * Double.pi * t
            return 0.5 + 0.20 * sin(w / p.0 + phase) + 0.15 * sin(w / p.1 + phase * 1.7) + 0.10 * sin(w / p.2 + phase * 2.3)
        }

        private static func pulse(_ t: TimeInterval, _ period: Double, _ phase: Double) -> Double {
            1 + 0.15 * sin(2 * Double.pi * t / period + phase)
        }
    }

    private static let blobs = [
        Blob(opacity: 0.45, radius: 380, x: (17.3, 29.1, 43.7), y: (23.9, 37.3, 53.1), breathe: (19.7, 27.1), phase: 0.0),
        Blob(opacity: 0.28, radius: 300, x: (21.1, 33.7, 47.9), y: (18.7, 31.3, 59.3), breathe: (23.3, 16.9), phase: 2.1),
        Blob(opacity: 0.18, radius: 260, x: (26.3, 39.1, 61.7), y: (15.1, 28.7, 41.3), breathe: (29.9, 21.7), phase: 4.2),
    ]
}

/// Settings > Appearance: tap a swatch to recolour the glow, or turn it off.
struct GlowColorPicker: View {
    @AppStorage(GlowColor.storageKey) private var selection: GlowColor = .standard

    var body: some View {
        HStack(spacing: 10) {
            ForEach(GlowColor.allCases) { option in
                Button {
                    selection = option
                } label: {
                    swatch(option)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(option == selection ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, minHeight: Metrics.minTouch, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Background glow")
    }

    private func swatch(_ option: GlowColor) -> some View {
        ZStack {
            if let color = option.color {
                Circle().fill(color)
            } else {
                Circle().strokeBorder(Palette.textSecondary, lineWidth: 1.5)
                Image(systemName: "slash.circle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .frame(width: 30, height: 30)
        .padding(4)
        .overlay {
            if option == selection {
                Circle().strokeBorder(Palette.textPrimary, lineWidth: 2)
            }
        }
        .frame(width: Metrics.minTouch, height: Metrics.minTouch)
        .contentShape(Circle())
    }
}

/// A soft light sweep across placeholder shapes while content loads. Still with Reduce Motion.
struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    GeometryReader { proxy in
                        LinearGradient(
                            colors: [.clear, .white.opacity(0.09), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: proxy.size.width * 0.6)
                        .offset(x: phase * proxy.size.width * 1.6)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: false)) { phase = 1 }
            }
    }
}

extension View {
    func shimmering() -> some View { modifier(Shimmer()) }
}

/// A grey placeholder block for skeleton screens.
struct SkeletonBlock: View {
    var width: CGFloat?
    var height: CGFloat
    var radius: CGFloat = 8

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Palette.textPrimary.opacity(0.07))
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
            .shimmering()
            .accessibilityHidden(true)
    }
}
