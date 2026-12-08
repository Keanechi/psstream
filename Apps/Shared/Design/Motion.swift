import SwiftUI

/// Every animation in the app, from UX_SPEC §6. Views use these, never ad-hoc values.
enum Motion {
    /// Press feedback on cards and buttons. Critically damped, interruptible.
    static let press = Animation.spring(response: 0.25, dampingFraction: 1)
    /// Cards entering or leaving the grid.
    static let gridChange = Animation.spring(response: 0.35, dampingFraction: 1)
    /// Status pill text and colour.
    static let statusChange = Animation.easeOut(duration: 0.2)
    /// Stream menu opened by touch: slides from its edge with a touch of bounce.
    static let menuTouch = Animation.spring(response: 0.3, dampingFraction: 0.85)
    /// Stream menu opened by controller or keyboard: near instant fade.
    static let menuKey = Animation.easeOut(duration: 0.12)
    /// Toast in. Toast out is faster.
    static let toastIn = Animation.spring(response: 0.35, dampingFraction: 1)
    static let toastOut = Animation.easeOut(duration: 0.2)
    /// Connect screen to first video frame.
    static let firstFrame = Animation.easeOut(duration: 0.25)
    /// Dimming the last frame while reconnecting.
    static let reconnectDim = Animation.easeOut(duration: 0.2)
    /// PIN error shake.
    static let shake = Animation.spring(response: 0.2, dampingFraction: 0.3)
    /// Switching Fit / Fill / Zoom.
    static let scaling = Animation.spring(response: 0.35, dampingFraction: 1)
    /// Grabber pill fading away after 3 s.
    static let grabberHide = Animation.easeOut(duration: 0.4)
    /// Reduce Motion replacement for slides and scales.
    static let reducedFade = Animation.easeOut(duration: 0.2)
}

/// Scale to 0.97 on touch-down, spring back on release (UX_SPEC §6, first row).
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.8 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

/// The prominent action (Play, Find my console): accent-tinted Liquid Glass capsule.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Palette.onAccent)
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(.capsule)
            .glassPanel(in: Capsule(), tint: Palette.accent.opacity(isEnabled ? 1 : 0.4), interactive: true)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}
