import Foundation
import Observation

/// Runs "How Europe sees it" for one Fold and holds what the sheet shows.
/// Country cards are added one at a time, as soon as each one is analysed,
/// then the "Across Europe" comparison is added at the end.
@Observable
final class HowEuropeViewModel {

    /// What the sheet is doing right now.
    enum Phase: Equatable {
        /// Not started yet.
        case idle
        /// Reading European outlets for the story.
        case searching
        /// The story itself isn't covered elsewhere, so looking at its wider topic.
        case searchingTopic
        /// Analysing this country's coverage (the cards before it are already showing).
        case analysing(countryName: String)
        /// Comparing all the countries.
        case comparing
        /// Everything is done.
        case done
        /// No country other than the story's own has covered it (or its wider topic) yet.
        case notEnoughCoverage
    }

    private(set) var phase: Phase = .idle
    /// The finished country cards, most articles first.
    private(set) var countries: [CountryCoverage] = []
    /// What every country shares, and where they differ. `nil` until it's written.
    private(set) var comparison: EuropeComparison?
    /// Every country that has coverage, known as soon as the search finishes
    /// (so the strip at the top lights up before the cards are written).
    private(set) var coveredCountryCodes: Set<String> = []
    /// False when Apple Intelligence wasn't available, so only the coverage is shown.
    private(set) var isAnalysed = true
    /// True when Apple Intelligence was available but couldn't analyse some countries.
    private(set) var someAnalysisFailed = false
    /// Set when the cards are about the story's wider topic (e.g. "Professional snooker"),
    /// because no other country covered the story itself.
    private(set) var widerTopic: String?

    private let finder = EuropeCoverageFinder()

    /// Finds and analyses the coverage, or shows the saved result if there's a fresh one.
    func load(for story: FoldStory) async {
        guard phase == .idle else { return }

        // Saved in the last 6 hours? Show it straight away.
        if let saved = EuropeCoverageFinder.cache.value(for: story.id) {
            show(saved)
            return
        }

        isAnalysed = finder.isAvailable
        phase = .searching

        let terms = await finder.searchTerms(for: story)
        foldLog("How Europe sees it: searching for \(terms)")
        var groups = await finder.coverage(for: terms, storyCountry: story.country.code)
        foldLog("How Europe sees it: coverage from \(groups.map(\.code)) (story is from \(story.country.code))")

        // No other country covered the story itself? Look at its wider topic instead.
        if groups.filter({ $0.code != story.country.code }).count < EuropeCoverageFinder.minimumOtherCountries {
            phase = .searchingTopic
            guard let topic = await finder.widerTopic(for: story) else {
                phase = .notEnoughCoverage
                return
            }
            groups = await finder.topicCoverage(for: topic.terms, storyCountry: story.country.code)
            guard !groups.isEmpty else {
                // Not saved, so the story is checked again next time (other countries may pick it up).
                phase = .notEnoughCoverage
                return
            }
            widerTopic = topic.label
        }
        coveredCountryCodes = Set(groups.map(\.code))

        // One country at a time: each card appears as soon as it's analysed.
        for group in groups {
            let countryName = Country.with(code: group.code).name
            phase = .analysing(countryName: countryName)
            let analysis = await finder.analyse(countryName: countryName, story: story, articles: group.articles, widerTopic: widerTopic)
            if analysis == nil && isAnalysed { someAnalysisFailed = true }
            countries.append(CountryCoverage(
                countryCode: group.code,
                countryName: countryName,
                outlets: Self.uniqueOutlets(in: group.articles),
                focus: analysis?.focus,
                framing: analysis?.framing,
                localAngle: Self.nonEmpty(analysis?.localAngle),
                // The outlets' own words, so the card says something even without an analysis.
                excerpt: Self.excerpt(from: group.articles),
                articles: group.articles.map {
                    CoverageArticle(title: $0.title, outlet: EuropeCoverageFinder.outletName(for: $0), url: $0.articleURL)
                }
            ))
        }

        // Then compare them all.
        if isAnalysed {
            phase = .comparing
            comparison = await finder.compare(countries, story: story, widerTopic: widerTopic)
        }

        EuropeCoverageFinder.cache.save(
            EuropeAnalysis(countries: countries, comparison: comparison, isAnalysed: isAnalysed, widerTopic: widerTopic),
            for: story.id
        )
        phase = .done
    }

    /// Shows a finished (saved) result.
    private func show(_ saved: EuropeAnalysis) {
        countries = saved.countries
        comparison = saved.comparison
        isAnalysed = saved.isAnalysed
        widerTopic = saved.widerTopic
        coveredCountryCodes = Set(saved.countries.map(\.countryCode))
        phase = saved.countries.isEmpty ? .notEnoughCoverage : .done
    }

    /// The outlets' names, each once, in order.
    private static func uniqueOutlets(in articles: [Article]) -> [String] {
        var seen = Set<String>()
        return articles.map { EuropeCoverageFinder.outletName(for: $0) }.filter { seen.insert($0).inserted }
    }

    /// The first article's description, cut to about two sentences. `nil` if there isn't one.
    private static func excerpt(from articles: [Article]) -> String? {
        guard let summary = articles.compactMap(\.summary).first(where: { !$0.isEmpty }) else { return nil }
        guard summary.count > 220 else { return summary }
        let cut = summary.prefix(220)
        let lastSpace = cut.lastIndex(of: " ") ?? cut.endIndex
        return String(cut[..<lastSpace]) + "…"
    }

    /// `nil` for empty text (the model sometimes writes "" instead of leaving it out).
    private static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    // MARK: - Previews

    /// A finished result with sample cards, for previews (no searching or Apple Intelligence).
    static func preview(_ analysis: EuropeAnalysis) -> HowEuropeViewModel {
        let model = HowEuropeViewModel()
        model.show(analysis)
        return model
    }
}
