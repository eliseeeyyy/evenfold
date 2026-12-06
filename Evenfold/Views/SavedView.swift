import SwiftUI
import SwiftData

/// The Saved tab: the stories the person tapped Save on, newest first.
/// Tapping one opens it again (with its Fold, if it was folded). Long-press to remove it.
struct SavedView: View {
    /// Every saved story, newest first. SwiftData keeps this list up to date.
    @Query(sort: \Bookmark.savedAt, order: .reverse) private var bookmarks: [Bookmark]
    /// Stories read in the last 7 days, to show which saved ones have been read.
    @Query private var readStories: [ReadStory]
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        NavigationStack {
            Group {
                if bookmarks.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        CardGroup {
                            ForEach(bookmarks) { bookmark in
                                NavigationLink(value: SavedRoute(id: bookmark.id)) {
                                    StoryRow(
                                        headline: bookmark.headline,
                                        meta: metaLine(for: bookmark),
                                        coverage: bookmark.story.flatMap { Coverage(story: $0) },
                                        imageURL: bookmark.article?.imageURL,
                                        isRead: readStories.contains { $0.storyID == bookmark.id }
                                    )
                                }
                                .buttonStyle(.evenfoldRow)
                                .contextMenu {
                                    Button("Remove from Saved", systemImage: "bookmark.slash", role: .destructive) {
                                        Bookmark.remove(id: bookmark.id, in: modelContext)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, EvenfoldTheme.screenPadding)
                        .padding(.bottom, EvenfoldTheme.gapHuge)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .evenfoldScreen()
            .navigationTitle("Saved")
            .navigationDestination(for: SavedRoute.self) { route in
                destination(for: route.id)
            }
        }
    }

    /// e.g. "BBC News · Saved 2h ago".
    private func metaLine(for bookmark: Bookmark) -> String {
        let saved = String(localized: "Saved \(bookmark.savedAt.timeAgo)")
        if let source = bookmark.article?.sourceName {
            return "\(source) · \(saved)"
        }
        return saved
    }

    /// A saved article opens its story page (with the Fold, if it was folded);
    /// a saved "Fold anything" result opens the Fold on its own.
    @ViewBuilder
    private func destination(for id: String) -> some View {
        if let bookmark = bookmarks.first(where: { $0.id == id }) {
            if let article = bookmark.article {
                ArticleDetailView(article: article, savedStory: bookmark.story)
            } else if let story = bookmark.story {
                FoldStoryScreen(story: story)
            }
        }
    }

    /// Shown before anything has been saved.
    private var emptyState: some View {
        VStack(spacing: EvenfoldTheme.gapMedium) {
            EvenfoldMark(size: 56)
                .padding(.bottom, EvenfoldTheme.gapSmall)
            Text("No saved Folds yet")
                .font(EvenfoldTheme.Fonts.headline)
                .foregroundStyle(EvenfoldTheme.textPrimary)
            Text("Tap the bookmark on any story to keep it here.")
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(EvenfoldTheme.gapHuge)
        .accessibilityElement(children: .combine)
    }
}

/// Opens one saved story, by its ID.
private struct SavedRoute: Hashable {
    let id: String
}

/// One kept Fold on its own page: the meta line, the headline, then the Fold.
/// Used by Saved, Deep dives and the Topics feed.
struct FoldStoryScreen: View {
    let story: FoldStory
    /// False inside a Deep dive, which is already showing the story's history.
    var showsDeepDive = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                    Text(verbatim: "\(story.category) · \(story.publishedAt.timeAgo)")
                        .textCase(.uppercase)
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                    Text(story.headline)
                        .font(EvenfoldTheme.Fonts.detailTitle)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                .padding(.top, EvenfoldTheme.gapSmall)

                FoldBody(story: story, showsDeepDive: showsDeepDive)

                if story.isAIGenerated {
                    Text("Summarised on-device by Apple Intelligence · Check sources")
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textTertiary)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, EvenfoldTheme.screenPadding)
            .padding(.bottom, EvenfoldTheme.gapHuge)
        }
        .evenfoldScreen()
        // Counts as read after 3 seconds here, or on reaching the end of the Fold.
        .marksStoryAsRead(story.id)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SaveButton(article: nil, story: story)
            }
        }
    }
}

#Preview("Saved · empty") {
    SavedView()
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
        .modelContainer(for: [SavedFold.self, Bookmark.self, FoldReading.self, StoryThread.self], inMemory: true)
}

#Preview("Saved · with stories") {
    // Temporary storage with the sample Folds.
    let container = try! ModelContainer(
        for: SavedFold.self, Bookmark.self, FoldReading.self, StoryThread.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    for story in FoldStory.samples {
        Bookmark.save(article: nil, story: story, in: container.mainContext)
    }
    return SavedView()
        .modelContainer(container)
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}
