import Foundation
import Observation

/// Prints a "[Server]" line in DEBUG builds: where each country's Folds came from, and how long it took.
nonisolated func serverLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    print("[Server] " + message())
    #endif
}

/// Everything Today shows, from Evenfold's server (GET /v1/today?country=gb):
/// the Daily Fold, every Fold from the last 48 hours, stories about to be folded, and plain headlines.
///
/// How it gets them:
/// 1. The answer saved last time (on disk) is shown straight away.
/// 2. A new answer is always asked for, with the app's key in the "X-Evenfold-Key" header.
/// 3. If that fails, `isOffline` turns on at once, and Today shows a small "Offline — showing saved
///    Folds" note. The app keeps showing the saved answer, and folds stories on this iPhone instead
///    (see `ServerFoldService`).
///
/// Each Fold lists its outlets' articles, so any headline can be matched to its Fold by link.
@Observable
final class ServerFolds {

    /// The one shared store, used by Today and `ServerFoldService`.
    static let shared = ServerFolds()

    /// The countries with Folds (the same list as `foldedCountries` on the server). The others show
    /// their headlines only, with "Folds coming soon".
    static let foldedCountries: Set<String> = ["gb", "ie"]

    /// True when the last try to reach the server failed (no internet, or a server error).
    private(set) var isOffline = false

    /// True when the server's address and key are in Secrets.plist.
    let isConfigured = APIKeys.serverURL != nil && APIKeys.serverKey != nil

    /// True when the server's Folds are the ones to use (set up and reachable).
    var isUsable: Bool { isConfigured && !isOffline }

    /// Each country's Today, as the server last sent it (or as it was saved on disk).
    private var todays: [String: TodayAnswer] = [:]
    /// Every Fold by its row's ID ("fold-…") and by each of its outlets' article links.
    private var storiesByKey: [String: FoldStory] = [:]
    /// Downloads in progress, by country, so the same country is never downloaded twice at once.
    private var downloads: [String: Task<Bool, Never>] = [:]
    /// When each country's Today last downloaded, so pages opened right after don't ask again.
    private var lastDownload: [String: Date] = [:]

    /// The last answer for each country, kept on disk for up to a day (shown when offline).
    private let cache = ResultCache<TodayAnswer>(name: "server-today-v1", maxAge: 15 * 60)

    // MARK: - Reading

    /// The country's Today: the last answer from the server, or the one saved on disk.
    func today(for countryCode: String) -> TodayAnswer? {
        if todays[countryCode] == nil, let saved = cache.savedValue(for: countryCode) {
            use(saved.value, for: countryCode)
            serverLog("\(countryCode): saved Today shown from disk (\(saved.value.folds.count) Folds)")
        }
        return todays[countryCode]
    }

    /// The server's Fold for this headline (by its row's ID, or by its link), if it has one.
    func story(for article: Article) -> FoldStory? {
        storiesByKey[article.id] ?? storiesByKey[Self.linkKey(article.articleURL.absoluteString)]
    }

    /// The server's Fold for a story's row ID ("fold-…"), e.g. for a stand-in made before the Fold loaded.
    func story(rowID: String) -> FoldStory? {
        storiesByKey[rowID]
    }

    /// The newest copy of a server Fold, by its ID (e.g. to see if its simple version is ready now).
    func story(foldID: String) -> FoldStory? {
        storiesByKey["fold-" + foldID]
    }

    /// The answer to "How Europe sees it" for one Fold.
    enum EuropeResult {
        case view(ServerEuropeView)
        /// The server searched outlets abroad and found no coverage.
        case none
        /// No answer right now (no connection, the server is busy, or it doesn't know this Fold).
        case unavailable
    }

    /// The server's 404 message when it searched outlets abroad and found nothing (see src/index.ts).
    private static let notCoveredMessage = "Not covered elsewhere yet."

    /// A part of a view the server is still writing, shown before the whole view is ready.
    enum EuropePart {
        /// "What Europe agrees on" and "Where countries differ".
        case bigPicture(EuropeSummary)
        /// One country's card.
        case country(CountryCoverage)
    }

