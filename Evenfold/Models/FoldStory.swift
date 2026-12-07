import Foundation

/// One news story "folded" into three parts:
/// the facts everyone agrees on, and two different ways outlets frame it.
/// `Codable` lets us save generated Folds to disk so they aren't made twice.
nonisolated struct FoldStory: Identifiable, Hashable, Codable {
    let id: String
    /// Neutral wording that doesn't take a side.
    let headline: String
    /// Where the story happened. `Country` already gives us the flag and the name.
    let country: Country
    /// e.g. "Politics", "Economy".
    let category: String
    let publishedAt: Date
    /// 3–4 short points that all sources agree on.
    let facts: [String]
    /// How the more left-leaning outlets frame the story.
    let leftSide: FoldSide
    /// How the more right-leaning outlets frame the story.
    let rightSide: FoldSide
    /// The articles this fold was built from. Empty for a "Fold anything" Fold with no other coverage.
    var sources: [Source]
    /// "Words they used": how each side words the same thing. Empty if there are none.
    var wordPairs: [WordPair] = []
    /// True when Apple Intelligence wrote this Fold, so the card can say so.
    var isAIGenerated = false
    /// True for "Fold anything": made from text the person scanned, pasted or shared.
    /// These Folds aren't added to reading history (nothing is stored unless they tap Save).
    var isFromUserText = false
    /// Which ongoing story this Fold belongs to (see `StoryThread`). Folds about the same
    /// developing story share one ID. `nil` until the Fold has been saved and linked.
    var storyThreadID: String? = nil
    /// "In short": one neutral sentence (under 25 words) summing up the story.
    /// `nil` for Folds made before this existed, and for Folds without one.
    var inShort: String? = nil
    /// Up to 4 words a 15-year-old might not know (e.g. "coalition"), each with a short meaning.
    /// They're underlined in the Fold's text; tapping one shows its meaning. Empty if there are none.
    var hardTerms: [Term] = []

    /// True when a "Fold anything" Fold found no other coverage, so its second side
    /// is an AI-written counter-view rather than real outlets.
    var isAIOnlyPerspective: Bool {
        isFromUserText && sources.isEmpty
    }

    /// True when the story's outlets include at least one from the left side (left or centreLeft)
    /// AND one from the right side (centreRight or right), using the leans in `RSSFeeds.json`.
    /// Without both, the Fold doesn't invent a Side A and Side B: it shows "How outlets covered it".
    /// Folds of the person's own text keep their two sides (see `isFromUserText`).
    var hasBothSides: Bool {
        if isFromUserText { return true }
        // The sides must really have been written (older Folds sometimes have empty ones).
        guard !leftSide.sourceNames.isEmpty, !rightSide.sourceNames.isEmpty else { return false }
        return RSSFeeds.haveBothSides(sources.map(\.name))
    }

    /// True for Folds made since outlets were picked with every side in mind (see
    /// `AppleIntelligenceFoldService.balancedArticles`). Older Folds without sides are made
    /// again once, because their story may well have both sides now. `nil` for older Folds.
    var sidesChecked: Bool? = nil

    /// Which fact rules this Fold was made with. Folds made with older rules (`nil` or lower)
    /// are made again once (see `AppleIntelligenceFoldService.savedFold`).
    var factsVersion: Int? = nil
    /// Version 2: facts are checked (complete sentences, own words, no loaded words) before showing.
    static let currentFactsVersion = 2

    /// "Why it matters": one sentence on why the story matters to readers (server Folds only).
    var whyItMatters: String? = nil
    /// True if the story is mainly about events abroad (server Folds only). `nil` when unknown.
    var isInternational: Bool? = nil
    /// "Explain Simply": the Fold rewritten for a 15-year-old on the server. `nil` until it's ready
    /// (or for Folds made on this iPhone, which use the on-device summary instead).
    var simple: SimpleFold? = nil
    /// How many countries the server's "How Europe sees it" view covers (0 = none yet).
    /// `nil` for Folds made on this iPhone.
    var europeCountries: Int? = nil

    /// True once the server has looked for coverage abroad and found none (or it's home news).
    /// `false` with `europeCountries == 0` means nobody has opened "How Europe sees it" on it yet.
    var europeChecked: Bool? = nil

    /// True for a Fold made on Evenfold's server (rather than on this iPhone).
    var isFromServer: Bool { europeCountries != nil }

    /// True when the second side was written by Apple Intelligence because no other outlet
    /// covers the story (for the person's own text, or a story only one outlet reports).
    var hasAIPerspective: Bool {
        rightSide.sourceNames.isEmpty
    }
}

extension FoldStory {
    /// A simple story made from an article before its Fold exists: the headline, the summary as
    /// its one fact, and no sides yet. Used by "How Europe sees it" and previews.
    /// - Parameter country: Used when the article doesn't say where it's from.
    init(standInFor article: Article, country: Country) {
        self.init(
            id: article.id,
            headline: article.neutralTitle ?? article.title,
            country: article.country ?? country,
            category: article.category ?? "",
            publishedAt: article.publishedAt ?? .now,
            facts: article.summary.map { [$0] } ?? [],
            leftSide: FoldSide(label: "", summary: "", sourceNames: []),
            rightSide: FoldSide(label: "", summary: "", sourceNames: []),
            sources: [Source(name: article.sourceName, url: article.articleURL, title: article.title)]
        )
    }
}

/// One way of framing a story, shared by a group of outlets.
nonisolated struct FoldSide: Hashable, Codable {
    /// Short name for the group, e.g. "Centre-left view".
    let label: String
    /// 2–3 sentences describing how this group tells the story.
    let summary: String
    /// Names of the outlets in this group, e.g. ["Le Monde", "Libération"].
    let sourceNames: [String]
    /// "What's missing": a fact from the Facts list these outlets don't mention.
    /// `nil` when there's nothing clear, and then the section is hidden.
    var whatsMissing: String? = nil
}

/// The word or phrase each side uses for the same thing,
/// e.g. Left says "reform", Right says "cuts".
nonisolated struct WordPair: Identifiable, Hashable, Codable {
    let leftWords: String
    let rightWords: String

    var id: String { leftWords + "|" + rightWords }
}

/// A Fold's In short, facts and sides rewritten for a 15-year-old (made on the server).
nonisolated struct SimpleFold: Hashable, Codable {
    struct Side: Hashable, Codable {
        let label: String
        let summary: String
    }
    let inShort: String
    let facts: [String]
    let sideA: Side?
    let sideB: Side?
}

/// A news outlet and a link to its article.
nonisolated struct Source: Identifiable, Hashable, Codable {
    let name: String
    let url: URL
    /// The article's headline, shown under the outlet's name. `nil` if it isn't known.
    var title: String? = nil
    /// The article's language, e.g. "de". `nil` (or "en") for English: only other languages get a tag.
    var language: String? = nil
    /// "Guess the Side": a short neutral note on the headline's wording (server Folds, left-side and
    /// right-side outlets only). `nil` if there isn't one.
    var clue: String? = nil

    var id: URL { url }
}
