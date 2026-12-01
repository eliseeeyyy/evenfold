import SwiftUI
import SwiftData

/// The Today tab: the date and "Today", an "All / Both sides" filter, the Daily Fold card for
/// the top story, then every other story under "More Folds", in one rounded group.
/// Stories covered by a left-side and a right-side outlet say "◐ Both sides".
/// Tapping a story opens its Fold page.
struct NewsView: View {
    /// Saved country code, remembered between launches.
    @AppStorage("selectedCountryCode") private var selectedCountryCode = Country.defaultCountry.code

    @State private var viewModel = NewsViewModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// True while Settings is open (from the gear button).
    @State private var showSettings = false
    /// The topic picked in the "More Folds" menu. "All" shows every topic.
    @State private var selectedTopic: Topic = .all
    /// Links each story to its Fold page for the zoom animation.
    @Namespace private var storyTransition
    /// "All" or "Both sides" at the top of the list.
    @State private var storyFilter: StoryFilter = .all

    /// Which stories Today shows.
    enum StoryFilter: String, CaseIterable, Identifiable {
        /// Every story.
        case all
        /// Only stories covered by a left-side and a right-side outlet (they open with Side A / Side B).
        case bothSides

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .all: "All"
            case .bothSides: "Both sides"
            }
        }
    }

    private var selectedCountry: Country {
        Country.with(code: selectedCountryCode)
    }

    /// Changes whenever a new country or topic is picked, which reloads the news.
    private var feedID: String {
        "\(selectedCountryCode)-\(selectedTopic.rawValue)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
                    content
                }
                // Stories from slower feeds slide smoothly into place as they arrive.
                .animation(EvenfoldTheme.Motion.animation(EvenfoldTheme.Motion.standard, reduceMotion: reduceMotion), value: viewModel.articleIDs)
                .padding(.horizontal, EvenfoldTheme.screenPadding)
                .padding(.bottom, EvenfoldTheme.gapHuge)
            }
            .evenfoldScreen()
            .navigationTitle("Today")
            .toolbar {
                // The uppercase date above the large "Today" title.
                ToolbarItem(placement: .largeTitle) {
                    titleWithDate
                }
                ToolbarItem(placement: .topBarLeading) {
                    countryMenu
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") {
                        showSettings = true
                    }
                }
            }
            // Pull to refresh: keep the current list visible while reloading.
            .refreshable {
                await viewModel.loadNews(countryCode: selectedCountryCode, topic: selectedTopic, showSpinner: false)
            }
            // Loads news on first appear, and again whenever the country or topic changes.
            .task(id: feedID) {
                await viewModel.loadIfNeeded(countryCode: selectedCountryCode, topic: selectedTopic)
            }
            // A Deep dive card on Today pushes that Deep dive.
            .navigationDestination(for: DeepDiveRoute.self) { route in
                DeepDiveView(threadID: route.threadID)
            }
            // Coming back from a story: pick up any Fold that was just made.
            .onAppear {
                viewModel.refreshFoldedStories()
            }
            // Tapping a story pushes its Fold page.
            .navigationDestination(for: ArticleRoute.self) { route in
                Group {
                    // From Today: the Fold page knows the rest of today's stories ("Next Fold").
                    if let start = route.queue.firstIndex(of: route.article) {
                        FoldPager(stories: route.queue, startIndex: start, startsUnfolding: route.startsUnfolding)
                    } else {
                        ArticleDetailView(article: route.article, startsUnfolding: route.startsUnfolding)
                    }
                }
                // The story smoothly grows into its page (and shrinks back).
                .navigationTransition(.zoom(sourceID: route.article.id, in: storyTransition))
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .evenfoldSheet()
        }
    }

    /// When a topic is picked, every story is in that topic.
    private var fallbackCategory: String? {
        selectedTopic == .all ? nil : selectedTopic.title
    }

    // MARK: - Title and toolbar

    /// e.g. "SATURDAY 28 NOVEMBER" above a large "Today".
    private var titleWithDate: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
                .textCase(.uppercase)
                .font(.subheadline)
                .foregroundStyle(EvenfoldTheme.textSecondary)
            Text("Today")
                .font(EvenfoldTheme.Fonts.title)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The current country. Tapping it lists every country to pick from.
    private var countryMenu: some View {
        Menu {
            Picker("Country", selection: $selectedCountryCode) {
                // Only countries Evenfold has news for (the rest are "Coming soon" in the Europe tab).
                ForEach(Country.europe.filter { RSSFeeds.hasNews(for: $0.code) }) { country in
                    Text(country.name).tag(country.code)
                }
            }
        } label: {
            Label(selectedCountry.name, systemImage: "globe.europe.africa")
                .labelStyle(.titleAndIcon)
        }
        .accessibilityLabel("Country: \(selectedCountry.name)")
    }

    /// Picks which topic "More Folds" shows.
    private var topicMenu: some View {
        Menu {
            Picker("Topic", selection: $selectedTopic) {
                ForEach(Topic.allCases) { topic in
                    Label(topic.title, systemImage: topic.symbol).tag(topic)
                }
            }
        } label: {
            Label(selectedTopic.title, systemImage: "line.3.horizontal.decrease")
                .labelStyle(.titleAndIcon)
        }
        .accessibilityLabel("Topic: \(selectedTopic.title)")
    }

    // MARK: - Feed

    /// Shows the right thing for the current loading state.
    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            LoadingRowsView()
                .transition(.opacity)

        case .empty:
            ContentUnavailableView {
                Label("No News Yet", systemImage: "newspaper")
            } description: {
                Text(emptyMessage)
            } actions: {
                Button("Refresh") {
                    Task { await viewModel.loadNews(countryCode: selectedCountryCode, topic: selectedTopic) }
                }
                .buttonStyle(.glass)
            }
            .padding(.top, EvenfoldTheme.gapHuge)

        case .error(let message):
            ContentUnavailableView {
                Label("Something Went Wrong", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") {
                    Task { await viewModel.loadNews(countryCode: selectedCountryCode, topic: selectedTopic) }
                }
                .buttonStyle(.glass)
            }
            .padding(.top, EvenfoldTheme.gapHuge)

        case .loaded(let articles):
            loadedFeed(articles)
        }
    }

    /// The "All / Both sides" filter, the Daily Fold card, then "More Folds".
    @ViewBuilder
    private func loadedFeed(_ allArticles: [Article]) -> some View {
        let onlyBothSides = storyFilter == .bothSides
        // "Both sides": only the stories that open with Side A / Side B.
        let articles = onlyBothSides ? allArticles.filter(viewModel.hasBothSides) : allArticles
        // The Daily Fold is the story covered by the most outlets (ideally from all sides), see `DailyFoldPicker`.
        // With "Both sides" picked, it's the top two-sided story if the Daily Fold itself isn't.
        let heroArticle = viewModel.dailyArticle.flatMap { daily in articles.contains(daily) ? daily : nil } ?? articles.first
        let dailyFold = heroArticle.flatMap { hero in viewModel.foldedStories[hero.id].map { DailyFold(article: hero, story: $0) } }
        let moreStories = articles.filter { $0.id != heroArticle?.id }
        // The order Fold pages move through: the Daily Fold first, then More Folds, top to bottom.
        let readingOrder = (heroArticle.map { [$0] } ?? []) + moreStories

        Picker("Show", selection: $storyFilter) {
            ForEach(StoryFilter.allCases) { filter in
                Text(filter.title).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityHint("Both sides shows only stories covered by outlets from the left and the right")

        if onlyBothSides && articles.isEmpty && !viewModel.isPickingDailyFold {
            Text("No stories are covered by both sides yet. Pull down to refresh, or choose All.")
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textSecondary)
        }

        if viewModel.isPickingDailyFold {
            // Choosing today's Daily Fold: a shimmering card, so the top never jumps between stories.
            DailyFoldPlaceholder()
                .transition(.opacity)
        } else if let heroArticle {
            // Tapping the card opens the story and unfolds it.
            NavigationLink(value: ArticleRoute(article: heroArticle, startsUnfolding: true, queue: readingOrder)) {
                Group {
                    if let dailyFold {
                        FoldedCard(story: dailyFold.story, imageURL: dailyFold.article.imageURL)
                            .showingBothSides(viewModel.hasBothSides(heroArticle))
                    } else {
                        FoldedCard(article: heroArticle, fallbackCategory: fallbackCategory)
                            .showingBothSides(viewModel.hasBothSides(heroArticle))
                    }
                }
                .matchedTransitionSource(id: heroArticle.id, in: storyTransition)
            }
            .buttonStyle(.evenfoldCard)
        }

        // Big ongoing stories (Evenfold+). Hidden when there aren't any.
        DeepDivesRow()

        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            SectionHeader(title: "More Folds") {
                topicMenu
            }

            if moreStories.isEmpty && !(onlyBothSides && articles.isEmpty) {
                Text("No other stories right now. Pull down to refresh.")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
            } else {
                CardGroup {
                    ForEach(moreStories) { article in
                        storyLink(article, queue: readingOrder)
                    }
                }
            }
        }

        Text("You're all caught up. Pull down for the latest stories.")
            .font(EvenfoldTheme.Fonts.note)
            .foregroundStyle(EvenfoldTheme.textTertiary)
            .frame(maxWidth: .infinity)
            .padding(.top, EvenfoldTheme.gapSmall)
    }

    /// One story row that opens its Fold page.
    private func storyLink(_ article: Article, queue: [Article]) -> some View {
        NavigationLink(value: ArticleRoute(article: article, queue: queue)) {
            StoryRow(
                // The Fold's neutral headline, or a centrist outlet's, or the story's own.
                headline: viewModel.foldedStories[article.id]?.headline ?? article.neutralTitle ?? article.title,
                meta: article.metaLine(fallbackCategory: fallbackCategory),
                // Only when the story is folded and its outlets' leans are known.
                coverage: viewModel.foldedStories[article.id].flatMap { Coverage(story: $0) },
                imageURL: article.imageURL,
                hasBothSides: viewModel.hasBothSides(article)
            )
            .matchedTransitionSource(id: article.id, in: storyTransition)
        }
        .buttonStyle(.evenfoldRow)
    }

    private var emptyMessage: String {
        selectedTopic == .all
            ? String(localized: "There are no headlines for \(selectedCountry.name) right now. Pull down to refresh.")
            : String(localized: "There are no \(selectedTopic.title) stories for \(selectedCountry.name) right now. Try another topic.")
    }
}

extension Article {
    /// The small line under a headline, e.g. "Politics · 2h ago · BBC News".
    func metaLine(fallbackCategory: String? = nil) -> String {
        [category ?? fallbackCategory, publishedAt?.timeAgo, sourceName]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

/// Where a story leads: its Fold page, and whether to start folding it straight away.
struct ArticleRoute: Hashable {
    let article: Article
    var startsUnfolding = false
    /// Today's stories in reading order (the Daily Fold, then More Folds), so the Fold page
    /// can offer the next one. Empty when opened from somewhere else.
    var queue: [Article] = []
}

// The Today screen. This preview loads real headlines (one news request each time it refreshes).
#Preview("Today · dark") {
    NewsView()
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
        .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}

#Preview("Today · light") {
    NewsView()
        .preferredColorScheme(.light)
        .tint(EvenfoldTheme.textPrimary)
        .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}
