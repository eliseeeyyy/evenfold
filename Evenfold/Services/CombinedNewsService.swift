import Foundation

/// The news service the whole app uses.
/// - **Headlines, Search and Topics, for every country (the UK too):** the free RSS feeds of
///   outlets based there (`RSSNewsService`, listed in `RSSFeeds.json`).
/// - **NewsData, only for Folds:** when the feeds have fewer than 2 other outlets covering a
///   UK story, NewsData is asked once for more (saved for 6 hours, see `backupCoverage`).
///
/// Why: the feeds have no daily limit and cover outlets across the political spectrum, while
/// NewsData's free allowance runs out quickly. The views only see the `NewsService` protocol.
struct CombinedNewsService: NewsService {

    /// NewsData, with the "out of credits: wait an hour" rule (`FallbackNewsService`).
    private let newsData = FallbackNewsService()
    private let feeds = RSSNewsService()

    /// Each country's headlines are saved for 30 minutes, so switching back and forth is instant.
    /// Older ones (up to a day) are still shown straight away while fresh ones download.
    /// ("headlines-v2": a new name, so UK lists saved earlier from NewsData are never shown.)
    private static let headlinesCache = ResultCache<[Article]>(name: "headlines-v2", maxAge: 30 * 60)
    /// What NewsData found when the feeds didn't have enough coverage of a story, by search.
    /// Saved for 6 hours, so the same story never costs a second request.
    private static let backupCache = ResultCache<[Article]>(name: "uk-newsdata-backup", maxAge: 6 * 60 * 60)

    func fetchTopHeadlines(for country: Country, topic: Topic) async throws -> [Article] {
        try await fetchTopHeadlines(for: country, topic: topic, refresh: false) { _ in }
    }

    func fetchTopHeadlines(for country: Country, topic: Topic, refresh: Bool, onUpdate: @escaping ([Article]) -> Void) async throws -> [Article] {
        let key = "\(country.code)-\(topic.rawValue)"
        let saved = refresh ? nil : Self.headlinesCache.savedValue(for: key)
        if let saved {
            // Saved less than 30 minutes ago: use it, no download needed.
            if saved.isFresh { return saved.value }
            // Older: show it straight away, then quietly get fresh stories.
            onUpdate(saved.value)
        }
        if refresh {
            RSSNewsService.forgetRecentFeeds()
        }

        do {
            // With nothing on screen yet, show each feed's stories as soon as they arrive.
            // (With saved stories on screen, wait for the full list so the screen doesn't shrink.)
            let showEarly: (([Article]) -> Void)? = saved == nil && !refresh ? onUpdate : nil
            let articles = try await feeds.fetchTopHeadlines(for: country, topic: topic, onProgress: showEarly)
            // Only keep a result worth keeping (an empty one is tried again next time).
            if !articles.isEmpty {
                Self.headlinesCache.save(articles, for: key)
            }
            return articles
        } catch {
            // Offline? The older saved stories are better than an error.
            if let saved, !(error is CancellationError) { return saved.value }
            throw error
        }
    }

    /// Downloads the country's headlines into the cache when the app opens,
    /// so Today has them ready. Does nothing if they were saved in the last 30 minutes.
    func prefetchHeadlines(for country: Country) async {
        _ = try? await fetchTopHeadlines(for: country, topic: .all)
    }

    // MARK: - Searching

    /// The Search screen: the country's feeds.
    func search(_ query: String, in country: Country) async throws -> [Article] {
        try await feeds.search(query, in: country)
    }

    /// Several countries at once (the Topics tab): their feeds.
    func search(_ query: String, inCountries countries: [Country]) async throws -> [Article] {
        try await feeds.search(query, inCountries: countries)
    }

    /// For Folds: every story from the last 48 hours in the country's feeds
    /// (plus the Europe-wide ones). `StoryGrouper` picks out the same story.
    func coverageCandidates(for query: String, in country: Country) async throws -> [Article] {
        try await feeds.recentArticles(in: country)
    }

    /// For Folds, when the feeds have fewer than 2 other outlets: NewsData (UK only).
    /// Asked at most once per story: the answer (even an empty one) is saved for 6 hours.
    /// Nothing while NewsData is out of credits (the app waits an hour before asking again).
    func backupCoverage(for query: String, in country: Country) async -> [Article] {
        guard country.code == "gb" else { return [] }
        if let saved = Self.backupCache.value(for: query) {
            return saved
        }
        guard !FallbackNewsService.isUsingBackup else { return [] }
        do {
            let found = try await newsData.search(query, in: country)
            // If that request found NewsData out of credits, the answer came from the feeds: don't keep it.
            guard !FallbackNewsService.isUsingBackup else { return [] }
            Self.backupCache.save(found, for: query)
            return found
        } catch {
            // NewsData didn't work (e.g. offline): the feeds' stories are still used.
            return []
        }
    }
}
