import Foundation

/// Anything that can fetch news headlines.
/// The rest of the app only talks to this protocol, so to switch to a
/// different news provider you only need to write a new type that conforms to it.
protocol NewsService {
    /// Fetches the latest headlines for a country, optionally only one topic.
    func fetchTopHeadlines(for country: Country, topic: Topic) async throws -> [Article]

    /// Finds stories in a country whose headline contains the search words.
    func search(_ query: String, in country: Country) async throws -> [Article]

    /// Finds stories across several countries (up to 5) in ONE request, in any language.
    /// Each article's `countryCode` says which country it came from.
    func search(_ query: String, inCountries countries: [Country]) async throws -> [Article]

    /// Like `fetchTopHeadlines(for:topic:)`, but can show stories before they've all arrived.
    /// - Parameters:
    ///   - refresh: Skip saved results and download fresh ones (pull to refresh).
    ///   - onUpdate: Called with stories to show early (saved ones, or the first feeds to arrive).
    func fetchTopHeadlines(for country: Country, topic: Topic, refresh: Bool, onUpdate: @escaping ([Article]) -> Void) async throws -> [Article]

    /// Stories that might be other outlets' versions of a story, for making a Fold.
    /// `StoryGrouper` then checks which ones really are the same story.
    func coverageCandidates(for query: String, in country: Country) async throws -> [Article]

    /// More candidates from a limited backup source, used only when `coverageCandidates`
    /// didn't find enough. Never throws: no backup simply means no extra stories.
    func backupCoverage(for query: String, in country: Country) async -> [Article]
}

extension NewsService {
    /// Services that can't show stories early simply return them all at the end.
    func fetchTopHeadlines(for country: Country, topic: Topic, refresh: Bool, onUpdate: @escaping ([Article]) -> Void) async throws -> [Article] {
        try await fetchTopHeadlines(for: country, topic: topic)
    }

    /// Services with only one source simply search it…
    func coverageCandidates(for query: String, in country: Country) async throws -> [Article] {
        try await search(query, in: country)
    }

    /// …and have no backup.
    func backupCoverage(for query: String, in country: Country) async -> [Article] {
        []
    }
}

/// Prints a "[News]" line in DEBUG builds only (how long feeds take, how many stories they give).
/// In App Store builds it does nothing.
nonisolated func newsLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    print("[News] " + message())
    #endif
}

/// Seconds since `start`, rounded to hundredths, for the "[News]" log.
nonisolated func secondsSince(_ start: ContinuousClock.Instant) -> String {
    let duration = ContinuousClock.now - start
    let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    return String(format: "%.2fs", seconds)
}

/// Errors any news service can throw, with friendly messages.
enum NewsServiceError: LocalizedError {
    case missingAPIKey
    case badResponse
    case apiError(String)
    /// The news provider's free allowance or rate limit was reached.
    /// The app then switches to the free RSS feeds (see `FallbackNewsService`).
    case limitReached(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            String(localized: "No API key found. Add your key to Secrets.plist.")
        case .badResponse:
            String(localized: "Couldn't load news. Try again.")
        case .apiError(let message), .limitReached(let message):
            message
        }
    }
}
