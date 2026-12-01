import Foundation
import SwiftData

/// One ongoing news story that develops over days, e.g. a strike, a trial or a budget.
/// Each Fold about it is a `SavedFold` with this thread's `id` as its `threadID`.
/// Saved on this device with SwiftData.
@Model
final class StoryThread {
    /// The thread's ID. Folds point to it with `SavedFold.threadID` and `FoldStory.storyThreadID`.
    @Attribute(.unique) var id: String
    /// The topic of the first Fold, e.g. "Politics".
    var topic: String
    var createdAt: Date
    /// When the last Fold joined the thread.
    var updatedAt: Date
    /// The AI "Catch up" paragraph, saved so it's only written again when a new Fold joins.
    var catchUp: String?
    /// How many Folds the thread had when `catchUp` was written.
    var catchUpFoldCount: Int
    /// A short title for the Deep dive, e.g. "Rent Cap Law". Written by Apple Intelligence
    /// once the thread has 3 Folds. `nil` until then.
    var title: String? = nil
    /// How Side A's framing has changed over time (one short line). `nil` if there isn't enough to say.
    var sideAShift: String? = nil
    /// How Side B's framing has changed over time (one short line). `nil` if there isn't enough to say.
    var sideBShift: String? = nil
    /// True when the person tapped Follow on the Deep dive (notifications come later).
    var isFollowed: Bool = false

    /// A thread with this many Folds or more is a "Deep dive".
    static let deepDiveSize = 3

    init(topic: String) {
        self.id = UUID().uuidString
        self.topic = topic
        self.createdAt = .now
        self.updatedAt = .now
        self.catchUp = nil
        self.catchUpFoldCount = 0
    }
}
