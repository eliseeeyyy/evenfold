import Foundation

/// Gets news from free RSS feeds (see `RSSFeeds`). No API key, no daily limit.
///
/// It works like NewsData for the rest of the app, with two differences:
/// - It only knows the outlets listed in `RSSFeeds`.
/// - "Search" looks through those feeds' latest headlines, not the whole web.
///
/// How it stays fast:
/// - All feeds download at the same time, and each one gets at most 5 seconds.
/// - Stories can be shown as soon as the first feed arrives (`onProgress`).
/// - Reading the XML and tidying the stories happens in the background, never on the main thread.
/// - Only each feed's 15 newest stories from the last 48 hours are kept.
struct RSSNewsService: NewsService {

    /// Downloaded feeds are kept for 10 minutes, so searching several times in a row
    /// (e.g. folding a few stories) doesn't download the same feeds again.
    /// Keyed by the feed's address and the limits it was read with (see `Limits`).
    private static var recentFeeds: [String: (downloadedAt: Date, articles: [Article])] = [:]
    private let feedMaxAge: TimeInterval = 10 * 60
    /// Feeds downloading right now. If two parts of the app ask for the same feed at once
    /// (e.g. the launch prefetch and the Today screen), they share one download.
    private static var downloading: [String: Task<[Article], Never>] = [:]
    /// Stories older than this (48 hours) are left out.
    nonisolated static let maxAge: TimeInterval = 48 * 60 * 60
    /// The most stories kept from one feed (its newest ones). Enough for finding other
    /// outlets' coverage of a story; the headline list only shows 15 per outlet.
    nonisolated static let storiesPerFeed = 40
    /// The most stories the headline list shows from one outlet.
    private static let headlinesPerOutlet = 15

    /// How much of a feed is kept: stories up to `maxAge` old, at most `maxStories` of them.
    nonisolated struct Limits: Sendable {
        let maxAge: TimeInterval
        let maxStories: Int

        /// For Today and Folds: the last 48 hours, the 40 newest stories.
        static let standard = Limits(maxAge: RSSNewsService.maxAge, maxStories: RSSNewsService.storiesPerFeed)
        /// For "How Europe sees it": every story from the last 72 hours, however many there are.
        static let wide = Limits(maxAge: 72 * 60 * 60, maxStories: .max)
    }

    /// The connection used for feeds. A feed that takes longer than 5 seconds in total
    /// is given up on, so one slow outlet never holds up the whole screen.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 5
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    /// True if there are backup feeds for this country.
    static func hasFeeds(for country: Country) -> Bool {
        !(RSSFeeds.byCountry[country.code] ?? []).isEmpty
    }

    /// Forgets the feeds downloaded in the last 10 minutes (used by pull to refresh).
    static func forgetRecentFeeds() {
        recentFeeds = [:]
    }

    // MARK: - NewsService

    func fetchTopHeadlines(for country: Country, topic: Topic) async throws -> [Article] {
        try await fetchTopHeadlines(for: country, topic: topic, onProgress: nil)
    }

    /// A country's headlines.
    /// - Parameter onProgress: Called with the stories so far each time another feed arrives,
    ///   so the list can be shown before the slowest feed is done.
    func fetchTopHeadlines(for country: Country, topic: Topic, onProgress: (([Article]) -> Void)?) async throws -> [Article] {
        let articles = try await latestArticles(in: [country], forHeadlines: true) { soFar in
            onProgress?(Self.headlines(from: soFar, topic: topic))
        }
        let headlines = Self.headlines(from: articles, topic: topic)
        if topic == .all, ["gb", "de", "fr"].contains(country.code) {
            Self.logBalance(of: headlines, countryCode: country.code)
        }
        return headlines
    }

    /// Picks the stories for one topic's headline list.
    private static func headlines(from articles: [Article], topic: Topic) -> [Article] {
        // A country's headlines are about that country, so world stories only show under "World".
        // Sport only shows under "Sports". Feeds don't have topics like NewsData,
        // so the other topics match by headline words.
        let picked = articles.filter { article in
            let isSport = article.category == sportCategory
            switch topic {
            case .world: return article.isWorldNews
            case .all: return !article.isWorldNews && !isSport
            case .sports: return !article.isWorldNews && (isSport || matches(article, topic: .sports))
            default: return !article.isWorldNews && !isSport && matches(article, topic: topic)
            }
        }
        return mixedSelection(of: picked)
    }

