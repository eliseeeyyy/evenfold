import SwiftUI
import SwiftData

/// Topics (opened from Settings › News): follow topics, then read stories about them
/// from across Europe. Tap a story to fold it; once it's folded, tap again to open it.
/// It has no navigation stack of its own: Settings provides one.
struct TopicsView: View {
    /// Followed topics, saved on this device with SwiftData.
    @Query(sort: \FollowedTopic.followedAt) private var followed: [FollowedTopic]
    /// Stories read in the last 7 days, to show which ones have been read.
    @Query private var readStories: [ReadStory]
    @Environment(\.modelContext) private var modelContext

    /// The countries the feed searches, e.g. "de,fr". Empty means all of Europe.
    @AppStorage("followingCountryCodes") private var countryCodesText = ""
    /// The country choice the feed was last loaded with. Only updated when the
    /// countries sheet closes, so ticking boxes doesn't fire off news requests.
    @State private var appliedCountryCodes: String?

    @State private var viewModel = FollowingViewModel()
    @State private var showCountries = false
    /// Goes up each time a topic is followed or unfollowed, to play a small haptic.
    @State private var followChanges = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // MARK: Derived values

    /// Followed topics, in the same order as the buttons.
    private var followedTopics: [FollowTopic] {
        let ids = Set(followed.map(\.topicID))
        return FollowTopic.allCases.filter { ids.contains($0.rawValue) }
    }

    /// The countries to search, biggest news countries first.
    private var chosenCountries: [Country] {
        let codes = Set((appliedCountryCodes ?? countryCodesText).split(separator: ",").map(String.init))
        guard !codes.isEmpty else { return Country.byNewsPriority }
        return Country.byNewsPriority.filter { codes.contains($0.code) }
    }

    /// Changes whenever the topics or countries change, which reloads the feed.
    private var feedKey: String {
        followedTopics.map(\.rawValue).joined(separator: ",") + "|" + (appliedCountryCodes ?? countryCodesText)
    }

