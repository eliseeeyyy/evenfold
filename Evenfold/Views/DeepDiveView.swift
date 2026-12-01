import SwiftUI
import SwiftData

/// Opens one Deep dive, by its thread's ID (used for navigation from Today).
struct DeepDiveRoute: Hashable {
    let threadID: String
}

/// A Deep dive (Evenfold+): one big ongoing story, with
/// 1. "Catch up in 60 seconds": the whole story in 4–5 sentences,
/// 2. "How the sides have moved": how each side's framing has changed,
/// 3. the timeline of every Fold, newest first. Tapping an entry opens that Fold.
/// It has no navigation stack of its own: Today pushes it, and `DeepDiveSheet` wraps it.
struct DeepDiveView: View {
    let threadID: String
    @State var model = DeepDiveViewModel()

    /// Every Fold in this thread.
    @Query private var savedFolds: [SavedFold]
    /// The thread itself (its title and whether it's followed).
    @Query private var threads: [StoryThread]
    @Environment(\.modelContext) private var modelContext

    init(threadID: String, model: DeepDiveViewModel = DeepDiveViewModel()) {
        self.threadID = threadID
        _model = State(initialValue: model)
        let id: String? = threadID
        _savedFolds = Query(filter: #Predicate<SavedFold> { $0.threadID == id })
        _threads = Query(filter: #Predicate<StoryThread> { $0.id == threadID })
    }

    /// One entry on the timeline.
    struct Entry: Identifiable {
        let story: FoldStory
        let changeSummary: String?
        var id: String { story.id }
    }

    /// The Folds, newest first.
    private var entries: [Entry] {
        savedFolds
            .compactMap { saved in saved.story.map { Entry(story: $0, changeSummary: saved.changeSummary) } }
            .sorted { $0.story.publishedAt > $1.story.publishedAt }
    }

    private var thread: StoryThread? {
        threads.first
    }

    /// The short title, e.g. "Rent Cap Law", or the latest headline until there is one.
    private var title: String {
        thread?.title ?? entries.first?.story.headline ?? String(localized: "Deep Dive")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
                // e.g. "5 updates · Updated 2h ago"
                Text(verbatim: metaLine)
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)

                catchUpCard
                sidesSection
                timeline
            }
            .padding(.horizontal, EvenfoldTheme.screenPadding)
            .padding(.bottom, EvenfoldTheme.gapHuge)
        }
        .evenfoldScreen()
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                followButton
            }
        }
        // Tapping a timeline entry opens that Fold.
        .navigationDestination(for: FoldStory.self) { story in
            FoldStoryScreen(story: story, showsDeepDive: false)
        }
        .animation(EvenfoldTheme.Motion.standard, value: model.phase)
        // Written once, and again whenever a new Fold joins the thread.
        .task(id: entries.count) {
            await model.load(threadID: threadID, folds: entries.map(\.story))
        }
    }

    private var metaLine: String {
        let updates = String(AttributedString(localized: "^[\(entries.count) update](inflect: true)").characters)
        guard let updatedAt = thread?.updatedAt else { return updates }
        return "\(updates) · " + String(localized: "Updated \(updatedAt.timeAgo)")
    }

    // MARK: - Follow

    /// Bell in the toolbar. Following saves the thread (notifications come later).
    private var followButton: some View {
        let isFollowed = thread?.isFollowed ?? false
        return Button {
            thread?.isFollowed.toggle()
            try? modelContext.save()
        } label: {
            Label(isFollowed ? "Following" : "Follow", systemImage: isFollowed ? "bell.fill" : "bell")
        }
        .sensoryFeedback(.selection, trigger: isFollowed)
        .accessibilityHint(isFollowed ? "Stops following this story" : "Follows this story")
    }

    // MARK: - 1. Catch up in 60 seconds

    private var catchUpCard: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            Text("Catch up in 60 seconds")
                .evenfoldSectionLabel()
                .accessibilityAddTraits(.isHeader)

            switch model.phase {
            case .idle, .writing:
                if model.catchUp.isEmpty {
                    // Grey lines until the first words arrive.
                    VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                        SkeletonBar(width: nil)
                        SkeletonBar(width: nil)
                        SkeletonBar(width: 200)
                    }
                    .padding(.top, EvenfoldTheme.gapTiny)
                } else {
                    catchUpText
                }

            case .done:
                catchUpText
                Text("Summarised on-device by Apple Intelligence · Check sources")
                    .font(EvenfoldTheme.Fonts.note)
                    .foregroundStyle(EvenfoldTheme.textTertiary)
                    .padding(.top, EvenfoldTheme.gapTiny)

            case .unavailable:
                Text("The catch-up can't be written right now. The timeline below has every update.")
                    .font(EvenfoldTheme.Fonts.body)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .evenfoldCard()
    }

    private var catchUpText: some View {
        Text(model.catchUp)
            .font(EvenfoldTheme.Fonts.body)
            .foregroundStyle(EvenfoldTheme.textPrimary)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.opacity)
    }

    // MARK: - 2. How the sides have moved

    /// One line per side. Hidden when there isn't enough information.
    @ViewBuilder
    private var sidesSection: some View {
        if model.sideAShift != nil || model.sideBShift != nil {
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                GroupLabel("How the sides have moved")

                CardGroup {
                    if let sideA = model.sideAShift {
                        sideRow(symbol: "circle.fill", title: FoldSideChoice.left.title, text: sideA)
                    }
                    if let sideB = model.sideBShift {
                        sideRow(symbol: "circle", title: FoldSideChoice.right.title, text: sideB)
                    }
                }
            }
            .transition(.opacity)
        }
    }

    private func sideRow(symbol: String, title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
            Label(title, systemImage: symbol)
                .imageScale(.small)
                .evenfoldSectionLabel()
            Text(text)
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, EvenfoldTheme.cardPadding)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - 3. Timeline

    private var timeline: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            GroupLabel("Timeline")

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    NavigationLink(value: entry.story) {
                        TimelineEntryRow(
                            entry: entry,
                            isLatest: index == 0,
                            isLast: index == entries.count - 1
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, EvenfoldTheme.gapTiny)
        }
    }
}