    /// Feeds can have hundreds of stories, which is too many for one screen, so the list is
    /// built in rounds. Each round takes one story from each lean group in turn:
    /// the left side (left + centreLeft), the centre, the right side (centreRight + right),
    /// then outlets whose lean is unknown. Inside a group, outlets take turns too, so no outlet
    /// dominates. At most 15 from one outlet and 50 in all.
    /// The finished list is shown newest first, so the top story isn't always from the same side.
    private static func mixedSelection(of articles: [Article], total: Int = 50) -> [Article] {
        // Each outlet's stories, newest first (`articles` is already newest first), at most 15.
        var storiesByOutlet = Dictionary(grouping: articles, by: \.sourceName)
            .mapValues { Array($0.prefix(headlinesPerOutlet)) }

        // Each group's outlets, sorted by name so the result is the same every time.
        let groups = RSSFeed.Lean.Group.allCases.map { group in
            storiesByOutlet.keys.filter { RSSFeeds.lean(of: $0).group == group }.sorted()
        }
        // Which outlet in each group has the next turn.
        var nextOutlet = Array(repeating: 0, count: groups.count)

        var picked: [Article] = []
        while picked.count < total {
            var pickedThisRound = false
            for (index, outlets) in groups.enumerated() where picked.count < total {
                // The group's next outlet that still has a story left.
                for _ in outlets.indices {
                    let outlet = outlets[nextOutlet[index] % outlets.count]
                    nextOutlet[index] += 1
                    if let story = storiesByOutlet[outlet]?.first {
                        storiesByOutlet[outlet]?.removeFirst()
                        picked.append(story)
                        pickedThisRound = true
                        break
                    }
                }
            }
            // Every outlet has run out of stories.
            if !pickedThisRound { break }
        }
        return picked.sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
    }

    /// DEBUG: prints how many stories in a country's Today list come from each lean group,
    /// e.g. "[Balance] gb: left side 13 · centre 13 · right side 13 · unknown 11 (50 stories)".
    private static func logBalance(of articles: [Article], countryCode: String) {
        #if DEBUG
        var counts: [RSSFeed.Lean.Group: Int] = [:]
        for article in articles {
            counts[RSSFeeds.lean(of: article.sourceName).group, default: 0] += 1
        }
        let line = RSSFeed.Lean.Group.allCases.map { group in
            let name = switch group {
            case .leftSide: "left side"
            case .centre: "centre"
            case .rightSide: "right side"
            case .unknown: "unknown"
            }
            return "\(name) \(counts[group, default: 0])"
        }.joined(separator: " · ")
        print("[Balance] \(countryCode): \(line) (\(articles.count) stories)")
        #endif
    }

    /// Every story from the last 48 hours in this country's feeds, plus the Europe-wide ones,
    /// newest first. Used to find other outlets' coverage of a story.
    func recentArticles(in country: Country) async throws -> [Article] {
        try await latestArticles(in: [country])
    }

    func search(_ query: String, in country: Country) async throws -> [Article] {
        try await latestArticles(in: [country]).filter { Self.title($0.title, matches: query) }
    }

    func search(_ query: String, inCountries countries: [Country]) async throws -> [Article] {
        try await latestArticles(in: countries).filter { Self.title($0.title, matches: query) }
    }

    // MARK: - Downloading feeds

    /// The latest stories from every feed in these countries, newest first.
    /// All feeds download at the same time, so it's quick.
    /// - Parameters:
    ///   - forHeadlines: Leave out "search only" feeds, whose world and home news
    ///     can't be told apart (used for a country's headline list). Searches also read the
    ///     Europe-wide feeds (Euronews, Politico Europe), so a story has more outlets to compare.
    ///   - onProgress: Called with everything so far each time a feed arrives.
    private func latestArticles(
        in countries: [Country],
        forHeadlines: Bool = false,
        onProgress: (([Article]) -> Void)? = nil
    ) async throws -> [Article] {
        var jobs: [(feed: RSSFeed, countryCode: String?)] = countries.flatMap { country in
            (RSSFeeds.byCountry[country.code] ?? [])
                .filter { !forHeadlines || $0.kind != .searchOnly }
                .map { (feed: $0, countryCode: Optional(country.code)) }
        }
        guard !jobs.isEmpty else { return [] }
        // Europe-wide outlets don't belong to one country.
        jobs += RSSFeeds.europeWide.map { (feed: $0, countryCode: nil) }
        // For a country's headlines, only their stories about that country count, e.g. a
        // Euronews story with "Germany" or "Berlin" in its headline joins Germany's list.
        let countryWords = forHeadlines ? countries.flatMap { RSSFeeds.words(for: $0.code) } : []
        let headlineCountry = countries.first?.code

        var all: [Article] = []
        await withTaskGroup(of: [Article].self) { group in
            for job in jobs {
                group.addTask {
                    let found = await articles(from: job.feed, countryCode: job.countryCode)
                    guard forHeadlines, job.countryCode == nil else { return found }
                    return Self.mentioning(countryWords, in: found, countryCode: headlineCountry)
                }
            }
            // Feeds arrive in whatever order they finish, fastest first.
            for await articles in group where !articles.isEmpty {
                all += articles
                onProgress?(Self.tidied(all, mergeSimilar: forHeadlines))
            }
        }

        // One feed failing is fine; all of them failing means we're probably offline.
        if all.isEmpty {
            throw NewsServiceError.apiError(String(localized: "Couldn't load the backup news feeds. Check your internet connection."))
        }
        return Self.tidied(all, mergeSimilar: forHeadlines)
    }

