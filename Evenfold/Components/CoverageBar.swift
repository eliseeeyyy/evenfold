import SwiftUI

/// How many outlets tell each side of a Fold.
/// Only made when every outlet's lean is known (from `Sources.json`); otherwise there's no bar.
struct Coverage: Hashable {
    /// Outlets on Side A (the left half).
    let sideA: Int
    /// Outlets on Side B (the right half).
    let sideB: Int

    init(sideA: Int, sideB: Int) {
        self.sideA = sideA
        self.sideB = sideB
    }

    /// The coverage of a Fold, or `nil` if any of its outlets has no known lean
    /// (or one side has no outlets at all, e.g. an AI-written counter-view).
    init?(story: FoldStory) {
        // No bar for Folds without coverage from both sides ("How outlets covered it").
        guard story.hasBothSides else { return nil }
        let namesA = story.leftSide.sourceNames
        let namesB = story.rightSide.sourceNames
        guard !namesA.isEmpty, !namesB.isEmpty else { return nil }

        // Every outlet must have an independent rating, or we'd be guessing.
        let allKnown = (namesA + namesB).allSatisfy { SourceDirectory.info(for: $0)?.hasRating == true }
        guard allKnown else { return nil }

        self.init(sideA: namesA.count, sideB: namesB.count)
    }

    /// The words next to the bar: "Even coverage · 3 / 3", "Leans A" or "Leans B".
    var title: String {
        if sideA == sideB {
            return String(localized: "Even coverage · \(sideA) / \(sideB)")
        }
        return sideA > sideB ? String(localized: "Leans A") : String(localized: "Leans B")
    }

    /// The most segments the bar shows.
    static let maxSegments = 6

    /// How many segments are filled (Side A) and outlined (Side B).
    /// With more than 6 outlets, the segments are shared out in proportion.
    var segments: (filled: Int, outlined: Int) {
        let total = sideA + sideB
        guard total > Self.maxSegments else { return (sideA, sideB) }

        // Keep at least one segment for each side, so neither side disappears.
        let share = Double(sideA) / Double(total) * Double(Self.maxSegments)
        let filled = min(max(Int(share.rounded()), 1), Self.maxSegments - 1)
        return (filled, Self.maxSegments - filled)
    }
}

/// A row of small rounded segments: filled for Side A outlets, outlined for Side B outlets,
/// then a short label. Uses the surrounding text colour, so it's always monochrome.
struct CoverageBar: View {
    let coverage: Coverage
    /// The tiny version used in story rows.
    var isCompact = false

    private var segmentWidth: CGFloat { isCompact ? 10 : 18 }
    private var segmentHeight: CGFloat { isCompact ? 4 : 6 }

    var body: some View {
        let segments = coverage.segments

        HStack(spacing: isCompact ? EvenfoldTheme.gapSmall : EvenfoldTheme.gapMedium) {
            HStack(spacing: 2) {
                // Side A: filled segments.
                ForEach(0..<segments.filled, id: \.self) { _ in
                    Capsule()
                        .fill(.primary)
                        .frame(width: segmentWidth, height: segmentHeight)
                }
                // Side B: outlined segments.
                ForEach(0..<segments.outlined, id: \.self) { _ in
                    Capsule()
                        .strokeBorder(.primary, lineWidth: 1)
                        .frame(width: segmentWidth, height: segmentHeight)
                }
            }

            Text(coverage.title)
                .font(isCompact ? EvenfoldTheme.Fonts.note : EvenfoldTheme.Fonts.meta)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        // VoiceOver reads the bar as one sentence instead of each segment.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Coverage: \(coverage.sideA) Side A outlets, \(coverage.sideB) Side B outlets. \(coverage.title)")
    }
}

#Preview("CoverageBar") {
    VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
        CoverageBar(coverage: Coverage(sideA: 3, sideB: 3))
        CoverageBar(coverage: Coverage(sideA: 4, sideB: 2))
        CoverageBar(coverage: Coverage(sideA: 1, sideB: 3))
        // More than 6 outlets: shared out across the 6 segments.
        CoverageBar(coverage: Coverage(sideA: 7, sideB: 2))
        // The tiny version for story rows.
        CoverageBar(coverage: Coverage(sideA: 2, sideB: 2), isCompact: true)
    }
    .foregroundStyle(EvenfoldTheme.textPrimary)
    .padding(EvenfoldTheme.screenPadding)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .evenfoldScreen()
}