    /// A Fold's "How Europe sees it" view, only when someone opens it. POST /v1/folds/{id}/europe
    /// returns the saved view at once (international Folds have theirs ready), or makes it the first
    /// time, which takes about 30 seconds. That answer is streamed: `onPart` gets the big picture and
    /// each country as soon as the server has them, then the finished view is returned.
    func europeView(foldID: String, onPart: (EuropePart) -> Void = { _ in }) async -> EuropeResult {
        europeLog("calling POST /v1/folds/\(foldID)/europe (streamed)")
        let start = ContinuousClock.now
        let elapsed = { start.duration(to: .now).formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow)) }
        defer { europeLog("…answered after \(elapsed())") }
        do {
            var request = try makeRequest("/v1/folds/\(foldID)/europe", method: "POST", timeout: 60)
            request.setValue("application/x-ndjson", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                var body = Data()
                for try await byte in bytes { body.append(byte) }
                throw ServerError(status: status, message: try? JSONDecoder().decode(ServerError.Explanation.self, from: body).error)
            }
            // A saved view can come as plain JSON (servers from before streaming): read it whole.
            let contentType = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
            if !contentType.contains("ndjson") {
                var body = Data()
                for try await byte in bytes { body.append(byte) }
                let view = try JSONDecoder().decode(ServerEuropeView.self, from: body)
                serverLog("Europe view from the server: \(view.countries.count) countries")
                return .view(view)
            }
            // One JSON line per part, then always one last line (see `europeOnDemand` in src/index.ts).
            for try await line in bytes.lines {
                let answer = try JSONDecoder().decode(EuropeLine.self, from: Data(line.utf8))
                switch answer.type {
                case "bigPicture":
                    if let bigPicture = answer.bigPicture {
                        europeLog("big picture after \(elapsed())")
                        onPart(.bigPicture(EuropeSummary(agreedFacts: bigPicture.agreedFacts, differences: bigPicture.differences)))
                    }
                case "country":
                    if let country = answer.country {
                        europeLog("\(country.country) after \(elapsed())")
                        onPart(.country(country.coverage))
                    }
                case "view":
                    if let view = answer.view {
                        serverLog("Europe view from the server: \(view.countries.count) countries")
                        return .view(view)
                    }
                case "none":
                    europeLog("the server searched and found no coverage abroad")
                    return .none
                default:
                    // "busy": today's Claude requests are used up.
                    europeLog("the server is busy (\(answer.type))")
                    return .unavailable
                }
            }
            europeLog("the answer ended early")
            return .unavailable
        } catch let error as ServerError where error.status == 404 && error.message == Self.notCoveredMessage {
            europeLog("the server searched and found no coverage abroad")
            return .none
        } catch {
            // Includes a 404 "Not found." (the server doesn't know this Fold, e.g. it was dropped).
            europeLog("no view right now: \(String(describing: error))")
            return .unavailable
        }
    }

    // MARK: - Loading

    /// Asks the server for the country's Today. Returns true if it answered.
    /// - Parameter force: false lets pages opened within a minute of the last download skip it
    ///   (the server only changes its answer once a minute anyway). Today itself always asks.
    @discardableResult
    func loadToday(_ countryCode: String, force: Bool = true) async -> Bool {
        guard isConfigured else { return false }
        if !force, let last = lastDownload[countryCode], Date.now.timeIntervalSince(last) < 60 { return true }
        if let running = downloads[countryCode] { return await running.value }
        let download = Task { await self.download(countryCode) }
        downloads[countryCode] = download
        let worked = await download.value
        downloads[countryCode] = nil
        return worked
    }

    /// A Fold's "Explain Simply" version. POST /v1/folds/{id}/simple returns the saved one at once, or
    /// (the first time) makes it, which takes a few seconds. `nil` if it can't be made right now.
    func simpleVersion(foldID: String) async -> SimpleFold? {
        struct Answer: Decodable { let simple: SimpleFold }
        do {
            let answer: Answer = try await request("/v1/folds/\(foldID)/simple", method: "POST", timeout: 30)
            return answer.simple
        } catch {
            serverLog("Explain Simply: couldn't get the simple version (\(error.localizedDescription))")
            return nil
        }
    }

    /// One Fold by its ID (GET /v1/folds/{id}), e.g. for a link to a Fold. `nil` if it can't be loaded.
    func fold(id: String) async -> FoldStory? {
        guard let fold: ServerFold = try? await request("/v1/folds/\(id)") else { return nil }
        return fold.story
    }

    /// Downloads the country's Today and saves it. On failure, keeps whatever was shown and goes offline.
    private func download(_ countryCode: String) async -> Bool {
        let start = ContinuousClock.now
        do {
            #if DEBUG
            // For the UI test: Today's download fails, as after a dropped connection on a phone.
            if UserDefaults.standard.bool(forKey: "debugTodayFails") { throw URLError(.networkConnectionLost) }
            #endif
            let answer: TodayAnswer = try await request("/v1/today", query: [URLQueryItem(name: "country", value: countryCode)])
            use(answer, for: countryCode)
            cache.save(answer, for: countryCode)
            lastDownload[countryCode] = .now
            isOffline = false
            serverLog("\(countryCode): Today from the server in \(start.duration(to: .now).formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow))): \(answer.folds.count) Folds, \(answer.foldingSoon.count) folding soon, \(answer.moreHeadlines.count) more headlines")
            return true
        } catch is CancellationError {
            return false
        } catch {
            isOffline = true
            serverLog("\(countryCode): server unreachable (\(error.localizedDescription)); showing saved Folds, folding on this iPhone")
            return false
        }
    }

    /// Sends a request with the app's key and reads the JSON answer.
    /// - Parameter timeout: Normally 10 seconds (if the server is slow, the app falls back to its saved
    ///   Folds); longer for requests that make something with Claude.
    private func request<Answer: Decodable>(_ path: String, query: [URLQueryItem] = [], method: String = "GET", timeout: TimeInterval = 10) async throws -> Answer {
        let request = try makeRequest(path, query: query, method: method, timeout: timeout)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            // The server explains errors as {"error": "…"}.
            throw ServerError(status: status, message: try? JSONDecoder().decode(ServerError.Explanation.self, from: data).error)
        }
        return try JSONDecoder().decode(Answer.self, from: data)
    }

    /// A request to the server with the app's key.
    private func makeRequest(_ path: String, query: [URLQueryItem] = [], method: String = "GET", timeout: TimeInterval = 10) throws -> URLRequest {
        guard let base = APIKeys.serverURL, let key = APIKeys.serverKey else { throw URLError(.userAuthenticationRequired) }
        var request = URLRequest(url: base.appending(path: path).appending(queryItems: query))
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "X-Evenfold-Key")
        request.timeoutInterval = timeout
        return request
    }

    /// Keeps this answer for the country and indexes its Folds by row ID and by their articles' links.
    private func use(_ answer: TodayAnswer, for countryCode: String) {
        // Forget the country's old Folds first, so a Fold the server dropped doesn't linger.
        for old in todays[countryCode]?.folds ?? [] {
            storiesByKey[old.rowID] = nil
            for source in old.sources { storiesByKey[Self.linkKey(source.link)] = nil }
        }
        todays[countryCode] = answer
        for fold in answer.folds {
            let story = fold.story
            storiesByKey[fold.rowID] = story
            for source in fold.sources { storiesByKey[Self.linkKey(source.link)] = story }
        }
    }

    /// A link written the same way every time: lowercase, without "www." or a slash at the end.
    private static func linkKey(_ link: String) -> String {
        var key = link.lowercased().replacing("://www.", with: "://")
        while key.hasSuffix("/") { key.removeLast() }
        return key
    }
}

