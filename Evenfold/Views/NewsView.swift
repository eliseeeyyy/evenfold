import SwiftUI
import SwiftData

/// The Today tab: the date and "Today" (with a "3 new" badge when newer stories are waiting),
/// a time filter (All / 30 min / 1 hour / Today), the Daily Fold card for the top story, then the
/// other stories under "More Folds", in time sections (Just Now, Last Hour, Earlier Today, Yesterday).
/// The ◐ button in the toolbar shows only stories covered by both sides.
/// Tapping a story opens its Fold page.
struct NewsView: View {
    /// Saved country code, remembered between launches.
    @AppStorage("selectedCountryCode") private var selectedCountryCode = Country.defaultCountry.code

    @State private var viewModel: NewsViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// True while Settings is open (from the gear button).
    @State private var showSettings = false
    /// The topic picked in the "More Folds" menu. "All" shows every topic.
    @State private var selectedTopic: Topic = .all
    /// Links each story to its Fold page for the zoom animation.
    @Namespace private var storyTransition
    /// The time filter under the title. Remembered between launches.
    @AppStorage("todayTimeFilter") private var timeFilter: TodayTimeFilter = .all
    /// True when the ◐ toolbar button is on: only stories covered by a left-side and a right-side
    /// outlet (they open with Side A / Side B). Works together with the time filter.
    @AppStorage("todayBothSidesOnly") private var bothSidesOnly = false
    /// True while Today is on screen (not covered by a story page), so the 5-minute check only runs then.
    @State private var isOnScreen = false
    /// Active while the app is in the foreground (checks for new stories stop in the background).
    @Environment(\.scenePhase) private var scenePhase

    /// The pages pushed on top of Today (e.g. a Fold), so a widget link can open one.
    @State private var path = NavigationPath()

    @Environment(\.modelContext) private var modelContext
    /// Stories read in the last 7 days, stories hidden with "Not Interested", and saved stories.
    @Query private var readStories: [ReadStory]
    @Query private var hiddenStories: [HiddenStory]
    @Query private var bookmarks: [Bookmark]
    /// Muted topics (one per line), and the topics already offered for muting (see `MutedTopics`).
    @AppStorage(MutedTopics.storageKey) private var mutedTopicsText = ""
    @AppStorage(MutedTopics.offeredKey) private var offeredTopicsText = ""
    /// The story just hidden, while the "Hidden · Undo" toast shows (for 4 seconds).
    @State private var justHidden: Article?
    /// Hides the toast after 4 seconds (restarted when another story is hidden).
    @State private var toastTimer: Task<Void, Never>?
    /// A topic to offer muting ("Show fewer Sport stories?"), after 3 hidden stories from it in 7 days.
    @State private var muteSuggestion: String?
    /// A "More headlines" article open in Safari Reader.
    @State private var readerLink: ReaderLink?

    /// Marks the top of the list, to scroll back up when the new stories are shown.
    private static let topID = "today-top"

    /// - Parameter viewModel: Where the news comes from (previews pass sample stories).
    init(viewModel: NewsViewModel = NewsViewModel()) {
        _viewModel = State(initialValue: viewModel)
    }

    private var selectedCountry: Country {
        Country.with(code: selectedCountryCode)
    }

