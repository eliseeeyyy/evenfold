import SwiftUI

/// A small "◐ Both sides" label for stories covered by a left-side and a right-side outlet,
/// so it's easy to see which stories open with Side A / Side B.
struct BothSidesLabel: View {
    /// The mark grows a little with Dynamic Type, like the caption next to it.
    @ScaledMetric(relativeTo: .caption) private var markSize: CGFloat = 11

    var body: some View {
        HStack(spacing: EvenfoldTheme.gapTiny) {
            EvenfoldMark(size: markSize)
            Text("Both sides")
                .font(.caption)
                .foregroundStyle(EvenfoldTheme.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Covered by both sides")
    }
}

#Preview("BothSidesLabel") {
    BothSidesLabel()
        .padding()
        .evenfoldScreen()
}
