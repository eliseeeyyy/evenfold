import Foundation

/// Anything that can list today's headlines and fold one into a Fold card.
/// The views only talk to this protocol, so the real service and the mock
/// can be swapped without changing any view code.
extension FoldService {
    /// By default, looks each article up on its own (`AppleIntelligenceFoldService` does it in one search).
    func savedFolds(for articles: [Article]) -> [String: FoldStory] {
        var found: [String: FoldStory] = [:]
        for article in articles {
            if let story = savedFold(for: article) { found[article.id] = story }
        }
        return found
    }
}

protocol FoldService {
    /// A friendly message if stories can't be folded on this device, or `nil` if they can.
    var unavailableReason: String? { get }

    /// Today's headlines for a country, shown as a list to pick from.
    func headlines(for country: Country) async throws -> [Article]

    /// A Fold made earlier for this article, if there is one.
    func savedFold(for article: Article) -> FoldStory?

    /// Folds made earlier for any of these articles, by article ID.
    func savedFolds(for articles: [Article]) -> [String: FoldStory]

    /// Finds other outlets covering the same story and folds it.
    /// Throws a `FoldError` (with a friendly message) if it can't.
    /// - Parameter onPartial: Called with the Fold-so-far while it's being written, so the
    ///   screen can show it appearing. Pass `nil` for background work (no streaming).
    func fold(
        _ article: Article,
        in country: Country,
        onPartial: (@MainActor @Sendable (FoldPreview) -> Void)?
    ) async throws -> FoldStory
}

/// Why a story couldn't be folded, with messages that can be shown on screen.
/// `nonisolated` so the background generator can throw it too.
nonisolated enum FoldError: LocalizedError {
    /// Apple Intelligence can't be used on this device right now.
    case unavailable(String)
    /// Only one outlet is reporting this story, so there's nothing to compare.
    case notEnoughCoverage(outlet: String)
    /// The server hasn't folded this story yet, but will in its next run (2+ outlets, under 30 minutes old).
    case foldingSoon
    /// The server won't fold this story (e.g. only one outlet covers it).
    case noFold
    /// The model refused, or its answer didn't pass our checks.
    /// `detail` is the exact technical reason, shown only in DEBUG builds.
    case couldNotAnalyse(detail: String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason):
            reason
        case .notEnoughCoverage(let outlet):
            String(localized: "Only \(outlet) is reporting this story so far, so there's nothing to compare yet.")
        case .foldingSoon:
            String(localized: "Folding soon. Evenfold folds new stories every 15 minutes, so check back in a few minutes.")
        case .noFold:
            String(localized: "This story doesn't have a Fold. Tap Read Full Article to read it.")
        case .couldNotAnalyse:
            String(localized: "Couldn't fold this story. It may involve sensitive topics, or the other coverage wasn't about the same event.")
        }
    }

    /// The exact technical reason, for DEBUG builds only (shown in small red text on the card).
    var debugDetail: String? {
        if case .couldNotAnalyse(let detail) = self { detail } else { nil }
    }
}

/// Prints a "[Fold]" line in DEBUG builds only, so each step of folding shows in Xcode's console.
/// In App Store builds it does nothing.
nonisolated func foldLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    print("[Fold] " + message())
    #endif
}
