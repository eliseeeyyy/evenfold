import Foundation
import Observation

/// Holds the longer, AI-written summary for the article page.
@Observable
final class ArticleSummaryViewModel {

    /// Where the longer summary is.
    enum State {
        /// Nothing to show (e.g. Apple Intelligence isn't available).
        case none
        /// Downloading and summarising the article.
        case loading
        /// The longer summary is ready.
        case ready(String)
        /// It couldn't be made; the message says why.
        case failed(String)
    }

    private(set) var state: State = .none

    /// True once the longer summary is ready (used to animate it in).
    var isReady: Bool {
        if case .ready = state { return true }
        return false
    }

    private let summarizer = ArticleSummarizer()

    /// Makes the longer summary, once per article page.
    func load(for article: Article) async {
        guard case .none = state else { return }

        // Say so on screen, instead of silently showing only the short description.
        guard summarizer.isAvailable else {
            state = .failed(ArticleSummarizer.SummaryError.unavailable.errorDescription ?? "")
            return
        }

        state = .loading
        do {
            state = .ready(try await summarizer.longSummary(for: article))
        } catch is CancellationError {
            state = .none
        } catch {
            let message = (error as? LocalizedError)?.errorDescription
                ?? String(localized: "Couldn't make a longer summary. Tap below to read it on the website.")
            state = .failed(message)
        }
    }
}
