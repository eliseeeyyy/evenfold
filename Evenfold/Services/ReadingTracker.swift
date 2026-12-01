import Foundation
import SwiftData

/// Saves what the person does with Fold cards into SwiftData (on this device only).
/// Small helper so the card view doesn't have to know how saving works.
struct ReadingTracker {
    let context: ModelContext

    /// Remembers that a Fold was unfolded, and which side was looked at.
    /// Pass `nil` when no single side was looked at (e.g. the fold is in the middle).
    func markViewed(_ story: FoldStory, side: FoldSideChoice?) {
        let reading = existingReading(for: story) ?? newReading(for: story)
        switch side {
        case .left: reading.viewedLeft = true
        case .right: reading.viewedRight = true
        case nil: break
        }
        save()
    }

    /// Saves (or changes) the answer to "Where do you stand?".
    func setTake(_ take: Take, for story: FoldStory) {
        let reading = existingReading(for: story) ?? newReading(for: story)
        reading.take = take
        save()
    }

    // MARK: - Helpers

    private func existingReading(for story: FoldStory) -> FoldReading? {
        let storyID = story.id
        var descriptor = FetchDescriptor<FoldReading>(predicate: #Predicate { $0.storyID == storyID })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func newReading(for story: FoldStory) -> FoldReading {
        let reading = FoldReading(storyID: story.id, headline: story.headline)
        context.insert(reading)
        return reading
    }

    private func save() {
        // SwiftData also saves automatically; saving now means nothing is lost if the app closes.
        try? context.save()
    }
}
