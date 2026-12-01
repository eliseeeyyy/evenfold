import SwiftUI
import SwiftData

/// The small "Deep dive · 5 updates" capsule (with a Plus badge) on a Fold.
/// Only shown when the Fold belongs to a thread with 3 or more Folds.
/// Evenfold+ opens the Deep dive; everyone else sees the Evenfold+ sheet.
struct DeepDiveCapsule: View {
    /// This Fold's saved copy, which says which thread it's in.
    @Query private var savedThis: [SavedFold]

    init(storyID: String) {
        var descriptor = FetchDescriptor<SavedFold>(predicate: #Predicate { $0.storyID == storyID })
        descriptor.fetchLimit = 1
        _savedThis = Query(descriptor)
    }

    var body: some View {
        // Not linked to a thread yet (or not saved): nothing to show.
        if let threadID = savedThis.first?.threadID {
            DeepDiveCapsuleButton(threadID: threadID)
        }
    }
}

/// Counts the Folds in a thread and shows the capsule when there are 3 or more.
private struct DeepDiveCapsuleButton: View {
    let threadID: String
    @Query private var folds: [SavedFold]
    @State private var showsDeepDive = false
    @State private var showsPlus = false

    init(threadID: String) {
        self.threadID = threadID
        let id: String? = threadID
        _folds = Query(filter: #Predicate<SavedFold> { $0.threadID == id })
    }

    var body: some View {
        if folds.count >= StoryThread.deepDiveSize {
            Button {
                if EntitlementManager.shared.isPlus {
                    showsDeepDive = true
                } else {
                    showsPlus = true
                }
            } label: {
                HStack(spacing: EvenfoldTheme.gapSmall) {
                    Label {
                        // e.g. "Deep dive · 5 updates"
                        Text("Deep dive · ^[\(folds.count) update](inflect: true)")
                    } icon: {
                        Image(systemName: "square.stack.3d.down.right")
                    }
                    PlusBadge()
                }
                .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
            }
            .buttonStyle(.glass)
            .accessibilityHint("Opens the whole story so far")
            .sheet(isPresented: $showsDeepDive) {
                DeepDiveSheet(threadID: threadID)
                    .evenfoldSheet()
            }
            .sheet(isPresented: $showsPlus) {
                PlusSheet(feature: "Deep dives catch you up on big ongoing stories in 60 seconds, with every update in one timeline.")
            }
        }
    }
}

/// The small outlined "Plus" badge on Evenfold+ features.
struct PlusBadge: View {
    var body: some View {
        Text("Plus")
            .font(.caption2.weight(.bold))
            .foregroundStyle(EvenfoldTheme.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(EvenfoldTheme.textTertiary, lineWidth: 1))
            .accessibilityLabel("Evenfold Plus")
    }
}

#Preview("Deep dive capsule") {
    // Temporary storage with three Folds in one thread, so the capsule shows.
    let container = try! ModelContainer(
        for: SavedFold.self, StoryThread.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    for index in 0..<3 {
        let base = FoldStory.samples[0]
        let story = FoldStory(
            id: "capsule-\(index)", headline: base.headline, country: base.country, category: base.category,
            publishedAt: .now, facts: base.facts, leftSide: base.leftSide, rightSide: base.rightSide, sources: base.sources
        )
        let saved = SavedFold(story: story, articleIDs: [], storyData: try! JSONEncoder().encode(story))
        saved.join(thread: "capsule-thread", changeSummary: nil)
        container.mainContext.insert(saved)
    }
    return DeepDiveCapsule(storyID: "capsule-0")
        .padding(EvenfoldTheme.screenPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .evenfoldScreen()
        .modelContainer(container)
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}
