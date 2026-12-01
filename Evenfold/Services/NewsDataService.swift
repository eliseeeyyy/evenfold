import Foundation

/// Fetches news from NewsData.io (https://newsdata.io).
struct NewsDataService: NewsService {

    /// If the top sources give fewer stories than this, we add stories from other sources.
    private let minimumStories = 5

    func fetchTopHeadlines(for country: Country, topic: Topic) async throws -> [Article] {
        // Either one chosen topic, or (for "All") everything except gossip, lifestyle
        // and world news, so the feed stays about this country.
        // The API doesn't allow both filters at once.
        let topicFilter = if topic == .all {
            URLQueryItem(name: "excludecategory", value: "entertainment,lifestyle,world")
        } else {
            URLQueryItem(name: "category", value: topic.rawValue)
        }

        // First ask for stories from the country's best-known news sites only.
        let topSites = URLQueryItem(name: "prioritydomain", value: "top")
        var articles = try await fetchArticles(for: [country], filters: [topicFilter, topSites])

        // Small countries may have few "top" sites, so top up from all sites.
        if articles.count < minimumStories {
            articles += try await fetchArticles(for: [country], filters: [topicFilter])
        }

        // A topic like "Politics" can still include world politics, so drop stories
        // NewsData also files under "world" (unless the "World" topic was picked).
        if topic != .all && topic != .world {
            articles = articles.filter { !$0.isWorldNews }
        }

        return Self.removingDuplicates(articles)
    }

    func search(_ query: String, in country: Country) async throws -> [Article] {
        // "qInTitle" only matches headlines, which gives much more relevant results
        // than searching the whole article text.
        let searchFilter = URLQueryItem(name: "qInTitle", value: query)
        let articles = try await fetchArticles(for: [country], filters: [searchFilter])
        return Self.removingDuplicates(articles)
    }

    func search(_ query: String, inCountries countries: [Country]) async throws -> [Article] {
        // The free plan allows up to 5 countries per request.
        let searchFilter = URLQueryItem(name: "qInTitle", value: query)
        let articles = try await fetchArticles(for: Array(countries.prefix(5)), filters: [searchFilter])
        return Self.removingDuplicates(articles)
    }

