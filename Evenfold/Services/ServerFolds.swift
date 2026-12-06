import Foundation
import Observation

/// Prints a "[Server]" line in DEBUG builds: where each country's Folds came from, and how long it took.
nonisolated func serverLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    print("[Server] " + message())
    #endif
}

/// The Folds made by Evenfold's server (Claude Haiku), for each country.
///
/// How it gets them:
/// 1. Saved Folds from the last download (on disk) are shown straight away.
/// 2. If they're older than 15 minutes, new ones are downloaded in the background:
///    GET /v1/folds?country=gb, with the app's key in the "X-Evenfold-Key" header.
/// 3. If the server can't be reached, `isOffline` turns on. The app then keeps showing the
///    saved Folds and folds stories on this iPhone instead (see `ServerFoldService`).
///
/// Each Fold lists its outlets' articles, so a headline on Today is matched to its Fold by link.
@Observable
final class ServerFolds {

    /// The one shared store, used by `ServerFoldService` and Today.
    static let shared = ServerFolds()

    /// True when the last try to reach the server failed (no internet, or a server error).
    /// Today then shows a small "Offline — showing saved Folds" note.
    private(set) var isOffline = false

    /// True when the server's address and key are in Secrets.plist.
    let isConfigured = APIKeys.serverURL != nil && APIKeys.serverKey != nil

    /// True when the server's Folds are the ones to use (set up and reachable).
    var isUsable: Bool { isConfigured && !isOffline }

    /// Each country's Folds as the server sent them, newest first.
    private var foldsByCountry: [String: [ServerFold]] = [:]
    /// Every Fold by each of its outlets' article links, to find a headline's Fold.
    private var storiesByLink: [String: FoldStory] = [:]
    /// Downloads in progress, by country, so the same country is never downloaded twice at once.
    private var downloads: [String: Task<Void, Never>] = [:]

    /// The last download for each country, kept on disk. Fresh for 15 minutes; older ones
    /// (up to a day) are still shown while new ones download, or when offline.
    private let cache = ResultCache<[ServerFold]>(name: "server-folds-v1", maxAge: 15 * 60)

    // MARK: - Reading

    /// The server's Fold for this headline, if it has one.
    func story(for article: Article) -> FoldStory? {
        storiesByLink[Self.linkKey(article.articleURL)]
    }

    /// The country's Daily Fold from the server, and the link of its first outlet's article.
    func dailyFold(for countryCode: String) -> (story: FoldStory, fold: ServerFold)? {
        guard let fold = foldsByCountry[countryCode]?.first(where: \.isDaily) else { return nil }
        return (fold.story, fold)
    }

    /// True if any of the Fold's outlets' articles is this headline.
    func fold(_ fold: ServerFold, covers article: Article) -> Bool {
        fold.sources.contains { Self.linkKey($0.link) == Self.linkKey(article.articleURL.absoluteString) }
    }

    // MARK: - Loading

    /// Makes sure the country's Folds are here: saved ones straight away, then new ones from the
    /// server if the saved ones are older than 15 minutes. Safe to call often.
    func load(_ countryCode: String) async {
        guard isConfigured else { return }

        // 1. Saved Folds first, so Today can show them at once.
        let saved = cache.savedValue(for: countryCode)
        if foldsByCountry[countryCode] == nil, let saved {
            use(saved.value, for: countryCode)
            serverLog("\(countryCode): \(saved.value.count) saved Folds shown from disk (\(saved.isFresh ? "fresh" : "older than 15 min"))")
        }
        // Fresh enough, and the server worked last time: nothing to download.
        if let saved, saved.isFresh, !isOffline { return }

        // 2. New Folds from the server (one download per country at a time).
        if let running = downloads[countryCode] {
            await running.value
            return
        }
        let download = Task { await self.download(countryCode) }
        downloads[countryCode] = download
        await download.value
        downloads[countryCode] = nil
    }

    /// One Fold by its ID (GET /v1/folds/{id}), e.g. for a link to a Fold. `nil` if it can't be loaded.
    func fold(id: String) async -> FoldStory? {
        guard let fold: ServerFold = try? await request("/v1/folds/\(id)") else { return nil }
        return fold.story
    }

    /// Downloads the country's Folds and saves them. On failure, keeps whatever was shown and goes offline.
    private func download(_ countryCode: String) async {
        let start = ContinuousClock.now
        do {
            let answer: FoldList = try await request("/v1/folds", query: [URLQueryItem(name: "country", value: countryCode)])
            use(answer.folds, for: countryCode)
            cache.save(answer.folds, for: countryCode)
            isOffline = false
            serverLog("\(countryCode): \(answer.folds.count) Folds from the server in \(start.duration(to: .now).formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow)))")
        } catch is CancellationError {
            // Left the screen: nothing to do.
        } catch {
            isOffline = true
            serverLog("\(countryCode): server unreachable (\(error.localizedDescription)); using saved Folds and on-device Folds")
        }
    }

