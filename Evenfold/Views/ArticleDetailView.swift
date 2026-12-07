import SwiftUI
import SwiftData

/// The Fold page for one story, in layers so it can be skimmed first and read deeper after:
/// 1. the meta line (with a reading-time estimate), 2. the headline, 3. "In short" (one sentence),
/// then the Fold: 4. the facts everyone agrees on, 5. the slidable fold (both sides), 6. the sources,
/// then the extras ("Explain Simply", "How Europe sees it"…) and a button to read the full story.
/// The "Aa" button changes the text size, font and spacing of all Fold text (see `ReadingSettings`).
struct ArticleDetailView: View {
    let article: Article
    /// True when the page was opened with "Unfold" (e.g. the Daily Fold card): start folding straight away.
    var startsUnfolding = false
    /// A Fold saved earlier (opened from the Saved tab), shown straight away.
    var savedStory: FoldStory? = nil
    /// What comes after this Fold on Today, for the card at the end.
    /// `nil` when the page is opened on its own (from Saved, Search or Topics): no card then.
    var upNext: UpNext? = nil
    /// Called to move to the next Fold (from the card, or by pulling up past the end).
    var onNext: () -> Void = {}

    /// The card at the end of the Fold.
    enum UpNext: Equatable {
        /// There's another story: its headline.
        case story(headline: String)
        /// This was the last story of the day.
        case caughtUp
    }

    /// True once pulling up past the end has asked for the next Fold, so it only asks once.
    @State private var hasRequestedNext = false

    /// True while the full article is open in Safari.
    @State private var showFullArticle = false
    /// True while the "Explain Simply" sheet is open.
    @State private var showExplainer = false
    /// True while the "Aa" reading settings sheet is open.
    @State private var showReadingSettings = false
    /// Text size, font and spacing from the "Aa" sheet, applied to "In short".
    private var reading = ReadingSettings()
    /// The longer, plain-words summary written by Apple Intelligence (shown in "Explain Simply").
    @State private var summaryModel = ArticleSummaryViewModel()
    /// The story's Fold, made when the person taps Unfold.
    @State private var foldModel = ArticleFoldViewModel()
    /// The country picked on Today, used if the article doesn't say where it's from.
    @AppStorage("selectedCountryCode") private var selectedCountryCode = Country.defaultCountry.code
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The finished Fold, once there is one.
    private var foldedStory: FoldStory? {
        if case .folded(let story) = foldModel.state { story } else { nil }
    }

    /// A centrist outlet's headline, looked up when the page was opened without one
    /// (e.g. from Search), so a left-side or right-side outlet's headline is never the main one.
    @State private var lookedUpTitle: String?

    /// The main headline: the Fold's neutral headline (also while it's being written),
    /// otherwise a centrist outlet's headline. `nil` if there's neither yet.
    private var shownHeadline: String? {
        if let story = foldedStory { return story.headline }
        if case .streaming(let preview) = foldModel.state, let headline = preview.headline { return headline }
        if let title = article.neutralTitle ?? lookedUpTitle { return title }
        // The outlet itself is centre or unknown: its own headline is fine.
        let group = RSSFeeds.lean(of: article.sourceName).group
        return group == .centre || group == .unknown ? article.title : nil
    }

