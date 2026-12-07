import Foundation
import Observation

/// The Fold on an article page: nothing until the person taps **Unfold**,
/// then it streams in (or appears instantly if it was made before).
@Observable
final class ArticleFoldViewModel {

    private(set) var state: FoldState = .notFolded
    /// The exact technical reason folding failed. Only filled in DEBUG builds, to show on the card,
    /// and only for unexpected errors (not for normal cases like "only one outlet covers this").
    private(set) var debugError: String?
    /// True when trying again straight away can't help (e.g. only one outlet covers the story).
    private(set) var canRetry = true

    /// A message if stories can't be folded on this device, or `nil` if they can.
    var unavailableReason: String? {
        FoldCoordinator.shared.unavailableReason
    }

    /// Shows a Fold the person saved earlier, straight away, without making it again.
    func showSaved(_ story: FoldStory) {
        if case .notFolded = state {
            state = .folded(story)
        }
    }

    /// Makes the Fold for this article when the person taps Unfold.
    func unfold(_ article: Article, in country: Country) async {
        foldLog("Unfold tapped: \"\(article.title)\"")
        // Ignore extra taps while it's already working or done.
        switch state {
        case .folding, .streaming, .folded:
            return
        case .notFolded, .failed:
            break
        }

        state = .folding
        debugError = nil
        do {
            let story = try await FoldCoordinator.shared.fold(article, in: country) { [weak self] preview in
                self?.show(preview)
            }
            state = .folded(story)
            foldLog("Fold shown on screen: \"\(story.headline)\"")
        } catch {
            foldLog("Folding failed: \(String(reflecting: error))")

            // Normal, expected outcomes: say why in plain words, with no red debug text.
            switch error as? FoldError {
            case .notEnoughCoverage, .unavailable, .foldingSoon, .noFold:
                canRetry = false
            default:
                canRetry = true
                #if DEBUG
                debugError = (error as? FoldError)?.debugDetail ?? String(reflecting: error)
                #endif
            }
            // `FoldError` and `NewsServiceError` both have friendly messages.
            var message = (error as? LocalizedError)?.errorDescription
                ?? String(localized: "Couldn't fold this story. Try again.")
            // On the smaller backup feeds, fewer outlets are checked: say so.
            if case .notEnoughCoverage = error as? FoldError, FallbackNewsService.isUsingBackup {
                message += " " + String(localized: "Evenfold is using its backup news feeds today, so fewer outlets are checked. Live blogs and sport are often only on one site.")
            }
            state = .failed(message)
        }
    }

    /// Shows the Fold-so-far while it's streaming in (late updates are ignored).
    private func show(_ preview: FoldPreview) {
        switch state {
        case .folding, .streaming:
            state = .streaming(preview)
        default:
            break
        }
    }
}
