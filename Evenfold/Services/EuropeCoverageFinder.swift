import Foundation
import FoundationModels
import NaturalLanguage
import os

/// Prints a "[Europe]" line in DEBUG builds, to see why a story did or didn't find coverage.
/// Also written to the system log, so it can be read during UI tests (where printed lines are lost).
nonisolated func europeLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    let line = message()
    print("[Europe] " + line)
    Logger(subsystem: "Evenfold", category: "Europe").notice("[Europe] \(line, privacy: .public)")
    #endif
}

/// One article shown on a country's card in "How Europe sees it".
nonisolated struct CoverageArticle: Codable, Hashable, Identifiable {
    let title: String
    let outlet: String
    let url: URL
    /// When the outlet published it. `nil` if the feed didn't say.
    var publishedAt: Date? = nil
    /// The article's language, e.g. "de" (server views only). `nil` means English.
    var language: String? = nil

    var id: URL { url }
}

/// How one country's outlets cover a story.
nonisolated struct CountryCoverage: Codable, Hashable, Identifiable {
    /// Two-letter code, e.g. "ie".
    let countryCode: String
    let countryName: String
    /// The angle these outlets take: one of `EuropeAngle.all`, e.g. "Economy". `nil` without Apple Intelligence.
    var angle: String? = nil
    /// One neutral sentence on how these outlets frame the story. `nil` without Apple Intelligence.
    var framing: String? = nil
    /// A short excerpt from the outlets' own description of the story (shown when there's no framing).
    var excerpt: String? = nil
    /// What these outlets worry about most, in a few words, e.g. "party leadership" (Compare's table).
    var mainConcern: String? = nil
    /// One detail only these outlets mention (Swipe's cards).
    var onlyHere: String? = nil
    /// One sentence on why the story matters to people in this country (Swipe's cards).
    var whyItMatters: String? = nil
    /// Up to 2 articles, shown in the card's Sources.
    let articles: [CoverageArticle]

    var id: String { countryCode }

    /// The earliest article from this country that has a date, if any.
    var firstArticle: CoverageArticle? {
        articles.filter { $0.publishedAt != nil }.min { $0.publishedAt! < $1.publishedAt! }
    }
}

/// The angles a country's coverage can take. The model picks exactly one of these.
nonisolated enum EuropeAngle {
    static let all = ["Economy", "Security", "Energy", "Politics", "Human impact", "Diplomacy", "Other"]
}

/// The summary at the top of the sheet, written from the articles' own headlines and descriptions.
nonisolated struct EuropeSummary: Codable, Hashable {
    /// 2–3 short facts reported by outlets in most countries.
    var agreedFacts: [String]
    /// 1–2 sentences on the main difference in focus between countries.
    /// Only shown when 3 or more countries have coverage.
    var differences: String?
}

/// Everything "How Europe sees it" shows for one story (this is what gets cached).
nonisolated struct EuropeAnalysis: Codable {
    let countries: [CountryCoverage]
    let summary: EuropeSummary?
    /// False when Apple Intelligence wasn't available, so only the coverage is shown.
    let isAnalysed: Bool
    /// Set when no other country covered the story itself, so the cards are about
    /// the wider topic instead, e.g. "Professional snooker". `nil` means the story itself.
    var widerTopic: String? = nil
}

/// What the quick check on the button found.
nonisolated struct EuropeQuickCheck: Equatable {
    /// Other countries with coverage.
    let countries: [String]
    /// True when that coverage is of the wider topic, not the story itself.
    let isWiderTopic: Bool
}

/// Does the work behind "How Europe sees it":
/// 1. Apple Intelligence picks 3–5 search terms from the Fold's headline and facts.
/// 2. Every outlet's free RSS feed is read and searched for those terms.
///    If that finds 1 or 2 other countries, NewsData is searched too (on the same outlets only).
/// 3. Articles from the last 72 hours are grouped by the outlet's country (up to 2 per country).
/// 4. Apple Intelligence writes the summary from all the headlines and descriptions:
///    what most countries report, and where their focus differs (streamed in as it's written).
/// 5. For each country, Apple Intelligence picks the angle its outlets take and
///    writes one sentence on how they frame the story.
///
/// If no other country has covered the story itself (common for national news, e.g. UK sport),
/// it falls back to the wider topic: Apple Intelligence names the topic (e.g. "Professional snooker")
/// and its search terms, and the same steps run for that topic, leaving out the story's own country.
struct EuropeCoverageFinder {