    /// e.g. "All of Europe" or "6 countries".
    private var countriesLabel: String {
        countryCodesText.isEmpty ? String(localized: "All of Europe") : String(localized: "\(chosenCountries.count) countries")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
                Text("Follow topics to see stories about them from across Europe.")
                    .font(EvenfoldTheme.Fonts.body)
                    .foregroundStyle(EvenfoldTheme.textSecondary)

                topicGrid
                followingSection
            }
            .padding(.horizontal, EvenfoldTheme.screenPadding)
            .padding(.bottom, EvenfoldTheme.gapHuge)
        }
        .evenfoldScreen()
        .navigationTitle("Topics")
        // Pull down for fresh stories (skips the saved results).
        .refreshable {
            await viewModel.load(topics: followedTopics, countries: chosenCountries, forceRefresh: true)
        }
        // Reloads when topics or countries change.
        .task(id: feedKey) {
            // Wait a moment, so following several topics quickly makes one request, not many.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await viewModel.load(topics: followedTopics, countries: chosenCountries)
        }
        // Folded stories open their Fold; others open the story page.
        .navigationDestination(for: FoldStory.self) { story in
            FoldStoryScreen(story: story)
        }
        .navigationDestination(for: Article.self) { article in
            ArticleDetailView(article: article)
        }
        // A small tap when following or unfollowing a topic.
        .sensoryFeedback(.selection, trigger: followChanges)
        .sheet(isPresented: $showCountries, onDismiss: {
            // Apply the new countries only once the sheet is closed.
            appliedCountryCodes = countryCodesText
        }) {
            FollowingCountriesView(countryCodesText: $countryCodesText)
                .evenfoldSheet()
        }
    }

    // MARK: - Topic buttons

    /// A grid of glass buttons. White when followed, clear glass when not.
    private var topicGrid: some View {
        GlassEffectContainer {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: EvenfoldTheme.gapSmall)], spacing: EvenfoldTheme.gapSmall) {
                ForEach(FollowTopic.allCases) { topic in
                    topicButton(topic)
                }
            }
        }
    }

    @ViewBuilder
    private func topicButton(_ topic: FollowTopic) -> some View {
        let isFollowed = followedTopics.contains(topic)
        let button = Button {
            toggleFollow(topic)
        } label: {
            Label(topic.title, systemImage: isFollowed ? "checkmark" : topic.symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(isFollowed ? EvenfoldTheme.buttonPrimaryText : EvenfoldTheme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, EvenfoldTheme.gapTiny)
        }
        .accessibilityAddTraits(isFollowed ? .isSelected : [])
        .accessibilityHint(isFollowed ? String(localized: "Stops following this topic") : String(localized: "Follows this topic"))

        if isFollowed {
            button
                .buttonStyle(.glassProminent)
                .tint(EvenfoldTheme.buttonPrimary)
        } else {
            button
                .buttonStyle(.glass)
        }
    }

    /// Follows or unfollows a topic, saving the change with SwiftData.
    private func toggleFollow(_ topic: FollowTopic) {
        if let existing = followed.first(where: { $0.topicID == topic.rawValue }) {
            modelContext.delete(existing)
        } else {
            modelContext.insert(FollowedTopic(topic: topic))
        }
        try? modelContext.save()
        followChanges += 1
    }

    // MARK: - Following feed

    private var followingSection: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            SectionHeader(title: "Following") {
                // Choose which countries to include.
                Button(countriesLabel, systemImage: "globe.europe.africa") {
                    showCountries = true
                }
                .accessibilityHint("Choose which countries the feed includes")
            }

            feedContent
        }
    }

    @ViewBuilder
    private var feedContent: some View {
        switch viewModel.phase {
        case .noTopics:
            hint(String(localized: "Follow a topic above to see stories about it from across Europe."))

        case .loading where viewModel.articles.isEmpty:
            LoadingRowsView()

        case .loading, .loaded:
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
                if let reason = viewModel.unavailableReason {
                    hint(reason)
                }

                if !viewModel.articles.isEmpty {
                    CardGroup {
                        ForEach(viewModel.articles) { article in
                            row(for: article)
                        }
                    }
                }

                if case .loaded = viewModel.phase, viewModel.articles.isEmpty, viewModel.errorMessage == nil {
                    hint(String(localized: "No stories on these topics in these countries right now. Pull down to refresh, or add more countries."))
                }

                if let message = viewModel.errorMessage {
                    Label(message, systemImage: "info.circle")
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                showMoreButton
            }
            .animation(EvenfoldTheme.Motion.animation(EvenfoldTheme.Motion.standard, reduceMotion: reduceMotion), value: viewModel.articles)
        }
    }

    /// One story, drawn according to where it is in folding.
    @ViewBuilder
    private func row(for article: Article) -> some View {
        let meta = article.metaLine()
        let isRead = readStories.contains { $0.storyID == article.id }
        switch viewModel.foldState(for: article) {
        case .folded(let story):
            // Folded: opens the Fold.
            NavigationLink(value: story) {
                StoryRow(headline: story.headline, meta: meta, coverage: Coverage(story: story), imageURL: article.imageURL, isRead: isRead)
            }
            .buttonStyle(.evenfoldRow)

        case .folding, .streaming:
            StoryRow(headline: article.title, meta: String(localized: "Folding…"), showsChevron: false)
                .overlay(alignment: .trailing) {
                    ProgressView()
                        .padding(.trailing, EvenfoldTheme.cardPadding)
                }

        case .notFolded where viewModel.unavailableReason == nil:
            // Tapping starts folding.
            Button {
                Task { await viewModel.fold(article) }
            } label: {
                StoryRow(headline: article.title, meta: meta, imageURL: article.imageURL, isRead: isRead)
            }
            .buttonStyle(.evenfoldRow)
            .accessibilityHint("Folds this story")

        case .notFolded:
            // Folding isn't possible here, so tapping opens the story page.
            NavigationLink(value: article) {
                StoryRow(headline: article.title, meta: meta, imageURL: article.imageURL, isRead: isRead)
            }
            .buttonStyle(.evenfoldRow)

        case .failed(let message):
            // Says why, and opens the story page instead.
            NavigationLink(value: article) {
                StoryRow(headline: article.title, meta: message)
            }
            .buttonStyle(.evenfoldRow)
        }
    }

    /// Loads the next 5 countries. Each tap uses one news request.
    @ViewBuilder
    private var showMoreButton: some View {
        if case .loaded = viewModel.phase, !viewModel.remainingCountries.isEmpty {
            Button {
                Task { await viewModel.showMoreCountries() }
            } label: {
                // While loading, the label changes instead of showing a spinner.
                Group {
                    if viewModel.isLoadingMore {
                        Text("Loading more countries…")
                    } else {
                        Text("Show more countries (\(viewModel.remainingCountries.count) left)")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.glass)
            .disabled(viewModel.isLoadingMore)
        }
    }

    /// A short message in a card.
    private func hint(_ text: String) -> some View {
        Text(text)
            .font(EvenfoldTheme.Fonts.meta)
            .foregroundStyle(EvenfoldTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .evenfoldCard()
    }
}

// With nothing followed yet (in this temporary storage), the preview makes no news requests.
#Preview("Topics") {
    NavigationStack {
        TopicsView()
    }
    .preferredColorScheme(.dark)
    .tint(EvenfoldTheme.textPrimary)
    .modelContainer(for: [FollowedTopic.self, FoldReading.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}