/// One timeline entry: a white dot on a grey line, the date ("Latest" on the newest),
/// the neutral headline and one line on what changed.
private struct TimelineEntryRow: View {
    let entry: DeepDiveView.Entry
    let isLatest: Bool
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: EvenfoldTheme.gapMedium) {
            // The dot, with the line running down to the next entry (none after the oldest).
            VStack(spacing: 0) {
                Circle()
                    .fill(EvenfoldTheme.textPrimary)
                    .frame(width: 10, height: 10)
                    .padding(.top, 5)
                Rectangle()
                    .fill(isLast ? .clear : EvenfoldTheme.separator)
                    .frame(width: 2)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 12)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
                HStack(spacing: EvenfoldTheme.gapSmall) {
                    Text(entry.story.publishedAt, format: .dateTime.day().month(.wide))
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textSecondary)

                    if isLatest {
                        Text("Latest")
                            .font(EvenfoldTheme.Fonts.note.weight(.semibold))
                            .foregroundStyle(EvenfoldTheme.buttonPrimaryText)
                            .padding(.horizontal, EvenfoldTheme.gapSmall)
                            .padding(.vertical, 2)
                            .background(EvenfoldTheme.buttonPrimary, in: .capsule)
                    }
                }

                Text(entry.story.headline)
                    .font(EvenfoldTheme.Fonts.rowTitle)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .multilineTextAlignment(.leading)

                if let change = entry.changeSummary {
                    Text(change)
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
            }
            .padding(.bottom, EvenfoldTheme.gapLarge)

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                .foregroundStyle(EvenfoldTheme.textTertiary)
                .padding(.top, 3)
                .accessibilityHidden(true)
        }
        // Rows only take the height they need, so the line on the left fills exactly that.
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isLatest ? String(localized: "Latest") : "")
        .accessibilityHint("Opens this Fold")
    }
}

/// A Deep dive in a sheet (opened from the capsule on a Fold), with its own navigation and Done.
struct DeepDiveSheet: View {
    let threadID: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DeepDiveView(threadID: threadID)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") {
                            dismiss()
                        }
                    }
                }
        }
    }
}

#Preview("Deep dive") {
    DeepDivePreview()
}

/// Four sample Folds in one thread, in temporary storage.
private struct DeepDivePreview: View {
    let container: ModelContainer = {
        let container = try! ModelContainer(
            for: SavedFold.self, StoryThread.self, FoldReading.self, Bookmark.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let thread = StoryThread(topic: "Politics")
        thread.id = "preview-thread"
        thread.title = "Rent Cap Law"
        container.mainContext.insert(thread)
        let samples: [(String, String, Double)] = [
            ("Government proposes a cap on rent rises", "Ministers proposed the cap on Monday.", -9),
            ("MPs debate the rent cap plan", "MPs debated the plan for six hours.", -6),
            ("Landlord groups warn about the rent cap", "Landlord groups said supply could fall.", -3),
            ("Parliament passes the rent cap law", "The law passed by a narrow margin.", 0),
        ]
        for (index, sample) in samples.enumerated() {
            let base = FoldStory.samples[0]
            let story = FoldStory(
                id: "sample-\(index)", headline: sample.0, country: base.country, category: base.category,
                publishedAt: .now.addingTimeInterval(sample.2 * 86_400), facts: [sample.1],
                leftSide: base.leftSide, rightSide: base.rightSide, sources: base.sources
            )
            let saved = SavedFold(story: story, articleIDs: [], storyData: try! JSONEncoder().encode(story))
            saved.join(thread: thread.id, changeSummary: sample.1)
            container.mainContext.insert(saved)
        }
        return container
    }()

    var body: some View {
        NavigationStack {
            DeepDiveView(
                threadID: "preview-thread",
                model: .preview(
                    catchUp: "The government proposed capping yearly rent rises. MPs debated the plan for a week. Landlord groups warned that fewer homes could be offered for rent, while tenant groups welcomed the cap. Parliament has now passed the law, and it takes effect next year.",
                    sideAShift: "Moved from welcoming the plan to focusing on how it will be enforced.",
                    sideBShift: "Moved from questioning the cost to warning about the supply of rental homes."
                )
            )
        }
        .modelContainer(container)
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
    }
}