    /// Europe-wide stories whose headline names the country, marked as that country's home news.
    nonisolated private static func mentioning(_ words: [String], in articles: [Article], countryCode: String?) -> [Article] {
        guard !words.isEmpty else { return [] }
        return articles.compactMap { article in
            let title = article.title
            // Whole words only, so "UK" doesn't match "Ukraine".
            let titleWords = Set(title.split { !$0.isLetter }.map(String.init))
            let isAbout = words.contains { word in
                word.contains(" ") ? title.contains(word) : titleWords.contains(word)
            }
            guard isAbout else { return nil }
            var local = article
            local.countryCode = countryCode
            local.isWorldNews = false
            return local
        }
    }

    /// Newest first, each story once.
    /// - Parameter mergeSimilar: Also drop headlines that are nearly the same as a newer one
    ///   (for the headline list). Searches keep them, because a Fold needs every outlet's version.
    private static func tidied(_ articles: [Article], mergeSimilar: Bool) -> [Article] {
        var seenIDs = Set<String>()
        var seenTitles = Set<String>()
        var keptWords: [Set<String>] = []

        return articles
            .sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
            .filter { article in
                // The same story in two feeds of one outlet (same ID), or posted twice with
                // the same headline (compared ignoring capitals and punctuation).
                let simpleTitle = article.title.lowercased().filter { $0.isLetter || $0.isNumber }
                guard seenIDs.insert(article.id).inserted, seenTitles.insert(simpleTitle).inserted else {
                    return false
                }
                guard mergeSimilar else { return true }
                // A headline that says nearly the same as one already kept.
                let words = mainWords(of: article.title)
                if keptWords.contains(where: { isSimilar($0, words) }) { return false }
                keptWords.append(words)
                return true
            }
    }