    /// Changes whenever a new country or topic is picked, which reloads the news.
    private var feedID: String {
        "\(selectedCountryCode)-\(selectedTopic.rawValue)"
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
                        content
                    }
                    .id(Self.topID)
                    // Stories from slower feeds (and new stories) slide smoothly into place as they arrive.
                    .animation(EvenfoldTheme.Motion.animation(EvenfoldTheme.Motion.standard, reduceMotion: reduceMotion), value: viewModel.articleIDs)
                    // A hidden story slides away (just fades with Reduce Motion).
                    .animation(EvenfoldTheme.Motion.animation(EvenfoldTheme.Motion.standard, reduceMotion: reduceMotion), value: hiddenIDs)
                    .padding(.horizontal, EvenfoldTheme.screenPadding)
                    .padding(.bottom, EvenfoldTheme.gapHuge)
                }
                // (No `.swipeActionsContainer()` while row swipes are off: it was holding back vertical
                // drags, which made scrolling pause. Add it back together with the swipes.)
                .evenfoldScreen()
                // "Hidden · Undo" at the bottom after "Not Interested".
                .overlay(alignment: .bottom) {
                    if let justHidden {
                        hiddenToast(for: justHidden)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(EvenfoldTheme.Motion.animation(EvenfoldTheme.Motion.standard, reduceMotion: reduceMotion), value: justHidden)
                // Forget read and hidden stories older than 7 days.
                .task {
                    StoryMarks.removeOld(in: modelContext)
                }
                .navigationTitle("Today")
                .toolbar {
                    // The uppercase date above the large "Today" title, and the "3 new" badge.
                    ToolbarItem(placement: .largeTitle) {
                        titleWithDate {
                            // Scroll to the top, then let the new stories slide in.
                            withAnimation(EvenfoldTheme.Motion.animation(EvenfoldTheme.Motion.standard, reduceMotion: reduceMotion)) {
                                proxy.scrollTo(Self.topID, anchor: .top)
                            }
                            Task { await viewModel.showNewStories() }
                        }
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        countryMenu
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        bothSidesButton
                    }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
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
                // While Today is on screen and the app is in the foreground, look for newer stories:
                // every minute from the server (one small request), every 5 minutes from the feeds.
                // They wait behind the "3 new" badge, so the list doesn't move while you're reading.
                .task(id: "\(feedID)-\(isOnScreen)-\(scenePhase == .active)") {
                    guard isOnScreen, scenePhase == .active else { return }
                    let interval: Duration = ServerFolds.shared.isConfigured ? .seconds(60) : .seconds(5 * 60)
                    while !Task.isCancelled {
                        try? await Task.sleep(for: interval)
                        guard !Task.isCancelled else { return }
                        await viewModel.checkForNewStories()
                    }
                }
                // A Lock Screen widget asked for a Daily Fold: open it once the stories are here.
            .onChange(of: LinkRouter.shared.pendingFoldID, initial: true) { openLinkedFold() }
            .onChange(of: viewModel.articleIDs) { openLinkedFold() }
            .onChange(of: viewModel.isFullyLoaded) { openLinkedFold() }
            .onAppear { isOnScreen = true }
                .onDisappear { isOnScreen = false }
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
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .evenfoldSheet()
        }
        .fullScreenCover(item: $readerLink) { link in
            SafariView(url: link.url)
                .ignoresSafeArea()
        }
    }

    /// Opens the Daily Fold a widget link asked for (`LinkRouter`), if it's in today's stories.
    /// If it isn't any more (the news moved on), Today simply stays open.
    private func openLinkedFold() {
        guard let id = LinkRouter.shared.pendingFoldID, case .loaded(let articles) = viewModel.state else { return }
        guard let article = articles.first(where: { $0.id == id }) else {
            // Not here yet: wait for the rest of the feeds. Once they're all in, give up quietly.
            if viewModel.isFullyLoaded { LinkRouter.shared.pendingFoldID = nil }
            return
        }
        LinkRouter.shared.pendingFoldID = nil
        // Start from Today itself, then open the Fold (unfolded straight away, like the Daily Fold card).
        path = NavigationPath()
        path.append(ArticleRoute(article: article, startsUnfolding: true))
    }

    /// When a topic is picked, every story is in that topic.
    private var fallbackCategory: String? {
        selectedTopic == .all ? nil : selectedTopic.title
    }

    // MARK: - Title and toolbar

    /// e.g. "SATURDAY 28 NOVEMBER" above a large "Today", with the "3 new" badge next to it.
    private func titleWithDate(onShowNew: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
                .textCase(.uppercase)
                .font(.subheadline)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .accessibilityHidden(true)
            HStack(alignment: .center, spacing: EvenfoldTheme.gapMedium) {
                Text("Today")
                    .font(EvenfoldTheme.Fonts.title)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if unreadNewCount > 0 {
                    NewStoriesBadge(count: unreadNewCount, action: onShowNew)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(EvenfoldTheme.Motion.animation(EvenfoldTheme.Motion.standard, reduceMotion: reduceMotion), value: unreadNewCount)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The round ◐ button: on (white background) shows only stories covered by both sides.
    private var bothSidesButton: some View {
        Button {
            bothSidesOnly.toggle()
        } label: {
            EvenfoldMark(size: 18, color: bothSidesOnly ? EvenfoldTheme.buttonPrimaryText : EvenfoldTheme.textPrimary)
                .frame(width: 32, height: 32)
                .background {
                    Circle().fill(bothSidesOnly ? EvenfoldTheme.buttonPrimary : .clear)
                }
                .contentShape(.circle)
        }
        .sensoryFeedback(.selection, trigger: bothSidesOnly)
        .accessibilityLabel("Both sides only")
        .accessibilityValue(bothSidesOnly ? "On" : "Off")
        .accessibilityHint("Shows only stories covered by outlets from the left and the right")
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
                // A topic with no stories: offer a way out, because the topic menu above the
                // stories isn't shown when there are none. (Picking a topic reloads the news.)
                if selectedTopic != .all {
                    Button("Show all news") {
                        selectedTopic = .all
                    }
                    .buttonStyle(.glassProminent)
                    .tint(EvenfoldTheme.buttonPrimary)
                    .foregroundStyle(EvenfoldTheme.buttonPrimaryText)

                    Menu {
                        Picker("Topic", selection: $selectedTopic) {
                            ForEach(Topic.allCases.filter { $0 != selectedTopic }) { topic in
                                Label(topic.title, systemImage: topic.symbol).tag(topic)
                            }
                        }
                    } label: {
                        Label("Choose another topic", systemImage: "line.3.horizontal.decrease")
                    }
                    .buttonStyle(.glass)
                }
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

    /// The time filter, the Daily Fold card, then "More Folds" in time sections.
    @ViewBuilder
    private func loadedFeed(_ allArticles: [Article]) -> some View {
        if !viewModel.hasFolds {
            headlinesOnlyFeed
        } else {
        // Hidden ("Not Interested") and muted-topic stories are left out.
        let wanted = allArticles.filter(isWanted)
        // ◐ on: only the stories that open with Side A / Side B.
        let articles = bothSidesOnly ? wanted.filter(viewModel.hasBothSides) : wanted
        // The Daily Fold is the story covered by the most outlets (ideally from all sides), see `DailyFoldPicker`.
        // With "Both sides" picked, it's the top two-sided story if the Daily Fold itself isn't.
        let heroArticle = viewModel.dailyArticle.flatMap { daily in articles.contains(daily) ? daily : nil } ?? articles.first
        let dailyFold = heroArticle.flatMap { hero in viewModel.foldedStories[hero.id].map { DailyFold(article: hero, story: $0) } }
        let moreStories = articles.filter { $0.id != heroArticle?.id }
        // The order Fold pages move through: the Daily Fold first, then the stories the time filter
        // shows, section by section, top to bottom (the same order as on screen).
        let shownStories = TimeSectionsView<EmptyView>.grouped(moreStories, now: .now, showing: timeFilter.sections).flatMap(\.articles)
        let readingOrder = (heroArticle.map { [$0] } ?? []) + shownStories

        // The server can't be reached: a quiet note (the saved and on-device Folds still show).
        if ServerFolds.shared.isConfigured && ServerFolds.shared.isOffline {
            Label("Offline — showing saved Folds", systemImage: "wifi.slash")
                .font(EvenfoldTheme.Fonts.note)
                .foregroundStyle(EvenfoldTheme.textTertiary)
                .frame(maxWidth: .infinity)
        }

        // The time filter: All / 30 min / 1 hour / Today. It only changes the sections below,
        // never the Daily Fold card.
        Picker("Time", selection: $timeFilter) {
            ForEach(TodayTimeFilter.allCases) { filter in
                Text(filter.title).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("Show stories from")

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
                            .markedRead(readIDs.contains(heroArticle.id))
                    } else {
                        FoldedCard(article: heroArticle, fallbackCategory: fallbackCategory)
                            .showingBothSides(viewModel.hasBothSides(heroArticle))
                            .markedRead(readIDs.contains(heroArticle.id))
                    }
                }
                .matchedTransitionSource(id: heroArticle.id, in: storyTransition)
            }
            .buttonStyle(.evenfoldCard)
            // Long-press for the preview and actions (no swipes: it's a card, not a row).
            .storyActions(
                article: heroArticle,
                story: viewModel.foldedStories[heroArticle.id],
                isRead: readIDs.contains(heroArticle.id),
                isSaved: savedIDs.contains(heroArticle.id),
                fallbackCategory: fallbackCategory,
                allowsSwipes: false,
                onOpen: { path.append(ArticleRoute(article: heroArticle, startsUnfolding: true, queue: readingOrder)) },
                onHide: { hide(heroArticle) }
            )
        }

        // Big ongoing stories (Evenfold+). Hidden when there aren't any.
        DeepDivesRow()

        // "Show fewer Sport stories?" after 3 hidden stories from one topic (offered once per topic).
        if let topic = muteSuggestion {
            muteSuggestionCard(for: topic)
                .transition(.opacity)
        }

        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            SectionHeader(title: "More Folds") {
                topicMenu
            }

            // Just Now, Last Hour, Earlier Today, Yesterday (whichever the time filter shows).
            TimeSectionsView(
                articles: moreStories,
                filter: timeFilter,
                emptyMessage: bothSidesOnly ? "No stories covered by both sides here yet" : timeFilter.emptyMessage,
                onShowAll: {
                    timeFilter = .all
                    bothSidesOnly = false
                }
            ) { article, isDimmed in
                storyLink(article, queue: readingOrder, isDimmed: isDimmed)
            }
        }

        // Stories without a Fold (mostly covered by a single outlet), folded away at the bottom.
        if !viewModel.moreHeadlines.isEmpty {
            MoreHeadlinesSection(headlines: viewModel.moreHeadlines) { link in
                readerLink = ReaderLink(url: link)
            }
        }

        Text("You're all caught up. Pull down for the latest stories.")
            .font(EvenfoldTheme.Fonts.note)
            .foregroundStyle(EvenfoldTheme.textTertiary)
            .frame(maxWidth: .infinity)
            .padding(.top, EvenfoldTheme.gapSmall)
        }
    }

    /// Today for a country without Folds yet: a short note, then its headlines (open).
    @ViewBuilder
    private var headlinesOnlyFeed: some View {
        Label("Folds coming soon for \(Country.with(code: selectedCountryCode).name). Here are today's headlines.", systemImage: "hourglass")
            .font(EvenfoldTheme.Fonts.meta)
            .foregroundStyle(EvenfoldTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

        MoreHeadlinesSection(headlines: viewModel.moreHeadlines, startsOpen: true) { link in
            readerLink = ReaderLink(url: link)
        }
    }

    /// One story row that opens its Fold page. `isDimmed` for the older time sections.
    private func storyLink(_ article: Article, queue: [Article], isDimmed: Bool = false) -> some View {
        NavigationLink(value: ArticleRoute(article: article, queue: queue)) {
            StoryRow(
                // The Fold's neutral headline, or a centrist outlet's, or the story's own.
                headline: viewModel.foldedStories[article.id]?.headline ?? article.neutralTitle ?? article.title,
                // The time is shown on the right as a label, so the meta line leaves it out.
                meta: article.metaLine(fallbackCategory: fallbackCategory, includesTime: false),
                // Only when the story is folded and its outlets' leans are known.
                coverage: viewModel.foldedStories[article.id].flatMap { Coverage(story: $0) },
                imageURL: article.imageURL,
                hasBothSides: viewModel.hasBothSides(article),
                publishedAt: article.publishedAt,
                isTimeEstimated: article.isTimeEstimated == true,
                isDimmed: isDimmed,
                isRead: readIDs.contains(article.id),
                isFoldingSoon: viewModel.isFoldingSoon(article)
            )
            .matchedTransitionSource(id: article.id, in: storyTransition)
        }
        .buttonStyle(.evenfoldRow)
        // Long-press for the preview, swipe for Save / Not Interested / Read.
        .storyActions(
            article: article,
            story: viewModel.foldedStories[article.id],
            isRead: readIDs.contains(article.id),
            isSaved: savedIDs.contains(article.id),
            fallbackCategory: fallbackCategory,
            // Swipes are off for now: in testing they grabbed vertical drags and made scrolling
            // stutter. Long-press (and VoiceOver) still offer every action.
            allowsSwipes: false,
            onOpen: { path.append(ArticleRoute(article: article, queue: queue)) },
            onHide: { hide(article) }
        )
    }

    // MARK: - Read, saved and hidden stories

    private var readIDs: Set<String> { Set(readStories.map(\.storyID)) }
    private var hiddenIDs: Set<String> { Set(hiddenStories.map(\.storyID)) }
    private var savedIDs: Set<String> { Set(bookmarks.map(\.id)) }

    /// False for stories hidden with "Not Interested" and stories from a muted topic.
    private func isWanted(_ article: Article) -> Bool {
        guard !hiddenIDs.contains(article.id) else { return false }
        guard let topic = article.category else { return true }
        return !MutedTopics.list(mutedTopicsText).contains(topic)
    }

    /// The "3 new" badge only counts new stories the person hasn't read or hidden.
    private var unreadNewCount: Int {
        viewModel.newStoryIDs.filter { !readIDs.contains($0) && !hiddenIDs.contains($0) }.count
    }

    /// "Not Interested": hides the story (it slides away), shows "Hidden · Undo" for 4 seconds,
    /// and after 3 hidden stories from one topic in 7 days, offers to mute that topic (once).
    private func hide(_ article: Article) {
        let topic = article.category ?? fallbackCategory
        StoryMarks.hide(article.id, topic: topic, in: modelContext)
        justHidden = article

        toastTimer?.cancel()
        toastTimer = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            justHidden = nil
        }

        if let topic,
           !MutedTopics.list(mutedTopicsText).contains(topic),
           !MutedTopics.list(offeredTopicsText).contains(topic),
           StoryMarks.hiddenCount(topic: topic, in: modelContext) >= StoryMarks.hidesBeforeMuteSuggestion {
            offeredTopicsText = MutedTopics.adding(topic, to: offeredTopicsText)
            muteSuggestion = topic
        }
    }

    /// The small glass "Hidden · Undo" capsule at the bottom.
    private func hiddenToast(for article: Article) -> some View {
        HStack(spacing: EvenfoldTheme.gapMedium) {
            Text("Hidden")
                .foregroundStyle(EvenfoldTheme.textSecondary)
            Button("Undo") {
                StoryMarks.unhide(article.id, in: modelContext)
                toastTimer?.cancel()
                justHidden = nil
            }
            .fontWeight(.semibold)
            .foregroundStyle(EvenfoldTheme.textPrimary)
        }
        .font(EvenfoldTheme.Fonts.body)
        .padding(.horizontal, EvenfoldTheme.cardPadding)
        .frame(minHeight: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.bottom, EvenfoldTheme.gapMedium)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Story hidden")
        .accessibilityAction(named: "Undo") {
            StoryMarks.unhide(article.id, in: modelContext)
            justHidden = nil
        }
    }

    /// "Show fewer Sport stories?" with "Mute Sport" and "No thanks".
    private func muteSuggestionCard(for topic: String) -> some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            Text("Show fewer \(topic) stories?")
                .font(EvenfoldTheme.Fonts.rowTitle)
                .foregroundStyle(EvenfoldTheme.textPrimary)
            Text("You've hidden a few \(topic) stories this week. You can unmute it any time in Settings.")
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: EvenfoldTheme.gapSmall) {
                Button("Mute \(topic)") {
                    mutedTopicsText = MutedTopics.adding(topic, to: mutedTopicsText)
                    muteSuggestion = nil
                }
                .buttonStyle(.glassProminent)
                .tint(EvenfoldTheme.buttonPrimary)
                .foregroundStyle(EvenfoldTheme.buttonPrimaryText)

                Button("No thanks") {
                    muteSuggestion = nil
                }
                .buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .evenfoldCard()
    }

    private var emptyMessage: String {
        selectedTopic == .all
            ? String(localized: "There are no headlines for \(selectedCountry.name) right now. Pull down to refresh.")
            : String(localized: "There are no \(selectedTopic.title) stories for \(selectedCountry.name) right now. Try another topic.")
    }
}