/// The server answered, but not with "OK" (e.g. 404 Not Found, or 500).
nonisolated struct ServerError: LocalizedError {
    let status: Int
    /// The server's explanation, e.g. "Not covered elsewhere yet.".
    var message: String? = nil
    /// An error's body from the server: {"error": "…"}.
    struct Explanation: Decodable { let error: String }
    var errorDescription: String? { "HTTP \(status)" }
}

/// The answer to GET /v1/folds/{id}/europe (see evenfold-server/src/europe.ts, `EuropeView`).
nonisolated struct ServerEuropeView: Codable, Sendable {
    struct BigPicture: Codable, Sendable {
        let agreedFacts: [String]
        let differences: String
    }
    struct Article: Codable, Sendable {
        let outlet: String
        let language: String
        let title: String
        let link: String
        let publishedAt: String
    }
    struct CountryView: Codable, Sendable {
        let country: String
        let angle: String
        let framing: String
        let onlyHere: String
        let whyItMatters: String
        let mainConcern: String
        let articles: [Article]

        /// The country's card, in the shape the "How Europe sees it" screens use.
        var coverage: CountryCoverage {
            CountryCoverage(
                countryCode: country,
                countryName: Country.with(code: country).name,
                angle: angle,
                framing: framing,
                mainConcern: mainConcern,
                onlyHere: onlyHere,
                whyItMatters: whyItMatters,
                articles: articles.compactMap { article in
                    URL(string: article.link).map {
                        CoverageArticle(title: article.title, outlet: article.outlet, url: $0,
                                        publishedAt: ServerFold.date(article.publishedAt), language: article.language)
                    }
                }
            )
        }
    }
    let bigPicture: BigPicture
    let countries: [CountryView]

    /// The view in the shape the "How Europe sees it" screens already use.
    var analysis: EuropeAnalysis {
        EuropeAnalysis(
            countries: countries.map(\.coverage),
            summary: EuropeSummary(agreedFacts: bigPicture.agreedFacts, differences: bigPicture.differences),
            isAnalysed: true
        )
    }
}

