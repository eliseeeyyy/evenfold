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
/// `accessory` is shown after the sources (e.g. the "Explain Simply" button).
struct FoldBody<Accessory: View>: View {
    let story: FoldStory
    /// Show the "Deep dive · 5 updates" capsule when this story is part of a Deep dive
    /// (off inside the Deep dive itself).
    var showsDeepDive = true
    @ViewBuilder let accessory: Accessory

    /// Where the slidable fold rests: leaning into Side A, Side B, or showing both.
    @State private var foldPosition: FoldPosition = .both
    /// The source chosen with "About this outlet". Setting it opens the source info sheet.
    @State private var infoSource: Source?
    /// The article the person tapped in Sources. Setting it opens it in Safari.
    @State private var openArticle: Source?
    /// Whether Sources is open, remembered between Folds and launches. Closed at first.
    @AppStorage("foldSourcesExpanded") private var sourcesExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Text size, font and spacing from the "Aa" sheet, applied to the facts.
    private var reading = ReadingSettings()
    /// True while "How Europe sees it" is open.
    @State private var showsEurope = false
    /// Other countries whose outlets cover this story (or its wider topic),
    /// from a quick free check of their feeds. `nil` while the check is running.
    @State private var europeCheck: EuropeQuickCheck?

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

                // Only shown when there are real outlets to open.
                if !story.sources.isEmpty {
                    sourcesSection
                }
            } else {
                // No outlets from both the left and the right side: no made-up Side A and Side B,
                // just how each outlet covered it.
                outletsSection
            }

            accessory

            howEuropeButton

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
        // "About this outlet" shows facts about the outlet.
        .sheet(item: $infoSource) { source in
            SourceInfoSheet(source: source)
                .evenfoldSheet()
        }
        // Tapping a source opens its article in Safari (in Reader mode when possible).
        .fullScreenCover(item: $openArticle) { source in
            SafariView(url: source.url)
                .ignoresSafeArea()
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

    // MARK: - How Europe sees it

    /// Full-width glass button with a globe. Opens "How Europe sees it".
    /// Underneath the title it says how many other countries cover the story,
    /// from a quick free check that runs as soon as the Fold appears.
    private var howEuropeButton: some View {
        Button {
            showsEurope = true
        } label: {
            VStack(spacing: 2) {
                Label("How Europe sees it", systemImage: "globe.europe.africa")
                    .font(EvenfoldTheme.Fonts.button)
                Text(europeStatus)
                    .font(EvenfoldTheme.Fonts.note)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, EvenfoldTheme.gapTiny)
        }
        .buttonStyle(.glass)
        // Greyed out when no other country has covered the story, so it never opens an empty screen.
        .disabled(europeCheck?.countries.isEmpty == true)
        .accessibilityHint("Shows how outlets in other European countries frame this story")
        .animation(EvenfoldTheme.Motion.standard, value: europeCheck)
        .task(id: story.id) {
            europeCheck = await EuropeCoverageFinder().quickCheck(for: story)
        }
        .sheet(isPresented: $showsEurope) {
            HowEuropeSeesItView(story: story)
                .evenfoldSheet()
        }
    }

    /// e.g. "Checking European outlets…", "Covered in 3 countries", "Wider topic in 4 countries"
    /// or "Not covered elsewhere in Europe yet".
    private var europeStatus: String {
        guard let europeCheck else {
            return String(localized: "Checking European outlets…")
        }
        let count = europeCheck.countries.count
        if count == 0 {
            return String(localized: "Not covered elsewhere in Europe yet")
        }
        if europeCheck.isWiderTopic {
            return String(AttributedString(localized: "Wider topic in ^[\(count) country](inflect: true)").characters)
        }
        return String(AttributedString(localized: "Covered in ^[\(count) country](inflect: true)").characters)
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

    /// Collapsed: one row with the outlet names, "4 sources" and a chevron.
    /// Expanded: one row per article (the outlet's name, the article's headline and an arrow).
    /// Tapping an article row opens it in Safari; press and hold for facts about the outlet.
    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            GroupLabel("Sources")

            CardGroup {
                sourcesToggle

                if sourcesExpanded {
                    ForEach(story.sources) { source in
                        sourceRow(source)
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    /// The row that opens and closes Sources. Shows the outlet names only while closed.
    private var sourcesToggle: some View {
        // Each outlet once, in the order they appear.
        var seenOutlets = Set<String>()
        let outletNames = story.sources.map(\.name).filter { seenOutlets.insert($0).inserted }

        return Button {
            withAnimation(EvenfoldTheme.Motion.animation(EvenfoldTheme.Motion.standard, reduceMotion: reduceMotion)) {
                sourcesExpanded.toggle()
            }
        } label: {
            HStack(spacing: EvenfoldTheme.gapMedium) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("^[\(story.sources.count) source](inflect: true)")
                        .font(EvenfoldTheme.Fonts.rowTitle)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                    if !sourcesExpanded {
                        Text(verbatim: outletNames.joined(separator: ", "))
                            .font(EvenfoldTheme.Fonts.meta)
                            .foregroundStyle(EvenfoldTheme.textSecondary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .transition(.opacity)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                    .foregroundStyle(EvenfoldTheme.textTertiary)
                    .rotationEffect(.degrees(sourcesExpanded ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, EvenfoldTheme.cardPadding)
            .padding(.vertical, 14)
            .contentShape(.rect)
        }
        .buttonStyle(.evenfoldRow)
        .accessibilityValue(sourcesExpanded ? Text("Expanded") : Text(verbatim: outletNames.joined(separator: ", ")))
        .accessibilityHint(sourcesExpanded ? "Hides the sources" : "Shows each source's headline")
    }

    /// When the story isn't covered from both sides: one line per outlet with its headline
    /// (how that outlet covered it), and a small note saying why there's no Side A / Side B.
    private var outletsSection: some View {
        // One line per outlet, even if it has two articles about the story.
        var seenOutlets = Set<String>()
        let oneEach = story.sources.filter { seenOutlets.insert($0.name).inserted }

        return VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            GroupLabel("How outlets covered it")

            CardGroup {
                ForEach(oneEach) { source in
                    sourceRow(source)
                }
            }

            Text("Not enough coverage from different sides yet.")
                .font(EvenfoldTheme.Fonts.note)
                .foregroundStyle(EvenfoldTheme.textTertiary)
                .padding(.horizontal, EvenfoldTheme.cardPadding)
        }
    }

    /// One outlet's article: its name, the article's headline and an arrow.
    /// Tapping opens the article in Safari; press and hold for facts about the outlet.
    private func sourceRow(_ source: Source) -> some View {
        Button {
            openArticle = source
        } label: {
            HStack(spacing: EvenfoldTheme.gapMedium) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: EvenfoldTheme.gapSmall) {
                        Text(source.name)
                            .font(EvenfoldTheme.Fonts.rowTitle)
                            .foregroundStyle(EvenfoldTheme.textPrimary)
                        // ● left, ◐ centre, ○ right; only if the outlet has an independent rating.
                        LeanSideDot(sourceName: source.name)
                    }
                    // The article's headline, or its website when the headline isn't known.
                    Text(source.title ?? source.url.host()?.replacing("www.", with: "") ?? "")
                        .font(.subheadline)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                    .foregroundStyle(EvenfoldTheme.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, EvenfoldTheme.cardPadding)
            .padding(.vertical, 14)
        }
        .buttonStyle(.evenfoldRow)
        .accessibilityHint("Opens the article")
        .contextMenu {
            Button("About \(source.name)", systemImage: "info.circle") {
                infoSource = source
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

#Preview("FoldBody") {
    ScrollView {
        FoldBody(story: FoldStory.samples[0])
            .padding(EvenfoldTheme.screenPadding)
    }
    .evenfoldScreen()
    // Temporary storage just for the preview, so nothing is saved.
    .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self], inMemory: true)
}
