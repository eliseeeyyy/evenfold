import Foundation
import Observation

/// The four parts of Europe the country cards are grouped into.
enum EuropeRegion: CaseIterable {
    case western, nordics, centralEastern, southern

    var title: LocalizedStringResource {
        switch self {
        case .western: "Western Europe"
        case .nordics: "Nordics"
        case .centralEastern: "Central & Eastern Europe"
        case .southern: "Southern Europe"
        }
    }

    /// The region a country belongs to, by its two-letter code. Unknown codes count as Western Europe.
    static func of(_ code: String) -> EuropeRegion {
        switch code {
        case "se", "dk", "no", "fi", "is": .nordics
        case "pl", "cz", "sk", "hu", "ro", "bg", "ee", "lv", "lt", "si", "hr", "rs", "ua", "ba", "al": .centralEastern
        case "es", "it", "pt", "gr", "mt", "cy": .southern
        default: .western
        }
    }
}

/// Runs "How Europe sees it" for one Fold and holds what the sheet shows.
/// Once the search is done, the summary is streamed in first, then the country cards
/// are filled in one at a time, as soon as each one is analysed.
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
        /// Writing the summary at the top.
        case summarising
        /// Analysing the countries (the cards that are ready are already showing).
        case analysing
        /// Everything is done.
        case done
        /// No country other than the story's own has covered it (or its wider topic) yet.
        case notEnoughCoverage
    }

    private(set) var phase: Phase = .idle
    /// The finished country cards.
    private(set) var countries: [CountryCoverage] = []
    /// Every covered country's articles, known as soon as the search finishes
    /// (so the strip, "First reported" and the placeholder cards appear before the analysis).
    private(set) var articlesByCountry: [String: [CoverageArticle]] = [:]
    /// "What Europe agrees on" and "Where countries differ". Filled in bit by bit while it streams.
    private(set) var summary: EuropeSummary?
    /// False when Apple Intelligence wasn't available, so only the coverage is shown.
    private(set) var isAnalysed = true
    /// Set when the cards are about the story's wider topic (e.g. "Professional snooker"),
    /// because no other country covered the story itself.
    private(set) var widerTopic: String?

    private let finder = EuropeCoverageFinder()

    /// Countries with coverage.
    var coveredCountryCodes: Set<String> {
        Set(articlesByCountry.keys)
    }

    /// Countries with coverage, other than the story's own. Set when the search finishes.
    private(set) var otherCountryCount = 0

    /// The finished card for a country, or `nil` while it's still being analysed.
    func card(for code: String) -> CountryCoverage? {
        countries.first { $0.countryCode == code }
    }

    /// The covered countries in one region, most articles first. Empty regions are hidden by the sheet.
    func countryCodes(in region: EuropeRegion) -> [String] {
        articlesByCountry
            .filter { EuropeRegion.of($0.key) == region }
            .sorted { first, second in
                if first.value.count != second.value.count { return first.value.count > second.value.count }
                return Country.with(code: first.key).name < Country.with(code: second.key).name
            }
            .map(\.key)
    }

    /// The earliest article across Europe (and its country), for "First reported by…". `nil` without dates.
    var firstReport: (article: CoverageArticle, countryCode: String)? {
        articlesByCountry
            .flatMap { code, articles in articles.map { (article: $0, countryCode: code) } }
            .filter { $0.article.publishedAt != nil }
            .min { $0.article.publishedAt! < $1.article.publishedAt! }
    }

    /// Finds and analyses the coverage, or shows the saved result if there's a fresh one.
    func load(for story: FoldStory) async {
        guard phase == .idle else { return }

        // Saved in the last 6 hours? Show it straight away.
        if let saved = EuropeCoverageFinder.cache.value(for: story.id) {
            show(saved, storyCountry: story.country.code)
            return
        }

        isAnalysed = finder.isAvailable
        phase = .searching

        let terms = await finder.searchTerms(for: story)
        foldLog("How Europe sees it: searching for \(terms)")
        var groups = await finder.coverage(for: story, terms: terms)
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
        for group in groups {
            articlesByCountry[group.code] = group.articles.map(Self.coverageArticle)
        }
        otherCountryCount = groups.filter { $0.code != story.country.code }.count

        // 1. The summary at the top, streamed in as it's written.
        if isAnalysed {
            phase = .summarising
            summary = await finder.summarise(groups, story: story, widerTopic: widerTopic) { partial in
                summary = partial
            }
        }

        // 2. One country at a time: each card replaces its placeholder as soon as it's analysed.
        phase = .analysing
        for group in groups {
            let countryName = Country.with(code: group.code).name
            let analysis = await finder.analyse(countryName: countryName, story: story, articles: group.articles, widerTopic: widerTopic)
            countries.append(CountryCoverage(
                countryCode: group.code,
                countryName: countryName,
                angle: analysis?.angle,
                framing: analysis?.framing,
                // The outlets' own words, so the card says something even without an analysis.
                excerpt: Self.excerpt(from: group.articles),
                mainConcern: Self.nonEmpty(analysis?.mainConcern),
                onlyHere: Self.nonEmpty(analysis?.onlyHere),
                whyItMatters: Self.nonEmpty(analysis?.whyItMatters),
                articles: group.articles.map(Self.coverageArticle)
            ))
        }

        EuropeCoverageFinder.cache.save(
            EuropeAnalysis(countries: countries, summary: summary, isAnalysed: isAnalysed, widerTopic: widerTopic),
            for: story.id
        )
        phase = .done
    }

    /// Shows a finished (saved) result.
    private func show(_ saved: EuropeAnalysis, storyCountry: String? = nil) {
        countries = saved.countries
        summary = saved.summary
        isAnalysed = saved.isAnalysed
        widerTopic = saved.widerTopic
        articlesByCountry = Dictionary(uniqueKeysWithValues: saved.countries.map { ($0.countryCode, $0.articles) })
        otherCountryCount = saved.countries.filter { $0.countryCode != storyCountry }.count
        phase = saved.countries.isEmpty ? .notEnoughCoverage : .done
    }

    /// The text, or `nil` if the model left it empty.
    private static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    /// An article as the card shows it: headline, outlet, link and date.
    private static func coverageArticle(_ article: Article) -> CoverageArticle {
        CoverageArticle(
            title: article.title,
            outlet: EuropeCoverageFinder.outletName(for: article),
            url: article.articleURL,
            publishedAt: article.publishedAt
        )
    }

    /// The first article's description, cut to about two sentences. `nil` if there isn't one.
    private static func excerpt(from articles: [Article]) -> String? {
        guard let summary = articles.compactMap(\.summary).first(where: { !$0.isEmpty }) else { return nil }
        guard summary.count > 220 else { return summary }
        let cut = summary.prefix(220)
        let lastSpace = cut.lastIndex(of: " ") ?? cut.endIndex
        return String(cut[..<lastSpace]) + "…"
    }

    // MARK: - Previews

    /// A finished result with sample cards, for previews (no searching or Apple Intelligence).
    static func preview(_ analysis: EuropeAnalysis) -> HowEuropeViewModel {
        let model = HowEuropeViewModel()
        model.show(analysis)
        return model
    }

    /// A result that's still loading: the coverage is known, but only some cards are written.
    static func previewLoading(_ analysis: EuropeAnalysis, readyCount: Int) -> HowEuropeViewModel {
        let model = HowEuropeViewModel()
        model.show(analysis)
        model.countries = Array(analysis.countries.prefix(readyCount))
        model.summary = nil
        model.phase = .summarising
        return model
    }
}
