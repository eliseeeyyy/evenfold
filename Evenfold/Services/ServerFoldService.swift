import Foundation

/// Folds from Evenfold's server, with the on-device Folds as a backup.
///
/// - Online: every Fold comes from the server (`ServerFolds`). A story the server is about to fold
///   (2+ outlets, under 30 minutes old) shows "Folding soon"; the phone never writes one itself.
/// - Offline (or the server answers with an error): the app keeps showing the server Folds it saved,
///   plus the Folds this iPhone made before, and folds new stories with Apple Intelligence as before.
///
/// It's a `FoldService`, so the screens work exactly as before; only where the Folds come from changes.
struct ServerFoldService: FoldService {

    /// The backup: Folds made on this iPhone with Apple Intelligence.
    private let onDevice = AppleIntelligenceFoldService()
    private let newsService: NewsService = CombinedNewsService()

    private var server: ServerFolds { .shared }

    /// Online, folding never depends on Apple Intelligence. Offline, it's the on-device answer.
    var unavailableReason: String? {
        server.isUsable ? nil : onDevice.unavailableReason
    }

    /// Today's headlines still come from the feeds on the phone (the server only sends Folds).
    func headlines(for country: Country) async throws -> [Article] {
        try await newsService.fetchTopHeadlines(for: country, topic: .all)
    }

    func savedFold(for article: Article) -> FoldStory? {
        if let story = server.story(for: article) { return story }
        // Offline: Folds this iPhone made earlier.
        return server.isUsable ? nil : onDevice.savedFold(for: article)
    }

    func savedFolds(for articles: [Article]) -> [String: FoldStory] {
        var found: [String: FoldStory] = server.isUsable ? [:] : onDevice.savedFolds(for: articles)
        for article in articles {
            if let story = server.story(for: article) { found[article.id] = story }
        }
        return found
    }

    func fold(
        _ article: Article,
        in country: Country,
        onPartial: (@MainActor @Sendable (FoldPreview) -> Void)?
    ) async throws -> FoldStory {
        // The saved answer first, then a new one (skipped if Today downloaded one in the last minute).
        _ = server.today(for: country.code)
        await server.loadToday(country.code, force: false)
        if let story = server.story(for: article) {
            serverLog("Fold from the server: \"\(story.headline)\"")
            return story
        }
        if server.isUsable {
            // A story from the last 30 minutes will be folded in the server's next run; an older one won't be.
            let age = Date.now.timeIntervalSince(article.publishedAt ?? .distantPast)
            throw age < NewsViewModel.foldingSoonFor ? FoldError.foldingSoon : FoldError.noFold
        }
        serverLog("Server unreachable: folding \"\(article.title)\" on this iPhone")
        return try await onDevice.fold(article, in: country, onPartial: onPartial)
    }
}

// MARK: - Preview

#if DEBUG
import SwiftUI
import SwiftData

/// A real server Fold (Reynolds on AI, 6 Dec 2026) with only 1 fact, read through the same
/// JSON → `FoldStory` code the app uses, to check a 1-fact Fold shows correctly.
private let oneFactJSON = """
{"id":"preview-1","country":"gb","isDaily":false,
 "neutralHeadline":"Reynolds calls AI extinction warnings exaggerated",
 "inShort":"UK Business Secretary Jonathan Reynolds said warnings about AI causing human extinction were exaggerated.",
 "category":"Technology",
 "facts":["Jonathan Reynolds said that warnings about AI causing human extinction are overstated."],
 "sideA":null,"sideB":null,"wordsTheyUsed":[],"whyItMatters":null,
 "hardTerms":[{"word":"Business Secretary","meaning":"A senior UK government minister responsible for business and trade policy."}],
 "isInternational":false,
 "sources":[{"outlet":"The Mirror","lean":"centreLeft","title":"Jonathan Reynolds suggests warnings AI could lead to human extinction are overblown","link":"https://www.mirror.co.uk/news/politics/example","publishedAt":"2026-12-06T15:00:00.000Z"},
            {"outlet":"HuffPost UK","lean":"centreLeft","title":"Business Secretary Claims Comments On AI Triggering Human Extinction Are Hyperbolic","link":"https://www.huffingtonpost.co.uk/entry/example","publishedAt":"2026-12-06T14:00:00.000Z"}],
 "latestStoryAt":"2026-12-06T15:00:00.000Z"}
"""

#Preview("Server Fold · 1 fact") {
    let story = try! JSONDecoder().decode(ServerFold.self, from: Data(oneFactJSON.utf8)).story
    ScrollView {
        FoldBody(story: story)
            .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
    .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self], inMemory: true)
}
#endif