/// One line of a streamed "How Europe sees it" answer: "bigPicture", "country", then "view", "none" or "busy".
nonisolated struct EuropeLine: Decodable, Sendable {
    let type: String
    let bigPicture: ServerEuropeView.BigPicture?
    let country: ServerEuropeView.CountryView?
    let view: ServerEuropeView?
}

/// The answer to GET /v1/today?country=gb (see evenfold-server/src/index.ts, `today`).
nonisolated struct TodayAnswer: Codable, Sendable {
    /// False for countries without Folds yet: everything is in `moreHeadlines`. (Missing in older answers: true.)
    var hasFolds: Bool? = nil
    /// Today's Daily Fold (also in `folds`), or `nil` before it's picked.
    let dailyFold: ServerFold?
    /// Every Fold from the last 48 hours, newest first.
    let folds: [ServerFold]
    /// Stories with 2+ outlets from the last 30 minutes, about to be folded.
    let foldingSoon: [ServerHeadline]
    /// Stories that won't get a Fold (single-outlet stories, or ones that couldn't be folded).
    let moreHeadlines: [ServerHeadline]
}

/// A story without a Fold: one outlet's headline, with its link and time.
nonisolated struct ServerHeadline: Codable, Sendable, Hashable, Identifiable {
    let outlet: String
    let lean: String
    let headline: String
    let link: String
    let publishedAt: String
    /// How many outlets cover the story (1 for most "More headlines").
    let outletCount: Int

    var id: String { link }

    /// When the outlet published it.
    var date: Date? { ServerFold.date(publishedAt) }

    /// The story as a row on Today. Its ID is its link (the same as the app's own feeds).
    var article: Article? {
        guard let url = URL(string: link) else { return nil }
        return Article(
            id: link, title: headline, summary: nil, sourceName: outlet, publishedAt: date,
            imageURL: nil, articleURL: url, countryCode: nil
        )
    }
}

// MARK: - The server's JSON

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
        /// "Guess the Side" clue (left-side and right-side outlets only), or `nil`.
        var clue: String? = nil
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
    /// A photo from one of the Fold's articles (only in /v1/today answers).
    var imageURL: String? = nil
    /// "Explain Simply", or `nil` until the server has made it.
    var simple: SimpleFold? = nil
    /// How many countries its "How Europe sees it" view covers (0 = none yet).
    var europeCountries: Int? = nil
    /// True if the server looked for coverage abroad and found none.
    var europeChecked: Bool? = nil

    /// The ID of this Fold's row on Today. Stays the same when the Fold is remade with more outlets,
    /// so read, saved and hidden marks stay on it.
    var rowID: String { "fold-" + id }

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
                URL(string: outlet.link).map { Source(name: outlet.outlet, url: $0, title: outlet.title, clue: outlet.clue) }
            },
            wordPairs: wordsTheyUsed.map { WordPair(leftWords: $0.sideA, rightWords: $0.sideB) },
            isAIGenerated: true,
            inShort: inShort,
            hardTerms: hardTerms.map { Term(word: $0.word, meaning: $0.meaning) },
            // Written with every side in mind and checked on the server, so the app never remakes it.
            sidesChecked: true,
            factsVersion: FoldStory.currentFactsVersion,
            whyItMatters: whyItMatters,
            isInternational: isInternational,
            simple: simple,
            europeCountries: europeCountries ?? 0,
            europeChecked: europeChecked ?? false
        )
    }

    /// This Fold as a row on Today: the neutral headline, its newest time, its photo,
    /// and its first outlet's article (for "Read Full Article").
    var article: Article? {
        guard let first = sources.first, let url = URL(string: first.link) else { return nil }
        return Article(
            id: rowID,
            title: neutralHeadline,
            summary: inShort,
            sourceName: first.outlet,
            publishedAt: Self.date(latestStoryAt),
            imageURL: imageURL.flatMap(URL.init(string:)),
            articleURL: url,
            countryCode: country,
            category: category,
            neutralTitle: neutralHeadline
        )
    }

    /// The server's dates look like "2026-12-06T13:43:12.000Z".
    static func date(_ text: String) -> Date? {
        try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}