    /// Sends a GET request with the app's key and reads the JSON answer.
    private func request<Answer: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> Answer {
        guard let base = APIKeys.serverURL, let key = APIKeys.serverKey else { throw URLError(.userAuthenticationRequired) }
        var request = URLRequest(url: base.appending(path: path).appending(queryItems: query))
        request.setValue(key, forHTTPHeaderField: "X-Evenfold-Key")
        // Never wait long: if the server is slow, the app falls back to its saved Folds.
        request.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(status)"]) }
        return try JSONDecoder().decode(Answer.self, from: data)
    }

    /// Shows these Folds for the country and indexes them by their articles' links.
    private func use(_ folds: [ServerFold], for countryCode: String) {
        // Forget the country's old Folds first, so a Fold the server dropped doesn't linger.
        for old in foldsByCountry[countryCode] ?? [] {
            for source in old.sources { storiesByLink[Self.linkKey(source.link)] = nil }
        }
        foldsByCountry[countryCode] = folds
        for fold in folds {
            let story = fold.story
            for source in fold.sources { storiesByLink[Self.linkKey(source.link)] = story }
        }
    }

    /// A link written the same way every time: lowercase, without "www." or a slash at the end.
    private static func linkKey(_ link: String) -> String {
        var key = link.lowercased().replacing("://www.", with: "://")
        while key.hasSuffix("/") { key.removeLast() }
        return key
    }

    private static func linkKey(_ url: URL) -> String {
        linkKey(url.absoluteString)
    }
}

// MARK: - The server's JSON

/// The answer to GET /v1/folds?country=gb.
nonisolated struct FoldList: Codable {
    let folds: [ServerFold]
}

/// One Fold as the server sends it (see evenfold-server/src/index.ts, `foldJSON`).
nonisolated struct ServerFold: Codable, Sendable {
    struct Side: Codable, Sendable {
        let label: String
        let summary: String
        let outlets: [String]
    }
    struct WordsPair: Codable, Sendable {
        let sideA: String
        let sideB: String
    }
    struct HardTerm: Codable, Sendable {
        let word: String
        let meaning: String
    }
    struct Outlet: Codable, Sendable {
        let outlet: String
        let lean: String
        let title: String
        let link: String
        let publishedAt: String
    }

    let id: String
    let country: String
    let isDaily: Bool
    let neutralHeadline: String
    let inShort: String
    let category: String
    /// 1 to 4 facts.
    let facts: [String]
    let sideA: Side?
    let sideB: Side?
    let wordsTheyUsed: [WordsPair]
    let whyItMatters: String?
    let hardTerms: [HardTerm]
    let isInternational: Bool
    let sources: [Outlet]
    let latestStoryAt: String

    /// The Fold as the app's screens use it. Side A is the left-leaning outlets, Side B the right-leaning ones.
    var story: FoldStory {
        let noSide = FoldSide(label: "", summary: "", sourceNames: [])
        return FoldStory(
            id: id,
            headline: neutralHeadline,
            country: Country.with(code: country),
            category: category,
            publishedAt: Self.date(latestStoryAt) ?? .now,
            facts: facts,
            leftSide: sideA.map { FoldSide(label: $0.label, summary: $0.summary, sourceNames: $0.outlets) } ?? noSide,
            rightSide: sideB.map { FoldSide(label: $0.label, summary: $0.summary, sourceNames: $0.outlets) } ?? noSide,
            // Each outlet's lean comes from RSSFeeds.json by its name, the same file the server uses.
            sources: sources.compactMap { outlet in
                URL(string: outlet.link).map { Source(name: outlet.outlet, url: $0, title: outlet.title) }
            },
            wordPairs: wordsTheyUsed.map { WordPair(leftWords: $0.sideA, rightWords: $0.sideB) },
            isAIGenerated: true,
            inShort: inShort,
            hardTerms: hardTerms.map { Term(word: $0.word, meaning: $0.meaning) },
            // Written with every side in mind and checked on the server, so the app never remakes it.
            sidesChecked: true,
            factsVersion: FoldStory.currentFactsVersion,
            whyItMatters: whyItMatters,
            isInternational: isInternational
        )
    }

    /// A headline for Today made from this Fold (its first outlet's article), for when that article
    /// isn't in the phone's own list. Its link matches the Fold, so it opens this Fold.
    var article: Article? {
        guard let first = sources.first, let url = URL(string: first.link) else { return nil }
        return Article(
            id: url.absoluteString,
            title: first.title,
            summary: inShort,
            sourceName: first.outlet,
            publishedAt: Self.date(first.publishedAt),
            imageURL: nil,
            articleURL: url,
            countryCode: country,
            category: category,
            neutralTitle: neutralHeadline
        )
    }

    /// The server's dates look like "2026-12-06T13:43:12.000Z".
    private static func date(_ text: String) -> Date? {
        try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}
