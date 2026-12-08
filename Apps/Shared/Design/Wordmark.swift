import SwiftUI

/// The "psstream" wordmark (docs/design/brand/README.md), drawn from template images so it
/// takes the current foreground colour in light and dark mode.
/// `.wink` is the hero version: crisp "ps", blurred trailing s's, then "stream".
/// Use `.plain` below about 40 pt tall, where the blur turns to mush.
struct Wordmark: View {
    enum Style { case wink, plain }

    var style: Style = .wink
    var height: CGFloat = 44
    var color: Color = Palette.textPrimary

    var body: some View {
        Image(style == .wink ? "Wordmark" : "WordmarkPlain")
            .renderingMode(.template)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(height: height)
            .foregroundStyle(color)
            .accessibilityLabel("PSSTream")
    }
}

#Preview {
    VStack(spacing: 24) {
        Wordmark()
        Wordmark(style: .plain, height: 28)
    }
    .padding()
}
