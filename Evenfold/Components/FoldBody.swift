import SwiftUI
import SwiftData

/// Which of the two framings someone looked at (saved in their reading history).
enum FoldSideChoice: CaseIterable, Hashable {
    case left, right

    var title: String {
        switch self {
        case .left: String(localized: "Side A")
        case .right: String(localized: "Side B")
        }
    }
}

/// Everything inside a finished Fold, top to bottom:
/// the facts everyone agrees on (numbered), the slidable fold, the sources, then
/// (if there are any) "Words they used" and "Where do you stand?".
/// The facts use the reading settings from the "Aa" sheet (see `ReadingSettings`).
/// `accessory` is shown right under "How Europe sees it", as a pair (e.g. the "Explain Simply" button).
struct FoldBody<Accessory: View>: View {
    let story: FoldStory
    /// Show the "Deep dive · 5 updates" capsule when this story is part of a Deep dive
    /// (off inside the Deep dive itself).
    var showsDeepDive = true
    @ViewBuilder let accessory: Accessory

    /// Where the slidable fold rests: leaning into Side A, Side B, or showing both.
    @State private var foldPosition: FoldPosition = .both
    /// Text size, font and spacing from the "Aa" sheet, applied to the facts.
    private var reading = ReadingSettings()

    /// On-device storage (SwiftData), used to save reading history and "Where do you stand?".
    @Environment(\.modelContext) private var modelContext
    /// The saved reading for this Fold, if there is one (at most one, since IDs are unique).
    @Query private var readings: [FoldReading]

    init(story: FoldStory, showsDeepDive: Bool = true, @ViewBuilder accessory: () -> Accessory) {
        self.story = story
        self.showsDeepDive = showsDeepDive
        self.accessory = accessory()
        // Only load the saved reading for this one story.
        let storyID = story.id
        _readings = Query(filter: #Predicate<FoldReading> { $0.storyID == storyID })
    }

    /// The person's saved answer to "Where do you stand?", if any.
    private var savedTake: Take? {
        readings.first?.take
    }

    private var tracker: ReadingTracker {
        ReadingTracker(context: modelContext)
    }

    var body: some View {
        // Layers, top to bottom, with clear space between them:
        // the facts, both sides (the slidable fold), then the sources, then everything extra.
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSection) {
            // "Deep dive · 5 updates": only appears when this story's thread has 3 or more Folds.
            if showsDeepDive {
                DeepDiveCapsule(storyID: story.id)
            }

            factsSection

            if story.hasBothSides {
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                    FoldSlider(sideA: story.leftSide, sideB: story.rightSide, position: $foldPosition, terms: story.hardTerms)
                    leanDetails
                }
            }

            // On every Fold, between the facts/sides and the sources: "How Europe sees it",
            // with the screen's extra button (e.g. "Explain Simply") right under it as a pair.
            VStack(spacing: 10) {
                HowEuropeButton(story: story)
                accessory
            }

            if story.hasBothSides {
                sourcesSection
            } else {
                // No outlets from both the left and the right side: no made-up Side A and Side B,
                // just a note and how each outlet covered it (in Sources).
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                    Text("Not enough coverage from different sides yet.")
                        .font(EvenfoldTheme.Fonts.note)
                        .foregroundStyle(EvenfoldTheme.textTertiary)
                        .padding(.horizontal, EvenfoldTheme.cardPadding)

                    sourcesSection
                }
            }

            // Only shown when there's at least one word pair (and real sides to compare).
            if story.hasBothSides && !story.wordPairs.isEmpty {
                wordsSection
            }

