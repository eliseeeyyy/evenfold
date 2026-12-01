import Foundation
import FoundationModels
import os

/// "Fold anything": turns text the person scanned, pasted or shared into a Fold.
/// Everything runs on this iPhone with Apple Intelligence; only the search for
/// other coverage goes online, and it sends just a few key words, never the text.
///
/// The steps:
/// 1. Trim the text to what the on-device model can handle (the first 2,500 characters).
/// 2. Ask the model what it's about: is it news, the key terms, the country, a one-line summary.
/// 3. Search the news for other recent coverage, using those key terms.
/// 4. If at least 2 other outlets cover it: a normal Fold, with real sources.
/// 5. If not: a Fold of the text's own framing plus a fair, clearly labelled AI counter-view.
struct TextFolder {

    /// The most text sent to the model. The rest is ignored.
    static let maxCharacters = 2_500
    /// A real Left / Right comparison needs at least this many other outlets.
    static let minimumOtherOutlets = 2
    /// The name used for the person's text when it's listed next to real outlets.
    static let yourTextName = String(localized: "Your text")
    /// The label on the AI-written side when no other coverage is found.
    static let aiPerspectiveLabel = String(localized: "AI-generated perspective — no other coverage found")

    private let newsService: NewsService
    private let logger = Logger(subsystem: "Evenfold", category: "TextFolder")

    init(newsService: NewsService = CombinedNewsService()) {
        self.newsService = newsService
    }

    /// Folds the text. `fallbackCountry` is used to search for coverage
    /// when the text doesn't say which European country it's about.
    /// - Parameter onStep: Called with a short progress message for the screen.
    func fold(
        _ rawText: String,
        fallbackCountry: Country,
        onStep: (String) -> Void = { _ in }
    ) async throws -> FoldStory {
        // 1. Trim: remove spaces at the ends, and keep only what the model can read.
        let text = String(rawText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxCharacters))
        guard !text.isEmpty else { throw TextFoldError.noText }

        // Make sure Apple Intelligence can be used at all.
        if let reason = AppleIntelligenceFoldService().unavailableReason {
            throw TextFoldError.unavailable(reason)
        }

        // 2. What is this text about?
        onStep(String(localized: "Reading your text…"))
        let analysis = try await analyse(text)
        guard analysis.isNews else { throw TextFoldError.notNews }
        let country = Country.europe.first { $0.name.caseInsensitiveCompare(analysis.country ?? "") == .orderedSame }
            ?? fallbackCountry

        // The person's text, written as if it were one more article.
        let yourText = Article(
            id: "your-text-\(UUID().uuidString)",
            title: analysis.summary,
            summary: text,
            sourceName: Self.yourTextName,
            publishedAt: .now,
            imageURL: nil,
            // Never opened: "Your text" is removed from the sources list before showing the Fold.
            articleURL: URL(filePath: "/")
        )

        // 3. Look for other outlets covering the same story.
        onStep(String(localized: "Looking for other coverage…"))
        let others = await otherCoverage(keyTerms: analysis.keyTerms, summary: analysis.summary, in: country)

        // 4. Enough real coverage: a normal Fold, with real sources.
        onStep(String(localized: "Writing the Fold…"))
        if Set(others.map(\.sourceName)).count >= Self.minimumOtherOutlets,
           let story = await foldWithSources(yourText: yourText, others: others, country: country) {
            return story
        }

