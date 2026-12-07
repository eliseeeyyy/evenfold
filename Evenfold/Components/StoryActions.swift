import SwiftUI
import SwiftData

extension View {
    /// Adds the story actions to a row or card:
    /// - long-press: the story's preview (`StoryPreview`) with Open, Save, Share as image,
    ///   Mark as Read, How Europe sees it and Not Interested;
    /// - swipe right to Save, swipe left for Not Interested and Read / Unread (rows only);
    /// - the same actions for VoiceOver, plus "Open Preview".
    /// Swipes need the scroll view around the rows to have `.swipeActionsContainer()`.
    /// - Parameters:
    ///   - story: The Fold, if it's ready (the preview never starts making one).
    ///   - allowsSwipes: `false` for the Daily Fold card, which isn't a list row.
    ///   - onOpen: Opens the story's Fold page.
    ///   - onHide: Hides the story ("Not Interested"). The screen animates it away and offers Undo.
    func storyActions(
        article: Article,
        story: FoldStory?,
        isRead: Bool,
        isSaved: Bool,
        fallbackCategory: String? = nil,
        allowsSwipes: Bool = true,
        onOpen: @escaping () -> Void,
        onHide: @escaping () -> Void
    ) -> some View {
        modifier(StoryActions(
            article: article, story: story, isRead: isRead, isSaved: isSaved,
            fallbackCategory: fallbackCategory, allowsSwipes: allowsSwipes,
            onOpen: onOpen, onHide: onHide
        ))
    }
}

private struct StoryActions: ViewModifier {
    let article: Article
    let story: FoldStory?
    let isRead: Bool
    let isSaved: Bool
    let fallbackCategory: String?
    let allowsSwipes: Bool
    let onOpen: () -> Void
    let onHide: () -> Void

    @Environment(\.modelContext) private var modelContext
    /// The country picked on Today, for "How Europe sees it" before the Fold exists.
    @AppStorage("selectedCountryCode") private var selectedCountryCode = Country.defaultCountry.code

    /// True while "How Europe sees it" is open (Evenfold+).
    @State private var showsEurope = false
    /// True while the Evenfold+ sheet is open (people without Evenfold+).
    @State private var showsPlus = false
    /// True while VoiceOver's "Open Preview" shows the preview as a sheet.
    @State private var showsPreview = false
    /// Goes up by one with every action, to play a light haptic each time.
    @State private var actionCount = 0

    func body(content: Content) -> some View {
        content
            .contextMenu {
                menuItems
            } preview: {
                StoryPreview(article: article, story: story, fallbackCategory: fallbackCategory)
            }
            .modifier(SwipeActions(isOn: allowsSwipes, isRead: isRead, isSaved: isSaved,
                                   toggleSave: toggleSave, toggleRead: toggleRead, hide: hide))
            // The same actions for VoiceOver (swipe up or down on the row to pick one).
            .accessibilityAction(named: isSaved ? "Unsave" : "Save", toggleSave)
            .accessibilityAction(named: isRead ? "Mark as Unread" : "Mark as Read", toggleRead)
            .accessibilityAction(named: "Not Interested", hide)
            .accessibilityAction(named: "Open Preview") { showsPreview = true }
            .sensoryFeedback(.impact(weight: .light), trigger: actionCount)
            .sheet(isPresented: $showsEurope) {
                HowEuropeSeesItView(story: europeStory)
                    .evenfoldSheet()
            }
            .sheet(isPresented: $showsPlus) {
                PlusSheet(feature: "See how English-language outlets in each European country frame this story.")
            }
            .sheet(isPresented: $showsPreview) {
                ScrollView {
                    StoryPreview(article: article, story: story, fallbackCategory: fallbackCategory)
                        .padding(EvenfoldTheme.screenPadding)
                }
                .evenfoldScreen()
                .presentationDetents([.medium, .large])
            }
    }

    /// The long-press menu, under the preview.
    @ViewBuilder
    private var menuItems: some View {
        Button("Open", systemImage: "arrow.up.forward.app", action: onOpen)

        Button(isSaved ? "Unsave" : "Save", systemImage: isSaved ? "bookmark.slash" : "bookmark", action: toggleSave)

        // The picture is drawn only if the person actually shares it.
        ShareLink(
            item: StoryShareImage(article: article, story: story),
            preview: SharePreview(story?.headline ?? article.neutralTitle ?? article.title)
        ) {
            Label("Share as Image", systemImage: "square.and.arrow.up")
        }

        Button(isRead ? "Mark as Unread" : "Mark as Read",
               systemImage: isRead ? "circle" : "checkmark.circle", action: toggleRead)

        // Evenfold+: everyone sees it, people without Evenfold+ get the Evenfold+ sheet.
        Button {
            if EntitlementManager.shared.isPlus {
                showsEurope = true
            } else {
                showsPlus = true
            }
        } label: {
            Label("How Europe sees it", systemImage: "globe.europe.africa")
            Text("Evenfold+")
        }

        Divider()

        Button("Not Interested", systemImage: "eye.slash", role: .destructive, action: hide)
    }

    /// The Fold, or a simple stand-in made from the article when there's no Fold yet.
    private var europeStory: FoldStory {
        story ?? ServerFolds.shared.story(for: article) ?? FoldStory(standInFor: article, country: Country.with(code: selectedCountryCode))
    }

    // MARK: - Actions

    private func toggleSave() {
        if isSaved {
            Bookmark.remove(id: article.id, in: modelContext)
        } else {
            Bookmark.save(article: article, story: story, in: modelContext)
        }
        actionCount += 1
    }

    private func toggleRead() {
        if isRead {
            StoryMarks.markUnread(article.id, in: modelContext)
        } else {
            StoryMarks.markRead(article.id, in: modelContext)
        }
        actionCount += 1
    }

    private func hide() {
        actionCount += 1
        onHide()
    }
}

/// The swipe actions on a row:
/// - from the left: Save (a full swipe saves);
/// - from the right: Not Interested (a full swipe hides the story), then Read / Unread.
private struct SwipeActions: ViewModifier {
    let isOn: Bool
    let isRead: Bool
    let isSaved: Bool
    let toggleSave: () -> Void
    let toggleRead: () -> Void
    let hide: () -> Void

    func body(content: Content) -> some View {
        if isOn {
            content
                .swipeActions(edge: .leading) {
                    Button(action: toggleSave) {
                        Label(isSaved ? "Saved" : "Save", systemImage: isSaved ? "bookmark.fill" : "bookmark")
                    }
                    .tint(EvenfoldTheme.buttonPrimary)
                }
                .swipeActions(edge: .trailing) {
                    Button(action: hide) {
                        Label("Not Interested", systemImage: "eye.slash")
                    }
                    .tint(EvenfoldTheme.textSecondary)

                    Button(action: toggleRead) {
                        Label(isRead ? "Unread" : "Read", systemImage: isRead ? "circle" : "checkmark")
                    }
                    .tint(EvenfoldTheme.toggleOn)
                }
        } else {
            content
        }
    }
}