    /// The longer words of a headline, lowercased, e.g. "Germany raises the minimum wage"
    /// gives ["germany", "raises", "minimum", "wage"]. Short words like "the" don't count.
    private static func mainWords(of title: String) -> Set<String> {
        Set(title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 4 })
    }

    /// Two headlines are about the same thing if at least 80% of the shorter one's
    /// main words are also in the other one.
    private static func isSimilar(_ a: Set<String>, _ b: Set<String>) -> Bool {
        guard a.count >= 3, b.count >= 3 else { return false }
        let shared = a.intersection(b).count
        return Double(shared) >= 0.8 * Double(min(a.count, b.count))
    }

    /// Downloads and reads any one feed, e.g. an outlet's feed for "How Europe sees it".
    /// Returns no articles if it fails.
    /// - Parameter limits: How much of the feed to keep (`.wide` keeps everything from the last 72 hours).
    func articles(fromFeedAt url: URL, outlet: String, countryCode: String, limits: Limits = .standard) async -> [Article] {
        await articles(from: RSSFeed(outlet: outlet, url: url, kind: .searchOnly), countryCode: countryCode, limits: limits)
    }

    /// One feed's stories: from the last 10 minutes if we have them, otherwise downloaded.
    /// Returns no articles if it fails, so one broken feed never stops the others.
    private func articles(from feed: RSSFeed, countryCode: String?, limits: Limits = .standard) async -> [Article] {
        // The same feed read with different limits is kept separately.
        let key = "\(limits.maxStories)|\(feed.url.absoluteString)"
        if let recent = Self.recentFeeds[key], Date.now.timeIntervalSince(recent.downloadedAt) < feedMaxAge {
            return recent.articles
        }
        // Already downloading? Wait for that download instead of starting a second one.
        if let running = Self.downloading[key] {
            return await running.value
        }
        let job = Task { await Self.download(feed, countryCode: countryCode, limits: limits) }
        Self.downloading[key] = job
        let articles = await job.value.map(Self.withFirstSeenTime)
        Self.downloading[key] = nil
        // Only keep a feed that worked, so a failed one is tried again next time.
        if !articles.isEmpty {
            Self.recentFeeds[key] = (.now, articles)
        }
        return articles
    }

    /// When each story without a date was first seen, by ID, so its estimated time stays the
    /// same on every download instead of jumping to "now" each time.
    private static var firstSeen: [String: Date] = [:]

    /// A story without a feed date gets the time it was first seen.
    private static func withFirstSeenTime(_ article: Article) -> Article {
        guard article.isTimeEstimated == true else { return article }
        var article = article
        let seen = firstSeen[article.id] ?? article.publishedAt ?? .now
        // Keep memory small: start again after a few thousand stories.
        if firstSeen.count > 5_000 { firstSeen.removeAll() }
        firstSeen[article.id] = seen
        article.publishedAt = seen
        return article
    }

    /// Downloads one feed and turns it into articles.
    private static func download(_ feed: RSSFeed, countryCode: String?, limits: Limits) async -> [Article] {
        let name = "\(countryCode ?? "europe") · \(feed.outlet)"
        let start = ContinuousClock.now
        do {
            let (data, _) = try await session.data(from: feed.url)
            let downloaded = secondsSince(start)
            let readStart = ContinuousClock.now
            let result = await read(data, feed: feed, countryCode: countryCode, limits: limits)
            if result.isBroken {
                newsLog("\(name): BROKEN XML, \(result.articles.count) stories could still be read")
            }
            newsLog("\(name): download \(downloaded), read \(secondsSince(readStart)), \(result.itemCount) items → \(result.articles.count) kept")
            return result.articles
        } catch {
            newsLog("\(name): SKIPPED after \(secondsSince(start)) (\(error.localizedDescription))")
            return []
        }
    }

    /// Reads the feed and tidies its stories in the background, so scrolling stays smooth.
    /// Keeps only real news within the limits (normally the last 48 hours, at most the 40 newest).
    @concurrent
    nonisolated private static func read(_ data: Data, feed: RSSFeed, countryCode: String?, limits: Limits) async -> (articles: [Article], itemCount: Int, isBroken: Bool) {
        let (items, isBroken) = RSSParser.read(data)
        let oldest = Date.now.addingTimeInterval(-limits.maxAge)
        let articles = items
            .compactMap { article(from: $0, feed: feed, countryCode: countryCode) }
            // Only recent stories: some feeds keep very old stories pinned at the top.
            .filter { ($0.publishedAt ?? .now) >= oldest }
            .sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
            .prefix(limits.maxStories)
        return (Array(articles), items.count, isBroken)
    }

    // MARK: - Turning feed items into Articles

    /// The category given to sport stories, so they only show under the Sports topic.
    nonisolated static let sportCategory = "Sport"

    /// Returns `nil` for items that aren't news stories, or have no headline or link.
    nonisolated private static func article(from item: RSSItem, feed: RSSFeed, countryCode: String?) -> Article? {
        let title = cleaned(item.title)
        let link = item.link.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, !link.isEmpty, let url = URL(string: link), url.scheme?.hasPrefix("http") == true else {
            return nil
        }
        let tags = tags(link: url, categories: item.categories)
        guard isNewsStory(title: title, tags: tags) else { return nil }

        let summary = cleaned(item.summary)
        // The publish date from the feed. No date, or one that can't be read: use "now" for the
        // moment (`articles(from:)` swaps in the time the story was first seen) and say it's estimated.
        // A date in the future (a feed with a wrong clock) also counts as now.
        let feedDate = FeedDate.parse(item.dateText, countryCode: countryCode)
        let publishedAt = min(feedDate ?? .now, .now)
        return Article(
            id: item.guid.isEmpty ? link : item.guid,
            title: title,
            // Skip descriptions that are empty or just repeat the headline.
            summary: summary.isEmpty || summary == title ? nil : String(summary.prefix(600)),
            sourceName: feed.outlet,
            publishedAt: publishedAt,
            imageURL: URL(string: item.imageURL),
            articleURL: url,
            countryCode: countryCode,
            isWorldNews: feed.kind != .home && !tags.isDisjoint(with: RSSFeeds.worldSectionWords),
            category: tags.isDisjoint(with: sportWords) ? nil : sportCategory,
            isTimeEstimated: feedDate == nil
        )
    }

    /// The words a story is tagged with: its link's folders (e.g. ".../world/..." gives "world")
    /// and its categories (e.g. "International"). Lowercase and without accents, so "Świat" is "swiat".
    nonisolated private static func tags(link: URL, categories: [String]) -> Set<String> {
        // Split "/politik/ausland/story" into ["politik", "ausland", "story"], and a category
        // like "structure:news/world-news" into ["structure", "news", "world-news"].
        let pathWords = link.path.split(separator: "/").map(String.init)
        let categoryWords = categories.flatMap { $0.split(whereSeparator: { $0 == ":" || $0 == "/" }).map(String.init) }
        return Set((pathWords + categoryWords + categories).map {
            $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        })
    }

    /// Tags that mean a story is sport.
    nonisolated private static let sportWords: Set<String> = ["sport", "sports", "football", "soccer", "tennis", "cricket", "rugby", "formula 1", "f1"]

    /// Tags that mean an item isn't a news story: podcasts, videos, newsletters, live blogs and lifestyle.
    nonisolated private static let nonNewsTags: Set<String> = [
        "podcast", "podcasts", "video", "videos", "newsletter", "newsletters", "live", "liveblog",
        "lifestyle", "life-style", "life & style", "life and style", "travel", "food", "fashion", "horoscopes"
    ]

    /// False for podcasts, videos, newsletters, live blogs and lifestyle pieces.
    nonisolated private static func isNewsStory(title: String, tags: Set<String>) -> Bool {
        guard tags.isDisjoint(with: nonNewsTags) else { return false }
        let lower = title.lowercased()
        // Live blogs, e.g. "🔴 Live: …", "LIVE updates: …", "… as it happened".
        if title.contains("🔴") || lower.hasPrefix("live") || lower.contains("live updates") || lower.contains("as it happened") {
            return false
        }
        // Podcasts, videos and newsletters, e.g. "Video: …", "Podcast: …", "Morning briefing newsletter".
        let nonNewsStarts = ["video:", "watch:", "listen:", "podcast:", "in pictures:", "quiz:"]
        if nonNewsStarts.contains(where: lower.hasPrefix) || lower.contains("podcast") || lower.contains("newsletter") {
            return false
        }
        return true
    }

    /// Removes HTML tags and turns codes like `&amp;` or `&#8217;` back into normal characters.
    nonisolated private static func cleaned(_ text: String) -> String {
        text
            .replacing(/<[^>]+>/, with: "")
            // Numbered codes, e.g. "&#8217;" is "’".
            .replacing(/&#(\d+);/) { match in
                Int(match.1).flatMap(UnicodeScalar.init).map { String(Character($0)) } ?? ""
            }
            .replacing("&amp;", with: "&")
            .replacing("&quot;", with: "\"")
            .replacing("&apos;", with: "'")
            .replacing("&lt;", with: "<")
            .replacing("&gt;", with: ">")
            .replacing("&nbsp;", with: " ")
            .replacing("&hellip;", with: "…")
            .replacing("&rsquo;", with: "’")
            .replacing("&lsquo;", with: "‘")
            .replacing("&ldquo;", with: "“")
            .replacing("&rdquo;", with: "”")
            // Line breaks and double spaces left behind by removed tags.
            .replacing(/\s+/, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Matching

    /// Matches the search styles the app uses:
    /// "Mandelson AND appointment" (all words), "climate OR Klima OR energy" (any word),
    /// and plain words typed on the Search screen, e.g. "energy prices" (all words).
    private static func title(_ title: String, matches query: String) -> Bool {
        func contains(_ word: String) -> Bool {
            title.range(of: word.trimmingCharacters(in: .whitespaces), options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        if query.contains(" OR ") {
            return query.components(separatedBy: " OR ").contains(where: contains)
        }
        if query.contains(" AND ") {
            return query.components(separatedBy: " AND ").allSatisfy(contains)
        }
        return query.split(separator: " ").map(String.init).allSatisfy(contains)
    }

    /// Words in a headline that suggest a story belongs to a topic chip on the News tab.
    private static func matches(_ article: Article, topic: Topic) -> Bool {
        let words: [String] = switch topic {
        case .all, .world: []
        case .politics: ["politic", "election", "minister", "parliament", "government", "Regierung", "gouvernement", "governo", "gobierno"]
        case .business: ["economy", "business", "market", "inflation", "Wirtschaft", "économie", "economia"]
        case .technology: ["tech", "digital", "software", "Technologie"]
        case .science: ["science", "research", "scientist", "Wissenschaft"]
        case .health: ["health", "hospital", "NHS", "Gesundheit", "santé", "salute"]
        case .environment: ["climate", "environment", "Klima", "climat", "clima"]
        case .sports: ["football", "sport", "match", "league", "Fußball"]
        }
        guard !words.isEmpty else { return true }
        return words.contains { article.title.localizedCaseInsensitiveContains($0) }
    }
}
