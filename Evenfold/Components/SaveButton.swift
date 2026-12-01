import SwiftUI
import SwiftData

/// The Save button. Tap to keep a story in the Saved tab; tap again to remove it.
/// Works before the story is folded too: the Fold is added to the saved story once it's made.
struct SaveButton: View {
    /// The story's article. `nil` for "Fold anything", which has no article.
    let article: Article?
    /// The story's Fold, once there is one.
    let story: FoldStory?
    /// Extra work to do when saving (e.g. Fold anything also keeps the Fold for the timeline).
    var onSave: () -> Void = {}

    @Environment(\.modelContext) private var modelContext
    /// The saved copy of this story, if there is one.
    @Query private var saved: [Bookmark]

    init(article: Article?, story: FoldStory?, onSave: @escaping () -> Void = {}) {
        self.article = article
        self.story = story
        self.onSave = onSave
        let id = Bookmark.id(article: article, story: story) ?? ""
        _saved = Query(filter: #Predicate<Bookmark> { $0.id == id })
    }

    private var isSaved: Bool {
        !saved.isEmpty
    }

    var body: some View {
        Button {
            toggle()
        } label: {
            Label(isSaved ? "Saved" : "Save", systemImage: isSaved ? "bookmark.fill" : "bookmark")
        }
        // A small tap of feedback when saving or removing.
        .sensoryFeedback(.selection, trigger: isSaved)
        .accessibilityHint(isSaved ? "Removes this story from Saved" : "Keeps this story in Saved")
        // Saved before it was folded: add the Fold as soon as it's ready.
        .onChange(of: story?.id) {
            if isSaved {
                Bookmark.save(article: article, story: story, in: modelContext)
            }
        }
    }

    /// Saves the story, or removes it if it's already saved.
    private func toggle() {
        guard let id = Bookmark.id(article: article, story: story) else { return }
        if isSaved {
            Bookmark.remove(id: id, in: modelContext)
        } else {
            Bookmark.save(article: article, story: story, in: modelContext)
            onSave()
        }
    }
}

#Preview("SaveButton") {
    NavigationStack {
        Text("Tap the bookmark")
            .foregroundStyle(EvenfoldTheme.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .evenfoldScreen()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SaveButton(article: nil, story: FoldStory.samples[0])
                }
            }
    }
    .tint(EvenfoldTheme.textPrimary)
    .modelContainer(for: [Bookmark.self, SavedFold.self, Bookmark.self], inMemory: true)
}
