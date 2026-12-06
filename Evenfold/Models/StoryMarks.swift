import SwiftUI
import SwiftData

/// A story the person has read: they opened its Fold for at least 3 seconds, reached the end of it,
/// or marked it as read. Kept for 7 days (stories on Today are at most 2 days old anyway).
/// Every property has a default and nothing is marked unique, so iCloud sync can be turned on later.
@Model
final class ReadStory {
    /// The article's ID (or the Fold's ID when there's no article).
    var storyID: String = ""
    var readAt: Date = Date.now

    init(storyID: String) {
        self.storyID = storyID
    }
}

/// A story the person hid with "Not Interested". Kept for 7 days.
@Model
final class HiddenStory {
    var storyID: String = ""
    /// The story's topic (e.g. "Politics") when the feed gave one, to suggest muting it.
    var topic: String?
    var hiddenAt: Date = Date.now

    init(storyID: String, topic: String?) {
        self.storyID = storyID
        self.topic = topic
    }
}

/// Saving and removing read and hidden stories.
enum StoryMarks {
    /// How long read and hidden stories are remembered.
    static let keepFor: TimeInterval = 7 * 24 * 60 * 60
    /// Hiding this many stories from one topic within 7 days suggests muting it.
    static let hidesBeforeMuteSuggestion = 3

    // MARK: - Read

    static func markRead(_ id: String, in context: ModelContext) {
        guard readRecord(id, in: context) == nil else { return }
        context.insert(ReadStory(storyID: id))
        try? context.save()
    }

    static func markUnread(_ id: String, in context: ModelContext) {
        if let record = readRecord(id, in: context) {
            context.delete(record)
            try? context.save()
        }
    }

    private static func readRecord(_ id: String, in context: ModelContext) -> ReadStory? {
        var descriptor = FetchDescriptor<ReadStory>(predicate: #Predicate { $0.storyID == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    // MARK: - Hidden

    static func hide(_ id: String, topic: String?, in context: ModelContext) {
        context.insert(HiddenStory(storyID: id, topic: topic))
        try? context.save()
    }

    /// "Undo" after hiding.
    static func unhide(_ id: String, in context: ModelContext) {
        let records = (try? context.fetch(FetchDescriptor<HiddenStory>(predicate: #Predicate { $0.storyID == id }))) ?? []
        records.forEach(context.delete)
        try? context.save()
    }

    /// How many stories from this topic were hidden in the last 7 days.
    static func hiddenCount(topic: String, in context: ModelContext) -> Int {
        let since = Date.now.addingTimeInterval(-keepFor)
        let descriptor = FetchDescriptor<HiddenStory>(predicate: #Predicate { $0.topic == topic && $0.hiddenAt >= since })
        return (try? context.fetchCount(descriptor)) ?? 0
    }

    // MARK: - Tidying up

    /// Forgets read and hidden stories older than 7 days.
    static func removeOld(in context: ModelContext) {
        let cutoff = Date.now.addingTimeInterval(-keepFor)
        try? context.delete(model: ReadStory.self, where: #Predicate { $0.readAt < cutoff })
        try? context.delete(model: HiddenStory.self, where: #Predicate { $0.hiddenAt < cutoff })
        try? context.save()
    }
}

// MARK: - Muted topics

/// Topics the person muted (e.g. "Sport"): their stories are left out of Today.
/// Saved as one line per topic with `@AppStorage("mutedTopics")`, and changed in Settings.
enum MutedTopics {
    static let storageKey = "mutedTopics"
    /// Topics already offered for muting, so the suggestion only ever appears once per topic.
    static let offeredKey = "mutedTopicsOffered"

    /// The muted topics in the saved text.
    static func list(_ text: String) -> [String] {
        text.split(separator: "\n").map(String.init)
    }

    /// The saved text with `topic` added or removed.
    static func adding(_ topic: String, to text: String) -> String {
        (list(text).filter { $0 != topic } + [topic]).joined(separator: "\n")
    }

    static func removing(_ topic: String, from text: String) -> String {
        list(text).filter { $0 != topic }.joined(separator: "\n")
    }
}

// MARK: - Counting a story as read

extension View {
    /// Marks the story as read once its Fold page has been open for 3 seconds, or as soon as
    /// the person scrolls to the end of the Fold. Put it on the page's `ScrollView`.
    /// - Parameter hasFold: `false` while the Fold isn't showing yet, so reaching the end of a
    ///   short page (just the headline and an Unfold button) doesn't count.
    func marksStoryAsRead(_ storyID: String, hasFold: Bool = true) -> some View {
        modifier(MarksStoryAsRead(storyID: storyID, hasFold: hasFold))
    }
}

private struct MarksStoryAsRead: ViewModifier {
    let storyID: String
    let hasFold: Bool
    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content
            // 3 seconds on the page. Leaving earlier cancels the wait, so it doesn't count.
            .task(id: storyID) {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                StoryMarks.markRead(storyID, in: modelContext)
            }
            // Reaching the end: the person scrolled down until the bottom of the page is on screen.
            // (A page that fits on screen without scrolling is left to the 3-second rule.)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height > geometry.containerSize.height
                    && geometry.visibleRect.maxY >= geometry.contentSize.height - 20
            } action: { _, isAtEnd in
                if isAtEnd && hasFold {
                    StoryMarks.markRead(storyID, in: modelContext)
                }
            }
    }
}