        // 5. No (usable) coverage: the text's own framing plus an AI counter-view.
        var story = try await foldWithoutSources(
            text,
            topic: analysis.topic,
            country: country,
            framingLabel: String(localized: "How your text frames it"),
            framingSource: Self.yourTextName
        )
        story.isFromUserText = true
        return story
    }

    // MARK: - Step 2: understanding the text

    private func analyse(_ text: String) async throws -> TextAnalysis {
        try await ask(
            TextAnalysis.self,
            instructions: Self.analysisInstructions,
            text: text,
            jsonShape: Self.analysisJSON
        )
    }

    // MARK: - Step 3: searching for coverage

    /// Other articles about the same story, found with the key terms. One per outlet.
    /// Returns an empty list if the search fails (e.g. no internet): the Fold is then made without sources.
    private func otherCoverage(keyTerms: [String], summary: String, in country: Country) async -> [Article] {
        // Single words only, e.g. ["Rosebank", "oil", "licence"], joined with OR.
        var words: [String] = []
        for word in keyTerms.flatMap({ $0.split(separator: " ").map(String.init) })
        where word.count >= 3 && !words.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) {
            words.append(word)
        }
        guard !words.isEmpty else { return [] }

        let results: [Article]
        do {
            // Only the free feeds: NewsData was already asked about this story when looking for coverage.
            results = try await newsService.coverageCandidates(for: words.prefix(5).joined(separator: " OR "), in: country)
        } catch {
            logger.notice("Coverage search failed: \(error.localizedDescription)")
            return []
        }

        // Keep only results that really are the same story (shared key words or similar meaning).
        let yourText = Article(
            // A new ID each time, so the meaning of an earlier text is never reused.
            id: "your-text-\(UUID().uuidString)",
            title: summary,
            summary: keyTerms.joined(separator: " "),
            sourceName: Self.yourTextName,
            publishedAt: nil,
            imageURL: nil,
            articleURL: URL(filePath: "/")
        )
        var seenOutlets = Set<String>()
        return await StoryGrouper.sameStory(as: yourText, in: results).filter { article in
            seenOutlets.insert(article.sourceName).inserted
        }
    }

    // MARK: - Step 4: a Fold with real sources

    /// The normal Fold, using the person's text plus the other articles.
    /// Returns `nil` if the model couldn't make a good one (then step 5 is used instead).
    private func foldWithSources(yourText: Article, others: [Article], country: Country) async -> FoldStory? {
        let articles = [yourText] + others.prefix(FoldGenerator.maxArticlesPerStory - 1)
        do {
            let generated = try await FoldGenerator.shared.generate(from: articles, onPartial: nil)
            guard var story = AppleIntelligenceFoldService().makeStory(from: generated, articles: articles, country: country) else {
                return nil
            }
            // Only real outlets in the sources list ("Your text" has no web page to open).
            story.sources.removeAll { $0.name == Self.yourTextName }
            story.isFromUserText = true
            return story
        } catch {
            logger.notice("Couldn't fold the text with sources: \(String(describing: error))")
            return nil
        }
    }

    // MARK: - Step 5: a Fold without sources

    /// Side A is how the text frames the story; Side B is a fair, general counter-view.
    /// The facts must come from the text itself, and are checked.
    /// - Parameters:
    ///   - framingLabel: The first side's label, e.g. "How your text frames it".
    ///   - framingSource: The name on the first side, e.g. "Your text" or "The Guardian".
    ///   - sources: Real links to list under Sources (none for the person's own text).
    private func foldWithoutSources(
        _ text: String,
        topic: String,
        country: Country,
        framingLabel: String,
        framingSource: String,
        sources: [Source] = []
    ) async throws -> FoldStory {
        let generated = try await ask(
            TextOnlyFold.self,
            instructions: Self.textOnlyInstructions,
            text: text,
            jsonShape: Self.textOnlyJSON
        )

        // Keep only facts that are really stated in the text.
        let facts = generated.facts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && Self.isStated($0, in: text) }

        let textSummary = generated.textFraming.trimmingCharacters(in: .whitespacesAndNewlines)
        let counterView = generated.counterView.trimmingCharacters(in: .whitespacesAndNewlines)
        let headline = generated.headline.trimmingCharacters(in: .whitespacesAndNewlines)

        guard
            !facts.isEmpty, !textSummary.isEmpty, !counterView.isEmpty, !headline.isEmpty,
            // The counter-view must not bring in numbers that aren't in the text.
            Self.numbers(in: counterView).isSubset(of: Self.numbers(in: text))
        else {
            logger.notice("The text-only Fold didn't pass our checks.")
            throw TextFoldError.couldNotFold
        }

        return FoldStory(
            id: "text-\(UUID().uuidString)",
            headline: headline,
            country: country,
            category: topic,
            publishedAt: .now,
            facts: facts,
            leftSide: FoldSide(
                label: framingLabel,
                summary: textSummary,
                sourceNames: [framingSource]
            ),
            rightSide: FoldSide(
                label: Self.aiPerspectiveLabel,
                summary: counterView,
                // No outlets: this side is written by Apple Intelligence (see `hasAIPerspective`).
                sourceNames: []
            ),
            sources: sources,
            isAIGenerated: true
        )
    }

    // MARK: - One outlet only

    /// Folds a news story that only one outlet is covering (so there's no real second side):
    /// side one is how that outlet frames it, side two a fair, clearly labelled AI counter-view.
    /// Facts must come from the outlet's own headline and description.
    func foldSingleArticle(_ article: Article, country: Country) async throws -> FoldStory {
        let text = String(([article.title, article.summary ?? ""].joined(separator: "\n")).prefix(Self.maxCharacters))
        foldLog("Only one outlet: folding \"\(article.title)\" on its own (\(text.count) characters)")
        var story = try await foldWithoutSources(
            text,
            topic: article.category ?? String(localized: "News"),
            country: country,
            framingLabel: String(localized: "How \(article.sourceName) frames it"),
            framingSource: article.sourceName,
            sources: [Source(name: article.sourceName, url: article.articleURL, title: article.title)]
        )
        // Keep the real publish time of the article.
        story = FoldStory(
            id: "single-\(article.id)",
            headline: story.headline,
            country: story.country,
            category: story.category,
            publishedAt: article.publishedAt ?? .now,
            facts: story.facts,
            leftSide: story.leftSide,
            rightSide: story.rightSide,
            sources: story.sources,
            isAIGenerated: true
        )
        return story
    }

    // MARK: - Checks

    /// True if a fact is really stated in the text: every number in it appears in the text,
    /// and most of its longer words do too. This catches invented names and numbers.
    static func isStated(_ fact: String, in text: String) -> Bool {
        guard numbers(in: fact).isSubset(of: numbers(in: text)) else { return false }

        let textWords = Set(words(in: text))
        let factWords = words(in: fact)
        guard !factWords.isEmpty else { return false }
        let found = factWords.filter { textWords.contains($0) }.count
        return Double(found) / Double(factWords.count) >= 0.6
    }

    /// Lowercase words of 4+ letters, cut to their first 5 letters so "pension" matches "pensions".
    private static func words(in text: String) -> [String] {
        text.split { !$0.isLetter }
            .map { String($0.lowercased().prefix(5)) }
            .filter { $0.count >= 4 }
    }

    /// Every number in the text, e.g. ["2030", "6"], ignoring commas like "40,000".
    static func numbers(in text: String) -> Set<String> {
        let digitsOnly = text.replacingOccurrences(of: ",", with: "")
        return Set(digitsOnly.split { !$0.isNumber }.map(String.init))
    }

    // MARK: - Asking the model

    /// Asks the model to fill in `type` for this text.
    ///
    /// Apple's default safety filter sometimes blocks perfectly harmless text by mistake.
    /// When that happens, it tries once more in the mode Apple provides for working with
    /// people's own text (`permissiveContentTransformations`). That mode only answers in
    /// plain text, so the same fields are asked for as JSON and decoded here.
    private func ask<Answer: Generable & Decodable>(
        _ type: Answer.Type,
        instructions: String,
        text: String,
        jsonShape: String
    ) async throws -> Answer {
        let prompt = "Text:\n\(text)"

        // First try: the normal way, with the model filling in the fields directly.
        do {
            let session = LanguageModelSession(instructions: instructions)
            return try await session.respond(to: prompt, generating: Answer.self).content
        } catch {
            guard isSafetyBlock(error) else {
                logger.notice("Model error: \(String(describing: error))")
                throw TextFoldError.couldNotFold
            }
            logger.notice("Blocked by the safety filter (\(String(describing: error))). Trying the text mode.")
        }

        // Second try: the mode for transforming people's own text, answering in JSON.
        do {
            let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
            let session = LanguageModelSession(model: model, instructions: instructions)
            let reply = try await session.respond(to: prompt + "\n\n" + jsonShape).content

            // The model sometimes wraps the JSON in extra words, so keep only the part in { }.
            guard
                let start = reply.firstIndex(of: "{"),
                let end = reply.lastIndex(of: "}"),
                let data = String(reply[start...end]).data(using: .utf8)
            else {
                // No JSON usually means a polite refusal ("Sorry, I can't help with that").
                logger.notice("Text mode gave no JSON. Reply: \(reply.prefix(120))")
                throw TextFoldError.refused
            }
            return try JSONDecoder().decode(Answer.self, from: data)
        } catch let error as TextFoldError {
            throw error
        } catch {
            logger.notice("Text mode failed too: \(String(describing: error))")
            throw isSafetyBlock(error) ? TextFoldError.refused : TextFoldError.couldNotFold
        }
    }

    /// True if the model's safety filter blocked the request, or the model declined to answer.
    private func isSafetyBlock(_ error: Error) -> Bool {
        guard let modelError = error as? LanguageModelError else { return false }
        switch modelError {
        case .guardrailViolation, .refusal:
            return true
        default:
            return false
        }
    }

    // MARK: - What the model is told

    // Kept calm and plain on purpose: Apple's safety filter also reads these instructions,
    // so listing "sensitive" subjects here can make it block harmless text.
    private static let analysisInstructions = """
        You are the assistant in Evenfold, a news reading app. People share text with you, \
        such as a news article, a social media post or a poster, to understand it better.

        Read the text and describe it. Only use what the text says. Never invent anything.
        """

    private static let textOnlyInstructions = """
        You are the assistant in Evenfold, a news reading app. You describe how a piece of text \
        frames a news story, then give one fair, calm counter-view.

        Strict rules:
        - Facts: only things the text itself clearly states. Copy names and numbers exactly. \
        Never add facts, names, quotes or numbers that are not in the text.
        - Text framing: in 1 or 2 sentences, describe how the text presents the story, \
        without saying whether it is right.
        - Counter-view: in 1 or 2 sentences, describe how someone with a different point of view \
        might generally see this kind of story. Speak in general terms. Do not state new facts, \
        name people or organisations, quote anyone, or use any numbers.
        - Be strictly neutral and always write in English.
        """
}

