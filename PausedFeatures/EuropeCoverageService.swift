import Foundation
import FoundationModels
import os

/// How one other European country is covering a story.
struct EuropeCountryView: Identifiable, Hashable, Codable {
    let country: Country
    let sourceName: String
    /// The headline in its original language.
    let headline: String
    /// The headline's language, e.g. "de", so it can be translated.
    let languageCode: String?
    let articleURL: URL
    /// One sentence from Apple Intelligence on how this country frames the story.
    let summary: String?

    var id: String { country.code }
}

/// Finds how other European countries are covering a story ("How Europe sees it").
///
/// To stay within NewsData's free limits:
/// - One request searches 5 countries at once.
/// - At most 2 requests per story, and the second is skipped if the first found enough.
/// - Results are saved for 6 hours, so opening the same story again costs nothing.
struct EuropeCoverageService {

    private let newsService: NewsService

    /// How many countries to show at most.
    private let maxCountries = 5
    /// Stop searching once this many countries have been found.
    private let enoughCountries = 3

    /// Saved results, by story ID. Shared by every copy of this service.
    private static let cache = ResultCache<[EuropeCountryView]>(name: "europe-coverage", maxAge: 6 * 3_600)

    private let logger = Logger(subsystem: "Evenfold", category: "EuropeCoverageService")

    init(newsService: NewsService = FallbackNewsService()) {
        self.newsService = newsService
    }

    /// Searches other European countries for the same story.
    /// - Parameter onCountry: Called for each country as soon as its card is ready,
    ///   so the screen can show cards one by one.
    /// - Returns: How many countries were found.
    func findCoverage(of story: FoldStory, onCountry: (EuropeCountryView) -> Void) async throws -> Int {
        // 1. Already looked this up recently (in this reading language)? Use the saved result.
        let cacheKey = story.id + "|" + ReadingLanguage.aiLanguageCode
        if let saved = Self.cache.value(for: cacheKey) {
            saved.forEach(onCountry)
            return saved.count
        }

        // 2. Search with the story's names (e.g. "Mandelson"), which are the same in every language.
        let names = StoryGrouper.nameWords(in: story.headline)
        guard !names.isEmpty else { return 0 }
        let query = names.joined(separator: " AND ")

        // 3. The 10 biggest news countries, except the story's own, in 2 groups of 5.
        let others = Array(Country.byNewsPriority.filter { $0.code != story.country.code }.prefix(10))
        let batches = [Array(others.prefix(5)), Array(others.dropFirst(5))]

        var views: [EuropeCountryView] = []
        for batch in batches where views.count < enoughCountries {
            let articles: [Article]
            do {
                articles = try await newsService.search(query, inCountries: batch)
            } catch {
                // If the first search worked, keep what we have; otherwise report the problem.
                if views.isEmpty { throw error }
                break
            }

            // One card per country that covered it, in priority order.
            for country in batch where views.count < maxCountries {
                let fromCountry = articles.filter { $0.countryCode == country.code }
                guard let first = fromCountry.first else { continue }

                let summary = await summarise(Array(fromCountry.prefix(3)), from: country, story: story)
                // The model says this when the articles turn out to be about something else.
                if summary == Self.notRelated { continue }

                let view = EuropeCountryView(
                    country: country,
                    sourceName: first.sourceName,
                    headline: first.title,
                    languageCode: LanguageDetector.language(of: first.title)?.languageCode?.identifier,
                    articleURL: first.articleURL,
                    summary: summary
                )
                views.append(view)
                onCountry(view)
            }
        }

        // 4. Save it, so opening this story again doesn't use any API requests.
        Self.cache.save(views, for: cacheKey)
        return views.count
    }

    // MARK: - One-sentence summary

    private static let notRelated = "NOT_RELATED"

    /// One sentence on how this country's outlets frame the story, or `nil` if
    /// Apple Intelligence isn't available or couldn't do it.
    private func summarise(_ articles: [Article], from country: Country, story: FoldStory) async -> String? {
        guard SystemLanguageModel.default.isAvailable else { return nil }

        // Apple's mode for summarising news, which can involve sensitive topics.
        // It works because we ask for plain text, not a `@Generable` struct.
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        let session = LanguageModelSession(model: model, instructions: Self.instructions)

        let articleTexts = articles.map { article in
            var text = "Outlet: \(article.sourceName)\nHeadline: \(article.title)"
            if let summary = article.summary {
                text += "\nDescription: \(String(summary.prefix(300)))"
            }
            return text
        }
        let prompt = """
            Story: \(story.headline)
            Country: \(country.name)

            \(articleTexts.joined(separator: "\n\n"))
            """

        do {
            let reply = try await session.respond(to: prompt).content
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if reply.contains(Self.notRelated) { return Self.notRelated }
            // The model sometimes politely refuses even in this mode.
            if reply.isEmpty || reply.hasPrefix("I'm sorry") || reply.hasPrefix("Sorry") { return nil }
            return reply
        } catch {
            logger.notice("No summary for \(country.name): \(String(describing: error))")
            return nil
        }
    }

    /// The rules for the one-sentence summary. The first sentence gives the model
    /// its role, which Apple recommends so sensitive news topics are expected.
    // A computed property (not a fixed value), so it always uses the reading language
    // chosen in Settings right now.
    private static var instructions: String { """
        You are the news assistant in Evenfold, a news app. You describe real news coverage, \
        which can involve sensitive topics such as crime, war or political scandals, \
        in a calm and factual way.

        Rules:
        - Write exactly one sentence, under 30 words, on how outlets in the given country \
        frame the story: what they focus on.
        - Use only the headlines and descriptions given. Never invent facts, names, quotes or numbers.
        - Stay neutral. Don't say which framing is right.
        - Always write in \(ReadingLanguage.aiLanguageName), even if the articles are in another language.
        - If the articles are not about the given story, reply with exactly: NOT_RELATED
        """
    }
}
