import SwiftUI

/// A Fold while Apple Intelligence is still writing it (streaming).
/// The headline, facts and both sides appear as soon as each part is written,
/// instead of waiting for the whole Fold.
struct FoldPreviewCard: View {
    let article: Article
    let preview: FoldPreview

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            HStack(spacing: EvenfoldTheme.gapSmall) {
                ProgressView()
                Text("Folding…")
                    .evenfoldSectionLabel()
            }

            // The neutral headline once it's written; a centrist outlet's headline until then
            // (never a left-side or right-side outlet's), or a grey line if there's none.
            if let headline = preview.headline ?? article.neutralTitle {
                Text(headline)
                    .font(EvenfoldTheme.Fonts.headline)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .multilineTextAlignment(.leading)
            } else {
                SkeletonBar(width: 220, height: 18)
                    .shimmering()
            }

            // The facts written so far, numbered.
            ForEach(Array(preview.facts.enumerated()), id: \.offset) { index, fact in
                HStack(alignment: .firstTextBaseline, spacing: EvenfoldTheme.gapMedium) {
                    Text(verbatim: "\(index + 1)")
                        .font(EvenfoldTheme.Fonts.rowTitle)
                        .monospacedDigit()
                        .foregroundStyle(EvenfoldTheme.textTertiary)
                    Text(fact)
                        .font(EvenfoldTheme.Fonts.body)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .transition(appearTransition)
            }

            if let summary = preview.leftSummary {
                sideBox(symbol: "circle.fill", title: FoldSideChoice.left.title, label: preview.leftLabel, summary: summary)
                    .transition(appearTransition)
            }

            if let summary = preview.rightSummary {
                sideBox(symbol: "circle", title: FoldSideChoice.right.title, label: preview.rightLabel, summary: summary)
                    .transition(appearTransition)
            }
        }
        .evenfoldCard()
        // Each new piece of text slides in gently (or just fades, with Reduce Motion).
        .animation(EvenfoldTheme.Motion.animation(EvenfoldTheme.Motion.standard, reduceMotion: reduceMotion), value: preview)
        .accessibilityElement(children: .combine)
    }

    /// New sections fade and slide in from just below.
    private var appearTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom))
    }

    /// One side's summary so far, in a darker box: ● Side A or ○ Side B.
    private func sideBox(symbol: String, title: String, label: String?, summary: String) -> some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
            Label(title, systemImage: symbol)
                .imageScale(.small)
                .evenfoldSectionLabel()

            if let label {
                Text(label)
                    .font(EvenfoldTheme.Fonts.rowTitle)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
            }

            Text(summary)
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(EvenfoldTheme.gapMedium + 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EvenfoldTheme.cardInner, in: EvenfoldTheme.innerShape)
    }
}