    /// At least this many countries (other than the story's own) are needed to show anything.
    static let minimumOtherCountries = 1
    /// If the feeds find fewer other countries than this, NewsData is searched once for the story.
    static let enoughOtherCountries = 2
    /// Cross-country matching (looser than for one country's outlets, which word stories differently):
    /// similar meaning plus a shared name, or very similar meaning on its own.
    nonisolated static let similarityWithName = 0.5
    nonisolated static let similarityAlone = 0.7
    /// The most articles kept for each country.
    nonisolated static let maxArticlesPerCountry = 2
    /// Only articles from the last 72 hours count.
    nonisolated static let maxArticleAge: TimeInterval = 72 * 60 * 60

    /// Finished results, kept for 6 hours per story so the same work isn't repeated.
    /// (Only results with coverage are kept, so a story can still be found once other countries pick it up.)
    static let cache = ResultCache<EuropeAnalysis>(name: "how-europe-sees-it-v5", maxAge: 6 * 60 * 60)
    /// NewsData's results for each story, kept for 6 hours so its limited requests aren't spent twice.
    static let newsDataCache = ResultCache<[Article]>(name: "how-europe-newsdata", maxAge: 6 * 60 * 60)

    private let feeds = RSSNewsService()
    private let news = NewsDataService()
    private let logger = Logger(subsystem: "Evenfold", category: "EuropeCoverageFinder")

    /// True when Apple Intelligence can be used on this device.
    var isAvailable: Bool {
        SystemLanguageModel.default.isAvailable
    }

    // MARK: - Quick check

    /// Search terms already picked for each story, so the quick check and the full search
    /// use the same ones (and Apple Intelligence isn't asked twice).
    private static var termsByStory: [String: [String]] = [:]

    /// A quick, free check using the RSS feeds only (no NewsData requests):
    /// the countries other than the story's own whose outlets cover it.
    /// Shown on the button, so people can see whether there's anything before tapping.
    /// If no other country covers the story itself, it checks the wider topic instead.
    func quickCheck(for story: FoldStory) async -> EuropeQuickCheck {
        let feedStories = await feedArticles()
        let exact = await Self.sameStoryGroups(for: story, in: feedStories).map(\.code).filter { $0 != story.country.code }
        if !exact.isEmpty {
            return EuropeQuickCheck(countries: exact, isWiderTopic: false)
        }

        guard let topic = await widerTopic(for: story) else {
            return EuropeQuickCheck(countries: [], isWiderTopic: false)
        }
        let topicCountries = Self.topicGroups(feedStories, terms: topic.terms, excluding: story.country.code).map(\.code)
        return EuropeQuickCheck(countries: topicCountries, isWiderTopic: !topicCountries.isEmpty)
    }

    // MARK: - The wider topic (when the story itself isn't covered elsewhere)

    /// The topics already picked for each story, so Apple Intelligence isn't asked twice.
    private static var topicByStory: [String: (label: String, terms: [String])] = [:]

