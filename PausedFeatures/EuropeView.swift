import SwiftUI

/// "How Europe sees it": how 3–5 other European countries are covering a story.
/// Headlines are translated into the iPhone's language on-device with Apple's Translation framework.
struct EuropeView: View {
    let story: FoldStory

    @State private var viewModel = EuropeViewModel()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Each country's headline as an `Article`, so the shared translator can translate it.
    private var cardArticles: [Article] {
        viewModel.cards.map(article(for:))
    }

    private func article(for card: EuropeCountryView) -> Article {
        Article(
            id: "europe|\(story.id)|\(card.id)",
            title: card.headline,
            summary: nil,
            sourceName: card.sourceName,
            publishedAt: nil,
            imageURL: nil,
            articleURL: card.articleURL
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.large) {
                    header
                    content
                }
                .padding(Theme.Spacing.large)
            }
            .background(AppBackground())
            .navigationTitle("How Europe sees it")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        // Start searching as soon as the sheet opens.
        .task {
            await viewModel.load(for: story)
        }
        // Headlines are translated into the reading language (Settings).
        .translatesArticles(cardArticles)
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.tiny) {
            Text("\(story.country.flag) \(story.country.name)")
                .textCase(.uppercase)
                .font(Theme.Fonts.label)
                .tracking(Theme.Layout.labelTracking)
                .foregroundStyle(Theme.Colors.secondaryText)

            Text(story.headline)
                .font(Theme.Fonts.headline)
                .foregroundStyle(Theme.Colors.primaryText)

            Text("How outlets in other European countries are covering this story.")
                .font(Theme.Fonts.meta)
                .foregroundStyle(Theme.Colors.secondaryText)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .notEnoughCoverage:
            ContentUnavailableView(
                "Not enough coverage across Europe yet",
                systemImage: "globe.europe.africa",
                description: Text("Fewer than 2 other countries have covered this story so far. Check back later.")
            )
            .padding(.top, Theme.Spacing.extraLarge)

        case .error(let message):
            ContentUnavailableView(
                "Couldn't Search Europe",
                systemImage: "wifi.exclamationmark",
                description: Text(message)
            )
            .padding(.top, Theme.Spacing.extraLarge)

        case .loading, .loaded:
            VStack(spacing: Theme.Spacing.medium) {
                // Cards appear one by one as each country is ready.
                ForEach(viewModel.cards) { card in
                    countryCard(card)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                }

                if case .loading = viewModel.phase {
                    HStack(spacing: Theme.Spacing.small) {
                        ProgressView()
                        Text("Looking across Europe…")
                    }
                    .font(Theme.Fonts.meta)
                    .foregroundStyle(Theme.Colors.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Theme.Spacing.small)
                }

                // Tells people the summaries are AI-written.
                if viewModel.cards.contains(where: { $0.summary != nil }) {
                    Label("Summarised on-device by Apple Intelligence · Check sources", systemImage: "apple.intelligence")
                        .font(Theme.Fonts.trustLabel)
                        .foregroundStyle(Theme.Colors.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth, value: viewModel.cards)
        }
    }

    /// One country: flag and name, the (translated) headline, the original underneath,
    /// the source, and a one-sentence summary.
    private func countryCard(_ card: EuropeCountryView) -> some View {
        let cardArticle = article(for: card)
        let translated = ArticleTranslations.shared.title(for: cardArticle)

        return VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            Text("\(card.country.flag)  \(card.country.name)")
                .textCase(.uppercase)
                .font(Theme.Fonts.label)
                .tracking(Theme.Layout.labelTracking)
                .foregroundStyle(Theme.Colors.secondaryText)

            // The translation if there is one, otherwise the original.
            Text(translated ?? card.headline)
                .font(Theme.Fonts.headline)
                .foregroundStyle(Theme.Colors.primaryText)
                .fixedSize(horizontal: false, vertical: true)

            // The original wording, small, under a translation.
            if translated != nil {
                Text(card.headline)
                    .font(Theme.Fonts.meta)
                    .italic()
                    .foregroundStyle(Theme.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } else if ArticleTranslations.shared.isTranslating(cardArticle) {
                Text("Translating…")
                    .font(Theme.Fonts.meta)
                    .foregroundStyle(Theme.Colors.secondaryText)
            }

            SourceLabel(name: card.sourceName, color: Theme.Colors.accent)
                .padding(.top, Theme.Spacing.tiny)

            if let summary = card.summary {
                Text(summary)
                    .font(Theme.Fonts.foldFact)
                    .foregroundStyle(Theme.Colors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.Spacing.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Colors.cardBackground, in: .rect(cornerRadius: Theme.Layout.cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Layout.cardCornerRadius)
                .strokeBorder(Theme.Colors.cardBorder, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

}

// No preview on purpose: this screen makes real NewsData requests,
// and a preview would use up the free daily limit every time it refreshes.
