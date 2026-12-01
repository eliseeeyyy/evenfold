import Foundation
import Observation

/// Holds the "How Europe sees it" sheet: one card per country.
@Observable
final class EuropeViewModel {

    /// What the sheet is doing right now.
    enum Phase {
        case loading
        case loaded
        /// Fewer than 2 other countries covered it.
        case notEnoughCoverage
        case error(String)
    }

    private(set) var phase: Phase = .loading
    /// One card per country, in the order they arrived.
    private(set) var cards: [EuropeCountryView] = []

    private let service: EuropeCoverageService

    /// We need at least this many other countries to compare.
    private let minimumCountries = 2

    init(service: EuropeCoverageService = EuropeCoverageService()) {
        self.service = service
    }

    /// Searches other countries, adding cards one by one as they're ready.
    func load(for story: FoldStory) async {
        guard case .loading = phase, cards.isEmpty else { return }

        do {
            let count = try await service.findCoverage(of: story) { view in
                cards.append(view)
            }
            phase = count >= minimumCountries ? .loaded : .notEnoughCoverage
        } catch is CancellationError {
            // The sheet was closed mid-search. Nothing to show.
        } catch {
            let message = (error as? LocalizedError)?.errorDescription
                ?? "Couldn't search European news. Try again later."
            phase = .error(message)
        }
    }

}
