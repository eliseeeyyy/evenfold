import SwiftUI
import SwiftData

/// Today's Folds, one at a time, in the same order as on Today.
/// The Fold page ends with a "Next Fold" card; tapping it (or pulling up past the end)
/// slides the next story up from the bottom, with a light tap of haptic feedback.
/// Each story gets a fresh Fold page, so it always opens scrolled to the top.
struct FoldPager: View {
    /// Today's stories, in order.
    let stories: [Article]
    /// True when the first story was opened with "Unfold" (e.g. the Daily Fold card).
    let firstStartsUnfolding: Bool

    /// Which story is showing.
    @State private var index: Int
    /// The story the person opened first (it unfolds only if they asked it to).
    private let startIndex: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(stories: [Article], startIndex: Int, startsUnfolding: Bool) {
        self.stories = stories
        self.startIndex = startIndex
        self.firstStartsUnfolding = startsUnfolding
        _index = State(initialValue: startIndex)
    }

    /// What the card at the end shows: the next headline, or "You're all caught up" on the last one.
    private var upNext: ArticleDetailView.UpNext {
        stories.indices.contains(index + 1)
            // A centrist outlet's headline, never a left-side or right-side outlet's.
            ? .story(headline: stories[index + 1].neutralTitle ?? String(localized: "Next story from \(stories[index + 1].sourceName)"))
            : .caughtUp
    }

    var body: some View {
        ZStack {
            if stories.indices.contains(index) {
                ArticleDetailView(
                    article: stories[index],
                    // Stories reached by moving on unfold straight away, so the Fold is ready to read.
                    startsUnfolding: index == startIndex ? firstStartsUnfolding : true,
                    // …but every story (including the Daily Fold card's) opens at the top of the page,
                    // so its headline is the first thing you see. The Fold still starts underneath.
                    scrollsToFold: false,
                    upNext: upNext,
                    onNext: goToNext
                )
                // A new identity for each story: a fresh page, scrolled to the top.
                .id(stories[index].id)
                .transition(transition)
            }
        }
        // A light tap each time the next Fold arrives.
        .sensoryFeedback(.impact(weight: .light), trigger: index)
    }

    /// The new story slides up from the bottom while the old one slides away (just a fade with Reduce Motion).
    private var transition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .move(edge: .bottom).combined(with: .opacity),
                removal: .move(edge: .top).combined(with: .opacity)
            )
    }

    private func goToNext() {
        guard stories.indices.contains(index + 1) else { return }
        withAnimation(reduceMotion ? EvenfoldTheme.Motion.reduced : .spring(duration: 0.45, bounce: 0.1)) {
            index += 1
        }
    }
}

#Preview("Fold pager") {
    let stories = FoldStory.samples.prefix(3).map { story in
        Article(
            id: story.id,
            title: story.headline,
            summary: story.inShort,
            sourceName: story.sources.first?.name ?? "",
            publishedAt: story.publishedAt,
            imageURL: nil,
            articleURL: story.sources.first?.url ?? URL(filePath: "/"),
            countryCode: story.country.code,
            category: story.category
        )
    }
    NavigationStack {
        FoldPager(stories: Array(stories), startIndex: 0, startsUnfolding: false)
    }
    .preferredColorScheme(.dark)
    .tint(EvenfoldTheme.textPrimary)
    .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}
