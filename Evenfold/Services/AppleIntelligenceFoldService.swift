import Foundation
import FoundationModels
import os

/// Folds news stories on request, using the on-device
/// Apple Intelligence model (the Foundation Models framework).
///
/// When a Fold is needed:
/// 1. If it was made before, use the saved one (`FoldCache`). Never make it twice.
/// 2. Search for other outlets covering the same story (`StoryGrouper`).
/// 3. If at least 2 outlets cover it, ask `FoldGenerator` to write it (off the main thread).
/// 4. Check the answer, then save it.
struct AppleIntelligenceFoldService: FoldService {

    private let newsService: NewsService
    private let cache: FoldCache

    /// A Left/Right comparison needs at least this many different outlets.
    private let minimumOutlets = 2

    private let logger = Logger(subsystem: "Evenfold", category: "AppleIntelligenceFoldService")

    init(newsService: NewsService = CombinedNewsService(), cache: FoldCache = FoldCache()) {
        self.newsService = newsService
        self.cache = cache
    }

    // MARK: - FoldService

    func headlines(for country: Country) async throws -> [Article] {
        try await newsService.fetchTopHeadlines(for: country, topic: .all)
    }

    /// All saved Folds for these articles, found with one search (see `FoldCache.stories(containing:)`).
    func savedFolds(for articles: [Article]) -> [String: FoldStory] {
        cache.stories(containing: Set(articles.map(\.id))).filter { _, story in isUpToDate(story) }
    }

    /// False for an older Fold written without sides: it's made again once (see `savedFold(for:)`).
    private func isUpToDate(_ story: FoldStory) -> Bool {
        if story.isFromUserText { return true }
        // Made with the old fact rules: made again once with the new ones.
        guard story.factsVersion == FoldStory.currentFactsVersion else { return false }
        return story.hasBothSides || story.sidesChecked == true
    }

    func savedFold(for article: Article) -> FoldStory? {
        guard let story = cache.story(containing: article.id) else { return nil }
        // An older Fold written without sides is made again once: its outlets weren't chosen
        // with every side in mind, so the story may well have both sides now.
        if !story.hasBothSides, !story.isFromUserText, story.sidesChecked != true {
            return nil
        }
        // Made with the old fact rules: made again once with the new ones.
        if !story.isFromUserText, story.factsVersion != FoldStory.currentFactsVersion {
            return nil
        }
        return story
    }

    func fold(
        _ article: Article,
        in country: Country,
        onPartial: (@MainActor @Sendable (FoldPreview) -> Void)?
    ) async throws -> FoldStory {
        // 1. Make sure Apple Intelligence can be used.
        foldLog("Apple Intelligence availability: \(SystemLanguageModel.default.availability)")
        if let reason = unavailableReason {
            throw FoldError.unavailable(reason)
        }

        // 2. Already folded? Show the saved one: a story is never generated twice.
        // (Only finished Folds are ever saved, so a failed try never blocks the next one.)
        if let saved = savedFold(for: article) {
            foldLog("Found a saved Fold, showing it")
            return saved
        }

        // 3. Find other outlets covering the same story.
        let coverage = try await StoryGrouper.coverage(of: article, in: country, using: newsService)
        let outlets = Set(coverage.map(\.sourceName))
        foldLog("Coverage found: \(coverage.count) articles from \(outlets.count) outlets \(outlets.sorted())")
        guard outlets.count >= minimumOutlets else {
            // Background pre-folding (`onPartial` is nil) skips these: they aren't saved,
            // so making them in the background would just repeat the work on every refresh.
            guard onPartial != nil else {
                throw FoldError.notEnoughCoverage(outlet: article.sourceName)
            }
            // Someone tapped Unfold and only one outlet covers it: still fold it, with just the
            // facts and "How outlets covered it" (no made-up second side). Not saved, so a real
            // Fold can be made later if other outlets pick the story up.
            do {
                var generated = try await FoldGenerator.shared.generate(from: [article], withSides: false, onPartial: onPartial)
                generated.facts = await FoldGenerator.shared.checkedFacts(generated.facts, articles: [article])
                guard let story = makeStory(from: generated, articles: [article], country: country, withSides: false) else {
                    throw FoldError.couldNotAnalyse(detail: "The single-outlet answer didn't pass our checks")
                }
                foldLog("Single-outlet Fold made: \"\(story.headline)\"")
                return story
            } catch {
                foldLog("Single-outlet Fold failed: \(String(reflecting: error))")
                throw FoldError.couldNotAnalyse(detail: (error as? FoldError)?.debugDetail ?? String(reflecting: error))
            }
        }

        // One article per outlet, and not too many, to keep the input short (and fast),
        // making sure the left side, the centre and the right side each get one if they cover it.
        let articles = Self.balancedArticles(from: coverage, limit: FoldGenerator.maxArticlesPerStory)
        #if DEBUG
        print("[Sides] \"\(article.title)\": coverage has both sides: \(RSSFeeds.haveBothSides(coverage.map(\.sourceName))) · sent to Apple Intelligence: \(articles.map { "\($0.sourceName) (\(RSSFeeds.lean(of: $0.sourceName).rawValue))" })")
        #endif

        // 4. Ask the model to write it. This runs off the main thread, in `FoldGenerator`.
        // Side A and Side B are only written when there's a left-side AND a right-side outlet;
        // otherwise the Fold shows "How outlets covered it" instead, so the sides aren't needed.
        let withSides = RSSFeeds.haveBothSides(articles.map(\.sourceName))
        var generated: GeneratedFold
        do {
            generated = try await FoldGenerator.shared.generate(from: articles, withSides: withSides, onPartial: onPartial)
        } catch {
            logger.notice("Couldn't fold \"\(article.title)\": \(String(describing: error))")
            // Keep an earlier, more exact detail if there is one.
            throw FoldError.couldNotAnalyse(detail: (error as? FoldError)?.debugDetail ?? String(reflecting: error))
        }

        // 5. Check the answer, then save it for next time.
        // Only facts that pass the checks are shown (see `FactChecker`).
        generated.facts = await FoldGenerator.shared.checkedFacts(generated.facts, articles: articles)
        guard let story = makeStory(from: generated, articles: articles, country: country, withSides: withSides) else {
            logger.notice("Skipped a story: the model's answer didn't pass our checks.")
            throw FoldError.couldNotAnalyse(
                detail: "The model's answer didn't pass our checks (same event: \(generated.isSameEvent), facts: \(generated.facts.count), sides: \(generated.leftSide.sourceNames) / \(generated.rightSide.sourceNames))"
            )
        }
        cache.save(story, articleIDs: coverage.map(\.id))
        foldLog("Fold saved: \"\(story.headline)\"")
        #if DEBUG
        print("[Sides] Fold \"\(story.headline)\": opens with the Side A / Side B slider: \(story.hasBothSides ? "yes" : "no")")
        #endif
        return story
    }

