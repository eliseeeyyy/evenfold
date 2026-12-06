import SwiftUI
import UniformTypeIdentifiers

/// The card shown when a story is long-pressed (and the picture shared with "Share as image").
/// About 340 pt wide, on the card colour:
/// - category · time
/// - the neutral headline
/// - "In short"
/// - with both sides: ● Side A and ○ Side B side by side, each with its short summary;
///   otherwise the first 3 outlets' own headlines with their lean dots
/// - "4 sources"
/// Before the Fold is ready it shows the headline and the outlet's headline, with "Fold not ready yet".
/// It only shows what's already there: it never starts Apple Intelligence.
struct StoryPreview: View {
    let article: Article
    /// The finished Fold, if there is one.
    let story: FoldStory?
    /// The topic to show when the article has none (e.g. the topic picked on Today).
    var fallbackCategory: String? = nil

    static let width: CGFloat = 340

    /// e.g. "POLITICS · 2H AGO"
    private var metaLine: String {
        let category = story?.category.isEmpty == false ? story?.category : (article.category ?? fallbackCategory)
        let time = (story?.publishedAt ?? article.publishedAt)?.timeAgo
        return [category, time].compactMap { $0 }.joined(separator: " · ")
    }

    /// The Fold's neutral headline, or a centrist outlet's, or the story's own.
    private var headline: String {
        story?.headline ?? article.neutralTitle ?? article.title
    }

    /// The outlets' own articles: the Fold's sources, or just this article before it's folded.
    private var outletArticles: [Source] {
        let sources = story?.sources ?? []
        return sources.isEmpty
            ? [Source(name: article.sourceName, url: article.articleURL, title: article.title)]
            : sources
    }

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            if !metaLine.isEmpty {
                Text(verbatim: metaLine)
                    .textCase(.uppercase)
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
            }

            Text(headline)
                .font(.title3.bold())
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if let story {
                if let inShort = story.inShort {
                    Text(inShort)
                        .font(EvenfoldTheme.Fonts.body)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if story.hasBothSides {
                    HStack(alignment: .top, spacing: EvenfoldTheme.gapSmall) {
                        sidePanel(dot: "●", letter: "A", side: story.leftSide, background: EvenfoldTheme.foldLeft)
                        sidePanel(dot: "○", letter: "B", side: story.rightSide, background: EvenfoldTheme.foldRight)
                    }
                } else {
                    outletHeadlines
                }
            } else {
                // Not folded yet: only what the outlets themselves wrote.
                outletHeadlines
                Label("Fold not ready yet", systemImage: "hourglass")
                    .font(EvenfoldTheme.Fonts.note)
                    .foregroundStyle(EvenfoldTheme.textTertiary)
            }

            Text("^[\(outletArticles.count) source](inflect: true)")
                .font(EvenfoldTheme.Fonts.note.weight(.semibold))
                .foregroundStyle(EvenfoldTheme.textTertiary)
        }
        .padding(EvenfoldTheme.cardPadding)
        .frame(width: Self.width, alignment: .leading)
        .background(EvenfoldTheme.card, in: EvenfoldTheme.cardShape)
    }

    /// One side: "● SIDE A" and its short summary.
    private func sidePanel(dot: String, letter: String, side: FoldSide, background: Color) -> some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
            Text(verbatim: "\(dot) SIDE \(letter)")
                .evenfoldSectionLabel()
                .lineLimit(1)
            Text(side.label)
                .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                .foregroundStyle(EvenfoldTheme.textPrimary)
            Text(side.summary)
                .font(EvenfoldTheme.Fonts.note)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .lineLimit(4)
        }
        .padding(EvenfoldTheme.gapMedium)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(background, in: EvenfoldTheme.innerShape)
        .accessibilityElement(children: .combine)
    }

    /// Up to 3 outlets: lean dot, outlet name, and their own headline.
    private var outletHeadlines: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            ForEach(outletArticles.prefix(3)) { source in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: EvenfoldTheme.gapSmall) {
                        Text(source.name)
                            .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                            .foregroundStyle(EvenfoldTheme.textPrimary)
                        LeanSideDot(sourceName: source.name)
                    }
                    if let title = source.title {
                        Text(title)
                            .font(EvenfoldTheme.Fonts.meta)
                            .foregroundStyle(EvenfoldTheme.textSecondary)
                            .lineLimit(2)
                    }
                }
            }
        }
    }
}

// MARK: - Sharing the preview as a picture

/// The preview card as a PNG picture, for "Share as image".
/// The picture is only drawn when the person actually shares it, not when the menu opens.
nonisolated struct StoryShareImage: Transferable {
    let article: Article
    let story: FoldStory?

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            try await item.pngData()
        }
    }

    /// Draws the card in the dark look at 3× (about 1020 pixels wide).
    @MainActor private func pngData() throws -> Data {
        let renderer = ImageRenderer(
            content: StoryPreview(article: article, story: story)
                .padding(EvenfoldTheme.screenPadding)
                .background(EvenfoldTheme.background)
                .environment(\.colorScheme, .dark)
        )
        renderer.scale = 3
        guard let data = renderer.uiImage?.pngData() else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}

// MARK: - Previews

/// An article made from a sample Fold, for previews.
private func sampleArticle(_ story: FoldStory) -> Article {
    Article(
        id: story.id, title: story.headline, summary: story.inShort, sourceName: "BBC News",
        publishedAt: .now.addingTimeInterval(-2 * 3_600), imageURL: nil, articleURL: URL(string: "https://www.bbc.co.uk")!,
        category: story.category
    )
}

/// A sample Fold with outlets from both sides.
private func bothSidesStory() -> FoldStory {
    var story = FoldStory.samples[0]
    story.sources = [
        Source(name: "The Guardian", url: URL(string: "https://www.theguardian.com/a")!, title: "Heat pump plan is a long-overdue step"),
        Source(name: "BBC News", url: URL(string: "https://www.bbc.co.uk/b")!, title: "Gas boilers to be phased out by 2030"),
        Source(name: "Daily Mail", url: URL(string: "https://www.dailymail.co.uk/c")!, title: "Families face bill as boiler ban looms"),
    ]
    story.inShort = "Germany will require public buildings to switch from gas boilers by 2030."
    return story
}

#Preview("Preview · both sides") {
    let story = bothSidesStory()
    StoryPreview(article: sampleArticle(story), story: story)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .evenfoldScreen()
        .preferredColorScheme(.dark)
}

#Preview("Preview · without both sides") {
    StoryPreview(article: sampleArticle(FoldStory.samples[0]), story: FoldStory.samples[0])
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .evenfoldScreen()
        .preferredColorScheme(.dark)
}

#Preview("Preview · not ready yet") {
    StoryPreview(article: sampleArticle(FoldStory.samples[0]), story: nil)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .evenfoldScreen()
        .preferredColorScheme(.dark)
}
