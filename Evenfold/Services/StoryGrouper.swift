import Foundation

/// Finds other outlets covering the same story as a headline.
///
/// How it works:
/// 1. **Gather candidates:** every story from the last 48 hours in the free RSS feeds.
/// 2. **Check each one** (see `matches`): it's the same story if it shares 3 or more key words
///    AND means something similar, OR means nearly the same thing on its own (see `MeaningMatcher`).
///    Key words leave out common news words like "announce", "reform" or "minister".
/// 3. **Top up if needed:** with fewer than 2 other outlets, ask NewsData once (UK only).
///
/// Different outlets word the same story differently ("DWP hit by cyber attack" vs
/// "Millions lose access to benefits after cyber incident"), so comparing meaning as well
/// as shared words finds far more real coverage than asking for exact words in the headline.
enum StoryGrouper {

    /// How many key words (after leaving out common news words) count as "sharing key words".
    nonisolated static let minimumSharedWords = 3
    /// Only stories from the last 48 hours are compared.
    nonisolated private static let maxAge: TimeInterval = 48 * 60 * 60

    /// Stories whose matching is printed in the "[Match]" log (DEBUG only): today's top 3.
    /// Only read by that debug log, so it's fine to read away from the main thread.
    nonisolated(unsafe) static var storiesToLog: Set<String> = []

    /// Returns the article plus other articles about the same story (no repeats).
    /// The tapped article always comes first.
    ///
    /// 1. Compare it with every recent story in the free RSS feeds.
    /// 2. If fewer than 2 other outlets cover it, ask the backup (NewsData, UK only),
    ///    at most once per story.
    static func coverage(
        of article: Article,
        in country: Country,
        using newsService: NewsService
    ) async throws -> [Article] {
        let words = searchWords(in: article.title, limit: 5)
        // e.g. "DWP OR cyber OR pensions", used by searches that need words.
        let query = words.joined(separator: " OR ")

        var matched = await sameStory(as: article, in: try await newsService.coverageCandidates(for: query, in: country))
        if otherOutlets(in: matched, besides: article) < 2, !words.isEmpty {
            let extra = await newsService.backupCoverage(for: query, in: country)
            if !extra.isEmpty {
                let known = Set(matched.map(\.id))
                matched += await sameStory(as: article, in: extra.filter { !known.contains($0.id) })
            }
        }
        return [article] + matched
    }

    /// How many different outlets, other than the article's own, are in these stories.
    static func otherOutlets(in articles: [Article], besides article: Article) -> Int {
        Set(articles.map(\.sourceName)).subtracting([article.sourceName]).count
    }

    /// The candidates that are about the same story as the article, each once (see `matches`).
    /// Runs away from the main thread (`@concurrent`): it compares hundreds of stories, and doing
    /// that on the main thread made Today pause while scrolling.
    /// - Parameter log: Print every candidate's shared key words, score and verdict ("[Match]", DEBUG only).
    @concurrent
    nonisolated static func sameStory(as article: Article, in candidates: [Article], log: Bool = false) async -> [Article] {
        let oldest = Date.now.addingTimeInterval(-maxAge)
        var seenIDs: Set<String> = [article.id]
        let recent = candidates.filter { candidate in
            (candidate.publishedAt ?? .now) >= oldest && seenIDs.insert(candidate.id).inserted
        }
        guard !recent.isEmpty else { return [] }

        let storyWords = keywords(in: article)
        let (scores, mode) = await MeaningMatcher.shared.similarities(of: article, to: recent)

        var results: [(article: Article, shared: Set<String>, score: Double?, isMatch: Bool)] = []
        for candidate in recent {
            let otherWords = keywords(in: candidate)
            let shared = storyWords.intersection(otherWords)
            let score = scores[candidate.id]
            let isMatch = matches(storyWords, otherWords, similarity: score, mode: mode)
            results.append((candidate, shared, score, isMatch))
        }

        #if DEBUG
        if log || storiesToLog.contains(article.id) {
            let how = switch mode {
            case .sentence: "sentence embedding, thresholds \(MeaningMatcher.Mode.sentence.withKeyWords) / \(MeaningMatcher.Mode.sentence.alone)"
            case .words: "word embedding (sentence embedding not on this device), thresholds \(MeaningMatcher.Mode.words.withKeyWords) / \(MeaningMatcher.Mode.words.alone)"
            case nil: "no embedding on this device: key words only"
            }
            print("[Match] ── \(article.sourceName): \(article.title) (\(recent.count) candidates, \(how))")
            for result in results.sorted(by: { ($0.score ?? 0) > ($1.score ?? 0) }) {
                let score = result.score.map { String(format: "%.2f", $0) } ?? " –  "
                let words = result.shared.isEmpty ? "" : " [\(result.shared.sorted().joined(separator: ", "))]"
                print("[Match]   \(score) \(result.shared.count) words\(words) \(result.isMatch ? "MATCH" : "no") · \(result.article.sourceName): \(result.article.title)")
            }
        }
        #endif

        return results.filter(\.isMatch).map(\.article)
    }

