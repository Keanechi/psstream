import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Colour tokens from UX_SPEC §5.1. Light/dark adapt to the system appearance.
/// The stream and connect screens force `.dark`.
///
/// `accent` is the one brand colour and the only token that changes with the logo.
/// Everything that means something (ready, warning, error) has its own token, so
/// any accent works without clashing with status colours.
enum Palette {
    // Graphite and frost (UX_SPEC §5.1, v2): near-black, soft greys, white glass.
    static let bg = Color(light: 0xF5F5F7, dark: 0x0A0A0C)
    static let surface = Color(light: 0xFFFFFF, dark: 0x141417)
    static let surfaceRaised = Color(light: 0xFFFFFF, dark: 0x1C1C20)
    static let textPrimary = Color(light: 0x111114, dark: 0xF5F5F7)
    static let textSecondary = Color(light: 0x5E5E66, dark: 0x8E8E96)
    /// Brand accent: frost. White in dark mode, ink in light mode. Prominent buttons are glass tinted with it.
    static let accent = Color(light: 0x111114, dark: 0xF5F5F7)
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x0A0A0C)
    /// Ready status, Good connection and switches. Muted on purpose so it never shouts.
    static let good = Color(light: 0x1E8E50, dark: 0x9FDDBC)
    static let warning = Color(light: 0xA86F12, dark: 0xE3BE7E)
    static let danger = Color(light: 0xD64545, dark: 0xF08A8A)
    static let remote = Color(light: 0x4D6185, dark: 0xA9B6CF)
    static let hairline = Color(lightRGBA: (0, 0, 0, 0.06), darkRGBA: (1, 1, 1, 0.06))
}

/// Spacing and shape from UX_SPEC §5.3 (4 pt grid).
enum Metrics {
    static let screenMargin: CGFloat = 20
    static let screenMarginWide: CGFloat = 24
    static let cardRadius: CGFloat = 22
    static let heroRadius: CGFloat = 28
    /// Glass panels: stream menu, sheets-in-stream.
    static let panelRadius: CGFloat = 30
    static let buttonRadius: CGFloat = 14
    static let chipRadius: CGFloat = 14
    static let minTouch: CGFloat = 44
    static let gridMinCardWidth: CGFloat = 160
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(lightRGBA: Self.rgba(light), darkRGBA: Self.rgba(dark))
    }

    init(lightRGBA: (Double, Double, Double, Double), darkRGBA: (Double, Double, Double, Double)) {
        #if canImport(UIKit)
        self.init(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? darkRGBA : lightRGBA
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
        #elseif canImport(AppKit)
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? darkRGBA : lightRGBA
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
        #endif
    }

    private static func rgba(_ hex: UInt32) -> (Double, Double, Double, Double) {
        (
            Double((hex >> 16) & 0xFF) / 255,
            Double((hex >> 8) & 0xFF) / 255,
            Double(hex & 0xFF) / 255,
            1
        )
    }
}
