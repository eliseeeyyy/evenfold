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
/// - For a server Fold: the view written on Evenfold's server (from English and native-language
///   outlets), loaded only when the sheet opens.
/// - Otherwise, or when the server can't be reached: made on this iPhone. Once the search is done,
///   the summary is streamed in first, then the country cards are filled in one at a time.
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
    /// True when the view came from the server (it can cover any European country, not just the app's list).
    private(set) var isFromServer = false
    /// What to say when the server has no view: "Not covered elsewhere yet — check back later"
    /// (international stories) or "Mostly a United Kingdom story" (home news).
    private(set) var serverMessage: String?
    /// True while the server makes the view for the first time (about 30 seconds): the sheet says
    /// "Preparing…" with a note and a spinner, and the parts appear as they're written.
    private(set) var isPreparing = false

    /// Finds each country's articles.
    private let finder = EuropeCoverageFinder()
    /// Writes the summary and the country cards from those articles: Apple Intelligence on the
    /// iPhone today. Swap in another `EuropeAnalysisService` (e.g. the server) to change only this part.
    private let analysis: any EuropeAnalysisService = OnDeviceEuropeAnalysis()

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

    /// True when the server has no view for us right now (no connection, it was busy, or it doesn't
    /// know the story). The sheet then says "Not available yet — try again later" (never
    /// "Mostly a … story", which needs the server to have searched).
    private(set) var loadFailed = false

    /// Asks the server for the Fold's view. The answer decides what the sheet shows:
    /// - a view: the big picture and the country cards;
    /// - none: the server searched outlets abroad and found no coverage, so "Mostly a United Kingdom
    ///   story" (or "Not covered elsewhere yet — check back later" for stories about events abroad);
    /// - no answer: "Not available yet — try again later".
    private func loadFromServer(_ story: FoldStory) async {
        isFromServer = true
        loadFailed = false
        serverMessage = nil
        // Not made yet (no view, and not looked for): the server writes it now, in about 30 seconds.
        isPreparing = (story.europeCountries ?? 0) == 0 && story.europeChecked != true
        defer { isPreparing = false }
        phase = .searching
        europeLog("asking the server · countries known so far: \(story.europeCountries ?? 0)")
        let result = await ServerFolds.shared.europeView(foldID: story.id) { part in
            // Shown as soon as it arrives; the finished view below replaces it all.
            switch part {
            case .bigPicture(let bigPicture):
                summary = bigPicture
            case .country(let country):
                countries.removeAll { $0.countryCode == country.countryCode }
                countries.append(country)
                articlesByCountry[country.countryCode] = country.articles
                otherCountryCount = countries.filter { $0.countryCode != story.country.code }.count
            }
            phase = .analysing
        }
        switch result {
        case .view(let view):
            europeLog("showing the server's view: \(view.countries.map(\.country))")
            show(view.analysis, storyCountry: story.country.code)
        case .none:
            clearParts()
            serverMessage = story.isInternational == true
                ? String(localized: "Not covered elsewhere yet — check back later")
                : String(localized: "Mostly a \(story.country.name) story")
            europeLog("the server searched and found no coverage abroad: showing \"\(serverMessage!)\"")
            phase = .notEnoughCoverage
        case .unavailable:
            europeLog("no answer from the server: showing \"Not available yet — try again later\"")
            clearParts()
            loadFailed = true
            phase = .notEnoughCoverage
        }
    }

    /// Forgets parts shown while the view was being written (when it then couldn't be finished).
    private func clearParts() {
        summary = nil
        countries = []
        articlesByCountry = [:]
        otherCountryCount = 0
    }

    /// "Tap to try again" after a failed request.
    func retry(for story: FoldStory) async {
        europeLog("trying again")
        phase = .idle
        await load(for: story)
    }

    /// Finds and analyses the coverage, or shows the saved result if there's a fresh one.
    func load(for story: FoldStory) async {
        europeLog("sheet opened: phase \(phase) · server Fold: \(story.isFromServer) · server reachable: \(ServerFolds.shared.isUsable)")
        guard phase == .idle else { return }

        // With the server set up, the view only ever comes from the server (never from Apple Intelligence
        // on this iPhone), even when Today's last download failed: asking is the real test of the connection.
        if ServerFolds.shared.isConfigured {
            // Opened on a stand-in (e.g. before the Fold page had loaded): use the server's Fold for it.
            if let serverStory = story.isFromServer ? story : ServerFolds.shared.story(rowID: story.id) {
                await loadFromServer(serverStory)
            } else {
                europeLog("the server hasn't folded \"\(story.headline)\": showing \"Not available yet — try again later\"")
                loadFailed = true
                phase = .notEnoughCoverage
            }
            return
        }
        europeLog("no server set up (no Secrets.plist): making it on this iPhone")

        // Saved in the last 6 hours? Show it straight away.
        if let saved = EuropeCoverageFinder.cache.value(for: story.id) {
            show(saved, storyCountry: story.country.code)
            return
        }

        isAnalysed = analysis.isAvailable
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
            articlesByCountry[group.code] = group.articles.map(CoverageArticle.init(article:))
        }
        otherCountryCount = groups.filter { $0.code != story.country.code }.count

        // The summary first (streamed in), then each country's card as soon as it's written.
        phase = isAnalysed ? .summarising : .analysing
        let result = await analysis.analyse(groups, story: story, widerTopic: widerTopic) { soFar in
            summary = soFar.summary
            countries = soFar.countries
            // Once the first card is in, the summary is finished.
            if !soFar.countries.isEmpty { phase = .analysing }
        }
        summary = result.summary
        countries = result.countries

        EuropeCoverageFinder.cache.save(result, for: story.id)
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
