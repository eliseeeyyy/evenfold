import Foundation
import Observation

/// Holds the search results for the Search tab.
@Observable
final class SearchViewModel {

    /// Everything the search screen can be showing.
    enum State {
        /// Nothing searched yet.
        case idle
        case searching
        case results([Article])
        case noResults
        case error(String)
    }

    private(set) var state: State = .idle

    private let service: NewsService

    init(service: NewsService = CombinedNewsService()) {
        self.service = service
    }

    /// Searches headlines in a country. Called when the person taps Search on the keyboard.
    func search(_ query: String, countryCode: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            state = .idle
            return
        }

        state = .searching

        do {
            let country = Country.with(code: countryCode)
            let articles = try await service.search(trimmed, in: country)
            state = articles.isEmpty ? .noResults : .results(articles)
        } catch is CancellationError {
            // A new search started before this one finished. Nothing to show.
        } catch let error as URLError where error.code == .cancelled {
            // Same as above, but reported by URLSession.
        } catch let error as NewsServiceError {
            state = .error(error.localizedDescription)
        } catch {
            state = .error(String(localized: "Couldn't search right now. Try again."))
        }
    }

    /// Clears the results when the search field is emptied.
    func reset() {
        state = .idle
    }
}
