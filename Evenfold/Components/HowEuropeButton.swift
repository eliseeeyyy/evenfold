import SwiftUI

/// The full-width glass "How Europe sees it" button (with a globe and a Plus badge), shown on every Fold.
/// Under the title it says how many other countries cover the story: for a server Fold, from the
/// server's view (no checking needed); otherwise (offline) from a quick free check of the RSS feeds.
/// Evenfold+ opens "How Europe sees it"; everyone else sees the Evenfold+ sheet.
struct HowEuropeButton: View {
    let story: FoldStory

    /// True while "How Europe sees it" is open.
    @State private var showsEurope = false
    /// True while the Evenfold+ sheet is open (for people without Evenfold+).
    @State private var showsPlus = false
    /// Other countries whose outlets cover this story (or its wider topic). `nil` while checking.
    @State private var europeCheck: EuropeQuickCheck?
    /// The same height as "Explain Simply" under it, growing with the text size.
    @ScaledMetric(relativeTo: .headline) private var buttonHeight: CGFloat = 52

    var body: some View {
        Button {
            if EntitlementManager.shared.isPlus {
                showsEurope = true
            } else {
                showsPlus = true
            }
        } label: {
            VStack(spacing: 2) {
                HStack(spacing: EvenfoldTheme.gapSmall) {
                    Label("How Europe sees it", systemImage: "globe.europe.africa")
                        .font(EvenfoldTheme.Fonts.button)
                    PlusBadge()
                }
                Text(europeStatus)
                    .font(EvenfoldTheme.Fonts.note)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, minHeight: buttonHeight)
        }
        .buttonStyle(.glass)
        .accessibilityHint("Shows how outlets in other European countries frame this story")
        .animation(EvenfoldTheme.Motion.standard, value: europeCheck)
        .task(id: story.id) {
            // Server Folds already know their countries.
            guard !usesServer else { return }
            // Wait until the page has settled (e.g. after sliding to the next story), so the
            // check never competes with the animation. Leaving the page before then skips it.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            europeCheck = await EuropeCoverageFinder().quickCheck(for: story)
        }
        .sheet(isPresented: $showsEurope) {
            HowEuropeSeesItView(story: story)
                .evenfoldSheet()
        }
        .sheet(isPresented: $showsPlus) {
            PlusSheet(feature: "See how English-language outlets in each European country frame this story.")
        }
    }

    /// True for a server Fold while the server can be reached: its view comes from the server.
    private var usesServer: Bool {
        story.isFromServer && ServerFolds.shared.isUsable
    }

    /// e.g. "Checking European outlets…", "Covered in 3 countries", "Wider topic in 4 countries"
    /// or "Not covered elsewhere in Europe yet".
    private var europeStatus: String {
        if usesServer {
            let count = story.europeCountries ?? 0
            if count > 0 {
                return String(AttributedString(localized: "Covered in ^[\(count) country](inflect: true)").characters)
            }
            guard story.isInternational == true else {
                return String(localized: "Mostly a \(story.country.name) story")
            }
            // Not looked for yet: it's made the first time someone opens it.
            return story.europeChecked == true
                ? String(localized: "Not covered elsewhere yet")
                : String(localized: "See how other countries cover it")
        }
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
}

#Preview("How Europe button") {
    HowEuropeButton(story: FoldStory.samples[0])
        .padding(EvenfoldTheme.screenPadding)
        .frame(maxHeight: .infinity)
        .evenfoldScreen()
}
