import Foundation

/// The AI part of "How Europe sees it": it reads each country's articles and writes what the
/// sheet shows (the summary and one card per country).
/// Finding the articles stays the same whichever version is used; only this part changes.
/// - `OnDeviceEuropeAnalysis` (today): Apple Intelligence on the iPhone. English articles only.
/// - `ServerEuropeAnalysis` (later): Claude Haiku on Evenfold's server, which can also read
///   native-language articles (German, French, Spanish, Italian, Polish…).
protocol EuropeAnalysisService {
    /// False when this version can't run (e.g. Apple Intelligence is off), so the sheet
    /// shows only the outlets' own words.
    var isAvailable: Bool { get }

    /// Writes the summary and the country cards for the grouped articles.
    /// - Parameters:
    ///   - groups: Each country's articles, by two-letter country code, in the order to show them.
    ///   - widerTopic: Set when the articles are about the story's wider topic, not the story itself.
    ///   - onUpdate: Called with the result so far, so the sheet can fill in bit by bit.
    /// - Returns: The finished result (always one card per country, even when nothing could be written).
    func analyse(
        _ groups: [(code: String, articles: [Article])],
        story: FoldStory,
        widerTopic: String?,
        onUpdate: (EuropeAnalysis) -> Void
    ) async -> EuropeAnalysis
}

/// "How Europe sees it" with Apple Intelligence on the iPhone (how it works today):
/// first the summary is streamed in, then each country's card is written one at a time.
struct OnDeviceEuropeAnalysis: EuropeAnalysisService {
    private let finder = EuropeCoverageFinder()

    var isAvailable: Bool {
        finder.isAvailable
    }

    func analyse(
        _ groups: [(code: String, articles: [Article])],
        story: FoldStory,
        widerTopic: String?,
        onUpdate: (EuropeAnalysis) -> Void
    ) async -> EuropeAnalysis {
        var summary: EuropeSummary?
        var countries: [CountryCoverage] = []
        /// The result so far, for `onUpdate`.
        func current() -> EuropeAnalysis {
            EuropeAnalysis(countries: countries, summary: summary, isAnalysed: isAvailable, widerTopic: widerTopic)
        }

        // 1. The summary at the top, streamed in as it's written.
        if isAvailable {
            summary = await finder.summarise(groups, story: story, widerTopic: widerTopic) { partial in
                summary = partial
                onUpdate(current())
            }
            onUpdate(current())
        }

        // 2. One country at a time: each card is shown as soon as it's written.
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
                articles: group.articles.map(CoverageArticle.init(article:))
            ))
            onUpdate(current())
        }
        return current()
    }

    /// The first article's description, cut to about two sentences. `nil` if there isn't one.
    private static func excerpt(from articles: [Article]) -> String? {
        guard let summary = articles.compactMap(\.summary).first(where: { !$0.isEmpty }) else { return nil }
        guard summary.count > 220 else { return summary }
        let cut = summary.prefix(220)
        let lastSpace = cut.lastIndex(of: " ") ?? cut.endIndex
        return String(cut[..<lastSpace]) + "…"
    }

    /// The text, or `nil` if the model left it empty.
    private static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}

extension CoverageArticle {
    /// An article as the card shows it: headline, outlet, link and date.
    init(article: Article) {
        self.init(
            title: article.title,
            outlet: EuropeCoverageFinder.outletName(for: article),
            url: article.articleURL,
            publishedAt: article.publishedAt
        )
    }
}