            // "Where do you stand?" saves an answer, so it's left out for the person's own text.
            if !story.isFromUserText {
                yourTakeSection
            }
        }
        // Remember that this Fold was read, and which side it was leaned into.
        // (Not for Folds made from the person's own text: those are only stored if they tap Save.)
        .onChange(of: foldPosition, initial: true) {
            markViewed()
        }
    }

    // MARK: - What everyone agrees on

    /// The facts every source shares, as numbered rows in a rounded group.
    private var factsSection: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            GroupLabel("What everyone agrees on")

            CardGroup {
                ForEach(Array(story.facts.enumerated()), id: \.offset) { index, fact in
                    HStack(alignment: .firstTextBaseline, spacing: EvenfoldTheme.gapMedium) {
                        Text(verbatim: "\(index + 1)")
                            .font(reading.font(for: .body).weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(EvenfoldTheme.textTertiary)
                        // Hard terms are underlined; tapping one shows its meaning.
                        TermText(text: fact, terms: story.hardTerms)
                            .readingStyle(.body, reading)
                            .foregroundStyle(EvenfoldTheme.textBody)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, EvenfoldTheme.cardPadding)
                    .padding(.vertical, 14)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: - Under the slidable fold

    /// The side the fold leans into, or `nil` in the middle.
    private var leanedSide: FoldSide? {
        switch foldPosition {
        case .sideA: story.leftSide
        case .sideB: story.rightSide
        case .both: nil
        }
    }

    /// When the fold leans into a side: what those outlets leave out, and how many there are.
    @ViewBuilder
    private var leanDetails: some View {
        if let side = leanedSide {
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
                // "What's missing": only shown when there's a clear fact these outlets leave out.
                if let missing = side.whatsMissing {
                    Text("These outlets don't mention: \(missing)")
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Hidden for the AI-written counter-view, which has no sources.
                if !side.sourceNames.isEmpty {
                    Text(verbatim: String(AttributedString(localized: "^[\(side.sourceNames.count) source](inflect: true)").characters))
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textTertiary)
                }
            }
            .padding(.horizontal, EvenfoldTheme.gapTiny)
            .transition(.opacity)
        }
    }

    /// Saves that this Fold was read, and which side it leans into (if any).
    private func markViewed() {
        guard !story.isFromUserText else { return }
        switch foldPosition {
        case .sideA: tracker.markViewed(story, side: .left)
        case .sideB: tracker.markViewed(story, side: .right)
        case .both: tracker.markViewed(story, side: nil)
        }
    }

    // MARK: - Words they used

    /// What each side calls the same thing, in two columns.
    private var wordsSection: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            GroupLabel("Words they used")

            CardGroup {
                // Column headings: ● Side A and ○ Side B.
                HStack(spacing: EvenfoldTheme.gapMedium) {
                    Label(FoldSideChoice.left.title, systemImage: "circle.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Label(FoldSideChoice.right.title, systemImage: "circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .labelStyle(.titleAndIcon)
                .imageScale(.small)
                .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .padding(.horizontal, EvenfoldTheme.cardPadding)
                .padding(.vertical, EvenfoldTheme.gapMedium)
                .accessibilityHidden(true)

                ForEach(story.wordPairs) { pair in
                    HStack(alignment: .top, spacing: EvenfoldTheme.gapMedium) {
                        Text(verbatim: "“\(pair.leftWords)”")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: "“\(pair.rightWords)”")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(EvenfoldTheme.Fonts.body)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .padding(.horizontal, EvenfoldTheme.cardPadding)
                    .padding(.vertical, EvenfoldTheme.gapMedium)
                    // VoiceOver reads each pair as one sentence.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Side A says \(pair.leftWords). Side B says \(pair.rightWords).")
                }
            }
        }
    }

    // MARK: - Sources

    /// The articles this Fold was made from (see `SourcesSection`).
    /// A Fold of the person's own text with no matching coverage says so instead.
    @ViewBuilder
    private var sourcesSection: some View {
        if !story.sources.isEmpty {
            SourcesSection(sources: story.sources)
        } else if story.isFromUserText {
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                GroupLabel("Sources")
                Text("From your text — no news sources found")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .padding(.horizontal, EvenfoldTheme.cardPadding)
            }
        }
    }

    // MARK: - Where do you stand?

    /// Four answers in a rounded group, with a checkmark on the saved one. Saved on this device only.
    private var yourTakeSection: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            GroupLabel("Where do you stand?")

            CardGroup {
                ForEach(Take.allCases) { take in
                    Button {
                        tracker.setTake(take, for: story)
                    } label: {
                        HStack {
                            Text(take.title)
                                .font(EvenfoldTheme.Fonts.body)
                                .foregroundStyle(EvenfoldTheme.textPrimary)
                            Spacer()
                            if savedTake == take {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(EvenfoldTheme.textPrimary)
                            }
                        }
                        .padding(.horizontal, EvenfoldTheme.cardPadding)
                        .padding(.vertical, 14)
                    }
                    .buttonStyle(.evenfoldRow)
                    .accessibilityAddTraits(savedTake == take ? .isSelected : [])
                }
            }

            Text("Just for you. Saved on this device only.")
                .font(EvenfoldTheme.Fonts.note)
                .foregroundStyle(EvenfoldTheme.textTertiary)
                .padding(.horizontal, EvenfoldTheme.cardPadding)
        }
    }
}

extension FoldBody where Accessory == EmptyView {
    /// A Fold with nothing extra under the slidable fold.
    init(story: FoldStory, showsDeepDive: Bool = true) {
        self.init(story: story, showsDeepDive: showsDeepDive) { EmptyView() }
    }
}

/// A preview of one kind of Fold, with temporary storage so nothing is saved.
@MainActor private func foldBodyPreview(_ story: FoldStory) -> some View {
    ScrollView {
        FoldBody(story: story)
            .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
    .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self], inMemory: true)
}

/// The sample story with outlets from both sides (left, centre and right).
@MainActor private func bothSidesSample() -> FoldStory {
    var story = FoldStory.samples[0]
    story.sources = [
        Source(name: "Daily Mail", url: URL(string: "https://www.dailymail.co.uk/a")!, title: "Families face £3,000 bill as boiler ban looms"),
        Source(name: "The Guardian", url: URL(string: "https://www.theguardian.com/b")!, title: "Heat pump plan is a long-overdue step towards net zero"),
        Source(name: "BBC News", url: URL(string: "https://www.bbc.co.uk/news/c")!, title: "Gas boilers to be phased out in public buildings by 2030"),
    ]
    return story
}

#Preview("Fold · both sides") {
    foldBodyPreview(bothSidesSample())
}

#Preview("Fold · not both sides") {
    foldBodyPreview(FoldStory.samples[0])
}

/// The sample story covered by only one outlet.
@MainActor private func oneOutletSample() -> FoldStory {
    var story = FoldStory.samples[0]
    story.sources = [story.sources[0]]
    return story
}

/// A "Fold anything" Fold of the person's own text, with no matching news found.
@MainActor private func yourTextSample() -> FoldStory {
    var story = FoldStory.samples[0]
    story.sources = []
    story.isFromUserText = true
    return story
}

#Preview("Fold · one outlet") {
    foldBodyPreview(oneOutletSample())
}

#Preview("Fold anything · no sources found") {
    foldBodyPreview(yourTextSample())
}
