import Foundation
import SwiftData

/// A story the person tapped Save on. These are what the Saved tab shows.
/// It keeps the article (so it can be reopened and read) and, once there is one, its Fold.
/// Saved on this device only, with SwiftData.
@Model
final class Bookmark {
    /// The article's ID, or the Fold's ID for "Fold anything" (which has no article).
    @Attribute(.unique) var id: String
    /// Shown in the Saved list.
    var headline: String
    var savedAt: Date
    /// The article, stored as JSON. `nil` for "Fold anything".
    var articleData: Data?
    /// The Fold, stored as JSON. `nil` if the story was saved before it was folded.
    var storyData: Data?

    init(id: String, headline: String, articleData: Data?, storyData: Data?) {
        self.id = id
        self.headline = headline
        self.savedAt = .now
        self.articleData = articleData
        self.storyData = storyData
    }

    /// The saved article, read back from JSON.
    var article: Article? {
        articleData.flatMap { try? JSONDecoder().decode(Article.self, from: $0) }
    }

    /// The saved Fold, read back from JSON.
    var story: FoldStory? {
        storyData.flatMap { try? JSONDecoder().decode(FoldStory.self, from: $0) }
    }

    /// The ID a story is saved under: the article's ID, or the Fold's ID when there's no article.
    static func id(article: Article?, story: FoldStory?) -> String? {
        article?.id ?? story?.id
    }

    /// Saves a story. If it's already saved, just adds the Fold (if it's new).
    static func save(article: Article?, story: FoldStory?, in context: ModelContext) {
        guard let id = id(article: article, story: story) else { return }
        let storyData = story.flatMap { try? JSONEncoder().encode($0) }

        if let existing = find(id: id, in: context) {
            if existing.storyData == nil, let storyData {
                existing.storyData = storyData
            }
        } else {
            context.insert(Bookmark(
                id: id,
                headline: article?.title ?? story?.headline ?? "",
                articleData: article.flatMap { try? JSONEncoder().encode($0) },
                storyData: storyData
            ))
        }
        try? context.save()
    }

    /// Removes a saved story.
    static func remove(id: String, in context: ModelContext) {
        if let existing = find(id: id, in: context) {
            context.delete(existing)
            try? context.save()
        }
    }

    /// The saved story with this ID, if there is one.
    private static func find(id: String, in context: ModelContext) -> Bookmark? {
        var descriptor = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}
