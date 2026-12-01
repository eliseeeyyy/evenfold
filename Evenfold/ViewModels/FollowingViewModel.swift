import Foundation
import Observation

/// Holds the "Following" feed: stories about followed topics from across Europe,
/// loaded a few countries at a time, and folded on request like on Today.
@Observable
final class FollowingViewModel {

    /// What the feed is doing right now.
    enum Phase {
        /// No topics followed yet.
        case noTopics
        case loading
        case loaded
    }

    private(set) var phase: Phase = .noTopics
    /// Stories so far, newest first within each group of countries.
    private(set) var articles: [Article] = []
    /// The fold state of each story, by article ID. Missing means `.notFolded`.
    private(set) var foldStates: [String: FoldState] = [:]
    /// Countries not searched yet. "Show more countries" searches the next 5.
    private(set) var remainingCountries: [Country] = []
    /// True while another group of countries is loading.
    private(set) var isLoadingMore = false
    /// A message if a request failed (e.g. the free request limit was reached).
    private(set) var errorMessage: String?

    /// A message if stories can't be folded on this device, or `nil` if they can.
    var unavailableReason: String? {
        foldService.unavailableReason
    }

    private let followingService: FollowingService
    private let foldService: FoldService

    /// Countries per request (the free plan's maximum).
    private let batchSize = 5
    /// Groups of countries loaded straight away. The rest wait for "Show more countries".
    private let firstLoadBatches = 2

    /// What's on screen now, used by "Show more countries".
    private var currentTopics: [FollowTopic] = []
    private var forceRefresh = false

    init(followingService: FollowingService = FollowingService(),
         foldService: FoldService = AppleIntelligenceFoldService()) {
        self.followingService = followingService
        self.foldService = foldService
    }

    func foldState(for article: Article) -> FoldState {
        foldStates[article.id] ?? .notFolded
    }

    /// Starts the feed again for these topics and countries.
    /// Loads the first 10 countries (2 requests at most); the rest load on request.
    func load(topics: [FollowTopic], countries: [Country], forceRefresh: Bool = false) async {
        currentTopics = topics
        self.forceRefresh = forceRefresh
        articles = []
        foldStates = [:]
        errorMessage = nil
        remainingCountries = countries

        guard !topics.isEmpty else {
            phase = .noTopics
            return
        }

        phase = .loading
        for _ in 0..<firstLoadBatches where !remainingCountries.isEmpty && errorMessage == nil {
            await loadNextBatch()
        }
        // A newer load (e.g. a topic was just followed) has taken over; leave it alone.
        guard !Task.isCancelled else { return }
        phase = .loaded
    }

    /// "Show more countries": searches the next 5 countries (one request).
    func showMoreCountries() async {
        guard !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        await loadNextBatch()
    }

    /// Searches the next 5 countries and adds their stories.
    private func loadNextBatch() async {
        guard !remainingCountries.isEmpty else { return }
        let batch = Array(remainingCountries.prefix(batchSize))
        remainingCountries.removeFirst(batch.count)

        do {
            let new = try await followingService.headlines(about: currentTopics, in: batch, forceRefresh: forceRefresh)
            // A newer load has taken over, so these results are out of date.
            guard !Task.isCancelled else { return }
            // Add stories we don't have yet, newest first, so cards appear as each group arrives.
            let existingIDs = Set(articles.map(\.id))
            articles += new
                .filter { !existingIDs.contains($0.id) }
                .sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }

            // Show Folds made earlier straight away.
            for article in new where foldStates[article.id] == nil {
                if let saved = foldService.savedFold(for: article) {
                    foldStates[article.id] = .folded(saved)
                }
            }
        } catch is CancellationError {
            // The screen changed mid-load. Nothing to show.
        } catch let error as URLError where error.code == .cancelled {
            // Same as above, but reported by URLSession.
        } catch {
            // Put the countries back, so "Show more countries" can try them again.
            remainingCountries.insert(contentsOf: batch, at: 0)
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? String(localized: "Couldn't load stories. Try again later.")
        }
    }

    /// Folds one story, in its own country (finding other coverage there).
    func fold(_ article: Article) async {
        switch foldState(for: article) {
        case .folding, .streaming, .folded:
            return
        case .notFolded, .failed:
            break
        }

        foldStates[article.id] = .folding
        do {
            let country = article.country ?? Country.defaultCountry
            let id = article.id
            // Stream it in, so the Facts and Sides appear as they're written.
            let story = try await foldService.fold(article, in: country) { [weak self] preview in
                self?.show(preview, forArticleID: id)
            }
            foldStates[article.id] = .folded(story)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription
                ?? String(localized: "Couldn't fold this story. Try again.")
            foldStates[article.id] = .failed(message)
        }
    }

    /// Shows the Fold-so-far while it's streaming in (late updates are ignored).
    private func show(_ preview: FoldPreview, forArticleID id: String) {
        switch foldStates[id] {
        case .folding, .streaming:
            foldStates[id] = .streaming(preview)
        default:
            break
        }
    }
}
