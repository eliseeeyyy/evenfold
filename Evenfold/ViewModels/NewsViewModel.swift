import Foundation
import Observation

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

        if showSpinner {
            state = .loading
        }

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
        if let pick, hasFullPool {
            Self.savedPicks.save(SavedPick(articleID: pick.id, neutralTitles: result.neutralTitles, bothSides: Array(result.bothSides)), for: country.code)
        }
        return pick.map { pick in withNeutralTitles([pick])[0] }
    }

    /// Looks up which stories on screen already have a saved Fold
    /// (e.g. after coming back from unfolding one).
    func refreshFoldedStories() {
        var found: [String: FoldStory] = [:]
        for article in articles {
            if let story = FoldCoordinator.shared.savedFold(for: article) {
                found[article.id] = story
            }
        }
        foldedStories = found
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