extension TextFolder {
    /// The JSON shapes for the second try. The keys match the structs below.
    static let analysisJSON = """
        Reply with only JSON in exactly this shape, and nothing else:
        {"isNews": true, "topic": "one of: Politics, Economy, Society, Climate, Health, Justice, World, Technology, Sport, Culture", \
        "keyTerms": ["up to 5 distinctive words from the text"], "country": "a European country's English name, or empty", \
        "summary": "a neutral one-line summary"}
        """

    static let textOnlyJSON = """
        Reply with only JSON in exactly this shape, and nothing else:
        {"headline": "short neutral headline", "facts": ["1 to 3 facts the text states"], \
        "textFraming": "one or two sentences", "counterView": "one or two sentences, with no new facts, names, quotes or numbers"}
        """
}

// MARK: - What the model fills in

/// What the text is about (step 2).
// Also `Codable`, so the JSON answer from the second try can be read into them.

@Generable
nonisolated struct TextAnalysis: Codable {
    @Guide(description: "True if the text is about news, current events, politics or public affairs. False for things like shopping lists, recipes, adverts or personal notes")
    var isNews: Bool

    @Guide(
        description: "The main topic",
        .anyOf(["Politics", "Economy", "Society", "Climate", "Health", "Justice", "World", "Technology", "Sport", "Culture"])
    )
    var topic: String

    @Guide(description: "The most distinctive words for searching the news: names of people, places and organisations, and specific terms. Copied from the text", .maximumCount(5))
    var keyTerms: [String]

    @Guide(description: "If the story is about one European country, that country's English name, for example \"Germany\". Otherwise empty")
    var country: String?

    @Guide(description: "A neutral one-line summary of the story, without loaded words")
    var summary: String
}

