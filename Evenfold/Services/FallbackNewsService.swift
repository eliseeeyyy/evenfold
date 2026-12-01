import Foundation
import os

/// Uses NewsData first, and switches to the free RSS feeds when NewsData's
/// allowance or rate limit is reached (or there's no API key).
///
/// Once NewsData says "limit reached", the app stops asking it for an hour,
/// so no more requests are wasted on answers we know will fail.
struct FallbackNewsService: NewsService {

    private let primary: NewsService
    private let backup = RSSNewsService()

    /// When NewsData can be tried again. `nil` means "try it now".
    /// Shared by every copy of this service, so all screens switch together.
    private static var primaryBlockedUntil: Date?
    private let blockDuration: TimeInterval = 60 * 60

    private let logger = Logger(subsystem: "Evenfold", category: "FallbackNewsService")

    init(primary: NewsService = NewsDataService()) {
        self.primary = primary
    }

    /// True while the app is using the backup RSS feeds instead of NewsData.
    static var isUsingBackup: Bool {
        guard let until = primaryBlockedUntil else { return false }
        return Date.now < until
    }

    // MARK: - NewsService

    func fetchTopHeadlines(for country: Country, topic: Topic) async throws -> [Article] {
        try await withFallback(countries: [country]) {
            try await $0.fetchTopHeadlines(for: country, topic: topic)
        }
    }

    func search(_ query: String, in country: Country) async throws -> [Article] {
        try await withFallback(countries: [country]) {
            try await $0.search(query, in: country)
        }
    }

    func search(_ query: String, inCountries countries: [Country]) async throws -> [Article] {
        try await withFallback(countries: countries) {
            try await $0.search(query, inCountries: countries)
        }
    }

    // MARK: - Switching

    /// Runs the request on NewsData; if the limit is reached, runs it on the RSS feeds instead.
    private func withFallback(
        countries: [Country],
        _ request: (NewsService) async throws -> [Article]
    ) async throws -> [Article] {
        let backupCovers = countries.contains(where: RSSNewsService.hasFeeds)

        // Already know NewsData is out? Go straight to the backup (if it covers these countries).
        if Self.isUsingBackup, backupCovers {
            return try await request(backup)
        }

        do {
            return try await request(primary)
        } catch NewsServiceError.limitReached(let message) {
            Self.primaryBlockedUntil = Date.now.addingTimeInterval(blockDuration)
            logger.notice("NewsData limit reached; switching to RSS feeds. (\(message))")
            // No backup feeds for this country: show the original message.
            guard backupCovers else { throw NewsServiceError.limitReached(message) }
            return try await request(backup)
        } catch NewsServiceError.missingAPIKey where backupCovers {
            return try await request(backup)
        }
    }
}
