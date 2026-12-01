import Foundation

/// Finds headlines about followed topics across European countries.
///
/// To stay within NewsData's free limits:
/// - All followed topics are combined into ONE search (e.g. "climate OR Klima OR energy…").
/// - Each request covers 5 countries at once.
/// - Results are saved for 30 minutes, so coming back to the tab costs nothing.
struct FollowingService {

    private let newsService: NewsService

    /// Saved results, by topics + countries. Shared by every copy of this service.
    private static let cache = ResultCache<[Article]>(name: "following-feed", maxAge: 30 * 60)

    init(newsService: NewsService = CombinedNewsService()) {
        self.newsService = newsService
    }

    /// Headlines about any of the topics from up to 5 countries.
    /// Uses one NewsData request, or none if the result is saved.
    /// - Parameter forceRefresh: Skip the saved result (used by pull to refresh).
    func headlines(about topics: [FollowTopic], in countries: [Country], forceRefresh: Bool = false) async throws -> [Article] {
        let key = topics.map(\.rawValue).sorted().joined(separator: ",")
            + "|" + countries.map(\.code).joined(separator: ",")

        if !forceRefresh, let saved = Self.cache.value(for: key) {
            return saved
        }

        // One search for every followed topic's words, e.g. "election OR Wahl OR climate OR Klima".
        let query = topics.flatMap(\.keywords).joined(separator: " OR ")
        let articles = try await newsService.search(query, inCountries: countries)

        // Keep stories that really match a topic and whose country we know
        // (the country is needed to show its flag and to fold it).
        let matching = articles.filter { article in
            article.countryCode != nil && topics.contains { $0.matches(article.title) }
        }

        Self.cache.save(matching, for: key)
        return matching
    }
}