/// A Fold made from the text alone, when there's no other coverage (step 5).
@Generable
nonisolated struct TextOnlyFold: Codable {
    @Guide(description: "A short, neutral headline for the story")
    var headline: String

    @Guide(description: "Short facts that the text itself clearly states. Never add anything that is not in the text", .minimumCount(1), .maximumCount(3))
    var facts: [String]

    @Guide(description: "One or two sentences on how the text frames the story")
    var textFraming: String

    @Guide(description: "One or two sentences giving a fair, general counter-view, with no new facts, names, quotes or numbers")
    var counterView: String
}

// MARK: - Errors

/// Things that can go wrong in "Fold anything", each with a friendly message.
nonisolated enum TextFoldError: LocalizedError {
    case noText
    case unavailable(String)
    case notNews
    case refused
    case couldNotFold

    var errorDescription: String? {
        switch self {
        case .noText:
            String(localized: "There's no text to fold yet. Scan, choose a photo or paste some text first.")
        case .unavailable(let reason):
            reason
        case .notNews:
            String(localized: "This doesn't look like a news story.")
        case .refused:
            String(localized: "Apple Intelligence declined to work with this text, even though it may be harmless: its safety filter can be over-cautious. Try rewording it, or use a different passage.")
        case .couldNotFold:
            String(localized: "Apple Intelligence couldn't fold this text. Try editing it, or use a shorter passage about one story.")
        }
    }
}
