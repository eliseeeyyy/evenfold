import Foundation
import Observation
import WidgetKit

/// Holds the news for the main screen and loads it from a `NewsService`.
/// The view watches this object and redraws whenever `state` changes.
@Observable
final class NewsViewModel {

    /// Everything the news screen can be showing.
    enum State {
        case loading
        case loaded([Article])
        case empty
        case error(String)
    }

    private(set) var state: State = .loading

    /// The stories on screen right now (empty while loading or on error).
    var articles: [Article] {
        if case .loaded(let articles) = state {
            return articles
        }
        return []
    }

    /// Folds that are already made for stories on screen, by article ID.
    /// Lets Today show the Daily Fold card and each row's coverage bar.
    private(set) var foldedStories: [String: FoldStory] = [:]

    /// The story `DailyFoldPicker` chose for the top of Today (most outlets, ideally from all sides).
    private var dailyArticleID: String?
    /// True while the Daily Fold is being picked and there's no saved pick yet.
    /// The top card shows a shimmering placeholder meanwhile, so it never jumps from one story to another.
    private(set) var isPickingDailyFold = false
    /// Each story's centrist headline (see `DailyFoldPicker`), by article ID.
    private var neutralTitles: [String: String] = [:]
    /// The stories covered by a left-side and a right-side outlet (see `DailyFoldPicker`).
    private(set) var bothSidesIDs: Set<String> = []
    /// How many outlets cover each story (see `DailyFoldPicker`), for the Lock Screen widget.
    private var outletCounts: [String: Int] = [:]

    /// True if the story opens with Side A / Side B: its Fold has both sides, or (before it's
    /// folded) outlets from the left side and the right side cover it.
    func hasBothSides(_ article: Article) -> Bool {
        if let story = foldedStories[article.id] { return story.hasBothSides }
        return bothSidesIDs.contains(article.id)
    }

    /// Today's pick and centrist headlines, saved for 30 minutes per country, so reopening
    /// the app shows the same top story straight away.
    private struct SavedPick: Codable {
        let articleID: String
        let neutralTitles: [String: String]
        /// `nil` in picks saved before "Both sides" existed.
        var bothSides: [String]? = nil
    }
    private static let savedPicks = ResultCache<SavedPick>(name: "daily-fold-pick-v2", maxAge: 30 * 60)

    /// The story at the top of Today. `nil` while it's being picked (the card shows a placeholder).
    var dailyArticle: Article? {
        guard !isPickingDailyFold else { return nil }
        return articles.first { $0.id == dailyArticleID } ?? articles.first
    }

    /// The Daily Fold card's Fold, once the top story has been folded.
    var dailyFold: DailyFold? {
        guard let article = dailyArticle, let story = foldedStories[article.id] else { return nil }
        return DailyFold(article: article, story: story)
    }

    /// Just the IDs of the stories on screen, so the view can notice when new ones arrive.
    var articleIDs: [String] {
        articles.map(\.id)
    }

    /// The news provider. Pass a different one here to switch APIs.
    private let service: NewsService

    // MARK: New stories while reading

    /// The stories the last check found that aren't on screen yet. Today's "3 new" badge counts
    /// the ones the person hasn't read or hidden. Empty hides the badge.
    private(set) var newStoryIDs: [String] = []
    /// The fresh list from the last check, waiting until the person taps "3 new" (or pulls to refresh),
    /// so the list never moves while they're reading.
    private var waitingArticles: [Article]?
    /// The country and topic on screen, so the check asks for the same ones.
    private var shownCountryCode: String?
    private var shownTopic: Topic = .all