    /// The rule for "same story". Two articles match if EITHER:
    /// - they share 3 or more key words AND their meaning is similar (`mode.withKeyWords`), OR
    /// - their meaning is very similar on its own (`mode.alone`).
    /// Without any embedding on the device (`mode` is `nil`), only the stricter key-word rule is used.
    nonisolated static func matches(_ first: Set<String>, _ second: Set<String>, similarity: Double?, mode: MeaningMatcher.Mode?) -> Bool {
        guard let mode, let similarity else {
            return isSameStory(first, second)
        }
        let shared = first.intersection(second).count
        return (shared >= minimumSharedWords && similarity >= mode.withKeyWords) || similarity >= mode.alone
    }

    /// Key words only, for when there's no embedding to compare meaning:
    /// - at least 5 shared words that make up at least 30% of the shorter one, or
    /// - at least 3 shared words that make up at least half of the shorter one (for short texts).
    nonisolated static func isSameStory(_ first: Set<String>, _ second: Set<String>) -> Bool {
        let shared = first.intersection(second).count
        let share = Double(shared) / Double(max(1, min(first.count, second.count)))
        return (shared >= 5 && share >= 0.3) || (shared >= 3 && share >= 0.5)
    }

    /// The key words of an article's headline and description, simplified so they're
    /// easy to compare: lowercase, at least 4 letters, no common news words (`commonWords`),
    /// and only the first 5 letters, so "pension" and "pensions" match.
    nonisolated static func keywords(in article: Article) -> Set<String> {
        let text = article.title + " " + (article.summary ?? "")
        let words = text
            .split { !$0.isLetter && !$0.isNumber }
            .map { $0.lowercased() }
            .filter { $0.count >= 4 && !commonWords.contains($0) }
            .map { String($0.prefix(5)) }
        return Set(words)
    }

    /// The most distinctive words in a headline, used as search words.
    /// Names (words with a capital letter that aren't the first word) come first,
    /// then the longest words, since long words are usually the most specific.
    static func searchWords(in headline: String, limit: Int = 2) -> [String] {
        let words = headline
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)

        // Keep words with 4+ letters that aren't everyday filler words.
        let candidates = words.enumerated().filter { _, word in
            word.count >= 4 && !commonWords.contains(word.lowercased())
        }

        // A "name" has a capital letter and isn't the first word, e.g. "Burnham" or "Rosebank".
        func isName(_ candidate: (offset: Int, element: String)) -> Bool {
            candidate.offset > 0 && candidate.element.first?.isUppercase == true
        }

        let ranked = candidates.sorted { first, second in
            if isName(first) != isName(second) {
                return isName(first)
            }
            return first.element.count > second.element.count
        }

        // Take the top few, without using the same word twice.
        var picked: [String] = []
        for (_, word) in ranked where !picked.contains(where: { $0.lowercased() == word.lowercased() }) {
            picked.append(word)
            if picked.count == limit { break }
        }
        return picked
    }

    /// Common words in English news that don't say what a story is about, so they never count
    /// as shared key words (and are left out of word meanings). Without them, different stories
    /// matched just because both "announce" a "reform" or quote a "secretary".
    nonisolated static let commonWords: Set<String> = [
        // Everyday words
        "with", "from", "that", "this", "will", "after", "over", "about", "into", "than", "more", "what",
        "when", "where", "which", "their", "they", "have", "been", "were", "your", "could", "would", "should",
        "being", "amid", "there", "here", "also", "them", "these", "those", "some", "many", "most", "other",
        "only", "still", "back", "down", "while", "before", "because", "between", "under", "against", "during",
        "without", "since", "every", "around", "just", "even", "like", "make", "made", "takes", "take", "come",
        "comes", "goes", "gets", "give", "given", "need", "needs", "want", "wants", "much", "very", "first",
        // Saying, announcing and warning
        "says", "said", "say", "told", "tells", "announce", "announced", "announces", "announcement",
        "unveil", "unveiled", "unveils", "unveiling", "warn", "warns", "warned", "warning", "call", "calls",
        "called", "claim", "claims", "claimed", "reveal", "reveals", "revealed", "urge", "urges", "urged",
        "vows", "vowed", "admits", "insists", "confirms", "confirmed", "slams", "hits", "faces",
        // Plans and changes
        "plan", "plans", "planned", "reform", "reforms", "change", "changes", "move", "moves", "deal",
        "deals", "bill", "rules", "scheme", "proposal", "proposals", "review", "major", "huge", "biggest",
        // Who: government and officials
        "government", "minister", "ministers", "secretary", "official", "officials", "spokesperson",
        "leader", "leaders", "chief", "head", "president", "office", "department", "council", "people",
        "public", "national", "state",
        // News words
        "news", "live", "update", "updates", "latest", "report", "reports", "reported", "breaking",
        "exclusive", "analysis", "opinion", "watch", "video", "explained", "everything", "know",
        // Time
        "year", "years", "week", "weeks", "month", "months", "today", "yesterday", "tomorrow", "weekend",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        // Places too common in this app's news to tell stories apart
        "britain", "british", "england", "english", "world", "global", "europe", "european", "country",
        // Words that used to cause false matches
        "league", "premier", "championship", "finals", "police", "woman", "girls", "family",
    ]
}
