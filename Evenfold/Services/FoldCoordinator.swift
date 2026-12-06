import Foundation

/// The one place the app asks for Folds.
///
/// - When someone taps **Unfold** on an article, it makes (or finds) that Fold, streaming it in.
/// - In the background it pre-folds the top News stories, **one at a time**,
///   so tapping Unfold on them is instant.
/// - It makes sure the same story is never generated twice at the same time:
///   if the background is already making the Fold someone taps, it waits for that one.
final class FoldCoordinator {

    /// The one shared coordinator, used by the article page and the News screen.
    static let shared = FoldCoordinator()

    private let service: FoldService

    /// How many of the top stories are folded ahead of time.
    private let prefoldCount = 3
    /// Folds being made right now, by article ID.
    private var running: [String: Task<FoldStory, Error>] = [:]
    /// How many Folds someone is waiting for on screen. Background work pauses while
    /// this isn't 0, so their Fold gets Apple Intelligence to itself and finishes sooner.
    private var foldsPersonIsWaitingFor = 0
    /// The background job that pre-folds the top stories.
    private var prefoldJob: Task<Void, Never>?

    /// Folds come from Evenfold's server, with the on-device Folds as a backup (see `ServerFoldService`).
    init(service: FoldService = ServerFoldService()) {
        self.service = service
    }

    /// A message if stories can't be folded on this device, or `nil` if they can.
    var unavailableReason: String? {
        service.unavailableReason
    }

    /// Makes (or finds) the Fold for an article that someone is waiting for.
    /// - Parameter onPartial: Called with the Fold-so-far while it streams in.
    func fold(
        _ article: Article,
        in country: Country,
        onPartial: (@MainActor @Sendable (FoldPreview) -> Void)?
    ) async throws -> FoldStory {
        foldsPersonIsWaitingFor += 1
        defer { foldsPersonIsWaitingFor -= 1 }

        // Already being made in the background? Wait for that instead of starting again.
        if let backgroundJob = running[article.id] {
            do {
                return try await backgroundJob.value
            } catch FoldError.notEnoughCoverage {
                // The background skips single-outlet stories; fold this one now for the person.
            }
        }
        return try await start(article, in: country, onPartial: onPartial).value
    }

    /// A Fold made earlier for this article, if there is one.
    func savedFold(for article: Article) -> FoldStory? {
        service.savedFold(for: article)
    }

    /// Folds made earlier for any of these articles, by article ID, in one search.
    func savedFolds(for articles: [Article]) -> [String: FoldStory] {
        service.savedFolds(for: articles)
    }

    /// Pre-folds the top few stories in the background, ONE AT A TIME (never all at once).
    /// Finished Folds are saved, so Unfold on these stories is instant later.
    /// Failures are ignored: tapping Unfold simply tries again.
    /// - Parameter onFolded: Called each time one of the stories finishes folding.
    func prefold(_ articles: [Article], in country: Country, onFolded: ((Article, FoldStory) -> Void)? = nil) {
        prefoldJob?.cancel()
        guard service.unavailableReason == nil else { return }
        let topStories = Array(articles.prefix(prefoldCount))

        prefoldJob = Task { [weak self] in
            // Give the news list a moment to appear and settle before Apple Intelligence starts.
            try? await Task.sleep(for: .seconds(2))
            for article in topStories {
                guard let self, !Task.isCancelled else { return }

                // Wait while someone is waiting for a Fold of their own.
                while self.foldsPersonIsWaitingFor > 0 {
                    try? await Task.sleep(for: .milliseconds(500))
                    if Task.isCancelled { return }
                }

                // Skip stories that are already saved or being made.
                guard self.service.savedFold(for: article) == nil, self.running[article.id] == nil else { continue }

                if let story = try? await self.start(article, in: country, onPartial: nil).value {
                    onFolded?(article, story)
                }
            }
        }
    }

    /// Starts making one Fold and remembers it in `running` until it's done.
    private func start(
        _ article: Article,
        in country: Country,
        onPartial: (@MainActor @Sendable (FoldPreview) -> Void)?
    ) -> Task<FoldStory, Error> {
        let id = article.id
        let job = Task {
            defer { self.running[id] = nil }
            return try await self.service.fold(article, in: country, onPartial: onPartial)
        }
        running[id] = job
        return job
    }
}
