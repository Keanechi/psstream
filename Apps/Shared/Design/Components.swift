import SwiftUI
import RemotePlayKit

/// The app mark, "Whoosh": four frost-glass rounded frames growing toward the top right
/// (docs/design/brand/README.md). Geometry is the icon's 1024 grid, cropped to the frames.
struct AppMark: View {
    var color: Color = Palette.textPrimary

    /// (x, y, size, opacity) on the icon's 1024 grid, smallest first.
    private static let frames: [(CGFloat, CGFloat, CGFloat, Double)] = [
        (145, 660, 90, 0.30),
        (215, 540, 150, 0.50),
        (315, 390, 230, 0.75),
        (455, 270, 420, 1),
    ]
    /// The square of the 1024 grid that holds the frames with a little air around them.
    private static let crop = (origin: CGFloat(105), size: CGFloat(810))

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let scale = side / Self.crop.size
            ZStack(alignment: .topLeading) {
                ForEach(0..<Self.frames.count, id: \.self) { index in
                    let (x, y, size, opacity) = Self.frames[index]
                    let shape = RoundedRectangle(cornerRadius: size * 0.25 * scale, style: .continuous)
                    shape
                        .fill(
                            LinearGradient(
                                colors: [color.opacity(0.92 * opacity), color.opacity(0.55 * opacity)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(shape.strokeBorder(color.opacity(0.6), lineWidth: max(1, 6 * scale)))
                        .frame(width: size * scale, height: size * scale)
                        .offset(x: (x - Self.crop.origin) * scale, y: (y - Self.crop.origin) * scale)
                }
            }
            .frame(width: side, height: side, alignment: .topLeading)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The status pill on console cards (UX_SPEC §3.2). Never colour-only: always has text.
struct StatusPill: View {
    let badge: StatusBadge

    var body: some View {
        HStack(spacing: 6) {
            switch badge {
            case .pair:
                EmptyView()
            case .remote:
                Image(systemName: "lock.shield")
                    .font(.caption2.weight(.semibold))
            default:
                Circle().frame(width: 7, height: 7)
            }
            Text(badge.title)
                .font(.caption.weight(.semibold))
                .tracking(0.2)
                .contentTransition(.opacity)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, badge == .pair ? 10 : 9)
        .padding(.vertical, 4)
        .background {
            if badge == .pair {
                Capsule().strokeBorder(Palette.textPrimary.opacity(0.35), lineWidth: 1)
            } else {
                Capsule().fill(tint.opacity(0.13))
            }
        }
        .animation(Motion.statusChange, value: badge)
    }

    private var tint: Color {
        switch badge {
        case .ready: Palette.good
        case .resting: Palette.warning
        case .pair: Palette.textPrimary
        case .offline: Palette.textSecondary
        case .remote: Palette.remote
        }
    }
}

/// Small grouped-section header used in sheets and settings.
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.footnote.weight(.semibold))
            .tracking(0.2)
            .foregroundStyle(Palette.textSecondary)
    }
}
