import SwiftUI

/// "How Europe sees it" (Evenfold+): how English-language outlets across Europe cover a story.
/// Top to bottom:
/// 1. the summary: "What Europe agrees on" and "Where countries differ" (streamed in),
/// 2. the overview strip of countries (tap a white one to jump to its card) and "First reported by…",
/// 3. the countries, shown one of three ways (picked under the summary, and remembered):
///    Cards (one card per country, grouped by region, filled in as soon as each one is ready),
///    Compare (a table, one row per country) or Swipe (full-width cards to swipe through).
/// The toolbar's Share button makes an image of the result.
struct HowEuropeSeesItView: View {
    let story: FoldStory
    @State var model = HowEuropeViewModel()

    /// The picture for the Share button, made once everything is ready.
    @State private var shareImage: Image?
    /// Cards, Compare or Swipe. Cards unless the person picked another one before.
    @AppStorage(EuropeViewStyle.storageKey) private var style: EuropeViewStyle = .cards
    /// The country whose full card is open in a sheet (from Compare or Swipe).
    @State private var openCountry: CountryCoverage?
    /// The card on screen in Swipe.
    @State private var swipeCountry: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: EvenfoldTheme.gapLarge) {
                        Text(story.headline)
                            .font(EvenfoldTheme.Fonts.body)
                            .foregroundStyle(EvenfoldTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)

                        widerTopicNote
                        summarySection
                        stylePicker
                        // Not shown when the server has no view or couldn't be reached (a message says why instead).
                        if model.serverMessage == nil && !model.loadFailed {
                            overview(proxy: proxy)
                        }
                        unavailableNote
                        countriesContent

                        Text(model.isFromServer
                             ? "Written by Evenfold's AI · From English and native-language outlets in each country"
                             : "Summarised on-device · Based on English-language outlets in each country")
                            .font(EvenfoldTheme.Fonts.meta)
                            .foregroundStyle(EvenfoldTheme.textTertiary)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, EvenfoldTheme.screenPadding)
                    .padding(.bottom, EvenfoldTheme.gapHuge)
                }
            }
            .evenfoldScreen()
            .navigationTitle("How Europe Sees It")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") {
                        dismiss()
                    }
                }
                if let shareImage {
                    ToolbarItem(placement: .topBarLeading) {
                        ShareLink(item: shareImage, preview: SharePreview("How Europe sees it", image: shareImage))
                    }
                }
            }
            // Each country card fades in as it's filled in.
            .animation(EvenfoldTheme.Motion.standard, value: model.countries)
            .animation(EvenfoldTheme.Motion.standard, value: model.phase)
            .animation(EvenfoldTheme.Motion.standard, value: model.summary)
            .task {
                await model.load(for: story)
            }
            // What the screen ends up showing, for the "[Europe]" log.
            .onChange(of: model.phase) { _, phase in
                europeLog("screen: phase \(phase) · \(model.countries.count) country cards · coverage line \"\(coverageLine)\"" +
                          (model.serverMessage.map { " · message \"\($0)\"" } ?? ""))
            }
            // A country's full card, opened from a Compare row or a Swipe card's "2 articles ›".
            .sheet(item: $openCountry) { country in
                NavigationStack {
                    ScrollView {
                        CountryCard(country: country)
                            .padding(EvenfoldTheme.screenPadding)
                    }
                    .evenfoldScreen()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", systemImage: "checkmark") { openCountry = nil }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
            // Once everything is ready, make the picture for Share.
            .task(id: model.phase) {
                if model.phase == .done && !model.countries.isEmpty {
                    shareImage = makeShareImage()
                }
            }
        }
    }

    /// True while the search or the analysis is still running.
    private var isLoading: Bool {
        switch model.phase {
        case .idle, .searching, .searchingTopic, .summarising, .analysing: true
        case .done, .notEnoughCoverage: false
        }
    }

    // MARK: - Wider topic

    /// When no other country covered the story itself, says the cards are about its wider topic.
    @ViewBuilder
    private var widerTopicNote: some View {
        if let topic = model.widerTopic {
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                Label("Not covered outside \(story.country.name) yet", systemImage: "info.circle")
                    .font(EvenfoldTheme.Fonts.rowTitle)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                Text("Here's how outlets across Europe are covering the wider topic instead:")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(topic)
                    .font(EvenfoldTheme.Fonts.headline)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
            }
            .evenfoldCard()
            .transition(.opacity)
        }
    }

    // MARK: - 1. Summary

    /// "What Europe agrees on" and "Where countries differ", or a shimmering placeholder while it's written.
    @ViewBuilder
    private var summarySection: some View {
        if let summary = model.summary, !summary.agreedFacts.isEmpty {
            SummaryCard(
                summary: summary,
                // Comparing countries only makes sense with 3 or more of them.
                showsDifferences: model.coveredCountryCodes.count >= 3
            )
            .transition(.opacity)
        } else if model.isAnalysed && isLoading && model.phase != .analysing {
            PlaceholderCard(lines: 4)
                .accessibilityLabel("Writing the summary")
        }
    }

    // MARK: - Cards / Compare / Swipe

    /// True once the covered countries are known, so there's something to show them in.
    private var hasCountries: Bool {
        switch model.phase {
        case .summarising, .analysing, .done: !model.coveredCountryCodes.isEmpty
        default: false
        }
    }

    /// "Cards / Compare / Swipe", under the summary.
    @ViewBuilder
    private var stylePicker: some View {
        if hasCountries {
            Picker("View", selection: $style) {
                ForEach(EuropeViewStyle.allCases, id: \.self) { style in
                    Text(style.title)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    /// The finished countries, the story's home country first.
    private var homeFirstCountries: [CountryCoverage] {
        model.countries.homeFirst(story.country.code)
    }

    /// The countries in the picked style. Before they're known (or with no coverage),
    /// the usual placeholders or message show whatever the style.
    @ViewBuilder
    private var countriesContent: some View {
        if hasCountries && style != .cards {
            if !homeFirstCountries.isEmpty {
                if style == .compare {
                    EuropeCompareTable(
                        countries: homeFirstCountries,
                        homeCode: story.country.code,
                        biggestDifference: model.summary?.differences,
                        onOpen: { openCountry = $0 }
                    )
                    // For the UI test (EvenfoldUITests).
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("europe-country-card")
                } else {
                    EuropeSwipeCards(countries: homeFirstCountries, current: $swipeCountry, onOpen: { openCountry = $0 })
                }
            }
            // Countries still being analysed.
            if model.countries.count < model.coveredCountryCodes.count {
                PlaceholderCard(lines: 2)
            }
        } else {
            countrySections
        }
    }

    /// A strip capsule was tapped: show that country in the current style.
    private func show(_ code: String, proxy: ScrollViewProxy) {
        switch style {
        case .cards:
            withAnimation(EvenfoldTheme.Motion.standard) {
                proxy.scrollTo(code, anchor: .top)
            }
        case .compare:
            openCountry = model.card(for: code)
        case .swipe:
            withAnimation(EvenfoldTheme.Motion.standard) {
                swipeCountry = code
            }
        }
    }

    // MARK: - 2. Overview strip and First reported

    @ViewBuilder
    private func overview(proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            Text(coverageLine)
                .font(EvenfoldTheme.Fonts.meta.weight(.semibold))
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .contentTransition(.opacity)

            // The server is writing the view for the first time: the parts appear below as they're ready.
            if model.isPreparing {
                HStack(alignment: .firstTextBaseline, spacing: EvenfoldTheme.gapSmall) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Reading coverage from across Europe — this takes about 30 seconds the first time.")
                        .font(EvenfoldTheme.Fonts.note)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            }

            countryStrip(proxy: proxy)

            // Shown rather than hiding the result when there's just one other country so far.
            if model.otherCountryCount == 1 && !isLoading {
                Text("Only covered in 1 other country so far")
                    .font(EvenfoldTheme.Fonts.note)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
            }

            // e.g. "First reported by DW, Germany · 3h ago"
            if let first = model.firstReport, let date = first.article.publishedAt {
                Text("First reported by \(first.article.outlet), \(Country.with(code: first.countryCode).name) · \(date.timeAgo)")
                    .font(EvenfoldTheme.Fonts.note)
                    .foregroundStyle(EvenfoldTheme.textTertiary)
                    .padding(.top, EvenfoldTheme.gapTiny)
            }
        }
    }

    /// e.g. "Covered in 6 of 14 countries", or "Searching outlets across Europe…" while searching.
    private var coverageLine: String {
        // The server is writing the view for the first time (until it's finished).
        if model.isPreparing { return String(localized: "Preparing…") }
        switch model.phase {
        case .idle, .searching:
            return String(localized: "Searching outlets across Europe…")
        case .searchingTopic:
            return String(localized: "Not covered elsewhere yet. Looking at the wider topic…")
        default:
            // The server's views can cover any European country, so there's no "of 14" for them.
            if model.isFromServer {
                return String(AttributedString(localized: "Covered in ^[\(model.coveredCountryCodes.count) country](inflect: true)").characters)
            }
            let total = EuropeSourceDirectory.countryCodes.count
            return String(localized: "Covered in \(model.coveredCountryCodes.count) of \(total) countries")
        }
    }

    /// Every country Evenfold checks, as small capsules (GB, DE, FR…). White for countries
    /// with coverage (tap one to jump to its card), a grey outline for the rest.
    private func countryStrip(proxy: ScrollViewProxy) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(stripCountryCodes, id: \.self) { code in
                if model.coveredCountryCodes.contains(code) {
                    Button {
                        show(code, proxy: proxy)
                    } label: {
                        countryCapsule(code, isCovered: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Country.with(code: code).name)
                    .accessibilityHint("Shows how its outlets cover the story")
                } else {
                    countryCapsule(code, isCovered: false)
                        .accessibilityLabel("\(Country.with(code: code).name), no coverage")
                }
            }
        }
    }

    /// The app's countries, plus any other country the server's view covers (e.g. Denmark, Cyprus).
    private var stripCountryCodes: [String] {
        let known = EuropeSourceDirectory.countryCodes
        return known + model.coveredCountryCodes.subtracting(known).sorted()
    }

    private func countryCapsule(_ code: String, isCovered: Bool) -> some View {
        Text(code.uppercased())
            .font(EvenfoldTheme.Fonts.note.weight(.semibold))
            .monospaced()
            .foregroundStyle(isCovered ? EvenfoldTheme.buttonPrimaryText : EvenfoldTheme.textTertiary)
            .frame(minWidth: 40, minHeight: 24)
            .background(isCovered ? EvenfoldTheme.buttonPrimary : .clear, in: .capsule)
            .overlay {
                if !isCovered {
                    Capsule().strokeBorder(EvenfoldTheme.separator, lineWidth: 1)
                }
            }
    }

    // MARK: - Notes

    /// Apple Intelligence isn't available: say so, since cards show the outlets' own words instead.
    @ViewBuilder
    private var unavailableNote: some View {
        if !model.isAnalysed && !model.coveredCountryCodes.isEmpty {
            Label("Apple Intelligence isn't available, so each country shows what its outlets say in their own words.", systemImage: "info.circle")
                .font(EvenfoldTheme.Fonts.meta)
                .foregroundStyle(EvenfoldTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 3. Country cards, by region

    @ViewBuilder
    private var countrySections: some View {
        switch model.phase {
        case .idle, .searching, .searchingTopic:
            // The countries aren't known yet: two grey cards stand in for them.
            PlaceholderCard(lines: 3)
            PlaceholderCard(lines: 3)

        case .notEnoughCoverage:
            // No answer from the server right now: tapping tries again (never "Mostly a … story"
            // unless the server searched and found nothing).
            if model.loadFailed {
                Button {
                    Task { await model.retry(for: story) }
                } label: {
                    Label("Not available yet — try again later", systemImage: "arrow.clockwise")
                        .font(EvenfoldTheme.Fonts.body)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .evenfoldCard()
                }
                .buttonStyle(.plain)
                .accessibilityHint("Tries again")
                .accessibilityIdentifier("europe-message")
            // The server's message ("Not covered elsewhere yet…" or "Mostly a … story"), or the on-device one.
            } else if let message = model.serverMessage {
                messageCard(message)
            } else {
                messageCard(String(localized: "Not enough coverage across Europe yet. Check back later.\n\nNo English-language outlets outside \(story.country.name) have covered this story or its wider topic in the last few days."))
            }

        case .summarising, .analysing, .done:
            // Empty regions are left out. Inside each, most articles first.
            ForEach(EuropeRegion.allCases, id: \.self) { region in
                let codes = model.countryCodes(in: region)
                if !codes.isEmpty {
                    VStack(alignment: .leading, spacing: EvenfoldTheme.gapMedium) {
                        Text(region.title)
                            .evenfoldSectionLabel()
                            .padding(.horizontal, EvenfoldTheme.gapTiny)
                            .accessibilityAddTraits(.isHeader)

                        ForEach(codes, id: \.self) { code in
                            Group {
                                if let country = model.card(for: code) {
                                    CountryCard(country: country)
                                        .transition(.opacity)
                                } else {
                                    PlaceholderCard(title: Country.with(code: code).name, lines: 3)
                                }
                            }
                            // Lets the strip's capsules scroll to this card.
                            .id(code)
                        }
                    }
                }
            }
        }
    }

    /// A card with a single message, e.g. "Not enough coverage…".
    private func messageCard(_ text: String) -> some View {
        Text(text)
            .font(EvenfoldTheme.Fonts.body)
            .foregroundStyle(EvenfoldTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .evenfoldCard()
            .accessibilityIdentifier("europe-message")
    }

    // MARK: - Share

    /// The result as a 1080 × 1350 picture in the dark theme (432 × 540 points at 2.5×).
    private func makeShareImage() -> Image? {
        // Up to 4 countries: the ones with the most articles.
        let countries = model.countries
            .filter { $0.framing != nil }
            .sorted { $0.articles.count > $1.articles.count }
        let renderer = ImageRenderer(
            content: EuropeShareCard(headline: story.headline, countries: Array(countries.prefix(4)))
                .frame(width: 432, height: 540)
                .environment(\.colorScheme, .dark)
        )
        renderer.scale = 2.5
        guard let picture = renderer.uiImage else { return nil }
        return Image(uiImage: picture)
    }
}

// MARK: - Summary card

/// "What Europe agrees on" (2–3 short facts) and, with 3+ countries, "Where countries differ".
private struct SummaryCard: View {
    let summary: EuropeSummary
    let showsDifferences: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            Text("What Europe agrees on")
                .evenfoldSectionLabel()
                .accessibilityAddTraits(.isHeader)
            ForEach(summary.agreedFacts, id: \.self) { fact in
                HStack(alignment: .firstTextBaseline, spacing: EvenfoldTheme.gapSmall) {
                    Text(verbatim: "–")
                        .foregroundStyle(EvenfoldTheme.textTertiary)
                    Text(fact)
                        .foregroundStyle(EvenfoldTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(EvenfoldTheme.Fonts.body)
            }

            if showsDifferences, let differences = summary.differences {
                Text("Where countries differ")
                    .evenfoldSectionLabel()
                    .padding(.top, EvenfoldTheme.gapSmall)
                    .accessibilityAddTraits(.isHeader)
                Text(differences)
                    .font(EvenfoldTheme.Fonts.body)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .evenfoldCard()
        .contentTransition(.opacity)
    }
}

// MARK: - Country card

/// One country: its name and number of articles, the angle its outlets take, how they frame
/// the story, when it was first reported there, and its articles (in `SourcesSection`, closed).
struct CountryCard: View {
    let country: CountryCoverage

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            HStack(alignment: .firstTextBaseline) {
                Text(country.countryName)
                    .font(EvenfoldTheme.Fonts.headline)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("^[\(country.articles.count) article](inflect: true)")
                    .font(EvenfoldTheme.Fonts.meta)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
            }

            // e.g. "Economy"
            if let angle = country.angle {
                AngleTag(angle: angle)
            }

            if let framing = country.framing {
                Text(framing)
                    .font(EvenfoldTheme.Fonts.body)
                    .foregroundStyle(EvenfoldTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let excerpt = country.excerpt {
                // No analysis: the outlets' own description of the story instead.
                Text(excerpt)
                    .font(EvenfoldTheme.Fonts.body)
                    .foregroundStyle(EvenfoldTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // e.g. "First reported 3h ago"
            if let date = country.firstArticle?.publishedAt {
                Text("First reported \(date.timeAgo)")
                    .font(EvenfoldTheme.Fonts.note)
                    .foregroundStyle(EvenfoldTheme.textTertiary)
            }

            SourcesSection(
                // Articles in another language get a small tag (e.g. "DE") next to the outlet's name.
                sources: country.articles.map { Source(name: $0.outlet, url: $0.url, title: $0.title, language: $0.language) },
                title: nil,
                background: EvenfoldTheme.cardInner
            )
            .padding(.top, EvenfoldTheme.gapTiny)
        }
        .evenfoldCard()
        // For the UI test (EvenfoldUITests).
        .accessibilityIdentifier("europe-country-card")
    }
}

/// The small capsule with a country's angle, e.g. "Economy".
struct AngleTag: View {
    let angle: String

    var body: some View {
        Text(angle)
            .font(EvenfoldTheme.Fonts.note.weight(.semibold))
            .foregroundStyle(EvenfoldTheme.textPrimary)
            .padding(.horizontal, EvenfoldTheme.gapSmall)
            .padding(.vertical, 3)
            .background(EvenfoldTheme.cardInner, in: .capsule)
            .accessibilityLabel("Angle: \(angle)")
    }
}

// MARK: - Loading

/// A card of grey shimmering lines, standing in for the summary or a country while they're written.
/// `title` shows the country's name above the lines when it's already known.
struct PlaceholderCard: View {
    var title: String?
    var lines: Int

    var body: some View {
        VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
            if let title {
                Text(title)
                    .font(EvenfoldTheme.Fonts.headline)
                    .foregroundStyle(EvenfoldTheme.textTertiary)
            }
            VStack(alignment: .leading, spacing: EvenfoldTheme.gapSmall) {
                SkeletonBar(width: 90, height: 18)
                ForEach(0..<lines, id: \.self) { index in
                    // The last line is shorter, like the end of a paragraph.
                    SkeletonBar(width: index == lines - 1 ? 180 : nil)
                }
            }
            .shimmering()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .evenfoldCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.map { "Analysing \($0)…" } ?? "Loading")
    }
}

// MARK: - Share picture

/// What the shared picture shows: the neutral headline, "How Europe sees it",
/// up to 4 countries with their angle and framing, and "Evenfold" at the bottom.
private struct EuropeShareCard: View {
    let headline: String
    let countries: [CountryCoverage]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How Europe sees it")
                .evenfoldSectionLabel()
            Text(headline)
                .font(.headline)
                .foregroundStyle(EvenfoldTheme.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(countries) { country in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: EvenfoldTheme.gapSmall) {
                        Text(country.countryName)
                            .font(.subheadline.bold())
                            .foregroundStyle(EvenfoldTheme.textPrimary)
                        if let angle = country.angle {
                            AngleTag(angle: angle)
                        }
                    }
                    // Never squeezed: up to 3 lines, so the sentence is shown in full.
                    Text(country.framing ?? "")
                        .font(.footnote)
                        .foregroundStyle(EvenfoldTheme.textSecondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: EvenfoldTheme.gapSmall) {
                EvenfoldMark(size: 18)
                Text(verbatim: "Evenfold")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(EvenfoldTheme.textPrimary)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(EvenfoldTheme.background)
    }
}

// MARK: - Previews

/// A finished result with 5 countries, for previews.
let fiveCountrySample: EuropeAnalysis = {
    func article(_ title: String, _ outlet: String, _ link: String, hoursAgo: Double) -> CoverageArticle {
        CoverageArticle(title: title, outlet: outlet, url: URL(string: link)!, publishedAt: .now.addingTimeInterval(-hoursAgo * 3_600))
    }
    return EuropeAnalysis(
        countries: [
            CountryCoverage(
                countryCode: "de", countryName: "Germany", angle: "Politics",
                framing: "German outlets focus on the right-wing bloc's chances and what a change of government could mean for Europe.",
                mainConcern: "Change of government", onlyHere: "German outlets ask how a new Spanish government would vote in Brussels.", whyItMatters: "Spain is one of Germany's closest partners on EU budget talks.",
                articles: [
                    article("Spain goes to the polls as right-wing bloc eyes victory", "DW", "https://www.dw.com/en/a", hoursAgo: 6),
                    article("What Spain's vote means for Berlin", "The Local Germany", "https://www.thelocal.de/b", hoursAgo: 3),
                ]
            ),
            CountryCoverage(
                countryCode: "ie", countryName: "Ireland", angle: "Human impact",
                framing: "Irish coverage puts housing at the centre, describing it as the issue that dominated the campaign.",
                mainConcern: "Housing costs", onlyHere: "Irish coverage compares Spain's rents with Dublin's.", whyItMatters: "Ireland is facing a similar housing shortage.",
                articles: [article("Spaniards vote in national election dominated by housing", "RTÉ", "https://www.rte.ie/news/c", hoursAgo: 4)]
            ),
            CountryCoverage(
                countryCode: "gb", countryName: "United Kingdom", angle: "Politics",
                framing: "British outlets frame the vote as a close contest for the prime minister.",
                mainConcern: "Party leadership", onlyHere: "British outlets mention the many UK citizens living in Spain.", whyItMatters: "Spain is a top destination for British holidaymakers and retirees.",
                articles: [
                    article("Spaniards vote in general election with PM in tight race", "BBC News", "https://www.bbc.co.uk/news/d", hoursAgo: 5),
                    article("Spain election: what you need to know", "The Guardian", "https://www.theguardian.com/e", hoursAgo: 2),
                ]
            ),
            CountryCoverage(
                countryCode: "se", countryName: "Sweden", angle: "Diplomacy",
                framing: "Swedish outlets look at what the result could mean for EU cooperation.",
                mainConcern: "EU cooperation", onlyHere: "Swedish coverage looks at the far right's share of the vote.", whyItMatters: "Sweden's own government relies on a right-wing party's support.",
                articles: [article("Spain's election and the EU", "Radio Sweden", "https://www.sverigesradio.se/f", hoursAgo: 1)]
            ),
            CountryCoverage(
                countryCode: "it", countryName: "Italy", angle: "Economy",
                framing: "Italian coverage centres on markets and what the vote means for Spain's budget plans.",
                mainConcern: "Markets and debt", onlyHere: "Italian outlets track Spanish bond prices during the count.", whyItMatters: "Italy and Spain often face the same EU debt rules.",
                articles: [article("Markets watch Spain's vote", "ANSA English", "https://www.ansa.it/g", hoursAgo: 2)]
            ),
        ],
        summary: EuropeSummary(
            agreedFacts: [
                "Spain is holding a general election.",
                "The result is expected to be close.",
                "A right-wing bloc could form the next government.",
            ],
            differences: "Germany and the United Kingdom focus on the political race, while Ireland focuses on housing and Italy on markets."
        ),
        isAnalysed: true
    )
}()

#Preview("How Europe sees it · 5 countries") {
    HowEuropeSeesItView(story: FoldStory.samples[0], model: .preview(fiveCountrySample))
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}

#Preview("Loading · 2 of 5 ready") {
    HowEuropeSeesItView(story: FoldStory.samples[0], model: .previewLoading(fiveCountrySample, readyCount: 2))
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}

#Preview("Not enough coverage") {
    HowEuropeSeesItView(story: FoldStory.samples[1], model: .preview(EuropeAnalysis(countries: [], summary: nil, isAnalysed: true)))
        .preferredColorScheme(.dark)
        .tint(EvenfoldTheme.textPrimary)
}

#Preview("Share picture") {
    EuropeShareCard(headline: FoldStory.samples[0].headline, countries: Array(fiveCountrySample.countries.prefix(4)))
        .frame(width: 432, height: 540)
        .environment(\.colorScheme, .dark)
}
