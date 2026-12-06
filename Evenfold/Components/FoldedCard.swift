import SwiftUI

/// The Daily Fold card at the top of Today, drawn like a sheet of paper folded down the middle.
/// Left half = Side A, right half = Side B, with a soft crease between them.
/// On top: the logo and "DAILY FOLD · CATEGORY", the headline, each side's short summary
/// in its own half, the source count and time, then a white "Unfold" capsule.
/// The story's photo (if there is one) runs across the top.
/// Before the story is folded, the halves just say "Side A" and "Side B".
/// It's only the look: the screen wraps it in a link that opens the story.
struct FoldedCard: View {
    /// e.g. "Politics". Left out of the top line if there isn't one.
    let category: String?
    /// The Fold's neutral headline, or (before folding) a centrist outlet's headline.
    /// `nil` shows a grey shimmering line: a left-side or right-side outlet's headline is never shown.
    let headline: String?
    /// Each side's 2–3 word summary. `nil` until the story has been folded.
    let sideASummary: String?
    let sideBSummary: String?
    /// e.g. "4 sources · 2h ago".
    let meta: String
    /// `nil` hides the coverage bar (not folded yet, or outlets' leans aren't known).
    let coverage: Coverage?
    /// The story's photo. `nil` means no photo strip.
    let imageURL: URL?
    /// `false` for a Fold whose outlets don't include both the left and the right side:
    /// the halves then show a short note instead of a made-up Side A and Side B.
    var showsSides = true
    /// Shows "◐ Both sides" for a story covered by a left-side and a right-side outlet.
    var hasBothSides = false
    /// Shows a small "Read" label once the person has read the story.
    var isRead = false
    /// True for a folded story (its button says "Unfold"); false before it's folded.
    private var isFolded = false

    /// A folded story. Works out the coverage from `Sources.json`.
    /// - Parameter imageURL: The photo from the article the Fold was made from.
    init(story: FoldStory, imageURL: URL? = nil) {
        self.init(story: story, coverage: Coverage(story: story), imageURL: imageURL)
    }

    /// A folded story with the given coverage (for previews).
    init(story: FoldStory, coverage: Coverage?, imageURL: URL? = nil) {
        self.imageURL = imageURL
        category = story.category
        headline = story.headline
        sideASummary = story.leftSide.label
        sideBSummary = story.rightSide.label
        let sources = String(AttributedString(localized: "^[\(story.sources.count) source](inflect: true)").characters)
        meta = "\(sources) · \(story.publishedAt.timeAgo)"
        self.coverage = coverage
        showsSides = story.hasBothSides
        isFolded = true
    }

    /// A story that hasn't been folded yet.
    init(article: Article, fallbackCategory: String? = nil) {
        category = article.category ?? fallbackCategory
        headline = article.neutralTitle
        sideASummary = nil
        sideBSummary = nil
        meta = [article.sourceName, article.publishedAt?.timeAgo].compactMap { $0 }.joined(separator: " · ")
        coverage = nil
        imageURL = article.imageURL
    }

    /// The same card, with or without the "◐ Both sides" label.
    func showingBothSides(_ shown: Bool) -> FoldedCard {
        var card = self
        card.hasBothSides = shown
        return card
    }

    /// The same card, with or without the small "Read" label.
    func markedRead(_ read: Bool) -> FoldedCard {
        var card = self
        card.isRead = read
        return card
    }

    /// "DAILY FOLD · POLITICS", or just "DAILY FOLD".
    private var topLine: String {
        guard let category else { return String(localized: "Daily Fold") }
        return String(localized: "Daily Fold · \(category)")
    }

    var body: some View {
        VStack(spacing: 0) {
            // The photo across the top, only if the story has one.
            if let imageURL {
                NewsImage(url: imageURL)
                    .aspectRatio(2, contentMode: .fit)
            }

            foldedPaper
        }
        .clipShape(EvenfoldTheme.cardShape)
        .contentShape(EvenfoldTheme.cardShape)
        // VoiceOver reads the card as one item.
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens today's Daily Fold")
    }

    /// The two-tone folded part with all the text.
    private var foldedPaper: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            // Logo + "DAILY FOLD · POLITICS", and "Both sides" on the right when it has them.
            HStack(spacing: EvenfoldTheme.gapSmall) {
                EvenfoldMark(size: 16)
                Text(verbatim: topLine)
                    .evenfoldSectionLabel()
                Spacer(minLength: EvenfoldTheme.gapSmall)
                if isRead {
                    Label("Read", systemImage: "checkmark")
                        .labelStyle(.titleAndIcon)
                        .font(EvenfoldTheme.Fonts.note.weight(.semibold))
                        .foregroundStyle(EvenfoldTheme.textTertiary)
                }
                if hasBothSides {
                    BothSidesLabel()
                }
            }