    /// e.g. "POLITICS · SPAIN · 2H AGO · 2 MIN READ"
    private var metaLine: String {
        let category = foldedStory?.category ?? article.category
        let country = (article.country ?? foldedStory?.country)?.name
        let time = (foldedStory?.publishedAt ?? article.publishedAt)?.timeAgo
        return [category, country, time, readingTime]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    /// "In short": the Fold's one-sentence summary, or the article's own description until it's folded.
    private var inShort: String? {
        foldedStory?.inShort ?? article.summary
    }

    /// e.g. "2 min read": every word on the page at 200 words a minute (at least 1 minute).
    private var readingTime: String {
        var texts = [shownHeadline ?? "", inShort ?? ""]
        if let story = foldedStory {
            texts += story.facts
            texts += [story.leftSide.summary, story.rightSide.summary]
        }
        let words = texts.joined(separator: " ").split(whereSeparator: \.isWhitespace).count
        let minutes = max(1, Int((Double(words) / 200).rounded(.up)))
        return String(localized: "\(minutes) min read")
    }

    var body: some View {
        // The page always opens at the top, just below the toolbar, so the headline is fully visible.
        // (It used to scroll down to the Fold by itself, which pushed the headline under the buttons.)
        ScrollView {
            // Each layer has 32 pt of space around it, so each part feels separate.
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapSection) {
                // 1–3: meta, headline and "In short" come first, so they're visible without scrolling.
                header

                // The story's photo, under the summary (so it never pushes the text down).
                if article.imageURL != nil {
                    NewsImage(url: article.imageURL)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .clipShape(EvenfoldTheme.cardShape)
                }

                // 4–6: the facts, both sides and the sources (then the extras).
                foldSection

                readFullArticleButton

                Text("Summarised on-device by Apple Intelligence · Check sources")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textTertiary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)

                // "Next Fold" (or "You're all caught up") at the very end.
                if let upNext {
                    nextCard(upNext)
                }
            }
            // No wider than 600 pt, centred (comfortable line lengths on iPad and in landscape).
            .frame(maxWidth: EvenfoldTheme.readingWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, EvenfoldTheme.screenPadding)
            .padding(.bottom, EvenfoldTheme.gapHuge)
        }
        // Always open at the top, even while the Fold streams in and the page grows.
        .defaultScrollAnchor(.top)
        // Counts as read after 3 seconds here, or on reaching the end of the Fold.
        .marksStoryAsRead(article.id, hasFold: isFolded)
        .evenfoldScreen()
        // Pulling up more than 90 pt past the end moves to the next Fold.
        // (It measures how far the visible area goes past the bottom of the content.)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            let bottom = max(geometry.contentSize.height, geometry.containerSize.height)
            return geometry.visibleRect.maxY - bottom > 90
        } action: { _, isPulledPastEnd in
            guard isPulledPastEnd, !hasRequestedNext, case .story = upNext else { return }
            hasRequestedNext = true
            onNext()
        }
        .navigationBarTitleDisplayMode(.inline)
        // Hide the tab bar while reading.
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            // Reading settings, Save and Share, grouped together on the right.
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Text Settings", systemImage: "textformat.size") {
                    showReadingSettings = true
                }
                .accessibilityHint("Changes the text size, font and spacing")
                SaveButton(article: article, story: foldedStory)
                ShareLink(item: article.articleURL, subject: Text(article.title)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
        }
        .fullScreenCover(isPresented: $showFullArticle) {
            SafariView(url: article.articleURL)
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showReadingSettings) {
            ReadingSettingsSheet()
                .evenfoldSheet()
        }
        .sheet(isPresented: $showExplainer) {
            ExplainSimplySheet(article: article, story: foldedStory, summaryModel: summaryModel)
                .evenfoldSheet()
        }
        // Opened from Saved: show the saved Fold. Opened with "Unfold": start the Fold and scroll to it.
        .task {
            if let savedStory {
                // Made with the current fact rules (or Apple Intelligence can't make a new one): show it.
                // A Fold saved with the old rules is made again once instead.
                let isCurrent = savedStory.isFromUserText || savedStory.factsVersion == FoldStory.currentFactsVersion
                if isCurrent || foldModel.unavailableReason != nil {
                    foldModel.showSaved(savedStory)
                } else {
                    startUnfolding()
                }
                return
            }
            // With the server, looking up the Fold costs nothing, so it's always done straight away:
            // the page shows the Fold, or "Folding soon" (never an Unfold button for a server story).
            guard startsUnfolding || ServerFolds.shared.isUsable,
                  foldModel.state == .notFolded, foldModel.unavailableReason == nil else { return }
            startUnfolding()
        }
        // The on-device plain-words summary is only the backup for when the server can't be reached
        // (server Folds bring their own simple version). Started as the page opens, so it's quick.
        .task {
            guard !ServerFolds.shared.isUsable else { return }
            await summaryModel.load(for: article)
        }
        // A left-side or right-side outlet's story opened without a centrist headline:
        // look for a centre (or unknown-lean) outlet covering the same story.
        .task {
            guard article.neutralTitle == nil, shownHeadline == nil else { return }
            let candidates = (try? await CombinedNewsService().coverageCandidates(for: "", in: article.country ?? .defaultCountry)) ?? []
            let coverage = await StoryGrouper.sameStory(as: article, in: candidates)
            lookedUpTitle = DailyFoldPicker.centristTitle(of: article, coverage: [article] + coverage)
        }
    }

    // MARK: - Next Fold

    /// A full-width card: "Next Fold" with the next headline (tap to go there),
    /// or "You're all caught up" on the last story of the day.
    @ViewBuilder
    private func nextCard(_ upNext: UpNext) -> some View {
        switch upNext {
        case .story(let headline):
            VStack(spacing: EvenfoldTheme.gapSmall) {
                Button {
                    onNext()
                } label: {
                    HStack(spacing: EvenfoldTheme.gapMedium) {
                        VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
                            Text("Next Fold")
                                .font(EvenfoldTheme.Fonts.meta)
                                .foregroundStyle(EvenfoldTheme.textSecondary)
                            Text(headline)
                                .font(EvenfoldTheme.Fonts.rowTitle)
                                .foregroundStyle(EvenfoldTheme.textPrimary)
                                .multilineTextAlignment(.leading)
                                .lineLimit(3)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.down")
                            .font(EvenfoldTheme.Fonts.rowTitle)
                            .foregroundStyle(EvenfoldTheme.textPrimary)
                            .accessibilityHidden(true)
                    }
                    .evenfoldCard()
                }
                .buttonStyle(.evenfoldCard)
                .accessibilityHint("Opens the next Fold")

                Text("Or pull up to keep reading")
                    .font(EvenfoldTheme.Fonts.note)
                    .foregroundStyle(EvenfoldTheme.textTertiary)
            }

        case .caughtUp:
            HStack(spacing: EvenfoldTheme.gapMedium) {
                Image(systemName: "checkmark.circle")
                    .font(.title2)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
                    Text("You're all caught up")
                        .font(EvenfoldTheme.Fonts.rowTitle)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                    Text("That's every Fold for today.")
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .evenfoldCard()
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Header

    /// 1. The meta line, 2. the headline, 3. "In short".
    private var header: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
            // The meta line sits right above the headline it describes.
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                Text(verbatim: metaLine)
                    .textCase(.uppercase)
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)

                if let headline = shownHeadline {
                    Text(headline)
                        .font(EvenfoldTheme.Fonts.detailTitle)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                        .accessibilityAddTraits(.isHeader)
                } else {
                    // Only left-side or right-side outlets cover it: no headline until it's folded.
                    Text("The neutral headline appears when this story is folded.")
                        .font(EvenfoldTheme.Fonts.body)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // "In short": one sentence, in the reading settings (title 3 by default).
            if let inShort {
                // Hard terms (e.g. "coalition") are underlined; tapping one shows its meaning.
                TermText(text: inShort, terms: foldedStory?.hardTerms ?? [])
                    .readingStyle(.lead, reading)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .accessibilityLabel("In short: \(inShort)")
            }

            // "Why it matters": one sentence from the server's Fold, under "In short". Hidden if there isn't one.
            if let why = foldedStory?.whyItMatters?.trimmingCharacters(in: .whitespacesAndNewlines), !why.isEmpty {
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
                    Text("Why it matters")
                        .evenfoldSectionLabel()
                    TermText(text: why, terms: foldedStory?.hardTerms ?? [])
                        .font(EvenfoldTheme.Fonts.body)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            }
        }
        .padding(.top, EvenfoldTheme.gapSmall)
    }

    // MARK: - The Fold

    /// The server's Fold for this article (even before the page shows it, or after Today's last download
    /// failed), else the article as a simple story (headline, summary as its one fact, no sides yet).
    private var articleStory: FoldStory {
        ServerFolds.shared.story(for: article) ?? FoldStory(standInFor: article, country: Country.with(code: selectedCountryCode))
    }

    /// True once the finished Fold (with its own Sources) is showing.
    private var isFolded: Bool {
        if case .folded = foldModel.state { return true }
        return false
    }

    /// An Unfold button first, then the Fold streaming in, then the finished Fold.
    private var foldSection: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSection) {
            switch foldModel.state {
            case .notFolded:
                unfoldButton

            case .folding:
                FoldingPlaceholder()

            case .streaming(let preview):
                // The Fold appearing as Apple Intelligence writes it.
                FoldPreviewCard(article: article, preview: preview)

            case .folded(let story):
                // "Explain Simply" sits right under "How Europe sees it".
                FoldBody(story: story) {
                    explainButton
                }

            case .failed(let message):
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
                    Label(message, systemImage: "info.circle")
                        .font(EvenfoldTheme.Fonts.meta)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    #if DEBUG
                    // The exact technical reason, for testing only (never in App Store builds).
                    if let detail = foldModel.debugError {
                        Text(verbatim: "DEBUG: \(detail)")
                            .font(EvenfoldTheme.Fonts.note)
                            .foregroundStyle(EvenfoldTheme.textTertiary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    #endif

                    // Only offered when another try could work (not for single-outlet stories).
                    if foldModel.canRetry {
                        Button("Try Again") {
                            startUnfolding()
                        }
                        .buttonStyle(.glass)
                    }
                }
            }

            // Until the Fold is ready, "How Europe sees it" works from the article itself,
            // and Sources lists this story's own article.
            // (The finished Fold shows both itself, with every outlet's article in Sources.)
            if !isFolded {
                // "Explain Simply" right under "How Europe sees it", as a pair (only where it was offered before).
                VStack(spacing: 10) {
                    HowEuropeButton(story: articleStory)
                    if showsExplainBeforeFold {
                        explainButton
                    }
                }
                SourcesSection(sources: [Source(name: article.sourceName, url: article.articleURL, title: article.title)])
            }
        }
        // Smoothly swap the button for the Fold as it arrives.
        .animation(EvenfoldTheme.Motion.animation(EvenfoldTheme.Motion.standard, reduceMotion: reduceMotion), value: foldModel.state)
    }

    /// The white "Unfold This Story" button, with a line saying what it does.
    /// If Apple Intelligence isn't available, explains why instead.
    @ViewBuilder
    private var unfoldButton: some View {
        if let reason = foldModel.unavailableReason {
            Label(reason, systemImage: "info.circle")
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: EvenfoldTheme.gapSmall) {
                Button {
                    startUnfolding()
                } label: {
                    Label("Unfold This Story", systemImage: "rectangle.split.2x1")
                }
                .buttonStyle(.evenfoldPrimary)

                Text("See the facts every outlet agrees on, and how each side tells it.")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Full-width glass "Explain Simply" button. Opens the plain-words summary.
    private var explainButton: some View {
        Button {
            showExplainer = true
        } label: {
            Label("Explain Simply", systemImage: "sparkles")
                .font(EvenfoldTheme.Fonts.button)
                // The same size as "How Europe sees it" above it, so they look like a pair.
                .frame(maxWidth: .infinity, minHeight: pairButtonHeight)
        }
        .buttonStyle(.glass)
    }

    /// The height of "How Europe sees it" and "Explain Simply", growing with the text size.
    @ScaledMetric(relativeTo: .headline) private var pairButtonHeight: CGFloat = 52

    /// Before the Fold is ready, "Explain Simply" is offered next to the Unfold button
    /// or after an error, just as before (not while the Fold is being written).
    private var showsExplainBeforeFold: Bool {
        switch foldModel.state {
        case .notFolded, .failed: true
        case .folding, .streaming, .folded: false
        }
    }

    /// Starts making the Fold, in the article's own country.
    private func startUnfolding() {
        let country = article.country ?? Country.with(code: selectedCountryCode)
        Task {
            await foldModel.unfold(article, in: country)
        }
    }

    // MARK: - Read on the website

    /// Opens the full story on the website, with the site's name underneath.
    private var readFullArticleButton: some View {
        VStack(spacing: EvenfoldTheme.gapSmall) {
            Button {
                showFullArticle = true
            } label: {
                Label("Read Full Article", systemImage: "safari")
                    .font(EvenfoldTheme.Fonts.button)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.glass)

            // Shows which website the story comes from, e.g. "bbc.co.uk".
            if let host = article.articleURL.host() {
                Text("Opens \(host.replacing("www.", with: ""))")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textTertiary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Explain Simply

/// The story in plain words, written on-device by Apple Intelligence.
/// "Explain Simply". For a server Fold: its simple version (In short, facts and sides rewritten for a
/// 15-year-old). If it hasn't been made yet, the sheet asks the server to make it (a few seconds),
/// shows "Preparing simple version…" meanwhile, and shows it as soon as it arrives. Otherwise (offline,
/// or a Fold made on this iPhone): the on-device plain-words summary, as before.
private struct ExplainSimplySheet: View {
    let article: Article
    let story: FoldStory?
    let summaryModel: ArticleSummaryViewModel
    @Environment(\.dismiss) private var dismiss
    /// The simple version the server just made (when the Fold didn't have one yet).
    @State private var made: SimpleFold?
    /// True if the server couldn't make it right now (e.g. busy).
    @State private var couldNotMake = false

    private var simple: SimpleFold? { made ?? story?.simple }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
                    if let simple {
                        SimpleFoldText(simple: simple)
                        Text("Written simply by Evenfold's AI · Check sources")
                            .font(EvenfoldTheme.Fonts.note)
                            .foregroundStyle(EvenfoldTheme.textTertiary)
                    } else if couldNotMake {
                        Label("Couldn't prepare a simple version right now. Please try again later.", systemImage: "info.circle")
                            .font(EvenfoldTheme.Fonts.meta)
                            .foregroundStyle(EvenfoldTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let story, story.isFromServer, ServerFolds.shared.isUsable {
                        HStack(spacing: EvenfoldTheme.gapSmall) {
                            ProgressView()
                            Text("Preparing simple version…")
                                .font(EvenfoldTheme.Fonts.meta)
                                .foregroundStyle(EvenfoldTheme.textSecondary)
                        }
                    } else {
                        onDeviceSummary
                    }
                }
                .evenfoldCard()
                .padding(EvenfoldTheme.screenPadding)
            }
            .evenfoldScreen()
            .navigationTitle("Explain Simply")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") {
                        dismiss()
                    }
                }
            }
            // No simple version yet: ask the server to make it (it's then saved for everyone).
            .task {
                guard let story, story.isFromServer, story.simple == nil, ServerFolds.shared.isUsable else { return }
                if let simple = await ServerFolds.shared.simpleVersion(foldID: story.id) {
                    withAnimation(EvenfoldTheme.Motion.standard) { made = simple }
                } else {
                    couldNotMake = true
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// The on-device plain-words summary (the backup when the server can't be reached).
    @ViewBuilder
    private var onDeviceSummary: some View {
                    switch summaryModel.state {
                    case .ready(let text):
                        Text(text)
                            .font(EvenfoldTheme.Fonts.body)
                            .foregroundStyle(EvenfoldTheme.textPrimary)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("Summarised on-device by Apple Intelligence · Check sources")
                            .font(EvenfoldTheme.Fonts.note)
                            .foregroundStyle(EvenfoldTheme.textTertiary)

                    case .loading:
                        HStack(spacing: EvenfoldTheme.gapSmall) {
                            ProgressView()
                            Text("Writing it in plain words…")
                                .font(EvenfoldTheme.Fonts.meta)
                                .foregroundStyle(EvenfoldTheme.textSecondary)
                        }

                    case .failed(let message):
                        Label(message, systemImage: "info.circle")
                            .font(EvenfoldTheme.Fonts.meta)
                            .foregroundStyle(EvenfoldTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)

                    case .none:
                        Text(article.summary ?? String(localized: "No summary is available for this story yet."))
                            .font(EvenfoldTheme.Fonts.body)
                            .foregroundStyle(EvenfoldTheme.textSecondary)
                    }
    }
}

/// A server Fold's simple version: In short, then the facts, then Side A and Side B (if it has sides).
private struct SimpleFoldText: View {
    let simple: SimpleFold

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
            Text(simple.inShort)
                .font(EvenfoldTheme.Fonts.body)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)

            if !simple.facts.isEmpty {
                VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                    Text("The facts")
                        .evenfoldSectionLabel()
                    ForEach(simple.facts, id: \.self) { fact in
                        HStack(alignment: .firstTextBaseline, spacing: EvenfoldTheme.gapSmall) {
                            Text(verbatim: "–")
                                .foregroundStyle(EvenfoldTheme.textTertiary)
                            Text(fact)
                                .foregroundStyle(EvenfoldTheme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(EvenfoldTheme.Fonts.body)
                    }
                }
            }

            ForEach([("● SIDE A", simple.sideA), ("○ SIDE B", simple.sideB)], id: \.0) { title, side in
                if let side {
                    VStack(alignment: .leading, spacing: EvenfoldTheme.gapTiny) {
                        Text(verbatim: "\(title) · \(side.label)")
                            .evenfoldSectionLabel()
                        Text(side.summary)
                            .font(EvenfoldTheme.Fonts.body)
                            .foregroundStyle(EvenfoldTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// A sample story with hard terms (underlined) and article titles on its sources, for previews.
@MainActor private func termsSampleStory() -> FoldStory {
    var story = FoldStory.samples[0]
    story.sources = story.sources.enumerated().map { index, source in
        Source(name: source.name, url: source.url, title: [
            "Cabinet backs 2030 deadline to replace gas boilers in schools and hospitals",
            "Germany's boiler plan: what changes for public buildings",
            "Councils warn €6 billion may not cover the cost of the switch",
            "Installers short as heat pump deadline looms",
        ][index % 4])
    }
    return story
}

#Preview("Fold detail · terms and Next Fold") {
    NavigationStack {
        ArticleDetailView(
            article: Article(
                id: "terms",
                title: FoldStory.samples[0].headline,
                summary: nil,
                sourceName: "Der Spiegel",
                publishedAt: .now.addingTimeInterval(-2 * 3_600),
                imageURL: nil,
                articleURL: URL(string: "https://www.spiegel.de")!,
                countryCode: "de",
                category: "Energy"
            ),
            savedStory: termsSampleStory(),
            upNext: .story(headline: FoldStory.samples[1].headline)
        )
    }
    .preferredColorScheme(.dark)
    .tint(EvenfoldTheme.textPrimary)
    .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}

#Preview("Fold detail · all caught up") {
    NavigationStack {
        ArticleDetailView(
            article: Article(
                id: "last",
                title: FoldStory.samples[1].headline,
                summary: nil,
                sourceName: "Le Monde",
                publishedAt: .now.addingTimeInterval(-3 * 3_600),
                imageURL: nil,
                articleURL: URL(string: "https://www.lemonde.fr")!,
                countryCode: "fr",
                category: "Politics"
            ),
            savedStory: FoldStory.samples[1],
            upNext: .caughtUp
        )
    }
    .preferredColorScheme(.dark)
    .tint(EvenfoldTheme.textPrimary)
    .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}

#Preview("Fold detail · short story") {
    NavigationStack {
        ArticleDetailView(
            article: Article(
                id: "short",
                title: FoldStory.samples[0].headline,
                summary: "The cabinet approved the plan on Tuesday.",
                sourceName: "Der Spiegel",
                publishedAt: .now.addingTimeInterval(-2 * 3_600),
                imageURL: nil,
                articleURL: URL(string: "https://www.spiegel.de")!,
                countryCode: "de",
                category: "Energy"
            ),
            savedStory: FoldStory.samples[0]
        )
    }
    .preferredColorScheme(.dark)
    .tint(EvenfoldTheme.textPrimary)
    .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}

#Preview("Fold detail · long story") {
    let base = FoldStory.samples[1]
    var long = FoldStory(
        id: "long-story",
        headline: "French parliament passes revised pension bill by narrow margin after weeks of protests and a late-night vote",
        country: base.country,
        category: "Politics",
        publishedAt: .now.addingTimeInterval(-5 * 3_600),
        facts: [
            "The National Assembly approved the revised bill by 289 votes to 274 shortly after midnight on Thursday.",
            "The bill raises the minimum retirement age in steps over the next eight years, starting in 2027.",
            "Unions organised eleven days of nationwide strikes and marches against the plan since September.",
            "The government made late changes for people who started work young and for some physically demanding jobs.",
        ],
        leftSide: FoldSide(
            label: "Focus on workers",
            summary: "These outlets centre the human cost of the reform: people in physically demanding jobs who will have to work longer, and unions who say the late changes do not go far enough. They describe the narrow vote as a sign that the government lacks a real majority.",
            sourceNames: ["Le Monde", "Libération"]
        ),
        rightSide: FoldSide(
            label: "Focus on the budget",
            summary: "These outlets focus on the pension system's deficit and argue the reform was needed to keep it funded. They describe the strikes as disruptive and highlight the concessions the government made to win the vote.",
            sourceNames: ["Le Figaro", "Les Échos"]
        ),
        sources: base.sources
    )
    long.inShort = "France's parliament narrowly passed a bill raising the retirement age in steps, after weeks of strikes."
    return NavigationStack {
        ArticleDetailView(
            article: Article(
                id: "long",
                title: long.headline,
                summary: nil,
                sourceName: "Le Monde",
                publishedAt: long.publishedAt,
                imageURL: URL(string: "https://picsum.photos/800/450"),
                articleURL: URL(string: "https://www.lemonde.fr")!,
                countryCode: "fr",
                category: "Politics"
            ),
            savedStory: long
        )
    }
    .preferredColorScheme(.dark)
    .tint(EvenfoldTheme.textPrimary)
    .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}

#Preview("Fold detail · dark") {
    NavigationStack {
        ArticleDetailView(article: Article(
            id: "1",
            title: "European leaders meet to discuss new climate targets for 2030",
            summary: "Leaders from across Europe gathered in Brussels on Thursday to agree a new set of climate goals.",
            sourceName: "BBC News",
            publishedAt: .now.addingTimeInterval(-7_200),
            imageURL: URL(string: "https://picsum.photos/800/450"),
            articleURL: URL(string: "https://www.bbc.co.uk")!,
            category: "Politics"
        ))
    }
    .preferredColorScheme(.dark)
    .tint(EvenfoldTheme.textPrimary)
    .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}

#Preview("Fold detail · light") {
    NavigationStack {
        ArticleDetailView(article: Article(
            id: "1",
            title: "European leaders meet to discuss new climate targets for 2030",
            summary: "Leaders from across Europe gathered in Brussels on Thursday to agree a new set of climate goals.",
            sourceName: "BBC News",
            publishedAt: .now.addingTimeInterval(-7_200),
            imageURL: URL(string: "https://picsum.photos/800/450"),
            articleURL: URL(string: "https://www.bbc.co.uk")!,
            category: "Politics"
        ))
    }
    .preferredColorScheme(.light)
    .tint(EvenfoldTheme.textPrimary)
    .modelContainer(for: [FoldReading.self, SavedFold.self, Bookmark.self, StoryThread.self], inMemory: true)
}