    /// Called while Today is open (every minute with the server, every 5 minutes otherwise): gets the
    /// latest stories (from the server, or from the same feeds the app already uses, no NewsData
    /// requests), and counts the ones that aren't on screen yet.
    /// Nothing on screen changes; the "3 new" badge appears instead.
    func checkForNewStories() async {
        guard case .loaded(let shown) = state, let countryCode = shownCountryCode else { return }
        let topic = shownTopic
        // Today from the server: count the new Folds and "Folding soon" stories, and wait for a tap
        // on "3 new" to show them.
        if ServerFolds.shared.isConfigured {
            guard await ServerFolds.shared.loadToday(countryCode), countryCode == shownCountryCode, topic == shownTopic,
                  let today = ServerFolds.shared.today(for: countryCode) else { return }
            let shownIDs = Set(shown.map(\.id))
            // "Folding soon" rows are only shown under "All", and only while under 30 minutes old.
            let soon = today.foldingSoon.filter { ($0.date ?? .distantPast) > .now.addingTimeInterval(-Self.foldingSoonFor) }
            let rowIDs = today.folds.map(\.rowID) + (topic == .all ? soon.compactMap(\.article?.id) : [])
            let newIDs = rowIDs.filter { !shownIDs.contains($0) }
            newsLog("\(countryCode): check for new Folds found \(newIDs.count)")
            guard !newIDs.isEmpty else { return }
            waitingToday = today
            newStoryIDs = newIDs
            return
        }
        guard let latest = try? await service.fetchTopHeadlines(
            for: Country.with(code: countryCode), topic: topic, refresh: true, onUpdate: { _ in }
        ), !Task.isCancelled, countryCode == shownCountryCode, topic == shownTopic else { return }

        let shownIDs = Set(shown.map(\.id))
        let newIDs = latest.map(\.id).filter { !shownIDs.contains($0) }
        newsLog("\(countryCode): check for new stories found \(newIDs.count)")
        guard !newIDs.isEmpty else { return }
        waitingArticles = latest
        newStoryIDs = newIDs
    }

    /// Puts the waiting new stories on screen (after a tap on "3 new") and hides the badge.
    /// The Daily Fold stays the same while it's still in the list.
    func showNewStories() async {
        if let today = waitingToday {
            waitingToday = nil
            newStoryIDs = []
            show(today, topic: shownTopic)
            return
        }
        guard let latest = waitingArticles, let countryCode = shownCountryCode else { return }
        waitingArticles = nil
        newStoryIDs = []
        state = .loaded(withNeutralTitles(latest))
        refreshFoldedStories()
        if shownTopic == .all {
            // Centrist headlines and "Both sides" for the new stories.
            _ = await pickDailyFold(from: latest, in: Country.with(code: countryCode))
        }
    }

    /// True once every feed has arrived (not just the first few), so the list is complete.
    var isFullyLoaded: Bool { loadedKey != nil }

    /// The country + topic whose news is currently on screen, e.g. "de-politics".
    /// Used to avoid downloading the same news again when you come back to Home.
    private var loadedKey: String?

    init(service: NewsService = CombinedNewsService()) {
        self.service = service
    }

    /// Loads news only if this country and topic aren't already on screen.
    /// Called when Home appears, so going back from an article (or switching tabs)
    /// keeps your place and doesn't use up API requests.
    func loadIfNeeded(countryCode: String, topic: Topic) async {
        guard Self.key(countryCode, topic) != loadedKey else { return }
        await loadNews(countryCode: countryCode, topic: topic)
    }

