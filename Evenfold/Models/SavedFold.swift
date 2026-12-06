import Foundation
import SwiftData

/// A finished Fold, saved on this device with SwiftData,
/// so the same story is never generated twice.
@Model
final class SavedFold {
    /// The Fold's ID. Unique, so each Fold is saved only once.
    @Attribute(.unique) var storyID: String
    /// The IDs of the articles it was made from, written like "|id1|id2|id3|".
    /// The bars on both sides make "does it contain this article?" an easy, exact check.
    var articleIDsText: String
    /// The whole Fold, stored as JSON.
    var storyData: Data
    var savedAt: Date
    /// The ongoing story (`StoryThread`) this Fold belongs to. `nil` until it's been linked.
    var threadID: String?
    /// One line on what's new in this Fold compared with the one before it in the timeline.
    var changeSummary: String?

    init(story: FoldStory, articleIDs: [String], storyData: Data) {
        self.storyID = story.id
        self.articleIDsText = "|" + articleIDs.joined(separator: "|") + "|"
        self.storyData = storyData
        self.savedAt = .now
    }

    /// The saved Fold, read back from JSON.
    var story: FoldStory? {
        try? JSONDecoder().decode(FoldStory.self, from: storyData)
    }

    /// Puts this Fold in a thread, and writes the thread ID into the saved Fold too.
    func join(thread threadID: String, changeSummary: String?) {
        self.threadID = threadID
        self.changeSummary = changeSummary
        if var story {
            story.storyThreadID = threadID
            if let data = try? JSONEncoder().encode(story) {
                storyData = data
            }
        }
    }
}

/// The app's one SwiftData store: reading history, followed topics, kept Folds, story threads,
/// and the stories the person saved (bookmarks).
/// Shared, so services (not just views) can save and find things too.
enum AppDatabase {
    static let container: ModelContainer = {
        do {
            return try ModelContainer(for: FoldReading.self, FollowedTopic.self, SavedFold.self, StoryThread.self, Bookmark.self, ReadStory.self, HiddenStory.self)
        } catch {
            // Without its store the app can't work, so stop with a clear message.
            fatalError("Couldn't open Evenfold's saved data: \(error)")
        }
    }()
}
