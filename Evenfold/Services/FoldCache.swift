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