    /// Finds English stories from these outlets only (NewsData allows up to 5 domains per request).
    /// - Parameters:
    ///   - query: The search, e.g. `"Spain" OR "election"`. Matched against the whole article.
    ///   - domains: The outlets' domains as NewsData knows them, e.g. "dw.com".
    func search(_ query: String, domains: [String]) async throws -> [Article] {
        let filters = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "domainurl", value: domains.prefix(5).joined(separator: ",")),
        ]
        let articles = try await fetchArticles(for: [], filters: filters)
        return Self.removingDuplicates(articles)
    }

    /// Makes one request to NewsData.io and converts the results into `Article`s.
    /// - Parameters:
    ///   - countries: One country (shown in its own languages), or several (any language).
    ///     Empty means any country (e.g. when searching particular outlets).
    ///   - filters: Extra settings for this request, e.g. a topic or search words.
    private func fetchArticles(for countries: [Country], filters: [URLQueryItem]) async throws -> [Article] {
        // 1. Make sure we have an API key.
        guard let apiKey = APIKeys.newsData else {
            throw NewsServiceError.missingAPIKey
        }

        // 2. Build the request URL, e.g. https://newsdata.io/api/1/latest?apikey=...&country=de&language=de
        var queryItems = [
            URLQueryItem(name: "apikey", value: apiKey),
            // Ask NewsData.io to leave out stories it already knows are duplicates.
            URLQueryItem(name: "removeduplicate", value: "1"),
        ] + filters
        if !countries.isEmpty {
            queryItems.append(URLQueryItem(name: "country", value: countries.map(\.code).joined(separator: ",")))
        }

        // English-language news only (for now), for every country.
        queryItems.append(URLQueryItem(name: "language", value: "en"))

        var components = URLComponents(string: "https://newsdata.io/api/1/latest")
        components?.queryItems = queryItems
        guard let url = components?.url else {
            throw NewsServiceError.badResponse
        }

        // 3. Download the data (async/await, so the app stays responsive).
        // Always ask the server for the latest news, never reuse a copy iOS saved earlier.
        // Without this, pull to refresh could show the same stories again.
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let data: Data
        let response: URLResponse
        NewsDataUsage.recordRequest()
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            Self.logRequest(url, status: nil, results: 0, message: error.localizedDescription)
            throw error
        }

        // 4. Decode the JSON into the API's own shape.
        let decoded = try? JSONDecoder().decode(NewsDataResponse.self, from: data)

        // If the server said something went wrong, show its message.
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        Self.logRequest(
            url,
            status: statusCode,
            results: decoded?.status == "success" ? decoded?.results.count ?? 0 : 0,
            message: decoded?.status == "success" ? nil : decoded?.results.first?.message ?? String(decoding: data.prefix(300), as: UTF8.self)
        )
        guard statusCode == 200, let decoded, decoded.status == "success" else {
            if let message = decoded?.results.first?.message {
                // The free plan only allows a limited number of requests, so explain that plainly.
                if message.localizedCaseInsensitiveContains("rate limit") {
                    throw NewsServiceError.limitReached(
                        String(localized: "You've reached NewsData's free request limit. News will load again in a little while (up to a day). Try again later.")
                    )
                }
                // The daily allowance ("API credits") is used up.
                if message.localizedCaseInsensitiveContains("credit") {
                    throw NewsServiceError.limitReached(
                        String(localized: "Today's free NewsData allowance is used up. News will load again when it resets (about a day).")
                    )
                }
                throw NewsServiceError.apiError(message)
            }
            throw NewsServiceError.badResponse
        }

        // 5. Convert each API result into our app's `Article` model.
        // Skip results without a title or link.
        return decoded.results.compactMap { result -> Article? in
            guard
                let title = result.title, !title.isEmpty,
                let link = result.link, let articleURL = URL(string: link)
            else { return nil }

            var cleanTitle = title
            var sourceName = result.sourceName ?? result.sourceID ?? String(localized: "Unknown source")

            // Google News puts the real outlet at the end of the headline,
            // e.g. "Big news story - The Independent". Move it to the source name.
            if result.sourceID == "google", let range = title.range(of: " - ", options: .backwards) {
                cleanTitle = String(title[..<range.lowerBound])
                sourceName = String(title[range.upperBound...])
            }

            return Article(
                id: result.articleID ?? link,
                title: cleanTitle,
                summary: Self.cleanSummary(result.description, title: cleanTitle),
                sourceName: sourceName,
                publishedAt: result.pubDate.flatMap(Self.parseDate),
                imageURL: result.imageURL.flatMap(URL.init(string:)),
                articleURL: articleURL,
                countryCode: Self.countryCode(for: result.country ?? [], requested: countries),
                isWorldNews: result.category?.contains("world") ?? false,
                category: Self.displayCategory(result.category ?? [])
            )
        }
    }

    // MARK: - DEBUG log

    /// Prints one "[API]" line per NewsData request in DEBUG builds, e.g.
    /// `[API] #3 today · 200 · 10 results · https://newsdata.io/api/1/latest?apikey=<KEY>&country=gb…`
    /// The API key is always hidden. In App Store builds this does nothing.
    private static func logRequest(_ url: URL, status: Int?, results: Int, message: String?) {
        #if DEBUG
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let hiddenKey = components?.queryItems?.map {
            $0.name == "apikey" ? URLQueryItem(name: "apikey", value: "<KEY>") : $0
        }
        components?.queryItems = hiddenKey
        let shownURL = components?.url?.absoluteString.removingPercentEncoding ?? "(url)"
        let statusText = status.map(String.init) ?? "no response"
        let problem = message.map { " · ERROR: \($0)" } ?? ""
        print("[API] #\(NewsDataUsage.today) today · \(statusText) · \(results) results · \(shownURL)\(problem)")
        #endif
    }

    /// A readable category, e.g. ["top", "politics"] becomes "Politics".
    /// "top" and "other" aren't real topics, so they're skipped.
    private static func displayCategory(_ categories: [String]) -> String? {
        categories
            .first { !["top", "other", "world"].contains($0) }
            .map { $0.capitalized }
    }

    /// Works out which of the requested countries an article came from.
    /// NewsData.io sends country names like "germany" or "united kingdom".
    private static func countryCode(for names: [String], requested: [Country]) -> String? {
        // With one country there's nothing to work out.
        if requested.count == 1 {
            return requested.first?.code
        }
        // A few countries have a different name in NewsData.io than in our list.
        let aliases = ["czech republic": "cz", "macedonia": "mk", "bosnia": "ba"]

        for name in names.map({ $0.lowercased() }) {
            let code = aliases[name] ?? Country.europe.first { $0.name.lowercased() == name }?.code
            if let code, requested.contains(where: { $0.code == code }) {
                return code
            }
        }
        return nil
    }

    /// Removes repeated stories, keeping the first one.
    /// Two stories count as the same if they have the same ID or the same headline
    /// (ignoring capitals, spaces and punctuation), because the same story
    /// is often posted on several local news sites.
    private static func removingDuplicates(_ articles: [Article]) -> [Article] {
        var seenIDs = Set<String>()
        var seenTitles = Set<String>()

        return articles.filter { article in
            let simpleTitle = article.title.lowercased().filter { $0.isLetter || $0.isNumber }
            let isNew = !seenIDs.contains(article.id) && !seenTitles.contains(simpleTitle)
            seenIDs.insert(article.id)
            seenTitles.insert(simpleTitle)
            return isNew
        }
    }

    /// Tidies up the description text: removes HTML tags and odd spacing.
    /// Returns `nil` if there's nothing useful (empty, or just the headline again).
    private static func cleanSummary(_ text: String?, title: String) -> String? {
        guard let text else { return nil }

        var cleaned = text
            .replacing(/<[^>]+>/, with: "")   // Remove HTML tags like <p> or <br>
            .replacing("&amp;", with: "&")
            .replacing("&quot;", with: "\"")
            .replacing("&#39;", with: "'")
            .replacing("&nbsp;", with: " ")
            // Remove blog footers like "The post … appeared first on …".
            .replacing(/\s*The post .+ appeared first on .+$/, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Some sites send the whole article. Keep it to a short summary,
        // cutting at the end of a word and adding "…".
        let maxLength = 600
        if cleaned.count > maxLength {
            let shortened = cleaned.prefix(maxLength)
            let lastSpace = shortened.lastIndex(of: " ") ?? shortened.endIndex
            cleaned = String(shortened[..<lastSpace]) + "…"
        }

        if cleaned.isEmpty || cleaned == title {
            return nil
        }
        return cleaned
    }

    /// NewsData.io sends dates like "2026-11-26 14:30:00" in UTC.
    private static func parseDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.date(from: text)
    }
}