    /// The wider topic of a story and 2–5 search terms for it,
    /// e.g. ("Professional snooker", ["snooker", "World Snooker Tour"]). `nil` if there's no clear one.
    func widerTopic(for story: FoldStory) async -> (label: String, terms: [String])? {
        if let saved = Self.topicByStory[story.id] {
            return saved
        }

        // Only Apple Intelligence can name a topic well. A guess from the headline's words
        // (e.g. "payments") would match unrelated stories, so without it there's no fallback.
        var topic: (label: String, terms: [String])?
        if isAvailable {
            let prompt = """
            Headline: \(story.headline)
            Topic: \(story.category)
            Facts:
            \(story.facts.map { "- \($0)" }.joined(separator: "\n"))
            """
            if let reply = await generate(
                WiderTopic.self,
                prompt: prompt,
                instructions: Self.topicInstructions,
                jsonShape: #"{"label": "2 to 4 words", "terms": ["term one", "term two"]}"#
            ) {
                let terms = reply.terms
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)) }
                    .filter {
                        $0.count >= 3
                            && !Self.commonWords.contains($0.lowercased())
                            && !Self.genericNames.contains($0.lowercased())
                            && !Self.tooBroadTopics.contains($0.lowercased())
                    }
                if !terms.isEmpty {
                    topic = (reply.label.trimmingCharacters(in: .whitespacesAndNewlines), Array(terms.prefix(5)))
                }
            }
        }
        if let topic {
            Self.topicByStory[story.id] = topic
            foldLog("How Europe sees it: wider topic \"\(topic.label)\" with terms \(topic.terms)")
        }
        return topic
    }

    /// Finds coverage of the wider topic, leaving out the story's own country.
    func topicCoverage(for terms: [String], storyCountry: String) async -> [(code: String, articles: [Article])] {
        var found = await feedArticles()
        var groups = Self.topicGroups(found, terms: terms, excluding: storyCountry)
        // A few countries, but not many? Also search NewsData for more.
        if !groups.isEmpty && groups.count < Self.enoughOtherCountries {
            found += await newsDataArticles(for: terms)
            groups = Self.topicGroups(found, terms: terms, excluding: storyCountry)
        }
        foldLog("How Europe sees it: wider topic covered in \(groups.map(\.code))")
        return groups
    }

    // MARK: - 1. Search terms

    /// 3–5 search terms for the story, e.g. ["Spain", "election", "Sánchez"].
    func searchTerms(for story: FoldStory) async -> [String] {
        if let saved = Self.termsByStory[story.id] {
            return saved
        }
        let terms = await pickTerms(for: story)
        Self.termsByStory[story.id] = terms
        foldLog("How Europe sees it: search terms \(terms) for \"\(story.headline)\"")
        return terms
    }

    /// Asks Apple Intelligence for the terms, or uses the simple backup.
    private func pickTerms(for story: FoldStory) async -> [String] {
        if isAvailable {
            let prompt = """
            Headline: \(story.headline)
            Facts:
            \(story.facts.map { "- \($0)" }.joined(separator: "\n"))
            """
            let reply = await generate(
                SearchTerms.self,
                prompt: prompt,
                instructions: Self.termsInstructions,
                jsonShape: #"{"terms": ["term one", "term two", "term three"]}"#
            )
            let cleaned = (reply?.terms ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)) }
                .filter { !$0.isEmpty }
            if cleaned.count >= 2 {
                return Array(cleaned.prefix(5))
            }
            foldLog("How Europe sees it: Apple Intelligence gave no search terms, using the backup")
        }
        // Backup: names and the longest words in the headline.
        return Self.simpleTerms(from: story.headline, facts: story.facts)
    }

    // MARK: - 2 and 3. Find coverage and group by country

    /// Finds coverage of the story and groups it by country, countries with the most articles first.
    /// The RSS feeds first; if they find fewer than 2 other countries, NewsData is searched once.
    func coverage(for story: FoldStory, terms: [String]) async -> [(code: String, articles: [Article])] {
        var found = await feedArticles()
        var groups = await Self.sameStoryGroups(for: story, in: found, log: true)

        let otherCount = groups.filter { $0.code != story.country.code }.count
        if otherCount < Self.enoughOtherCountries {
            let names = Self.names(in: Self.text(of: story))
            found += await newsDataArticles(for: Array(names.map(\.capitalized)) + terms, cacheKey: story.id)
            groups = await Self.sameStoryGroups(for: story, in: found)
            europeLog("with NewsData: \(groups.map(\.code))")
        }
        return groups
    }

    /// Reads every outlet's RSS feed at the same time: every story from the last 72 hours
    /// (not just the newest few, as on Today). A feed that fails just adds nothing.
    private func feedArticles() async -> [Article] {
        await withTaskGroup(of: [Article].self) { group in
            for source in EuropeSourceDirectory.feedSources {
                guard let address = source.feed, let url = URL(string: address) else { continue }
                group.addTask {
                    await feeds.articles(fromFeedAt: url, outlet: source.name, countryCode: source.country, limits: .wide)
                }
            }
            var all: [Article] = []
            var emptyFeeds = 0
            for await articles in group {
                all += articles
                if articles.isEmpty { emptyFeeds += 1 }
            }
            let oldest = all.compactMap(\.publishedAt).min().map { Int(Date.now.timeIntervalSince($0) / 3_600) } ?? 0
            europeLog("read \(all.count) stories from \(EuropeSourceDirectory.feedSources.count) feeds (\(emptyFeeds) gave nothing), going back \(oldest)h")
            return all
        }
    }

    /// Searches NewsData for the terms on our outlets (English only), 5 outlets per request.
    /// With a `cacheKey`, the result is kept for 6 hours, so the same story never spends requests twice.
    /// Never fails: if NewsData can't be used (no key, allowance used up), it just adds nothing.
    private func newsDataArticles(for terms: [String], cacheKey: String? = nil) async -> [Article] {
        if let cacheKey, let saved = Self.newsDataCache.value(for: cacheKey) {
            europeLog("NewsData: \(saved.count) results saved earlier, no request needed")
            return saved
        }
        // Each term once (ignoring capitals), at most 6, e.g. "Burnham" OR "Rosebank" OR "oil field".
        var seen = Set<String>()
        let unique = terms.filter { seen.insert($0.lowercased()).inserted }.prefix(6)
        let query = unique.map { "\"\($0)\"" }.joined(separator: " OR ")
        var found: [Article] = []
        var usable = true
        for group in Self.groupsOfFive(EuropeSourceDirectory.searchDomains) {
            do {
                found += try await news.search(query, domains: group)
            } catch NewsServiceError.limitReached, NewsServiceError.missingAPIKey {
                // No point trying the other groups.
                logger.notice("NewsData can't be used right now; using the feeds only.")
                usable = false
                break
            } catch {
                logger.notice("A group of outlets couldn't be searched: \(String(describing: error))")
            }
        }
        europeLog("NewsData searched for \(query): \(found.count) results (\(usable ? "ok" : "out of requests or no key"), \(NewsDataUsage.today) requests used today)")
        // Only saved when NewsData could be used, so a story is tried again once it can.
        if let cacheKey, usable {
            Self.newsDataCache.save(found, for: cacheKey)
        }
        return found
    }

    /// The articles that are about the same story, grouped by country (up to 2 each, closest first).
    /// Other countries' outlets word a story very differently, so the rule is looser than for one
    /// country's outlets (`StoryGrouper`, used by Today and Folds). An article counts when EITHER:
    /// - its meaning is similar (at least 0.5) AND it shares an important name with the story
    ///   (a person, organisation or place, e.g. "Burnham"), OR
    /// - its meaning is very similar (at least 0.7) on its own.
    /// Runs away from the main thread (`@concurrent`): it reads names in hundreds of articles,
    /// which froze the screen when a story page opened.
    /// - Parameter log: Print what was checked and the closest misses ("[Europe]", DEBUG only).
    @concurrent
    nonisolated static func sameStoryGroups(for story: FoldStory, in articles: [Article], log: Bool = false) async -> [(code: String, articles: [Article])] {
        let candidates = Self.recentFromOurOutlets(articles)
        let storyArticle = Article(
            id: "story-" + story.id, title: story.headline, summary: story.facts.joined(separator: " "),
            sourceName: "", publishedAt: story.publishedAt, imageURL: nil, articleURL: URL(filePath: "/")
        )
        let (scores, _) = await MeaningMatcher.shared.similarities(of: storyArticle, to: candidates.map(\.article))
        // Names that say nothing about this particular story (its own country, "Europe") don't count.
        let storyNames = Self.names(in: Self.text(of: story)).subtracting(Self.everyStoryNames(for: story.country))

        var byCountry: [String: [(article: Article, score: Double)]] = [:]
        var misses: [(article: Article, score: Double, sharesName: Bool)] = []
        for (article, country) in candidates {
            let similarity = scores[article.id] ?? 0
            let sharesName = !storyNames.isDisjoint(with: Self.names(in: article.title + ". " + (article.summary ?? "")))
            if (similarity >= Self.similarityWithName && sharesName) || similarity >= Self.similarityAlone {
                byCountry[country, default: []].append((article, similarity))
            } else if country != story.country.code {
                misses.append((article, similarity, sharesName))
            }
        }

        if log {
            let others = candidates.filter { $0.country != story.country.code }.count
            let matched = byCountry.filter { $0.key != story.country.code }
            europeLog("\"\(story.headline)\": names \(storyNames.sorted()); \(others) articles from other countries checked, \(matched.values.map(\.count).reduce(0, +)) matched in \(matched.keys.sorted())")
            for miss in misses.sorted(by: { $0.score > $1.score }).prefix(5) {
                europeLog("  closest miss \(String(format: "%.2f", miss.score))\(miss.sharesName ? " + name" : ""): \(miss.article.title)")
            }
        }
        return Self.bestPerCountry(byCountry)
    }

    /// For the wider topic: recent articles from our outlets that mention at least one topic term
    /// (e.g. "snooker"), grouped by country. The story's own country is left out.
    private static func topicGroups(_ articles: [Article], terms: [String], excluding excludedCountry: String) -> [(code: String, articles: [Article])] {
        var byCountry: [String: [(article: Article, score: Double)]] = [:]
        for (article, country) in recentFromOurOutlets(articles) where country != excludedCountry {
            let score = matches(terms, in: article)
            if score >= 1 {
                byCountry[country, default: []].append((article, Double(score)))
            }
        }
        return bestPerCountry(byCountry)
    }

    /// Articles from the last 72 hours from outlets in `EuropeSources.json`, each with its country.
    /// The same story can come from both a feed and NewsData: it's kept once.
    nonisolated private static func recentFromOurOutlets(_ articles: [Article]) -> [(article: Article, country: String)] {
        let cutoff = Date.now.addingTimeInterval(-maxArticleAge)
        var seenLinks = Set<String>()
        var seenTitles = Set<String>()
        var kept: [(article: Article, country: String)] = []
        for article in articles {
            // Feeds sometimes leave out the date; their stories are the latest ones anyway.
            if let published = article.publishedAt, published < cutoff { continue }
            guard let outlet = EuropeSourceDirectory.outlet(for: article.articleURL) else { continue }
            let link = article.articleURL.host().map { $0 + article.articleURL.path() } ?? article.articleURL.absoluteString
            let simpleTitle = article.title.lowercased().filter { $0.isLetter || $0.isNumber }
            guard seenLinks.insert(link).inserted, seenTitles.insert(simpleTitle).inserted else { continue }
            kept.append((article, outlet.country))
        }
        return kept
    }

    /// Up to 2 articles per country (closest first, then newest), countries with the most articles first.
    nonisolated private static func bestPerCountry(_ byCountry: [String: [(article: Article, score: Double)]]) -> [(code: String, articles: [Article])] {
        let countryOrder = EuropeSourceDirectory.countryCodes
        return byCountry
            .map { code, scored in
                let best = scored
                    .sorted { ($0.score, $0.article.publishedAt ?? .distantPast) > ($1.score, $1.article.publishedAt ?? .distantPast) }
                    .prefix(maxArticlesPerCountry)
                    .map(\.article)
                return (code: code, articles: Array(best))
            }
            // Most articles first; ties keep the order of the sources file.
            .sorted {
                if $0.articles.count != $1.articles.count { return $0.articles.count > $1.articles.count }
                return (countryOrder.firstIndex(of: $0.code) ?? 0) < (countryOrder.firstIndex(of: $1.code) ?? 0)
            }
    }

    /// The story's headline and facts as one text.
    nonisolated private static func text(of story: FoldStory) -> String {
        story.headline + ". " + story.facts.joined(separator: " ")
    }

    /// The people, organisations and places named in a text (lowercased), found by Apple's
    /// on-device language tagger, e.g. ["andy burnham", "rosebank"].
    /// Some devices don't have the tagger's name data; then capitalised words count as names instead.
    nonisolated static func names(in text: String) -> Set<String> {
        guard NLTagger.availableTagSchemes(for: .word, language: .english).contains(.nameType) else {
            return capitalisedWords(in: text)
        }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var names = Set<String>()
        let nameTags: Set<NLTag> = [.personalName, .organizationName, .placeName]
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
            if let tag, nameTags.contains(tag) {
                names.insert(text[range].lowercased())
            }
            return true
        }
        return names
    }

    /// The backup for `names(in:)`: words that start with a capital (e.g. "Burnham", "Kyiv")
    /// or are abbreviations (e.g. "NATO"), lowercased. Skipped: common and everyday words, and
    /// words the text also uses in lowercase (e.g. "Children" starting a headline about "children's homes"),
    /// so title-case headlines ("Your Friend Is…") don't turn every word into a name.
    nonisolated static func capitalisedWords(in text: String) -> Set<String> {
        let words = text.split(whereSeparator: { !$0.isLetter }).map(String.init)
        let usedInLowercase = Set(words.filter { $0.first?.isLowercase == true })
        return Set(words.compactMap { word in
            let lower = word.lowercased()
            let isAbbreviation = word.count >= 2 && word == word.uppercased()
            guard word.first?.isUppercase == true, word.count >= 3 || isAbbreviation,
                  !usedInLowercase.contains(lower),
                  !commonWords.contains(lower), !genericNames.contains(lower),
                  !StoryGrouper.commonWords.contains(lower) else { return nil }
            return lower
        })
    }

    /// Names that appear in nearly every story from a country, so sharing them proves nothing:
    /// the country itself (e.g. "uk", "britain") and Europe.
    nonisolated private static func everyStoryNames(for country: Country) -> Set<String> {
        var names: Set<String> = ["europe", "eu", "european union", country.name.lowercased()]
        if country.code == "gb" {
            names.formUnion(["uk", "britain", "british", "great britain", "england", "english", "united", "kingdom", "united kingdom"])
        }
        return names
    }

    // MARK: - 4. Analyse one country

    /// The angle this country's outlets take and one sentence on how they frame the story,
    /// based only on their headlines and descriptions. `nil` if it can't be written.
    /// - Parameter widerTopic: Set when these articles are about the wider topic, not the story itself.
    func analyse(countryName: String, story: FoldStory, articles: [Article], widerTopic: String? = nil) async -> CountryAnalysis? {
        guard isAvailable else { return nil }

        let articleTexts = articles.map { article in
            var text = "Outlet: \(Self.outletName(for: article))\nHeadline: \(article.title)"
            if let summary = article.summary {
                text += "\nDescription: \(summary.prefix(400))"
            }
            return text
        }
        let prompt: String
        if let widerTopic {
            prompt = """
            The wider topic: \(widerTopic)

            Recent articles about this topic from outlets in \(countryName):
            \(articleTexts.joined(separator: "\n\n"))
            """
        } else {
            prompt = """
            The story: \(story.headline)
            What all outlets agree on:
            \(story.facts.map { "- \($0)" }.joined(separator: "\n"))

            How outlets in \(countryName) cover it:
            \(articleTexts.joined(separator: "\n\n"))
            """
        }

        let analysis = await generate(
            CountryAnalysis.self,
            prompt: prompt,
            instructions: widerTopic == nil ? Self.analysisInstructions : Self.topicAnalysisInstructions,
            jsonShape: #"{"angle": "Economy", "framing": "one sentence", "mainConcern": "2 to 5 words", "onlyHere": "one sentence", "whyItMatters": "one sentence"}"#
        )
        guard var analysis, !analysis.framing.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        // News mode answers in plain JSON, so make sure the angle is really one of the list.
        if !EuropeAngle.all.contains(analysis.angle) { analysis.angle = "Other" }
        return analysis
    }

    // MARK: - 4. The summary

    /// "What Europe agrees on" and "Where countries differ", written only from the articles'
    /// headlines and descriptions. Streamed: `onPartial` gets the summary as it's being written.
    /// `nil` if it can't be written (or Apple Intelligence isn't available).
    func summarise(
        _ groups: [(code: String, articles: [Article])],
        story: FoldStory,
        widerTopic: String? = nil,
        onPartial: (EuropeSummary) -> Void
    ) async -> EuropeSummary? {
        guard isAvailable, !groups.isEmpty else { return nil }

        // Each country's articles, in the outlets' own words.
        let countryTexts = groups.map { group in
            let articles = group.articles.map { article in
                "- \(article.title)" + (article.summary.map { ": \($0.prefix(300))" } ?? "")
            }
            return "\(Country.with(code: group.code).name):\n" + articles.joined(separator: "\n")
        }
        let prompt = """
            \(widerTopic.map { "The wider topic: \($0)" } ?? "The story: \(story.headline)")

            Articles from outlets in each country:
            \(countryTexts.joined(separator: "\n\n"))
            """

        var written: SummaryDraft?
        do {
            let session = LanguageModelSession(instructions: Self.summaryInstructions)
            let stream = session.streamResponse(to: prompt, generating: SummaryDraft.self)
            for try await snapshot in stream {
                onPartial(Self.cleaned(snapshot.content.agreedFacts ?? [], snapshot.content.differences))
            }
            written = try await stream.collect().content
        } catch {
            // The default safety filter often blocks news about conflicts or crime: try news mode (no streaming).
            foldLog("How Europe sees it: summary failed (\(String(describing: error))), trying news mode")
            written = await generate(
                SummaryDraft.self,
                prompt: prompt,
                instructions: Self.summaryInstructions,
                jsonShape: #"{"agreedFacts": ["short fact", "short fact"], "differences": "one or two sentences"}"#
            )
        }
        guard let written else { return nil }
        let summary = Self.cleaned(written.agreedFacts, written.differences)
        return summary.agreedFacts.isEmpty ? nil : summary
    }

    /// Trims the model's text, drops empty lines and keeps at most 3 facts.
    private static func cleaned(_ facts: [String], _ differences: String?) -> EuropeSummary {
        let facts = facts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let differences = differences?.trimmingCharacters(in: .whitespacesAndNewlines)
        return EuropeSummary(agreedFacts: Array(facts.prefix(3)), differences: differences?.isEmpty == false ? differences : nil)
    }

    /// The outlet's name from `EuropeSources.json` (e.g. "BBC News"), or the name the feed gave.
    static func outletName(for article: Article) -> String {
        EuropeSourceDirectory.outlet(for: article.articleURL)?.name ?? article.sourceName
    }

    // MARK: - Asking Apple Intelligence

    /// Asks the model to fill in `T`. If Apple's default safety filter blocks it (common for news
    /// about crime, war or politics), tries once more in Apple's mode for summarising news,
    /// which only answers in plain text, so the same fields are asked for as JSON.
    private func generate<T: Generable & Decodable>(
        _ type: T.Type,
        prompt: String,
        instructions: String,
        jsonShape: String
    ) async -> T? {
        do {
            let session = LanguageModelSession(instructions: instructions)
            return try await session.respond(to: prompt, generating: T.self).content
        } catch {
            foldLog("How Europe sees it: Apple Intelligence failed (\(String(describing: error))), trying news mode")
        }

        do {
            let newsModel = SystemLanguageModel(guardrails: .permissiveContentTransformations)
            let session = LanguageModelSession(model: newsModel, instructions: instructions)
            let reply = try await session.respond(to: prompt + "\n\nAnswer only with JSON in this shape:\n" + jsonShape).content
            // The model sometimes wraps the JSON in extra text, so keep only the part in { }.
            guard
                let start = reply.firstIndex(of: "{"),
                let end = reply.lastIndex(of: "}"),
                let data = String(reply[start...end]).data(using: .utf8)
            else { return nil }
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            foldLog("How Europe sees it: news mode failed too (\(String(describing: error)))")
            return nil
        }
    }

    // MARK: - Helpers

    /// Capitalised words that appear in lots of unrelated stories.
    nonisolated private static let genericNames: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "january", "february", "march", "april", "may", "june", "july", "august",
        "september", "october", "november", "december",
        "minister", "president", "prime minister", "police", "government", "lord", "street",
        "city", "court", "council", "mp", "mps", "north", "south", "east", "west", "world",
        "new", "national", "international", "europe", "european", "man", "woman",
    ]

    /// How many of the terms appear in the article's headline or description, as whole words
    /// (so "PP" doesn't match inside "happy"). Capitals and accents are ignored, except for
    /// abbreviations in capitals like "PP" or "EU", which must match exactly.
    private static func matches(_ terms: [String], in article: Article) -> Int {
        let text = article.title + " " + (article.summary ?? "")
        return terms.filter { term in
            let pattern = "\\b" + NSRegularExpression.escapedPattern(for: term) + "\\b"
            let isAbbreviation = term == term.uppercased() && term.count <= 5
            let options: String.CompareOptions = isAbbreviation
                ? [.regularExpression]
                : [.regularExpression, .caseInsensitive, .diacriticInsensitive]
            return text.range(of: pattern, options: options) != nil
        }.count
    }

    /// Splits a list into groups of up to 5.
    private static func groupsOfFive(_ items: [String]) -> [[String]] {
        stride(from: 0, to: items.count, by: 5).map { Array(items[$0..<min($0 + 5, items.count)]) }
    }

    /// Backup search terms when Apple Intelligence can't pick them, up to 4:
    /// names first (capitalised words and abbreviations), then the longest other words. Common words are skipped,
    /// and so is the headline's first word, which is capitalised anyway (e.g. "Fresh", "Disgraced"),
    /// unless the facts also use it with a capital (e.g. "France").
    private static func simpleTerms(from headline: String, facts: [String]) -> [String] {
        let words = headline.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let factWords = Set(facts.joined(separator: " ").split(whereSeparator: { !$0.isLetter }).map(String.init))

        var names: [String] = []
        for (index, word) in words.enumerated() {
            // Names of 3+ letters (e.g. "Vox"), or abbreviations in capitals (e.g. "PP", "EU").
            let isAbbreviation = word.count >= 2 && word == word.uppercased() && word.contains(where: \.isLetter)
            guard word.count >= 3 || isAbbreviation, word.first?.isUppercase == true,
                  !commonWords.contains(word.lowercased()), !genericNames.contains(word.lowercased()),
                  !names.contains(word) else { continue }
            // The first word is only a name if the facts use it with a capital too.
            if index == 0 && !factWords.contains(word) { continue }
            names.append(word)
        }
        let others = words
            .filter { $0.count >= 6 && !commonWords.contains($0.lowercased()) && !names.contains($0) }
            .sorted { $0.count > $1.count }
        return Array((names + others).prefix(4))
    }

    /// Topic terms so broad they'd match almost any story, so they're never searched for on their own.
    private static let tooBroadTopics: Set<String> = [
        "politics", "political", "sport", "sports", "economy", "business", "health", "society", "culture",
        "crime", "news", "world", "media", "entertainment", "technology", "science", "uk", "britain",
    ]

    /// Everyday words that don't help find a particular story.
    nonisolated private static let commonWords: Set<String> = [
        "the", "and", "but", "for", "its", "has", "was", "are", "not", "how", "why", "who", "new", "top", "say",
        "about", "after", "again", "against", "amid", "before", "being", "could", "during", "every",
        "everything", "first", "fresh", "from", "government", "have", "into", "last", "latest", "more",
        "most", "news", "over", "people", "said", "says", "should", "their", "there", "these", "this",
        "under", "voices", "what", "when", "where", "which", "while", "will", "with", "would", "year", "years",
    ]

    // MARK: - What the model is told

    private static let termsInstructions = """
        You pick search terms for finding news coverage of one event.
        Choose 3 to 5 short terms that headlines about this event would contain:
        names of people, places, organisations, or the key subject.
        Use 1 to 3 words per term. Use only words that appear in the text.
        """

    private static let analysisInstructions = """
        You analyse how news outlets from one country cover a story.
        Use only the headlines and descriptions from those outlets.
        Pick the one angle they mostly take, and write one sentence on what they emphasise
        compared with the plain facts of the story.
        Then name their main concern in 2 to 5 words, write one sentence on a detail only these
        outlets mention, and one sentence on why the story matters to people in their country.
        Be neutral and specific. Never add facts, names, numbers or opinions that are not in their text.
        Do not judge whether the outlets are right or wrong.
        """

    private static let topicInstructions = """
        A news story is only covered in its own country. Name the wider topic that outlets
        in other European countries might also be covering, and 2 to 5 search terms for it:
        the sport, institution, policy area, industry or issue.
        Avoid names of people or places that only matter to this one story.
        Use 1 to 3 words per term, words that headlines about the topic would contain.
        """

    private static let topicAnalysisInstructions = """
        You analyse how news outlets from one country are covering a wider topic.
        The articles are about the topic in general, not one particular story.
        Pick the one angle they mostly take, and write one sentence on which part of the topic they focus on.
        Then name their main concern in 2 to 5 words, write one sentence on a detail only these
        outlets mention, and one sentence on why the topic matters to people in their country.
        Use only the headlines and descriptions given.
        Be neutral and specific. Never add facts, names, numbers or opinions that are not in their text.
        """

    private static let summaryInstructions = """
        You summarise how outlets in different European countries report the same story.
        Use only the headlines and descriptions you are given.
        First list 2 or 3 short facts that outlets in most of the countries report.
        Then, in 1 or 2 sentences, describe the main difference in what the countries focus on,
        naming the countries.
        Be neutral. Never add facts, names, numbers or opinions that are not in the text.
        """
}

