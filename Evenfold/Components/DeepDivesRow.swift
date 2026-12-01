import SwiftUI
import SwiftData

/// The "Deep Dives" row on Today: a sideways-scrolling list of cards for active Deep dives
/// (threads with 3 or more Folds, updated in the last 7 days).
/// Everyone sees the cards; tapping one opens the Deep dive with Evenfold+, or the Evenfold+ sheet.
/// Stories that are building up (2 Folds so far) show "2 of 3 updates" with progress dots, and when there's
/// nothing at all, a short card explains how a Deep dive starts.
struct DeepDivesRow: View {
    /// Threads updated in the last 7 days, newest first.
    @Query private var recentThreads: [StoryThread]
    /// Every Fold that's in a thread, to count each thread's updates.
    @Query(filter: #Predicate<SavedFold> { $0.threadID != nil }) private var threadedFolds: [SavedFold]
    @State private var showsPlus = false

    /// How long a thread counts as "active" after its last update.
    static let activeDays = 7

    init() {
        let cutoff = Date.now.addingTimeInterval(-Double(Self.activeDays) * 86_400)
        _recentThreads = Query(
            filter: #Predicate<StoryThread> { $0.updatedAt >= cutoff },
            sort: \StoryThread.updatedAt,
            order: .reverse
        )
    }

    /// One card: the thread, how many Folds it has, and its latest headline (until it has a title).
    private struct Card: Identifiable {
        let thread: StoryThread
        let updates: Int
        let latestHeadline: String?
        var id: String { thread.id }
    }

    /// Recent threads with at least `minimum` Folds, newest first.
    private func cards(withAtLeast minimum: Int) -> [Card] {
        let byThread = Dictionary(grouping: threadedFolds) { $0.threadID ?? "" }
        return recentThreads.compactMap { thread in
            let folds = byThread[thread.id] ?? []
            guard folds.count >= minimum else { return nil }
            let latest = folds.compactMap(\.story).max { $0.publishedAt < $1.publishedAt }
            return Card(thread: thread, updates: folds.count, latestHeadline: latest?.headline)
        }
    }

    /// Active Deep dives: recent threads with at least 3 Folds.
    private var cards: [Card] {
        cards(withAtLeast: StoryThread.deepDiveSize)
    }

    /// Stories building up: exactly one Fold short of a full Deep dive. They open like the others.
    private var buildingCards: [Card] {
        cards(withAtLeast: StoryThread.deepDiveSize - 1).filter { $0.updates < StoryThread.deepDiveSize }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            SectionHeader(title: "Deep Dives") {
                PlusBadge()
            }

            if cards.isEmpty && buildingCards.isEmpty {
                emptyCard
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: EvenfoldTheme.gapMedium) {
                        ForEach(cards) { card in
                            cardLink(card)
                        }
                        // Not a full Deep dive yet: shown dimmed, but it still opens (with its timeline so far).
                        ForEach(buildingCards) { card in
                            cardLink(card, isBuilding: true)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                // Let the cards scroll right up to the screen edges.
                .contentMargins(.horizontal, EvenfoldTheme.screenPadding, for: .scrollContent)
                .padding(.horizontal, -EvenfoldTheme.screenPadding)
            }
        }
        .sheet(isPresented: $showsPlus) {
            PlusSheet(feature: "Deep dives catch you up on big ongoing stories in 60 seconds, with every update in one timeline.")
        }
    }

    /// Shown before any story has built up: how a Deep dive starts.
    private var emptyCard: some View {
        HStack(alignment: .top, spacing: EvenfoldTheme.gapMedium) {
            Image(systemName: "square.stack.3d.down.right")
                .font(.title3)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .accessibilityHidden(true)
            Text("When you unfold the same big story 3 times (an election, a new law, a conflict), its Deep dive appears here: the whole story in 60 seconds, with every update.")
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .evenfoldCard()
    }

    /// With Evenfold+ the card opens the Deep dive; without, it shows the Evenfold+ sheet.
    @ViewBuilder
    private func cardLink(_ card: Card, isBuilding: Bool = false) -> some View {
        let label = DeepDiveCard(
            title: card.thread.title ?? card.latestHeadline ?? "",
            updates: card.updates,
            updatedAt: card.thread.updatedAt,
            isBuilding: isBuilding
        )
        if EntitlementManager.shared.isPlus {
            NavigationLink(value: DeepDiveRoute(threadID: card.thread.id)) {
                label
            }
            .buttonStyle(.evenfoldCard)
        } else {
            Button {
                showsPlus = true
            } label: {
                label
            }
            .buttonStyle(.evenfoldCard)
        }
    }
}

/// One card in the row: the thread's title, how many updates, and when it was last updated.
/// Every card looks the same and opens; stories still building up also show progress dots (e.g. ●●○).
private struct DeepDiveCard: View {
    let title: String
    let updates: Int
    let updatedAt: Date
    /// True for a story one update short of a full Deep dive.
    var isBuilding = false

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            HStack {
                Label(isBuilding ? "Building up" : "Deep dive", systemImage: "square.stack.3d.down.right")
                    .evenfoldSectionLabel()
                Spacer(minLength: EvenfoldTheme.gapSmall)
                // Shows the card opens.
                Image(systemName: "arrow.up.right")
                    .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .accessibilityHidden(true)
            }

            Text(title)
                .font(EvenfoldTheme.Fonts.headline)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .multilineTextAlignment(.leading)
                .lineLimit(3)

            Spacer(minLength: 0)

            HStack(spacing: EvenfoldTheme.gapSmall) {
                // Building up: one dot per update needed, filled for the ones it has.
                if isBuilding {
                    HStack(spacing: 3) {
                        ForEach(0..<StoryThread.deepDiveSize, id: \.self) { index in
                            Circle()
                                .fill(index < updates ? EvenfoldTheme.textPrimary : .clear)
                                .strokeBorder(EvenfoldTheme.textPrimary, lineWidth: 1)
                                .frame(width: 7, height: 7)
                        }
                    }
                    .accessibilityHidden(true)
                }

                // e.g. "5 updates · 2h ago", or "2 of 3 updates · 2h ago" while building up.
                Group {
                    if isBuilding {
                        Text("\(updates) of \(StoryThread.deepDiveSize) updates · \(updatedAt.timeAgo)")
                    } else {
                        Text("^[\(updates) update](inflect: true) · \(updatedAt.timeAgo)")
                    }
                }
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textSecondary)
            }
        }
        .frame(width: 220, height: 150, alignment: .topLeading)
        .padding(EvenfoldTheme.cardPadding)
        .background(EvenfoldTheme.card, in: EvenfoldTheme.cardShape)
        .contentShape(EvenfoldTheme.cardShape)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

#Preview("Deep Dives row") {
    // Temporary storage with two active Deep dives.
    let container = try! ModelContainer(
        for: SavedFold.self, StoryThread.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    for (threadIndex, title) in ["Rent Cap Law", "Spanish Election", "Strike Talks"].enumerated() {
        let thread = StoryThread(topic: "Politics")
        thread.title = title
        container.mainContext.insert(thread)
        // 3 and 5 Folds (Deep dives), then 2 (building up).
        for index in 0..<[3, 5, 2][threadIndex] {
            let base = FoldStory.samples[0]
            let story = FoldStory(
                id: "\(title)-\(index)", headline: base.headline, country: base.country, category: base.category,
                publishedAt: .now, facts: base.facts, leftSide: base.leftSide, rightSide: base.rightSide, sources: base.sources
            )
            let saved = SavedFold(story: story, articleIDs: [], storyData: try! JSONEncoder().encode(story))
            saved.join(thread: thread.id, changeSummary: nil)
            container.mainContext.insert(saved)
        }
    }
    return NavigationStack {
        DeepDivesRow()
            .padding(EvenfoldTheme.screenPadding)
            .frame(maxHeight: .infinity, alignment: .top)
            .evenfoldScreen()
    }
    .modelContainer(container)
    .preferredColorScheme(.dark)
    .tint(EvenfoldTheme.textPrimary)
}

#Preview("Deep Dives row · empty") {
    NavigationStack {
        DeepDivesRow()
            .padding(EvenfoldTheme.screenPadding)
            .frame(maxHeight: .infinity, alignment: .top)
            .evenfoldScreen()
    }
    .modelContainer(for: [SavedFold.self, StoryThread.self], inMemory: true)
    .preferredColorScheme(.dark)
    .tint(EvenfoldTheme.textPrimary)
}