// MARK: - Today's request count

/// Counts the NewsData requests made today on this iPhone, so it's easy to see how much
/// of the daily allowance is used. Saved on the device; starts again from 0 after midnight.
enum NewsDataUsage {
    private static let dayKey = "newsDataUsageDay"
    private static let countKey = "newsDataUsageCount"

    /// Requests made today.
    static var today: Int {
        let day = UserDefaults.standard.object(forKey: dayKey) as? Date ?? .distantPast
        return Calendar.current.isDateInToday(day) ? UserDefaults.standard.integer(forKey: countKey) : 0
    }

    /// Adds one to today's count (a new day starts at 1).
    static func recordRequest() {
        let count = today + 1
        UserDefaults.standard.set(Date.now, forKey: dayKey)
        UserDefaults.standard.set(count, forKey: countKey)
    }
}

// MARK: - The JSON shape returned by NewsData.io
// These types are private to this file. The rest of the app never sees them.

private struct NewsDataResponse: Decodable {
    let status: String
    let results: [NewsDataResult]

    // Errors come back with "results" as a single object instead of a list,
    // so we handle both cases here.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decode(String.self, forKey: .status)
        if let list = try? container.decode([NewsDataResult].self, forKey: .results) {
            results = list
        } else if let single = try? container.decode(NewsDataResult.self, forKey: .results) {
            results = [single]
        } else {
            results = []
        }
    }

    enum CodingKeys: String, CodingKey {
        case status, results
    }
}

private struct NewsDataResult: Decodable {
    let articleID: String?
    let title: String?
    let description: String?
    let link: String?
    let sourceID: String?
    let sourceName: String?
    let imageURL: String?
    let pubDate: String?
    /// The outlet's country names, e.g. ["germany"].
    let country: [String]?
    /// NewsData's categories for the story, e.g. ["politics", "world"].
    let category: [String]?
    /// Only filled in when the API returns an error.
    let message: String?

    enum CodingKeys: String, CodingKey {
        case articleID = "article_id"
        case title, description, link, pubDate, message, country, category
        case sourceID = "source_id"
        case sourceName = "source_name"
        case imageURL = "image_url"
    }
}