extension Article {
    /// The small line under a headline, e.g. "Politics · 2h ago · BBC News".
    /// - Parameter includesTime: `false` where the time is shown as a `TimeLabel` instead.
    func metaLine(fallbackCategory: String? = nil, includesTime: Bool = true) -> String {
        [category ?? fallbackCategory, includesTime ? publishedAt?.timeAgo : nil, sourceName]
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
#Preview("Today · time sections") {
    // Stories published 5 and 25 minutes ago (Just Now), 45 minutes (Last Hour),
    // 3 hours (Earlier Today) and yesterday, from a pretend news service (no internet needed).
    NewsView(viewModel: NewsViewModel(service: PreviewNewsService()))
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
        .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}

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

/// Sample stories for the previews, at 5m, 25m, 45m, 3h and yesterday (plus the Daily Fold story).
private struct PreviewNewsService: NewsService {
    func fetchTopHeadlines(for country: Country, topic: Topic) async throws -> [Article] {
        let samples: [(minutesAgo: Double, title: String, outlet: String)] = [
            (12, "Government sets out plan for new rail lines in the north", "BBC News"),
            (5, "Parliament votes on the new rent cap bill", "BBC News"),
            (25, "Storm warning issued for the west coast", "Sky News"),
            (45, "Central bank holds interest rates at 4%", "The Guardian"),
            (180, "Teachers' unions respond to curriculum plans", "The Telegraph"),
            (26 * 60, "Rail strike called off after late-night talks", "The Independent"),
        ]
        return samples.enumerated().map { index, sample in
            Article(
                id: "preview-\(index)",
                title: sample.title,
                summary: nil,
                sourceName: sample.outlet,
                publishedAt: .now.addingTimeInterval(-sample.minutesAgo * 60),
                imageURL: nil,
                articleURL: URL(filePath: "/"),
                countryCode: country.code
            )
        }
    }

    func search(_ query: String, in country: Country) async throws -> [Article] { [] }
    func search(_ query: String, inCountries countries: [Country]) async throws -> [Article] { [] }
}