    /// Always downloads fresh headlines (used by pull to refresh and "Try Again").
    /// - Parameter showSpinner: Pass `false` for pull to refresh, so the
    ///   current list stays on screen while new stories download.
    func loadNews(countryCode: String, topic: Topic, showSpinner: Bool = true) async {
        let start = ContinuousClock.now
        var shownEarly = false
        defer { newsLog("\(countryCode): all stories on screen after \(secondsSince(start)) (\(articles.count) stories)") }
        // Forget the old news until the new news has arrived successfully.
        loadedKey = nil
        // A fresh load replaces anything waiting behind the "3 new" badge.
        waitingArticles = nil
        waitingToday = nil
        newStoryIDs = []
        shownCountryCode = countryCode
        shownTopic = topic

        if showSpinner {
            state = .loading
        }

        // Today comes from the server. The phone's own feeds (below) are only a backup for when
        // there's no server answer at all: not set up, or offline with nothing saved.
        if ServerFolds.shared.isConfigured, await loadFromServer(countryCode: countryCode, topic: topic, start: start) {
            return
        }
        moreHeadlines = []
        foldingSoonIDs = []
        hasFolds = true

        // Today's pick from the last 30 minutes, if there is one: shown straight away.
        let savedPick = topic == .all ? Self.savedPicks.value(for: countryCode) : nil
        dailyArticleID = savedPick?.articleID
        neutralTitles = savedPick?.neutralTitles ?? neutralTitles
        bothSidesIDs = Set(savedPick?.bothSides ?? Array(bothSidesIDs))
        isPickingDailyFold = topic == .all && savedPick == nil

        do {
            let country = Country.with(code: countryCode)
            // Pull to refresh (no spinner) always downloads fresh stories.
            let articles = try await service.fetchTopHeadlines(for: country, topic: topic, refresh: !showSpinner) { [weak self] soFar in
                // Saved stories, or the first feeds to arrive: show them now, the rest join later.
                guard let self, !soFar.isEmpty else { return }
                if !shownEarly {
                    newsLog("\(countryCode): first stories on screen after \(secondsSince(start))")
                    shownEarly = true
                }
                self.state = .loaded(self.withNeutralTitles(soFar))
                self.refreshFoldedStories()
            }
            state = articles.isEmpty ? .empty : .loaded(withNeutralTitles(articles))
            loadedKey = Self.key(countryCode, topic)
            refreshFoldedStories()

            // Only now, with the list on screen, quietly fold the top few stories in the
            // background (one at a time), so Unfold on them is instant. Only for "All",
            // so switching topic chips doesn't use up news requests on every tap.
            if topic == .all {
                // The saved pick dropped out of the list (e.g. after a refresh)? Pick again.
                if !articles.contains(where: { $0.id == dailyArticleID }) {
                    isPickingDailyFold = true
                }
                // Pick the Daily Fold, then fold it first, so its card is ready soonest.
                let pick = await pickDailyFold(from: articles, in: country)
                let order = pick.map { pick in [pick] + articles.filter { $0.id != pick.id } } ?? articles
                // DEBUG: print how today's top 3 stories are matched with other outlets ("[Match]").
                StoryGrouper.storiesToLog = Set(order.prefix(3).map(\.id))
                // Each finished Fold shows up on Today straight away.
                FoldCoordinator.shared.prefold(order, in: country) { [weak self] article, story in
                    self?.foldedStories[article.id] = story
                    // The Daily Fold's own neutral headline is ready: update the Lock Screen.
                    self?.updateWidgetSnapshot()
                }
            }
        } catch is CancellationError {
            // The user switched country (or left the screen) mid-load. Nothing to show.
            isPickingDailyFold = false
        } catch let error as URLError where error.code == .cancelled {
            // Same as above, but reported by URLSession.
        } catch let error as NewsServiceError {
            state = .error(error.localizedDescription)
            isPickingDailyFold = false
        } catch {
            state = .error(String(localized: "Couldn't load news. Try again."))
            isPickingDailyFold = false
        }
    }

    // MARK: - Today from the server

    /// Stories with no Fold, for the collapsed "More headlines" section at the bottom of Today.
    private(set) var moreHeadlines: [ServerHeadline] = []
    /// Stories about to be folded (2+ outlets, under 30 minutes old). Their rows say "Folding soon".
    private(set) var foldingSoonIDs: Set<String> = []
    /// False for countries without Folds yet: Today shows their headlines only, with "Folds coming soon".
    private(set) var hasFolds = true
    /// A new answer from the server, waiting behind the "3 new" badge.
    private var waitingToday: TodayAnswer?

    /// How long a story with 2+ outlets says "Folding soon": the server folds it in its next run.
    static let foldingSoonFor: TimeInterval = 30 * 60

    /// True if this story's row should say "Folding soon": it's about to be folded and under 30 minutes old.
    func isFoldingSoon(_ article: Article, now: Date = .now) -> Bool {
        foldingSoonIDs.contains(article.id) && (article.publishedAt ?? .distantPast) > now.addingTimeInterval(-Self.foldingSoonFor)
    }

