import Foundation
import SwiftData
import os

/// Finds and saves finished Folds in SwiftData (see `SavedFold`).
/// Saved Folds are kept, so a story that's already folded is never generated again.
struct FoldCache {

    private let logger = Logger(subsystem: "Evenfold", category: "FoldCache")

    /// The app's shared SwiftData store.
    private var context: ModelContext {
        AppDatabase.container.mainContext
    }

    /// Returns a saved Fold that was made from this article, if there is one.
    func story(containing articleID: String) -> FoldStory? {
        let marker = "|" + articleID + "|"
        var descriptor = FetchDescriptor<SavedFold>(
            predicate: #Predicate { $0.articleIDsText.contains(marker) },
            // The newest first, so a Fold that was made again replaces the old one.
            sortBy: [SortDescriptor(\.savedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first?.story
    }

    /// The newest saved Fold for each of these articles, found with ONE search instead of one per
    /// article (Today asks for ~50 stories at a time, often while you scroll).
    /// Only Folds from the last 7 days are looked at: Today's stories are at most 2 days old.
    func stories(containing articleIDs: Set<String>) -> [String: FoldStory] {
        let since = Date.now.addingTimeInterval(-7 * 24 * 60 * 60)
        let descriptor = FetchDescriptor<SavedFold>(
            predicate: #Predicate { $0.savedAt >= since },
            // The newest first, so a Fold that was made again replaces the old one.
            sortBy: [SortDescriptor(\.savedAt, order: .reverse)]
        )
        var found: [String: FoldStory] = [:]
        for saved in (try? context.fetch(descriptor)) ?? [] {
            // This Fold's articles that were asked for and don't have a (newer) Fold yet.
            let ids = saved.articleIDsText.split(separator: "|").map(String.init)
                .filter { articleIDs.contains($0) && found[$0] == nil }
            // Only read the Fold's JSON when it's actually needed.
            guard !ids.isEmpty, let story = saved.story else { continue }
            for id in ids { found[id] = story }
        }
        return found
    }

    /// Saves a new Fold.
    func save(_ story: FoldStory, articleIDs: [String]) {
        do {
            let data = try JSONEncoder().encode(story)
            context.insert(SavedFold(story: story, articleIDs: articleIDs, storyData: data))
            try context.save()
            // Link it to an ongoing story, if it's part of one (in the background, after saving).
            StoryThreader.enqueue(story)
        } catch {
            // Not serious: the Fold still shows; it just isn't saved for next time.
            logger.error("Couldn't save a Fold: \(error.localizedDescription)")
        }
    }
}
