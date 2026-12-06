import Foundation

/// Looks at who covers each of today's stories, to:
/// 1. **Pick the Daily Fold** (the story at the top of Today): the one covered by the most
///    different outlets, preferring stories that the left side, the centre AND the right side
///    all cover (so the Fold has real sides). Only stories from the last 24 hours count.
/// 2. **Find a centrist headline** for every story, shown until its Fold's neutral headline is
///    ready: the headline from a centre outlet covering it, or else an outlet whose lean is unknown.
///    Never a left-side or right-side outlet's headline.
///
/// "Covers" uses the same check as Folds (`StoryGrouper.matches`: shared key words and similar
/// meaning) against every recent story in the country's feeds. It runs in the background.
nonisolated enum DailyFoldPicker {

    /// The chosen story and who covers it.
    struct Choice: Sendable {
        let article: Article
        /// Every outlet covering the story (including the story's own).
        let outlets: [String]
        /// True if those outlets include the left side, the centre and the right side.
        let coversAllSides: Bool
    }

    /// What the picker found.
    struct Result: Sendable {
        /// Today's Daily Fold, or `nil` if there's no story from the last 24 hours.
        let choice: Choice?
        /// Each story's centrist headline, by article ID (stories without one are left out).
        let neutralTitles: [String: String]
        /// The stories covered by a left-side AND a right-side outlet: they open with Side A / Side B.
        let bothSides: Set<String>
        /// How many different outlets cover each story, by article ID (for the Lock Screen widget).
        let outletCounts: [String: Int]
    }

    /// - Parameters:
    ///   - headlines: Today's list.
    ///   - pool: Every recent story in the country's feeds, to see who else covers each headline.
    @concurrent
    static func pick(from headlines: [Article], pool: [Article]) async -> Result {
        let oldest = Date.now.addingTimeInterval(-24 * 60 * 60)
        // Each pool story's key words, worked out once.
        let poolWords = pool.map { (article: $0, words: StoryGrouper.keywords(in: $0)) }

        var choices: [Choice] = []
        var titles: [String: String] = [:]
        var bothSides = Set<String>()
        var outletCounts: [String: Int] = [:]
        for article in headlines {
            // The story itself plus every other article about it.
            let words = StoryGrouper.keywords(in: article)
            let (scores, mode) = await MeaningMatcher.shared.similarities(of: article, to: pool)
            let coverage = [article] + poolWords
                .filter { other in
                    other.article.id != article.id
                        && StoryGrouper.matches(words, other.words, similarity: scores[other.article.id], mode: mode)
                }
                .map(\.article)

            titles[article.id] = centristTitle(of: article, coverage: coverage)
            if RSSFeeds.haveBothSides(coverage.map(\.sourceName)) {
                bothSides.insert(article.id)
            }
            outletCounts[article.id] = Set(coverage.map(\.sourceName)).count

            guard (article.publishedAt ?? .distantPast) >= oldest else { continue }
            let outlets = Set(coverage.map(\.sourceName))
            let groups = Set(outlets.map { RSSFeeds.lean(of: $0).group })
            let allSides = groups.contains(.leftSide) && groups.contains(.centre) && groups.contains(.rightSide)
            choices.append(Choice(article: article, outlets: outlets.sorted(), coversAllSides: allSides))
        }

        // Best first: covered by all sides, then most outlets, then newest.
        let best = choices.max { a, b in
            if a.coversAllSides != b.coversAllSides { return !a.coversAllSides }
            if a.outlets.count != b.outlets.count { return a.outlets.count < b.outlets.count }
            return (a.article.publishedAt ?? .distantPast) < (b.article.publishedAt ?? .distantPast)
        }
        return Result(choice: best, neutralTitles: titles, bothSides: bothSides, outletCounts: outletCounts)
    }

    /// The headline from the most centrist outlet covering a story: a centre outlet first,
    /// then one whose lean is unknown. If the story's own outlet qualifies, its headline is used
    /// (so it changes as little as possible); otherwise the closest match (most shared key words).
    /// `nil` if only left-side or right-side outlets cover it.
    static func centristTitle(of article: Article, coverage: [Article]) -> String? {
        let words = StoryGrouper.keywords(in: article)
        for group in [RSSFeed.Lean.Group.centre, .unknown] {
            if RSSFeeds.lean(of: article.sourceName).group == group {
                return article.title
            }
            let closest = coverage
                .filter { $0.id != article.id && RSSFeeds.lean(of: $0.sourceName).group == group }
                .max { words.intersection(StoryGrouper.keywords(in: $0)).count < words.intersection(StoryGrouper.keywords(in: $1)).count }
            if let closest {
                return closest.title
            }
        }
        return nil
    }
}