    /// Shows Today from the server: the saved answer straight away, then the new one.
    /// Returns false only when there's nothing to show at all (no saved answer and no server answer).
    private func loadFromServer(countryCode: String, topic: Topic, start: ContinuousClock.Instant) async -> Bool {
        let server = ServerFolds.shared
        if let saved = server.today(for: countryCode) {
            show(saved, topic: topic)
            newsLog("\(countryCode): saved Today on screen after \(secondsSince(start))")
        }
        await server.loadToday(countryCode)
        // Switched country or topic meanwhile: that load shows its own answer.
        guard countryCode == shownCountryCode, topic == shownTopic else { return true }
        guard let today = server.today(for: countryCode) else { return false }
        show(today, topic: topic)
        loadedKey = Self.key(countryCode, topic)
        return true
    }

    /// Puts the server's answer on screen: one row per Fold (newest first, for the time sections),
    /// the stories folding soon, the Daily Fold at the top, and "More headlines" for the rest.
    private func show(_ today: TodayAnswer, topic: Topic) {
        let now = Date.now
        var list: [Article] = []
        var folded: [String: FoldStory] = [:]
        for fold in today.folds where Self.fold(fold, matches: topic) {
            guard let article = fold.article else { continue }
            list.append(article)
            folded[article.id] = fold.story
        }
        // "Folding soon" only while under 30 minutes old; after that the story joins "More headlines".
        let isRecent = { (headline: ServerHeadline) in (headline.date ?? .distantPast) > now.addingTimeInterval(-Self.foldingSoonFor) }
        let soon = today.foldingSoon.filter(isRecent)
        let late = today.foldingSoon.filter { !isRecent($0) }
        // Topics are only known once a story is folded, so these show under "All" only.
        if topic == .all {
            list += soon.compactMap(\.article)
            moreHeadlines = (late + today.moreHeadlines).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        } else {
            moreHeadlines = []
        }
        foldingSoonIDs = Set(soon.map(\.link))
        list.sort { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }

        foldedStories = folded
        bothSidesIDs = Set(folded.filter { $0.value.hasBothSides }.map(\.key))
        outletCounts = folded.mapValues(\.sources.count)
        dailyArticleID = today.dailyFold?.rowID
        isPickingDailyFold = false
        hasFolds = today.hasFolds ?? true
        // A country without Folds still has its headlines to show.
        state = list.isEmpty && moreHeadlines.isEmpty ? .empty : .loaded(list)
        updateWidgetSnapshot()
    }

    /// True if the Fold belongs under this topic chip (by the category the server gave it).
    private static func fold(_ fold: ServerFold, matches topic: Topic) -> Bool {
        switch topic {
        case .all: true
        case .politics: fold.category == "Politics"
        case .business: fold.category == "Economy"
        case .technology: fold.category == "Technology"
        case .science: ["Technology", "Health", "Climate"].contains(fold.category)
        case .health: fold.category == "Health"
        case .environment: fold.category == "Climate"
        case .sports: fold.category == "Sport"
        case .world: fold.isInternational || fold.category == "World"
        }
    }

    // MARK: - Lock Screen widget

    /// Saves today's summary for the Lock Screen widgets (see `WidgetSnapshot`) and asks
    /// WidgetKit to redraw them. Only for the "All" topic (what Today normally shows), and only
    /// when something changed, so the widgets aren't woken up for nothing.
    func updateWidgetSnapshot() {
        guard shownTopic == .all, !isPickingDailyFold, let daily = dailyArticle else { return }
        let headline = foldedStories[daily.id]?.headline ?? daily.neutralTitle
            // Only left-side or right-side outlets cover it: never show their own headline.
            ?? String(localized: "Today's Daily Fold is ready")
        let halfHourAgo = Date.now.addingTimeInterval(-30 * 60)
        let snapshot = WidgetSnapshot(
            dailyFoldID: daily.id,
            neutralHeadline: headline,
            category: foldedStories[daily.id]?.category ?? daily.category,
            outletCount: outletCounts[daily.id] ?? foldedStories[daily.id]?.sources.count ?? 1,
            hasBothSides: hasBothSides(daily),
            newStoriesLast30Min: articles.filter { ($0.publishedAt ?? .distantPast) >= halfHourAgo }.count,
            updatedAt: .now
        )
        if let saved = WidgetSnapshot.load(), saved.hasSameContent(as: snapshot) { return }
        guard snapshot.save() else {
            newsLog("Couldn't save the widget snapshot (is the App Group turned on?)")
            return
        }
        WidgetCenter.shared.reloadAllTimelines()
        newsLog("Widget snapshot saved: \"\(snapshot.neutralHeadline)\" · \(snapshot.outletCount) outlets · \(snapshot.newStoriesLast30Min) new")
    }