// MARK: - What the model fills in

// `@Generable` tells the model to answer by filling in these exact fields.
// They're also `Codable`, so the JSON reply from news mode can be decoded into them.

@Generable
nonisolated struct SearchTerms: Codable {
    @Guide(description: "3 to 5 short search terms that news headlines about this event would contain", .minimumCount(3), .maximumCount(5))
    var terms: [String]
}

@Generable
nonisolated struct CountryAnalysis: Codable {
    @Guide(description: "The one angle these outlets mostly take", .anyOf(EuropeAngle.all))
    var angle: String

    @Guide(description: "One neutral sentence on how these outlets frame the story: what they emphasise, based only on their headlines and descriptions")
    var framing: String

    @Guide(description: "2 to 5 words naming what these outlets are most concerned about, e.g. \"party leadership\"")
    var mainConcern: String

    @Guide(description: "One neutral sentence on a detail that only these outlets mention")
    var onlyHere: String

    @Guide(description: "One neutral sentence on why the story matters to people in this country, based only on the articles")
    var whyItMatters: String
}

@Generable
nonisolated struct WiderTopic: Codable {
    @Guide(description: "A 2 to 4 word name for the wider topic, e.g. \"Professional snooker\" or \"House of Lords reform\"")
    var label: String

    @Guide(description: "2 to 5 short search terms for the topic that headlines would contain", .minimumCount(2), .maximumCount(5))
    var terms: [String]
}

@Generable
nonisolated struct SummaryDraft: Codable {
    @Guide(description: "2 or 3 short facts that outlets in most of the countries report", .minimumCount(2), .maximumCount(3))
    var agreedFacts: [String]

    @Guide(description: "1 or 2 neutral sentences on the main difference in what the countries focus on, naming the countries")
    var differences: String
}
