import SwiftUI

/// The Evenfold logo: a circle with a white outline, its left half filled white
/// and its right half empty. One story, folded into two sides.
struct EvenfoldMark: View {
    /// How wide (and tall) the mark is.
    var size: CGFloat = 28

    var body: some View {
        Circle()
            .strokeBorder(EvenfoldTheme.textPrimary, lineWidth: max(1, size * 0.08))
            // The filled left half: a full white circle with only its left half showing.
            .background {
                Circle()
                    .fill(EvenfoldTheme.textPrimary)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: size / 2)
                    }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

#Preview("EvenfoldMark") {
    HStack(spacing: EvenfoldTheme.gapLarge) {
        EvenfoldMark(size: 16)
        EvenfoldMark()
        EvenfoldMark(size: 64)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .evenfoldScreen()
}