    /// The stories with their centrist headlines filled in.
    private func withNeutralTitles(_ articles: [Article]) -> [Article] {
        articles.map { article in
            var article = article
            article.neutralTitle = neutralTitles[article.id]
            return article
        }
    }

    /// Chooses today's Daily Fold and every story's centrist headline (see `DailyFoldPicker`).
    /// A pick saved in the last 30 minutes is kept, so the top card doesn't change.
    /// Uses the country's feeds, which are already downloaded, so it costs no extra requests.
    private func pickDailyFold(from articles: [Article], in country: Country) async -> Article? {
        defer { isPickingDailyFold = false }
        // Every recent story in the country's feeds, to see who covers what. If that fails, try
        // once more; if it fails again, use just the list (and don't save that weaker answer).
        var feedStories = try? await service.coverageCandidates(for: "", in: country)
        if feedStories == nil, !Task.isCancelled {
            feedStories = try? await service.coverageCandidates(for: "", in: country)
        }
        let hasFullPool = feedStories != nil
        let pool = feedStories ?? articles
        let result = await DailyFoldPicker.pick(from: articles, pool: pool)
        // Switched country (or left Today) meanwhile: this pick is for a list that's gone.
        guard !Task.isCancelled else { return nil }
        neutralTitles.merge(result.neutralTitles) { _, new in new }
        bothSidesIDs = result.bothSides
        outletCounts.merge(result.outletCounts) { _, new in new }
        #if DEBUG
        if country.code == "gb" {
            print("[Sides] gb: \(result.bothSides.count) of \(articles.count) stories today have both sides (compared with \(pool.count) recent stories\(hasFullPool ? "" : ", feeds unavailable: list only"))")
        }
        #endif
        state = .loaded(withNeutralTitles(articles))

        // Keep the saved pick if it's still in the list; otherwise use the new one.
        let kept = articles.first { $0.id == dailyArticleID }
        let pick = kept ?? result.choice?.article
        dailyArticleID = pick?.id
        if let choice = result.choice, kept == nil {
            newsLog("Daily Fold for \(country.code): \"\(choice.article.title)\" · \(choice.outlets.count) outlets\(choice.coversAllSides ? ", all sides" : "") \(choice.outlets)")
        }
        updateWidgetSnapshot()
        if let pick, hasFullPool {
            Self.savedPicks.save(SavedPick(articleID: pick.id, neutralTitles: result.neutralTitles, bothSides: Array(result.bothSides)), for: country.code)
        }
        return pick.map { pick in withNeutralTitles([pick])[0] }
    }

    /// Looks up which stories on screen already have a saved Fold
    /// (e.g. after coming back from unfolding one).
    func refreshFoldedStories() {
        // One search for all of them (this runs often, e.g. each time another feed arrives).
        foldedStories = FoldCoordinator.shared.savedFolds(for: articles)
        // A Fold made on its page (e.g. the Daily Fold) gives the widget its neutral headline.
        updateWidgetSnapshot()
    }

    /// Combines country and topic into one value, e.g. "de-politics".
    private static func key(_ countryCode: String, _ topic: Topic) -> String {
        "\(countryCode)-\(topic.rawValue)"
    }
}

/// The story shown on the Daily Fold card: the article (to open) and its Fold (to show).
struct DailyFold {
    let article: Article
    let story: FoldStory
}