            // The headline runs across both halves.
            if let headline {
                Text(headline)
                    .font(EvenfoldTheme.Fonts.headline)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                    SkeletonBar(width: nil, height: 18)
                    SkeletonBar(width: 180, height: 18)
                }
                .shimmering()
            }

            // Each side's short summary sits in its own half.
            // The gap is twice the card padding, so each column stays inside its half.
            if showsSides {
                HStack(alignment: .top, spacing: EvenfoldTheme.cardPadding * 2) {
                    sideSummary(symbol: "circle.fill", text: sideASummary, placeholder: String(localized: "Side A"))
                    sideSummary(symbol: "circle", text: sideBSummary, placeholder: String(localized: "Side B"))
                }
                .padding(.vertical, EvenfoldTheme.gapTiny)
            } else {
                Text("Not enough coverage from different sides yet.")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .padding(.vertical, EvenfoldTheme.gapTiny)
            }

            // Hidden completely when the outlets' leans aren't known.
            if let coverage {
                CoverageBar(coverage: coverage)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
            }

            HStack(spacing: EvenfoldTheme.gapSmall) {
                Text(verbatim: meta)
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: EvenfoldTheme.gapSmall)

                // Not folded yet: server Folds are made on the server, so there's nothing to unfold on the phone yet.
                Text(!isFolded && ServerFolds.shared.isUsable ? "Folding soon" : "Unfold")
                    .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                    .foregroundStyle(EvenfoldTheme.buttonPrimaryText)
                    .padding(.horizontal, EvenfoldTheme.gapLarge - 4)
                    .padding(.vertical, EvenfoldTheme.gapSmall)
                    .background(EvenfoldTheme.buttonPrimary, in: .capsule)
                    .fixedSize()
            }
        }
        .padding(EvenfoldTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            // The two halves of the paper, with the crease in the middle.
            HStack(spacing: 0) {
                EvenfoldTheme.foldLeft
                EvenfoldTheme.foldRight
            }
            .overlay {
                FoldCrease()
            }
        }
    }

    /// One side's short summary with its dot: ● for Side A, ○ for Side B.
    /// Before folding, a quiet "Side A" / "Side B" stands in for the summary.
    private func sideSummary(symbol: String, text: String?, placeholder: String) -> some View {
        Label {
            Text(text ?? placeholder)
                .font(EvenfoldTheme.Fonts.rowTitle)
                .foregroundStyle(text == nil ? EvenfoldTheme.textSecondary : EvenfoldTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
                .imageScale(.small)
                .foregroundStyle(EvenfoldTheme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The crease where the paper folds: a 1 pt line (white at 10%)
/// with a soft shadow just to its left. It takes up only the line's 1 pt width,
/// so placing it in the middle puts the line exactly on the middle.
struct FoldCrease: View {
    var body: some View {
        Rectangle()
            .fill(EvenfoldTheme.crease)
            .frame(width: 1)
            // The shadow hangs off the line's left side, fading out as it goes left.
            .background(alignment: .trailing) {
                LinearGradient(
                    colors: [.clear, EvenfoldTheme.creaseShadow],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 14)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

#Preview("FoldedCard · dark") {
    ScrollView {
        VStack(spacing: EvenfoldTheme.gapMedium) {
            // Folded, with known leans and both sides: the coverage bar and "Both sides" show.
            FoldedCard(story: FoldStory.samples[0], coverage: Coverage(sideA: 2, sideB: 2), imageURL: URL(string: "https://picsum.photos/800/400"))
                .showingBothSides(true)
            // Folded, leans unknown: no coverage bar.
            FoldedCard(story: FoldStory.samples[1], coverage: nil)
            // Not folded yet: "Side A" / "Side B" stand in for the summaries.
            FoldedCard(article: Article(
                id: "1",
                title: "European leaders meet to discuss new climate targets for 2030",
                summary: nil,
                sourceName: "BBC News",
                publishedAt: .now.addingTimeInterval(-3_600),
                imageURL: nil,
                articleURL: URL(filePath: "/"),
                category: "Politics"
            ))
        }
        .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
    .preferredColorScheme(.dark)
}

#Preview("FoldedCard · light") {
    ScrollView {
        VStack(spacing: EvenfoldTheme.gapMedium) {
            // Folded, with known leans and both sides: the coverage bar and "Both sides" show.
            FoldedCard(story: FoldStory.samples[0], coverage: Coverage(sideA: 2, sideB: 2), imageURL: URL(string: "https://picsum.photos/800/400"))
                .showingBothSides(true)
            // Folded, leans unknown: no coverage bar.
            FoldedCard(story: FoldStory.samples[1], coverage: nil)
            // Not folded yet: "Side A" / "Side B" stand in for the summaries.
            FoldedCard(article: Article(
                id: "1",
                title: "European leaders meet to discuss new climate targets for 2030",
                summary: nil,
                sourceName: "BBC News",
                publishedAt: .now.addingTimeInterval(-3_600),
                imageURL: nil,
                articleURL: URL(filePath: "/"),
                category: "Politics"
            ))
        }
        .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
    .preferredColorScheme(.light)
}
