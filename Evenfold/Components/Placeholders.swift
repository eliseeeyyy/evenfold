import SwiftUI

/// One rounded grey line standing in for text while something loads. `nil` width means "full width".
struct SkeletonBar: View {
    var width: CGFloat?
    var height: CGFloat = 12

    var body: some View {
        Capsule()
            .fill(EvenfoldTheme.placeholder)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

/// Grey rows in a rounded group, shown while the news loads.
/// They match the real rows' shape, so the screen doesn't jump when the news arrives.
struct LoadingRowsView: View {
    var rows = 5

    var body: some View {
        CardGroup {
            ForEach(0..<rows, id: \.self) { _ in
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                    SkeletonBar(width: nil, height: 16)
                    SkeletonBar(width: 200, height: 16)
                    SkeletonBar(width: 120)
                }
                .shimmering()
                .padding(.horizontal, EvenfoldTheme.cardPadding)
                .padding(.vertical, 14)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading news")
    }
}

/// A soft band of light that sweeps across the grey rows again and again, so the
/// screen looks busy while it loads. With Reduce Motion on, the rows just stay still.
struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the band of light is: from off the left edge (-1) to off the right edge (1).
    @State private var position: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    GeometryReader { geometry in
                        LinearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geometry.size.width * 0.6)
                            .offset(x: position * geometry.size.width * 1.3)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    // Only the grey bars light up, not the gaps between them.
                    .mask(content)
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) {
                    position = 1
                }
            }
    }
}

extension View {
    /// Adds the loading shimmer (see `Shimmer`).
    func shimmering() -> some View {
        modifier(Shimmer())
    }
}

/// The Daily Fold card's shape in grey, shimmering, while today's Daily Fold is being picked.
struct DailyFoldPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            // Where the photo goes.
            Rectangle()
                .fill(EvenfoldTheme.placeholder)
                .aspectRatio(2, contentMode: .fit)

            VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
                SkeletonBar(width: 120)
                SkeletonBar(width: nil, height: 18)
                SkeletonBar(width: 220, height: 18)
                HStack(spacing: EvenfoldTheme.cardPadding * 2) {
                    SkeletonBar(width: nil)
                    SkeletonBar(width: nil)
                }
                SkeletonBar(width: 140)
            }
            .padding(EvenfoldTheme.cardPadding)
        }
        .shimmering()
        .background(EvenfoldTheme.card)
        .clipShape(EvenfoldTheme.cardShape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Choosing today's Daily Fold")
    }
}

/// A card shown while Apple Intelligence starts writing a Fold.
struct FoldingPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            HStack(spacing: EvenfoldTheme.gapSmall) {
                ProgressView()
                Text("Folding…")
                    .evenfoldSectionLabel()
            }

            SkeletonBar(width: nil, height: 18)
            SkeletonBar(width: 220, height: 18)
            SkeletonBar(width: 100)
        }
        .evenfoldCard()
        // VoiceOver reads one simple sentence instead of the grey bars.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Folding a story with Apple Intelligence")
    }
}

#Preview("Placeholders") {
    ScrollView {
        VStack(spacing: EvenfoldTheme.gapLarge) {
            DailyFoldPlaceholder()
            FoldingPlaceholder()
            LoadingRowsView(rows: 3)
        }
        .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
}