    /// Up to `limit` articles, one per outlet: the story's own article first, then one from each
    /// lean group that covers it (left side, right side, centre), then the rest in order.
    /// Without this, the first few outlets found could all be from one side, and the Fold would
    /// lose its Side A / Side B even though both sides cover the story.
    static func balancedArticles(from coverage: [Article], limit: Int) -> [Article] {
        var picked: [Article] = []
        var outlets = Set<String>()
        func add(_ article: Article) {
            if picked.count < limit, outlets.insert(article.sourceName).inserted {
                picked.append(article)
            }
        }
        if let own = coverage.first { add(own) }
        for group in [RSSFeed.Lean.Group.leftSide, .rightSide, .centre] {
            let alreadyHas = picked.contains { RSSFeeds.lean(of: $0.sourceName).group == group }
            if !alreadyHas, let article = coverage.first(where: { RSSFeeds.lean(of: $0.sourceName).group == group && !outlets.contains($0.sourceName) }) {
                add(article)
            }
        }
        for article in coverage { add(article) }
        return picked
    }

    /// A friendly message if the on-device model can't be used, or `nil` if it's ready.
    var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.deviceNotEligible):
            return String(localized: "This device doesn't support Apple Intelligence, so stories can't be folded here. You can still read every headline.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return String(localized: "Apple Intelligence is turned off. Turn it on in Settings › Apple Intelligence & Siri to fold stories.")
        case .unavailable(.modelNotReady):
            return String(localized: "Apple Intelligence is still getting ready (it may be downloading). Try again in a little while.")
        case .unavailable:
            return String(localized: "Apple Intelligence isn't available right now. You can still read every headline.")
        }
    }

    // MARK: - Turning the model's answer into a FoldStory

    /// Checks the model's answer and converts it into our `FoldStory`.
    /// Returns `nil` if anything looks wrong (e.g. empty text or invented outlet names).
    /// (Also used by "Fold anything", in `TextFolder`.)
    /// - Parameter withSides: `false` for a Fold written without Side A / Side B (see `GeneratedFacts`):
    ///   its sides are left empty and aren't checked.
    func makeStory(from generated: GeneratedFold, articles: [Article], country: Country, withSides: Bool = true) -> FoldStory? {
        let outletNames = articles.map(\.sourceName)

        let headline = generated.neutralHeadline.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "\"“”")))
        let facts = generated.facts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard
            // The search sometimes picks up unrelated headlines that share words.
            generated.isSameEvent,
            !headline.isEmpty,
            // The neutral headline must be the model's own words, never an outlet's headline.
            !articles.contains(where: { $0.title.caseInsensitiveCompare(headline) == .orderedSame }),
            // No facts is fine (they were all rejected: only "In short" is shown); one alone is not.
            facts.isEmpty || facts.count >= 2
        else { return nil }

        let noSide = FoldSide(label: "", summary: "", sourceNames: [])
        let leftSide: FoldSide
        let rightSide: FoldSide
        if withSides {
            guard
                let left = checkedSide(generated.leftSide, outletNames: outletNames, facts: facts),
                let right = checkedSide(generated.rightSide, outletNames: outletNames, facts: facts),
                // Both sides naming exactly the same outlets means the model didn't really split them.
                Set(left.sourceNames) != Set(right.sourceNames)
            else { return nil }
            leftSide = left
            rightSide = right
        } else {
            leftSide = noSide
            rightSide = noSide
        }

        // "In short": one sentence, kept only if it's short (the model is asked for under 25 words).
        let inShort = generated.inShort.trimmingCharacters(in: .whitespacesAndNewlines)
        let inShortWords = inShort.split(whereSeparator: \.isWhitespace).count

        let wordPairs = !withSides ? [] : checkedWordPairs(
            generated.wordPairs ?? [],
            leftText: textSeenByModel(from: leftSide.sourceNames, in: articles),
            rightText: textSeenByModel(from: rightSide.sourceNames, in: articles)
        )

        return FoldStory(
            id: articles.map(\.id).sorted().joined(separator: "|"),
            headline: headline,
            country: country,
            category: generated.category,
            publishedAt: articles.compactMap(\.publishedAt).max() ?? .now,
            facts: facts,
            leftSide: leftSide,
            rightSide: rightSide,
            sources: articles.map { Source(name: $0.sourceName, url: $0.articleURL, title: $0.title) },
            wordPairs: wordPairs,
            isAIGenerated: true,
            inShort: inShort.isEmpty || inShortWords > 35 ? nil : inShort,
            hardTerms: checkedTerms(
                generated.hardTerms,
                in: ([headline, inShort, leftSide.summary, rightSide.summary] + facts).joined(separator: " ")
            ),
            sidesChecked: true,
            factsVersion: FoldStory.currentFactsVersion
        )
    }

    /// Keeps only hard terms that really appear in the Fold's text (so they can be underlined),
    /// with a meaning, each once, and at most 4.
    private func checkedTerms(_ terms: [Term], in text: String) -> [Term] {
        var seen = Set<String>()
        return terms.compactMap { term -> Term? in
            let word = term.word.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            let meaning = term.meaning.trimmingCharacters(in: .whitespacesAndNewlines)
            guard
                !word.isEmpty, !meaning.isEmpty,
                text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil,
                seen.insert(word.lowercased()).inserted
            else { return nil }
            return Term(word: word, meaning: meaning)
        }
        .prefix(4)
        .map { $0 }
    }

    /// Keeps only outlet names that really appear in the articles (spelled the way the
    /// articles spell them). Returns `nil` if the side is empty or names no real outlet.
    private func checkedSide(_ side: GeneratedSide, outletNames: [String], facts: [String]) -> FoldSide? {
        let realNames = side.sourceNames.compactMap { name in
            outletNames.first { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
        let summary = side.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = side.label.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !realNames.isEmpty, !summary.isEmpty, !label.isEmpty else { return nil }
        return FoldSide(
            label: label,
            summary: summary,
            sourceNames: realNames,
            whatsMissing: matchingFact(side.missingFact, in: facts)
        )
    }

    /// "What's missing" must be one of the facts. Returns that fact (as written in the
    /// Facts list), or `nil` if the model left it empty or wrote something else.
    private func matchingFact(_ missing: String?, in facts: [String]) -> String? {
        guard let missing = missing?.trimmingCharacters(in: .whitespacesAndNewlines), !missing.isEmpty else {
            return nil
        }
        // Allow small differences, e.g. a missing full stop, by checking either way round.
        return facts.first { fact in
            fact.localizedCaseInsensitiveContains(missing) || missing.localizedCaseInsensitiveContains(fact)
        }
    }

    /// Keeps only word pairs where each side's words really appear in that side's
    /// headlines or descriptions, so nothing invented is ever shown. At most 3.
    private func checkedWordPairs(_ pairs: [GeneratedWordPair], leftText: String, rightText: String) -> [WordPair] {
        let checked = pairs.compactMap { pair -> WordPair? in
            let left = pair.leftWords.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            let right = pair.rightWords.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard
                !left.isEmpty, !right.isEmpty,
                // The same word on both sides isn't a difference.
                left.caseInsensitiveCompare(right) != .orderedSame,
                leftText.localizedCaseInsensitiveContains(left),
                rightText.localizedCaseInsensitiveContains(right)
            else { return nil }
            return WordPair(leftWords: left, rightWords: right)
        }
        return Array(checked.prefix(3))
    }

    /// The exact headline and description text the model was shown for these outlets.
    private func textSeenByModel(from outletNames: [String], in articles: [Article]) -> String {
        articles
            .filter { outletNames.contains($0.sourceName) }
            // The same cleaned description the model was given (see `FactChecker.cleanDescription`).
            .map { article in article.title + " " + (FactChecker.cleanDescription(article.summary) ?? "") }
            .joined(separator: " ")
    }
}
